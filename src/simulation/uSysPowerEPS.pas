unit uSysPowerEPS;

{$mode objfpc}{$H+}

interface

uses
  Math,
  uConstants,
  uTypes,
  uModuleEntity,
  uStationModel;

type
  { TPowerStepResult
    Zero-allocation per-tick telemetry summary returned by TSysPowerEPS.Step. }
  TPowerStepResult = record
    TotalPowerGenKw: Double;
    TotalPowerLoadKw: Double;
    NetPowerKw: Double;
    TotalBatteryChargeKwh: Double;
    TotalBatteryMaxKwh: Double;
    BatterySocPct: Double;
    MaxDischargePowerKw: Double;
    IsBlackout: Boolean;
    FatalBlackoutTriggered: Boolean;
    IsBrownout: Boolean;
    ShedModuleCount: Integer;
    SolarEfficiencyLow: Boolean;
    BatteryThermalThrottled: Boolean;
  end;

  { TSysPowerEPS
    Electrical Power Subsystem (EPS) physics solver for HELIOS-IV.
    Computes solar array output, battery charge/discharge dynamics, thermal
    throttling (>45 C), deep-discharge wear (<30% SoC), hysteresis-safe
    priority load shedding, and per-module electrical-to-thermal heat generation. }
  TSysPowerEPS = class
  private
    FBlackoutSec: Double;
    FLastResult: TPowerStepResult;

    function SafeClampD(AVal, AMin, AMax, ADefault: Double): Double; inline;
    function GetShedRank(
      AModType: TModuleType;
      APriority: TAutoShedPriority
    ): Integer; inline;
    function CalcTotalRequestedLoadKw(AStation: TStationModel): Double;
    procedure TryRestoreShedModules(
      AStation: TStationModel;
      ASolarGenKw: Double;
      ATotalSupplyCapKw: Double;
      ASocPct: Double;
      AAutoShed: TAutoShedPriority
    );
    function ShedNextLowestPriorityModule(
      AStation: TStationModel;
      AAutoShed: TAutoShedPriority;
      AAllowCriticalShed: Boolean
    ): Boolean;
    procedure ApplySolarDegradation(
      AStation: TStationModel;
      ADtSec: Double;
      ASolarStormActive: Boolean;
      const ABalancing: TBalancingConfig
    );
  public
    constructor Create;

    // Resets internal blackout timer and cached telemetry.
    procedure Reset;

    // Executes one fixed-timestep EPS simulation pass (1 tick = ADtSec).
    procedure Step(
      AStation: TStationModel;
      ADtSec: Double;
      AOrbitPhase: TOrbitPhase;
      ASolarStormActive: Boolean;
      AAutoShed: TAutoShedPriority;
      const ABalancing: TBalancingConfig;
      out AResult: TPowerStepResult
    );

    property BlackoutSec: Double read FBlackoutSec write FBlackoutSec;
    property LastResult: TPowerStepResult read FLastResult;
  end;

implementation

const
  INV_SECONDS_PER_HOUR      = 1.0 / SECONDS_PER_HOUR;
  INV_SECONDS_PER_DAY       = 1.0 / SECONDS_PER_DAY;
  BATTERY_NOMINAL_C_RATE    = 1.0;   // 1C max discharge (22 kWh -> 22 kW nominal)
  PROACTIVE_SHED_SOC_PCT    = 15.0;  // Auto-shed non-essential loads below 15% SoC during net drain
  SHED_RECOVERY_SOC_PCT     = 25.0;  // Hysteresis threshold to restore auto-shed loads
  SHED_RECOVERY_MARGIN_KW   = 0.15;  // Supply headroom margin to prevent brownout thrashing
  BATTERY_DEEP_WEAR_PER_DAY = 0.015; // 1.5% max capacity loss per sim-day while discharging < 30% SoC

{ TSysPowerEPS }

constructor TSysPowerEPS.Create;
begin
  inherited Create;
  Reset;
end;

function TSysPowerEPS.SafeClampD(AVal, AMin, AMax, ADefault: Double): Double;
begin
  if IsNan(AVal) or IsInfinite(AVal) then
    Result := ADefault
  else if AVal < AMin then
    Result := AMin
  else if AVal > AMax then
    Result := AMax
  else
    Result := AVal;
end;

procedure TSysPowerEPS.Reset;
begin
  FBlackoutSec := 0.0;
  FillChar(FLastResult, SizeOf(FLastResult), 0);
end;

