unit uSysThermalATCS;

{$mode objfpc}{$H+}

interface

uses
  Math,
  uConstants,
  uTypes,
  uModuleEntity,
  uCrewEntity,
  uStationModel;

type
  { TThermalStepResult
    Zero-allocation per-tick telemetry summary returned by TSysThermalATCS.Step. }
  TThermalStepResult = record
    TotalHeatGenKwt: Double;
    TotalHeatRejectKwt: Double;
    TotalRejectCapacityKwt: Double;
    NetHeatKwt: Double;
    MaxModuleTempC: Double;
    MinCabinTempC: Double;
    AvgCabinTempC: Double;
    MaxCoolantTempC: Double;
    LoopCoolantTempC: Double;
    OverheatModuleCount: Integer;
    CoolantCritical: Boolean;
    AnyCabinFatalTemp: Boolean;
  end;

  { TSysThermalATCS
    Active Thermal Control System (ATCS) thermodynamic solver for HELIOS-IV.
    Integrates electrical waste heat (from EPS), crew metabolic heat, shared
    coolant loop transport, radiator heat rejection (sunlit vs eclipse),
    inter-module bulkhead thermal conduction, and ATCS pump wear. }
  TSysThermalATCS = class
  private
    FLoopCoolantTempC: Double;
    FFatalTempSec: Double;
    FLastResult: TThermalStepResult;

    procedure ApplyPumpDegradation(
      AStation: TStationModel;
      ADtSec: Double;
      const ABalancing: TBalancingConfig
    );
  public
    constructor Create;

    // Resets coolant loop equilibrium and fatal exposure timer.
    procedure Reset(AInitialTempC: Double = DEF_CABIN_TEMP_INIT_C);

    // Executes one fixed-timestep thermal pass (must run after TSysPowerEPS.Step).
    procedure Step(
      AStation: TStationModel;
      ADtSec: Double;
      AOrbitPhase: TOrbitPhase;
      const ABalancing: TBalancingConfig;
      out AResult: TThermalStepResult
    );

    property LoopCoolantTempC: Double read FLoopCoolantTempC write FLoopCoolantTempC;
    property FatalTempSec: Double read FFatalTempSec write FFatalTempSec;
    property LastResult: TThermalStepResult read FLastResult;
  end;

implementation

const
  INV_SECONDS_PER_HOUR       = 1.0 / SECONDS_PER_HOUR;
  INV_SECONDS_PER_DAY        = 1.0 / SECONDS_PER_DAY;
  THERMOSTAT_GAIN_KWT_C      = 0.85;  // Proportional cooling response per deg C above target
  THERMOSTAT_DEADBAND_C      = 1.0;   // Avoid overcooling below target setpoint
  LOCAL_HX_HEADROOM_MULT     = 1.35;  // Max local heat exchanger headroom over nominal load
  MIN_LOCAL_HX_KWT           = 3.0;   // Minimum heat exchanger floor for low-load nodes
  PASSIVE_SPACE_LOSS_KWT_C   = 0.012; // Hull radiative leak toward orbital equilibrium
  SPACE_EQ_SUNLIT_C          = 14.0;  // Passive hull equilibrium on sunlit side
  SPACE_EQ_ECLIPSE_C         = -18.0; // Passive hull equilibrium in Earth's shadow
  OPEN_BULKHEAD_COND_KWT_C   = 0.18;  // Convective air mixing through open hatch
  CLOSED_BULKHEAD_COND_KWT_C = 0.02;  // Metallic structural conduction when sealed
  COOLANT_LOOP_CAP_KWH_C     = 0.18;  // Shared coolant fluid thermal inertia
  COOLANT_BASE_SUNLIT_C      = 28.0;  // Equilibrium coolant temp in sunlight (radiator back-load)
  COOLANT_BASE_ECLIPSE_C     = 18.0;  // Equilibrium coolant temp in eclipse
  CABIN_TEMP_FATAL_HIGH_C    = 46.0;  // Fatal hyperthermia threshold for crew survival
  CABIN_TEMP_FATAL_LOW_C     = 0.0;   // Fatal freezing threshold for cabin systems

function ClampD(AVal, AMin, AMax: Double): Double; inline;
begin
  if AVal < AMin then
    Result := AMin
  else if AVal > AMax then
    Result := AMax
  else
    Result := AVal;
end;

{ TSysThermalATCS }