function TSysPowerEPS.GetShedRank(
  AModType: TModuleType;
  APriority: TAutoShedPriority
): Integer;
begin
  // Lower rank value = shed earlier. Ranks 1..3 are non-essential; 4..6 are critical.
  case APriority of
    aspResearchFirst:
      case AModType of
        mtSciLab: Result := 1;
        mtBioLab: Result := 2;
        mtCryo:   Result := 3;
        mtNode,
        mtSolar:  Result := 4;
        mtATCS,
        mtHab:    Result := 5;
      else
        Result := 6; // mtCore last
      end;

    aspCryoAndLabs:
      case AModType of
        mtCryo:   Result := 1;
        mtSciLab: Result := 2;
        mtBioLab: Result := 3;
        mtNode,
        mtSolar:  Result := 4;
        mtATCS,
        mtHab:    Result := 5;
      else
        Result := 6;
      end;
  else
    // aspNonEssential and forced brownout fallback for aspManualOnly
    case AModType of
      mtSciLab: Result := 1;
      mtBioLab: Result := 2;
      mtCryo:   Result := 3;
      mtNode,
      mtSolar:  Result := 4;
      mtATCS,
      mtHab:    Result := 5;
    else
      Result := 6;
    end;
  end;
end;

function TSysPowerEPS.CalcTotalRequestedLoadKw(AStation: TStationModel): Double;
var
  I: Integer;
begin
  Result := 0.0;
  for I := 0 to AStation.ModuleCount - 1 do
    Result := Result + AStation.Modules[I].CalcRequestedPowerKw;
end;

procedure TSysPowerEPS.TryRestoreShedModules(
  AStation: TStationModel;
  ASolarGenKw: Double;
  ATotalSupplyCapKw: Double;
  ASocPct: Double;
  AAutoShed: TAutoShedPriority
);
var
  I, BestIdx, BestRank, Rank: Integer;
  ModEnt: TModuleEntity;
  CurrentLoadKw, ModLoadKw, NewTotalLoadKw: Double;
begin
  // Only restore shed loads if solar is generating or battery SoC cleared hysteresis
  if (ASocPct < SHED_RECOVERY_SOC_PCT) and (ASolarGenKw <= 0.1) then
    Exit;

  CurrentLoadKw := CalcTotalRequestedLoadKw(AStation);

  // Restore highest-priority shed modules first (highest rank number)
  repeat
    BestIdx := -1;
    BestRank := -1;

    for I := 0 to AStation.ModuleCount - 1 do
    begin
      ModEnt := AStation.Modules[I];
      if ModEnt.State.PowerEnabled and ModEnt.IsPowerShed then
      begin
        Rank := GetShedRank(ModEnt.ModuleType, AAutoShed);
        if Rank > BestRank then
        begin
          BestRank := Rank;
          BestIdx := I;
        end;
      end;
    end;

    if BestIdx < 0 then
      Break;

    ModEnt := AStation.Modules[BestIdx];
    ModEnt.SetPowerShed(False);
    ModLoadKw := ModEnt.CalcRequestedPowerKw;
    NewTotalLoadKw := CurrentLoadKw + ModLoadKw;

    // Require total supply headroom (solar + throttled battery) to avoid brownout thrashing
    if (NewTotalLoadKw <= (ATotalSupplyCapKw - SHED_RECOVERY_MARGIN_KW)) and
       ((ASocPct >= SHED_RECOVERY_SOC_PCT) or (NewTotalLoadKw <= ASolarGenKw)) then
      CurrentLoadKw := NewTotalLoadKw
    else
    begin
      ModEnt.SetPowerShed(True);
      Break;
    end;
  until False;
end;

function TSysPowerEPS.ShedNextLowestPriorityModule(
  AStation: TStationModel;
  AAutoShed: TAutoShedPriority;
  AAllowCriticalShed: Boolean
): Boolean;
var
  I, VictimIdx, LowestRank, Rank, MaxAllowedRank: Integer;
  ModEnt: TModuleEntity;
begin
  if AAllowCriticalShed then
    MaxAllowedRank := 6
  else
    MaxAllowedRank := 3; // Restrict proactive shedding to labs & cryo

  VictimIdx := -1;
  LowestRank := 99;

  for I := 0 to AStation.ModuleCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    if ModEnt.EffectivePowerOnline then
    begin
      Rank := GetShedRank(ModEnt.ModuleType, AAutoShed);
      if (Rank <= MaxAllowedRank) and (Rank < LowestRank) then
      begin
        LowestRank := Rank;
        VictimIdx := I;
      end;
    end;
  end;

  if VictimIdx >= 0 then
  begin
    AStation.Modules[VictimIdx].SetPowerShed(True);
    Result := True;
  end
  else
    Result := False;