constructor TSysThermalATCS.Create;
begin
  inherited Create;
  Reset(DEF_CABIN_TEMP_INIT_C);
end;

procedure TSysThermalATCS.Reset(AInitialTempC: Double);
begin
  FLoopCoolantTempC := AInitialTempC + 4.0;
  FFatalTempSec := 0.0;
  FillChar(FLastResult, SizeOf(FLastResult), 0);
end;

procedure TSysThermalATCS.ApplyPumpDegradation(
  AStation: TStationModel;
  ADtSec: Double;
  const ABalancing: TBalancingConfig
);
var
  I: Integer;
  ModEnt: TModuleEntity;
  DayFrac, WearPct: Double;
begin
  DayFrac := ADtSec * INV_SECONDS_PER_DAY;
  for I := 0 to AStation.ModuleCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    // Blueprint 8.5: ATCS coolant pumps degrade 1.2%/day at full load
    if (ModEnt.ModuleType = mtATCS) and ModEnt.EffectivePowerOnline then
    begin
      WearPct := ABalancing.ATCSECLSSDegradFullLoadPct * ModEnt.State.PumpThrottle * DayFrac;
      ModEnt.ApplyDamage(0.0, WearPct);
    end;
  end;
end;

procedure TSysThermalATCS.Step(
  AStation: TStationModel;
  ADtSec: Double;
  AOrbitPhase: TOrbitPhase;
  const ABalancing: TBalancingConfig;
  out AResult: TThermalStepResult
);
var
  I, ModCount, ModIdx, IdxA, IdxB: Integer;
  ModEnt: TModuleEntity;
  CrewEnt: TCrewEntity;
  St, StA, StB: PModuleStateRec;
  BH: PBulkheadStateRec;
  DtHours, TargetTempC, SpaceEqTempC, BaseCoolantTempC: Double;
  TotalHeatGen, TotalRejectCap, TotalDemand, TotalRejectActual: Double;
  LoopEfficiency, AllocRatio, LocalMaxHX, TempErr, Demand, PassiveKwt: Double;
  CondCoeff, HeatFlowKwt, ThermalCap, DeltaT: Double;
  CoolantNetKwt, CoolantRelaxKwt, LocalCoolantTarget: Double;
  MaxModTemp, MinCabTemp, SumCabTemp, MaxCoolTemp: Double;
  PressurizedCount: Integer;
  ModHeatGen: array[0..MAX_STATION_MODULES - 1] of Double;
  ModCoolDemand: array[0..MAX_STATION_MODULES - 1] of Double;
  ModRejectKwt: array[0..MAX_STATION_MODULES - 1] of Double;
  ModCondNetKwt: array[0..MAX_STATION_MODULES - 1] of Double;
  HasFatalCabin: Boolean;