end;

procedure TSysPowerEPS.ApplySolarDegradation(
  AStation: TStationModel;
  ADtSec: Double;
  ASolarStormActive: Boolean;
  const ABalancing: TBalancingConfig
);
var
  I: Integer;
  ModEnt: TModuleEntity;
  DayFrac, RatePctDay: Double;
begin
  DayFrac := ADtSec * INV_SECONDS_PER_DAY;
  for I := 0 to AStation.ModuleCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    if ModEnt.Spec.SolarGenMaxKw <= 0.0 then
      Continue;

    if ASolarStormActive then
    begin
      if ModEnt.State.IsFolded then
        RatePctDay := ABalancing.SolarDegradStormFoldedPct
      else
        RatePctDay := ABalancing.SolarDegradStormUnfoldedPct;
    end
    else
      RatePctDay := ABalancing.SolarDegradNormalPct;

    ModEnt.ApplyDamage(0.0, RatePctDay * DayFrac);
  end;
end;

procedure TSysPowerEPS.Step(
  AStation: TStationModel;
  ADtSec: Double;
  AOrbitPhase: TOrbitPhase;
  ASolarStormActive: Boolean;
  AAutoShed: TAutoShedPriority;
  const ABalancing: TBalancingConfig;
  out AResult: TPowerStepResult
);
var
  I, ModCount: Integer;
  ModEnt: TModuleEntity;
  St: PModuleStateRec;
  DtHours, DayFrac, BlackoutGraceSec: Double;
  TotalSolarKw, TotalLoadKw, NetKw: Double;
  TotalBattCharge, TotalBattMax, SocPct: Double;
  TotalMaxDischargeKw, TotalFreeCapKwh: Double;
  Throttle, ModMaxDisKw, ModCapEnergyKw: Double;
  SurplusKw, ChargeInputKwh, EffectiveChargeKwh, ActualStoredKwh: Double;
  DeficitKw, NeededKwh, DeliveredKwh, Share, DrawnKwh: Double;
  ChargeEff, LossRatio, ChargeHeatLossKw, ModReqKw: Double;
  ModDisCapKw: array[0..MAX_STATION_MODULES - 1] of Double;
  ModChargeHeatKw: array[0..MAX_STATION_MODULES - 1] of Double;
  AnyThrottled, AnyLowSolarEff, HasAvailableSupply: Boolean;