begin
  FillChar(AResult, SizeOf(AResult), 0);
  if (AStation = nil) or (AStation.ModuleCount <= 0) or (ADtSec <= 0.0) then
    Exit;

  DtHours := ADtSec * INV_SECONDS_PER_HOUR;
  ModCount := AStation.ModuleCount;
  TargetTempC := ABalancing.CabinTempInitialC;

  if AOrbitPhase = opSunlit then
  begin
    SpaceEqTempC     := SPACE_EQ_SUNLIT_C;
    BaseCoolantTempC := COOLANT_BASE_SUNLIT_C;
  end
  else
  begin
    SpaceEqTempC     := SPACE_EQ_ECLIPSE_C;
    BaseCoolantTempC := COOLANT_BASE_ECLIPSE_C;
  end;

  // 1. Apply mechanical wear to active ATCS coolant pumps
  ApplyPumpDegradation(AStation, ADtSec, ABalancing);

  // 2. Gather per-module electrical waste heat (already written by TSysPowerEPS)
  for I := 0 to ModCount - 1 do
  begin
    ModHeatGen[I]    := AStation.Modules[I].State.CurrentHeatGenKwt;
    ModCoolDemand[I] := 0.0;
    ModRejectKwt[I]  := 0.0;
    ModCondNetKwt[I] := 0.0;
  end;

  // 3. Add crew metabolic heat to each astronaut's occupied module
  for I := 0 to AStation.CrewCount - 1 do
  begin
    CrewEnt := AStation.Crew[I];
    if CrewEnt.IsEVA then
      Continue;

    ModIdx := AStation.FindModuleIndexByUID(CrewEnt.CurrentModuleUID);
    if ModIdx >= 0 then
      ModHeatGen[ModIdx] := ModHeatGen[ModIdx] + CrewEnt.CalcMetabolicHeatKwt(ABalancing);
  end;

  // 4. Compute station-wide radiator capacity and per-module thermostat cooling demand
  TotalHeatGen   := 0.0;
  TotalRejectCap := 0.0;
  TotalDemand    := 0.0;

  // High coolant fluid temperature (>65 C) reduces heat exchanger effectiveness
  if FLoopCoolantTempC > ABalancing.CoolantTempMaxC then
    LoopEfficiency := ClampD(1.0 - (FLoopCoolantTempC - ABalancing.CoolantTempMaxC) * 0.025, 0.35, 1.0)
  else
    LoopEfficiency := 1.0;

  for I := 0 to ModCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    St := ModEnt.StatePtr;
    St^.CurrentHeatGenKwt := ModHeatGen[I];
    TotalHeatGen := TotalHeatGen + ModHeatGen[I];

    TotalRejectCap := TotalRejectCap + ModEnt.CalcHeatRejectionCapacityKwt(AOrbitPhase);

    // Local thermostat bypass valve regulates cabin near TargetTempC
    TempErr := St^.TemperatureC - TargetTempC;
    if TempErr > -THERMOSTAT_DEADBAND_C then
    begin
      Demand := ModHeatGen[I] + Max(0.0, TempErr) * THERMOSTAT_GAIN_KWT_C;
      // Scale smoothly across the deadband so cabins do not overcool
      if TempErr < 0.0 then
        Demand := Demand * ((TempErr + THERMOSTAT_DEADBAND_C) / THERMOSTAT_DEADBAND_C);

      // Respect local coolant flow valve (e.g. Inspector "Local Cooling" slider)
      LocalMaxHX := Max(ModEnt.Spec.HeatActiveKwt * LOCAL_HX_HEADROOM_MULT, MIN_LOCAL_HX_KWT);
      if ModEnt.IsPressurized then
        LocalMaxHX := LocalMaxHX * ClampD(St^.PumpThrottle, 0.15, 1.0);

      Demand := Min(Max(0.0, Demand), LocalMaxHX * LoopEfficiency);
      ModCoolDemand[I] := Demand;
      TotalDemand := TotalDemand + Demand;
    end;
  end;

  // 5. Distribute available shared radiator capacity across requesting modules
  if TotalDemand > 1e-6 then
  begin
    TotalRejectActual := Min(TotalDemand, TotalRejectCap);
    AllocRatio := TotalRejectActual / TotalDemand;
  end
  else
  begin
    TotalRejectActual := 0.0;
    AllocRatio := 0.0;
  end;

  for I := 0 to ModCount - 1 do
    ModRejectKwt[I] := ModCoolDemand[I] * AllocRatio;

  // 6. Compute inter-module thermal conduction across bulkheads
  for I := 0 to AStation.BulkheadCount - 1 do
  begin
    BH := AStation.BulkheadPtr[I];
    IdxA := AStation.FindModuleIndexByUID(BH^.ModuleAUID);
    IdxB := AStation.FindModuleIndexByUID(BH^.ModuleBUID);
    if (IdxA < 0) or (IdxB < 0) then
      Continue;

    StA := AStation.Modules[IdxA].StatePtr;
    StB := AStation.Modules[IdxB].StatePtr;

    if BH^.IsOpen and AStation.Modules[IdxA].IsPressurized and AStation.Modules[IdxB].IsPressurized then
      CondCoeff := OPEN_BULKHEAD_COND_KWT_C
    else
      CondCoeff := CLOSED_BULKHEAD_COND_KWT_C;

    HeatFlowKwt := (StB^.TemperatureC - StA^.TemperatureC) * CondCoeff;
    ModCondNetKwt[IdxA] := ModCondNetKwt[IdxA] + HeatFlowKwt;
    ModCondNetKwt[IdxB] := ModCondNetKwt[IdxB] - HeatFlowKwt;
  end;

  // 7. Update shared ATCS coolant loop temperature
  // Excess heat demand above radiator capacity heats the fluid loop; surplus rejection cools it
  CoolantNetKwt := TotalHeatGen - TotalRejectCap;
  CoolantRelaxKwt := (BaseCoolantTempC - FLoopCoolantTempC) * 0.65;
  if CoolantNetKwt > 0.0 then
    FLoopCoolantTempC := FLoopCoolantTempC + ((CoolantNetKwt + CoolantRelaxKwt * 0.25) * DtHours) / COOLANT_LOOP_CAP_KWH_C
  else
    FLoopCoolantTempC := FLoopCoolantTempC + (CoolantRelaxKwt * DtHours) / COOLANT_LOOP_CAP_KWH_C;
  FLoopCoolantTempC := ClampD(FLoopCoolantTempC, 5.0, 110.0);

  // 8. Integrate temperature per module and gather station thermal telemetry
  MaxModTemp       := -999.0;
  MinCabTemp       := 999.0;
  SumCabTemp       := 0.0;
  MaxCoolTemp      := -999.0;
  PressurizedCount := 0;
  HasFatalCabin    := False;

  for I := 0 to ModCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    St := ModEnt.StatePtr;

    // Passive hull heat exchange with space environment
    PassiveKwt := (SpaceEqTempC - St^.TemperatureC) * PASSIVE_SPACE_LOSS_KWT_C;

    // Minor active cabin heater compensation when powered and cabin drops below 19 C
    if ModEnt.IsPressurized and ModEnt.EffectivePowerOnline and (St^.TemperatureC < (ABalancing.CabinTempNominalMinC + 1.0)) then
      PassiveKwt := PassiveKwt + (ABalancing.CabinTempNominalMinC + 1.0 - St^.TemperatureC) * 0.25;

    ThermalCap := ModEnt.GetThermalCapacityKwhPerC(ABalancing);
    DeltaT := ((ModHeatGen[I] - ModRejectKwt[I] + ModCondNetKwt[I] + PassiveKwt) * DtHours) / ThermalCap;

    St^.TemperatureC := ClampD(St^.TemperatureC + DeltaT, -80.0, 140.0);
    St^.CurrentHeatRejectKwt := ModRejectKwt[I];

    // Local coolant temperature tracks shared loop plus local thermal load offset
    LocalCoolantTarget := FLoopCoolantTempC + Max(0.0, St^.TemperatureC - TargetTempC) * 0.45;
    St^.CoolantTempC := ClampD(
      St^.CoolantTempC + (LocalCoolantTarget - St^.CoolantTempC) * Min(1.0, ADtSec * 0.08),
      -40.0,
      120.0
    );

    if St^.TemperatureC > MaxModTemp then
      MaxModTemp := St^.TemperatureC;
    if St^.CoolantTempC > MaxCoolTemp then
      MaxCoolTemp := St^.CoolantTempC;

    if St^.TemperatureC > ABalancing.CabinTempNominalMaxC then
      Inc(AResult.OverheatModuleCount);

    if ModEnt.IsPressurized then
    begin
      Inc(PressurizedCount);
      SumCabTemp := SumCabTemp + St^.TemperatureC;
      if St^.TemperatureC < MinCabTemp then
        MinCabTemp := St^.TemperatureC;

      if (St^.TemperatureC >= CABIN_TEMP_FATAL_HIGH_C) or
         (St^.TemperatureC <= CABIN_TEMP_FATAL_LOW_C) then
        HasFatalCabin := True;
    end;
  end;

  if PressurizedCount > 0 then
    AResult.AvgCabinTempC := SumCabTemp / PressurizedCount
  else
  begin
    AResult.AvgCabinTempC := TargetTempC;
    MinCabTemp := TargetTempC;
  end;

  if HasFatalCabin then
    FFatalTempSec := FFatalTempSec + ADtSec
  else
    FFatalTempSec := Max(0.0, FFatalTempSec - ADtSec * 2.0);

  // 9. Populate output summary
  AResult.TotalHeatGenKwt        := TotalHeatGen;
  AResult.TotalHeatRejectKwt     := TotalRejectActual;
  AResult.TotalRejectCapacityKwt := TotalRejectCap;
  AResult.NetHeatKwt             := TotalHeatGen - TotalRejectActual;
  AResult.MaxModuleTempC         := MaxModTemp;
  AResult.MinCabinTempC          := MinCabTemp;
  AResult.MaxCoolantTempC        := MaxCoolTemp;
  AResult.LoopCoolantTempC       := FLoopCoolantTempC;
  AResult.CoolantCritical        := (MaxCoolTemp >= ABalancing.CoolantTempMaxC);
  AResult.AnyCabinFatalTemp      := HasFatalCabin;

  FLastResult := AResult;
end;

end.