begin
  FillChar(AResult, SizeOf(AResult), 0);
  if (AStation = nil) or (AStation.ModuleCount <= 0) or
     IsNan(ADtSec) or IsInfinite(ADtSec) or (ADtSec <= 0.0) then
    Exit;

  DtHours  := ADtSec * INV_SECONDS_PER_HOUR;
  DayFrac  := ADtSec * INV_SECONDS_PER_DAY;
  ModCount := AStation.ModuleCount;

  // 1. Apply daily solar array cell degradation (accelerated during Solar Storms)
  ApplySolarDegradation(AStation, ADtSec, ASolarStormActive, ABalancing);

  // 2. Measure solar generation and battery pack discharge capability
  TotalSolarKw        := 0.0;
  TotalBattCharge     := 0.0;
  TotalBattMax        := 0.0;
  TotalMaxDischargeKw := 0.0;
  AnyThrottled        := False;
  AnyLowSolarEff      := False;

  for I := 0 to ModCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    St := ModEnt.StatePtr;
    ModChargeHeatKw[I] := 0.0;

    // Solar generation
    St^.CurrentPowerGenKw := ModEnt.CalcSolarGenerationKw(AOrbitPhase, ABalancing);
    TotalSolarKw := TotalSolarKw + St^.CurrentPowerGenKw;

    if (ModEnt.Spec.SolarGenMaxKw > 0.0) and
       (St^.EfficiencyPct < ABalancing.SolarEfficiencyWarningThreshold) then
      AnyLowSolarEff := True;

    // Battery inventory and thermal discharge cap (>45 C throttles output)
    if St^.BatteryMaxKwh > 0.0 then
    begin
      TotalBattCharge := TotalBattCharge + St^.BatteryChargeKwh;
      TotalBattMax    := TotalBattMax + St^.BatteryMaxKwh;

      Throttle := ModEnt.GetBatteryThermalThrottleFactor(ABalancing);
      if Throttle < 0.999 then
        AnyThrottled := True;

      ModMaxDisKw := St^.BatteryMaxKwh * BATTERY_NOMINAL_C_RATE * Throttle;
      // Cannot discharge more energy than physically stored in this tick
      ModCapEnergyKw := St^.BatteryChargeKwh / DtHours;
      if ModCapEnergyKw < ModMaxDisKw then
        ModMaxDisKw := ModCapEnergyKw;

      ModDisCapKw[I] := ModMaxDisKw;
      TotalMaxDischargeKw := TotalMaxDischargeKw + ModMaxDisKw;
    end
    else
      ModDisCapKw[I] := 0.0;
  end;

  if TotalBattMax > 1e-6 then
    SocPct := SafeClampD((TotalBattCharge / TotalBattMax) * 100.0, 0.0, 100.0, 0.0)
  else
    SocPct := 0.0;

  // 3. Attempt hysteresis recovery for previously auto-shed modules
  TryRestoreShedModules(
    AStation,
    TotalSolarKw,
    TotalSolarKw + TotalMaxDischargeKw,
    SocPct,
    AAutoShed
  );

  // 4. Evaluate demand and apply proactive or forced load shedding
  TotalLoadKw := CalcTotalRequestedLoadKw(AStation);

  // Proactive non-essential load shedding when SoC drops below 15% under net drain
  if (AAutoShed <> aspManualOnly) and
     (SocPct < PROACTIVE_SHED_SOC_PCT) and
     (TotalSolarKw < TotalLoadKw) then
  begin
    while (TotalSolarKw < TotalLoadKw) and
          ShedNextLowestPriorityModule(AStation, AAutoShed, False) do
      TotalLoadKw := CalcTotalRequestedLoadKw(AStation);
  end;

  // Forced brownout shedding if Solar + Throttled Batteries cannot meet demand
  while (TotalLoadKw > (TotalSolarKw + TotalMaxDischargeKw + 1e-6)) do
  begin
    AResult.IsBrownout := True;
    if not ShedNextLowestPriorityModule(AStation, AAutoShed, True) then
      Break;
    TotalLoadKw := CalcTotalRequestedLoadKw(AStation);
  end;

  // 5. Resolve energy balance: Charge on surplus, Discharge on deficit
  NetKw := TotalSolarKw - TotalLoadKw;
  ChargeEff := SafeClampD(ABalancing.BatteryChargeEfficiency, 0.50, 0.99, DEF_BATT_CHARGE_EFF);

  if NetKw > 0.0 then
  begin
    // Distribute surplus solar into available battery headroom
    TotalFreeCapKwh := TotalBattMax - TotalBattCharge;
    if TotalFreeCapKwh > 1e-6 then
    begin
      SurplusKw := NetKw;
      ChargeInputKwh := SurplusKw * DtHours;
      EffectiveChargeKwh := ChargeInputKwh * ChargeEff;
      if EffectiveChargeKwh > TotalFreeCapKwh then
        EffectiveChargeKwh := TotalFreeCapKwh;

      // Blueprint 8.1: 10% charging loss converts into waste heat on battery modules
      LossRatio := (1.0 - ChargeEff) / ChargeEff;

      for I := 0 to ModCount - 1 do
      begin
        St := AStation.Modules[I].StatePtr;
        if (St^.BatteryMaxKwh > 0.0) and (St^.BatteryChargeKwh < St^.BatteryMaxKwh) then
        begin
          Share := (St^.BatteryMaxKwh - St^.BatteryChargeKwh) / TotalFreeCapKwh;
          ActualStoredKwh := EffectiveChargeKwh * Share;
          if ActualStoredKwh > (St^.BatteryMaxKwh - St^.BatteryChargeKwh) then
            ActualStoredKwh := St^.BatteryMaxKwh - St^.BatteryChargeKwh;

          St^.BatteryChargeKwh := St^.BatteryChargeKwh + ActualStoredKwh;
          ChargeHeatLossKw := (ActualStoredKwh * LossRatio) / DtHours;
          ModChargeHeatKw[I] := ChargeHeatLossKw;
        end;
      end;
    end;
  end
  else if NetKw < 0.0 then
  begin
    // Draw power deficit proportionally from batteries based on discharge capability
    DeficitKw := -NetKw;
    NeededKwh := DeficitKw * DtHours;
    DeliveredKwh := 0.0;

    if TotalMaxDischargeKw > 1e-6 then
    begin
      for I := 0 to ModCount - 1 do
      begin
        if ModDisCapKw[I] <= 0.0 then
          Continue;

        ModEnt := AStation.Modules[I];
        St := ModEnt.StatePtr;
        Share := ModDisCapKw[I] / TotalMaxDischargeKw;
        DrawnKwh := NeededKwh * Share;
        if DrawnKwh > St^.BatteryChargeKwh then
          DrawnKwh := St^.BatteryChargeKwh;

        St^.BatteryChargeKwh := St^.BatteryChargeKwh - DrawnKwh;
        DeliveredKwh := DeliveredKwh + DrawnKwh;
      end;
    end;

    // Blueprint 8.1: Deep discharge (<30% SoC) accelerates permanent battery capacity fade
    if SocPct < ABalancing.BatteryDegradationSocThreshold then
    begin
      for I := 0 to ModCount - 1 do
      begin
        ModEnt := AStation.Modules[I];
        if ModEnt.Spec.BatteryCapacityKwh > 0.0 then
          ModEnt.DegradeBatteryMaxCapacity(
            ModEnt.Spec.BatteryCapacityKwh * BATTERY_DEEP_WEAR_PER_DAY * DayFrac
          );
      end;
    end;

    if (NeededKwh - DeliveredKwh) > 1e-5 then
      AResult.IsBrownout := True;
  end;

  // 6. Finalize per-module power draw, electric-to-heat load, and post-tick battery totals
  TotalBattCharge := 0.0;
  TotalBattMax    := 0.0;
  TotalLoadKw     := 0.0;
  AResult.ShedModuleCount := 0;

  for I := 0 to ModCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    St := ModEnt.StatePtr;

    if ModEnt.IsPowerShed then
      Inc(AResult.ShedModuleCount);

    ModReqKw := ModEnt.CalcRequestedPowerKw;
    St^.CurrentPowerDrawKw := ModReqKw;
    TotalLoadKw := TotalLoadKw + ModReqKw;

    // Blueprint 8.1: 100% electrical consumption + battery charging loss becomes internal heat
    St^.CurrentHeatGenKwt := (ModReqKw * ABalancing.ElectricToHeatRatio) + ModChargeHeatKw[I];

    if ModEnt.EffectivePowerOnline then
      ModEnt.UnpoweredSec := 0.0
    else
      ModEnt.UnpoweredSec := ModEnt.UnpoweredSec + ADtSec;

    TotalBattCharge := TotalBattCharge + St^.BatteryChargeKwh;
    TotalBattMax    := TotalBattMax + St^.BatteryMaxKwh;
  end;

  if TotalBattMax > 1e-6 then
    SocPct := SafeClampD((TotalBattCharge / TotalBattMax) * 100.0, 0.0, 100.0, 0.0)
  else
    SocPct := 0.0;

  // 7. Determine total station blackout condition (zero usable power + zero battery)
  HasAvailableSupply := (TotalSolarKw > 0.05) or (TotalBattCharge > 0.01);
  AResult.IsBlackout := not HasAvailableSupply;

  if AResult.IsBlackout then
    FBlackoutSec := FBlackoutSec + ADtSec
  else
    // Gradual recovery prevents 1-tick solar flicker from resetting the blackout timer
    FBlackoutSec := Max(0.0, FBlackoutSec - ADtSec * 2.0);

  BlackoutGraceSec := SafeClampD(
    ABalancing.BlackoutFatalGraceSec,
    300.0,
    7200.0,
    DEF_BLACKOUT_FATAL_GRACE_SEC
  );
  AResult.FatalBlackoutTriggered := (FBlackoutSec >= BlackoutGraceSec);

  // 8. Populate summary output
  AResult.TotalPowerGenKw         := TotalSolarKw;
  AResult.TotalPowerLoadKw        := TotalLoadKw;
  AResult.NetPowerKw              := TotalSolarKw - TotalLoadKw;
  AResult.TotalBatteryChargeKwh   := TotalBattCharge;
  AResult.TotalBatteryMaxKwh      := TotalBattMax;
  AResult.BatterySocPct           := SocPct;
  AResult.MaxDischargePowerKw     := TotalMaxDischargeKw;
  AResult.SolarEfficiencyLow      := AnyLowSolarEff;
  AResult.BatteryThermalThrottled := AnyThrottled;

  FLastResult := AResult;
end;

end.
