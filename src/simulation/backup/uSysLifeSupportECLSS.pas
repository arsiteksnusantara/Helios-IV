unit uSysLifeSupportECLSS;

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
  { TLifeSupportStepResult
    Zero-allocation per-tick telemetry summary returned by TSysLifeSupportECLSS.Step. }
  TLifeSupportStepResult = record
    AvgPressureKpa: Double;
    MinPressureKpa: Double;
    AvgO2PartialKpa: Double;
    MinO2PartialKpa: Double;
    AvgCO2Ppm: Double;
    MaxCO2Ppm: Double;
    ActiveLeakCount: Integer;
    DetectedLeakCount: Integer;
    TotalO2ConsumedKg: Double;
    TotalO2GeneratedKg: Double;
    TotalWaterNetLossL: Double;
    ECLSSOnline: Boolean;
    AllHabitableDecompressed: Boolean;
    FatalLifeSupportTriggered: Boolean;
  end;

  { TSysLifeSupportECLSS
    Environmental Control and Life Support System (ECLSS) solver for HELIOS-IV.
    Simulates crew respiration & water recycling, HAB CO2 scrubbing & electrolysis,
    BIOLAB bio-regeneration, CRYO standby O2 boil-off, pressurized hull leaks,
    multi-module atmosphere equalization through open bulkheads, and fatal timers. }
  TSysLifeSupportECLSS = class
  private
    FFatalCO2OrHypoxiaSec: Double;
    FLastResult: TLifeSupportStepResult;

    procedure ApplyHullAndECLSSDegradation(
      AStation: TStationModel;
      ADtSec: Double;
      const ABalancing: TBalancingConfig
    );
    procedure GetLeakRates(
      ASeverity: TLeakSeverity;
      out APressureDropKpaHr: Double;
      out AO2LossKgHr: Double
    ); inline;
    procedure EqualizeConnectedAtmospheres(
      AStation: TStationModel;
      ADtSec: Double
    );
  public
    constructor Create;

    // Resets fatal life support exposure tracker and cached telemetry.
    procedure Reset;

    // Executes one fixed-timestep ECLSS simulation pass (1 tick = ADtSec).
    procedure Step(
      AStation: TStationModel;
      ADtSec: Double;
      const ABalancing: TBalancingConfig;
      out AResult: TLifeSupportStepResult
    );

    property FatalCO2OrHypoxiaSec: Double read FFatalCO2OrHypoxiaSec write FFatalCO2OrHypoxiaSec;
    property LastResult: TLifeSupportStepResult read FLastResult;
  end;

implementation

const
  INV_SECONDS_PER_HOUR       = 1.0 / SECONDS_PER_HOUR;
  INV_SECONDS_PER_DAY        = 1.0 / SECONDS_PER_DAY;

  // Ideal gas conversion factors at nominal cabin temperature (~21 C)
  O2_KG_PER_M3_TO_KPA        = 76.4;     // 1 kg O2 in 1 m3 ~= 76.4 kPa partial pressure
  CO2_KG_PER_M3_TO_PPM       = 549000.0; // 1 kg CO2 in 1 m3 air ~= 549,000 ppm
  CO2_BASELINE_FLOOR_PPM     = 420.0;    // Minimum achievable cabin CO2 floor

  // Blueprint 8.3 BIOLAB bio-regeneration parameters
  BIOLAB_WATER_CONSUME_L_DAY = 1.50;
  BIOLAB_O2_PRODUCE_KG_DAY   = 0.45;
  BIOLAB_CO2_SCRUB_KG_DAY    = 0.55;

  // Blueprint 9.3C & 9.3D leak rates
  LEAK_MINOR_KPA_HR          = 2.5;
  LEAK_MINOR_O2_KG_HR        = 0.40;
  LEAK_MODERATE_KPA_HR       = 6.0;
  LEAK_MODERATE_O2_KG_HR     = 1.10;
  LEAK_SEVERE_KPA_HR         = 18.0;
  LEAK_SEVERE_O2_KG_HR       = 3.20;

  // ECLSS regulator, electrolysis, and bulkhead mixing rates
  ELECTROLYSIS_MAX_O2_KG_DAY = 4.5;      // Max O2 generated from water per sim-day
  ELECTROLYSIS_MIN_WATER_L   = 25.0;     // Reserve drinking water floor
  PRESSURE_REG_MAX_KPA_HR    = 12.0;     // Max active repressurization speed
  O2_REG_MAX_KPA_HR          = 4.0;      // Max O2 partial pressure makeup speed
  BULKHEAD_MIX_RATE_PER_SEC  = 0.14;     // Convective equalization rate across open hatches
  FATAL_O2_PARTIAL_KPA       = 10.5;     // Severe anoxia threshold
  FATAL_LIFESUPPORT_GRACE_S  = 600.0;    // 10-minute emergency tolerance

function ClampD(AVal, AMin, AMax: Double): Double; inline;
begin
  if AVal < AMin then
    Result := AMin
  else if AVal > AMax then
    Result := AMax
  else
    Result := AVal;
end;

{ TSysLifeSupportECLSS }

constructor TSysLifeSupportECLSS.Create;
begin
  inherited Create;
  Reset;
end;

procedure TSysLifeSupportECLSS.Reset;
begin
  FFatalCO2OrHypoxiaSec := 0.0;
  FillChar(FLastResult, SizeOf(FLastResult), 0);
end;

procedure TSysLifeSupportECLSS.ApplyHullAndECLSSDegradation(
  AStation: TStationModel;
  ADtSec: Double;
  const ABalancing: TBalancingConfig
);
var
  I: Integer;
  ModEnt: TModuleEntity;
  BH: PBulkheadStateRec;
  DayFrac, HullWear, ECLSSWear: Double;
begin
  DayFrac   := ADtSec * INV_SECONDS_PER_DAY;
  HullWear  := ABalancing.HullSealsDegradPct * DayFrac;
  ECLSSWear := ABalancing.ATCSECLSSDegradFullLoadPct * DayFrac;

  // Blueprint 8.5: Daily thermal cycling hull wear + active HAB ECLSS wear
  for I := 0 to AStation.ModuleCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    if (ModEnt.ModuleType = mtHab) and ModEnt.EffectivePowerOnline then
      ModEnt.ApplyDamage(HullWear, ECLSSWear)
    else
      ModEnt.ApplyDamage(HullWear, 0.0);
  end;

  // Daily bulkhead airlock seal wear
  for I := 0 to AStation.BulkheadCount - 1 do
  begin
    BH := AStation.BulkheadPtr[I];
    if BH^.SealIntegrityPct > 10.0 then
      BH^.SealIntegrityPct := Max(10.0, BH^.SealIntegrityPct - HullWear);
  end;
end;

procedure TSysLifeSupportECLSS.GetLeakRates(
  ASeverity: TLeakSeverity;
  out APressureDropKpaHr: Double;
  out AO2LossKgHr: Double
);
begin
  case ASeverity of
    lsMinor:
      begin
        APressureDropKpaHr := LEAK_MINOR_KPA_HR;
        AO2LossKgHr        := LEAK_MINOR_O2_KG_HR;
      end;
    lsModerate:
      begin
        APressureDropKpaHr := LEAK_MODERATE_KPA_HR;
        AO2LossKgHr        := LEAK_MODERATE_O2_KG_HR;
      end;
    lsSevere:
      begin
        APressureDropKpaHr := LEAK_SEVERE_KPA_HR;
        AO2LossKgHr        := LEAK_SEVERE_O2_KG_HR;
      end;
  else
    APressureDropKpaHr := 0.0;
    AO2LossKgHr        := 0.0;
  end;
end;

procedure TSysLifeSupportECLSS.EqualizeConnectedAtmospheres(
  AStation: TStationModel;
  ADtSec: Double
);
var
  Visited: array[0..MAX_STATION_MODULES - 1] of Boolean;
  Group: TModuleIndexList;
  GroupCount, I, J, ModIdx: Integer;
  TotalVol, Vol, Blend: Double;
  AvgP, AvgO2, AvgCO2: Double;
  ModEnt: TModuleEntity;
  St: PModuleStateRec;
begin
  FillChar(Visited, SizeOf(Visited), 0);
  Blend := ClampD(ADtSec * BULKHEAD_MIX_RATE_PER_SEC, 0.0, 1.0);

  for I := 0 to AStation.ModuleCount - 1 do
  begin
    if Visited[I] or (not AStation.Modules[I].IsPressurized) then
      Continue;

    AStation.GetPressurizedGroup(I, Group, GroupCount);
    if GroupCount <= 1 then
    begin
      Visited[I] := True;
      Continue;
    end;

    TotalVol := 0.0;
    AvgP     := 0.0;
    AvgO2    := 0.0;
    AvgCO2   := 0.0;

    for J := 0 to GroupCount - 1 do
    begin
      ModIdx := Group[J];
      Visited[ModIdx] := True;
      ModEnt := AStation.Modules[ModIdx];
      St := ModEnt.StatePtr;
      Vol := Max(ModEnt.Spec.CabinVolumeM3, 1.0);

      TotalVol := TotalVol + Vol;
      AvgP     := AvgP   + (St^.PressureKpa  * Vol);
      AvgO2    := AvgO2  + (St^.O2PartialKpa * Vol);
      AvgCO2   := AvgCO2 + (St^.CO2Ppm       * Vol);
    end;

    if TotalVol <= 1e-6 then
      Continue;

    AvgP   := AvgP   / TotalVol;
    AvgO2  := AvgO2  / TotalVol;
    AvgCO2 := AvgCO2 / TotalVol;

    for J := 0 to GroupCount - 1 do
    begin
      St := AStation.Modules[Group[J]].StatePtr;
      St^.PressureKpa  := St^.PressureKpa  + (AvgP   - St^.PressureKpa)  * Blend;
      St^.O2PartialKpa := St^.O2PartialKpa + (AvgO2  - St^.O2PartialKpa) * Blend;
      St^.CO2Ppm       := St^.CO2Ppm       + (AvgCO2 - St^.CO2Ppm)       * Blend;
    end;
  end;
end;

procedure TSysLifeSupportECLSS.Step(
  AStation: TStationModel;
  ADtSec: Double;
  const ABalancing: TBalancingConfig;
  out AResult: TLifeSupportStepResult
);
var
  I, J, ModCount, ModIdx, PressurizedCount, DecompressedCount: Integer;
  ModEnt, HabMod: TModuleEntity;
  CrewEnt: TCrewEntity;
  St: PModuleStateRec;
  DtHours, DayFrac, Vol, RecycleEff, HabEff, BioEff: Double;
  O2NeedKg, CO2ProdKg, WaterGrossL, WaterNetL: Double;
  ScrubKg, TargetScrubPpm, O2GenKg, WaterReqL, WaterUsedL: Double;
  O2CapKg, O2CurKg, ElectroO2Kg, BoiloffKg: Double;
  LeakDropKpaHr, LeakO2KgHr, LeakDropKpa, CompO2Kg, TakenO2Kg, CompRatio: Double;
  DeficitP, RepressKpa, ReqO2MakeupKg, O2DeficitKpa, O2MakeupKpa: Double;
  SumP, SumO2, SumCO2, MinP, MinO2, MaxCO2: Double;
  Group: TModuleIndexList;
  GroupCount: Integer;
  ConnectedToHab: array[0..MAX_STATION_MODULES - 1] of Boolean;
  ECLSSOnline, AnyCrewFatalEnv, ModFatalDecomp: Boolean;
begin
  FillChar(AResult, SizeOf(AResult), 0);
  if (AStation = nil) or (AStation.ModuleCount <= 0) or (ADtSec <= 0.0) then
    Exit;

  DtHours  := ADtSec * INV_SECONDS_PER_HOUR;
  DayFrac  := ADtSec * INV_SECONDS_PER_DAY;
  ModCount := AStation.ModuleCount;

  // 1. Apply daily structural hull, seal, and ECLSS unit wear
  ApplyHullAndECLSSDegradation(AStation, ADtSec, ABalancing);

  // 2. Locate primary HAB ECLSS unit and determine modules connected to its air loop
  HabMod := AStation.FindModuleByType(mtHab);
  ECLSSOnline := (HabMod <> nil) and HabMod.EffectivePowerOnline;
  AResult.ECLSSOnline := ECLSSOnline;

  FillChar(ConnectedToHab, SizeOf(ConnectedToHab), 0);
  if ECLSSOnline then
  begin
    ModIdx := AStation.FindModuleIndexByUID(HabMod.UID);
    if ModIdx >= 0 then
    begin
      AStation.GetPressurizedGroup(ModIdx, Group, GroupCount);
      for I := 0 to GroupCount - 1 do
        ConnectedToHab[Group[I]] := True;
    end;
    HabEff := ClampD(HabMod.State.EfficiencyPct * 0.01, 0.1, 1.0);
    RecycleEff := ClampD(ABalancing.HabWaterRecycleEfficiency * HabEff, 0.0, 0.95);
  end
  else
  begin
    HabEff := 0.0;
    RecycleEff := 0.0;
  end;

  // 3. Crew metabolic O2 consumption, CO2 production, and net water consumption
  for I := 0 to AStation.CrewCount - 1 do
  begin
    CrewEnt := AStation.Crew[I];
    O2NeedKg    := CrewEnt.CalcO2ConsumptionKg(ADtSec, ABalancing);
    CO2ProdKg   := CrewEnt.CalcCO2ProductionKg(ADtSec, ABalancing);
    WaterGrossL := CrewEnt.CalcWaterConsumptionL(ADtSec, ABalancing);
    WaterNetL   := WaterGrossL * (1.0 - RecycleEff);

    // Draw net unrecycled drinking water from station water reserves
    AResult.TotalWaterNetLossL := AResult.TotalWaterNetLossL +
                                  AStation.ConsumeStationWater(WaterNetL);

    if CrewEnt.IsEVA then
    begin
      // EVA suit consumes O2 directly from station storage
      AResult.TotalO2ConsumedKg := AResult.TotalO2ConsumedKg +
                                   AStation.ConsumeStationO2(O2NeedKg);
      Continue;
    end;

    ModIdx := AStation.FindModuleIndexByUID(CrewEnt.CurrentModuleUID);
    if (ModIdx >= 0) and AStation.Modules[ModIdx].IsPressurized then
    begin
      ModEnt := AStation.Modules[ModIdx];
      St := ModEnt.StatePtr;
      Vol := Max(ModEnt.Spec.CabinVolumeM3, 1.0);

      St^.O2PartialKpa := Max(0.0, St^.O2PartialKpa - (O2NeedKg / Vol) * O2_KG_PER_M3_TO_KPA);
      St^.CO2Ppm       := St^.CO2Ppm + (CO2ProdKg / Vol) * CO2_KG_PER_M3_TO_PPM;
      AResult.TotalO2ConsumedKg := AResult.TotalO2ConsumedKg + O2NeedKg;
    end;
  end;

  // 4. Active HAB CO2 scrubbing & water electrolysis O2 generation
  if ECLSSOnline then
  begin
    // Scrub CO2 inside HAB (equalization pass spreads clean air to open linked modules)
    St := HabMod.StatePtr;
    Vol := Max(HabMod.Spec.CabinVolumeM3, 1.0);
    ScrubKg := ABalancing.HabCO2ScrubRateKgDay * HabEff * DayFrac;
    TargetScrubPpm := (ScrubKg / Vol) * CO2_KG_PER_M3_TO_PPM;
    if St^.CO2Ppm > CO2_BASELINE_FLOOR_PPM then
      St^.CO2Ppm := Max(CO2_BASELINE_FLOOR_PPM, St^.CO2Ppm - TargetScrubPpm);

    // Water electrolysis refills O2 storage tanks when O2 drops below 85% capacity
    O2CapKg := AStation.GetTotalO2CapacityKg;
    O2CurKg := AStation.GetTotalO2Kg;
    if (O2CapKg > 0.0) and (O2CurKg < (O2CapKg * 0.85)) and
       (AStation.GetTotalWaterL > ELECTROLYSIS_MIN_WATER_L) then
    begin
      ElectroO2Kg := Min(ELECTROLYSIS_MAX_O2_KG_DAY * HabEff * DayFrac, O2CapKg - O2CurKg);
      WaterReqL := ElectroO2Kg * ABalancing.WaterElectrolysisLPerKgO2;
      WaterUsedL := AStation.ConsumeStationWater(WaterReqL);
      if (WaterUsedL > 0.0) and (ABalancing.WaterElectrolysisLPerKgO2 > 1e-6) then
      begin
        O2GenKg := WaterUsedL / ABalancing.WaterElectrolysisLPerKgO2;
        AStation.DistributeO2(O2GenKg);
        AResult.TotalO2GeneratedKg := AResult.TotalO2GeneratedKg + O2GenKg;
        AResult.TotalWaterNetLossL := AResult.TotalWaterNetLossL + WaterUsedL;
      end;
    end;
  end;

  // 5. Module-specific biological regeneration (BIOLAB) & cryogenic boil-off (CRYO)
  for I := 0 to ModCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    St := ModEnt.StatePtr;

    if (ModEnt.ModuleType = mtBioLab) and ModEnt.EffectivePowerOnline then
    begin
      BioEff := ClampD(St^.EfficiencyPct * 0.01, 0.1, 1.0);
      WaterReqL := BIOLAB_WATER_CONSUME_L_DAY * DayFrac;
      WaterUsedL := AStation.ConsumeStationWater(WaterReqL);
      if WaterUsedL >= (WaterReqL * 0.5) then
      begin
        AResult.TotalWaterNetLossL := AResult.TotalWaterNetLossL + WaterUsedL;
        Vol := Max(ModEnt.Spec.CabinVolumeM3, 1.0);

        // Produce O2 into cabin (overflow stored in station tanks)
        O2GenKg := BIOLAB_O2_PRODUCE_KG_DAY * BioEff * DayFrac;
        St^.O2PartialKpa := St^.O2PartialKpa + (O2GenKg / Vol) * O2_KG_PER_M3_TO_KPA;
        if St^.O2PartialKpa > ABalancing.O2PartialNominalMaxKpa then
        begin
          AStation.DistributeO2(
            ((St^.O2PartialKpa - ABalancing.O2PartialNominalMaxKpa) * Vol) / O2_KG_PER_M3_TO_KPA
          );
          St^.O2PartialKpa := ABalancing.O2PartialNominalMaxKpa;
        end;
        AResult.TotalO2GeneratedKg := AResult.TotalO2GeneratedKg + O2GenKg;

        // Scrub CO2 locally
        ScrubKg := BIOLAB_CO2_SCRUB_KG_DAY * BioEff * DayFrac;
        if St^.CO2Ppm > CO2_BASELINE_FLOOR_PPM then
          St^.CO2Ppm := Max(CO2_BASELINE_FLOOR_PPM, St^.CO2Ppm - (ScrubKg / Vol) * CO2_KG_PER_M3_TO_PPM);
      end;
    end
    else if (ModEnt.ModuleType = mtCryo) and (not ModEnt.EffectivePowerOnline) then
    begin
      // Blueprint 8.3: Unpowered/standby CRYO suffers 2.5 kg/day O2 boil-off
      BoiloffKg := ABalancing.CryoStandbyO2BoiloffKgDay * DayFrac;
      ModEnt.ConsumeO2(BoiloffKg);
    end;
  end;

  // 6. Hull leaks, ECLSS pressure compensation, and cabin O2 makeup
  for I := 0 to ModCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    if not ModEnt.IsPressurized then
      Continue;

    St := ModEnt.StatePtr;
    Vol := Max(ModEnt.Spec.CabinVolumeM3, 1.0);

    // Process active hull leak
    if St^.HasLeak and (St^.LeakSeverity <> lsNone) then
    begin
      Inc(AResult.ActiveLeakCount);
      if St^.LeakDetected then
        Inc(AResult.DetectedLeakCount);

      GetLeakRates(St^.LeakSeverity, LeakDropKpaHr, LeakO2KgHr);
      LeakDropKpa := LeakDropKpaHr * DtHours;

      // Active ECLSS compensation valve drains station O2 to partially offset minor leaks
      if ECLSSOnline and ConnectedToHab[I] and (St^.PressureKpa > 5.0) then
      begin
        CompO2Kg := LeakO2KgHr * DtHours;
        TakenO2Kg := AStation.ConsumeStationO2(CompO2Kg);
        AResult.TotalO2ConsumedKg := AResult.TotalO2ConsumedKg + TakenO2Kg;

        if CompO2Kg > 1e-9 then
          CompRatio := TakenO2Kg / CompO2Kg
        else
          CompRatio := 0.0;

        // Compensation slows pressure drop by 45% but cannot seal the hull leak itself
        LeakDropKpa := LeakDropKpa * (1.0 - 0.45 * CompRatio);
      end;

      if St^.PressureKpa > 0.0 then
      begin
        // O2 partial pressure drops proportionally with total cabin pressure
        St^.O2PartialKpa := Max(
          0.0,
          St^.O2PartialKpa * Max(0.0, (St^.PressureKpa - LeakDropKpa) / St^.PressureKpa)
        );
        St^.PressureKpa := Max(0.0, St^.PressureKpa - LeakDropKpa);
      end;
    end
    else if ECLSSOnline and ConnectedToHab[I] then
    begin
      // Normal repressurization for sealed/patched modules linked to HAB
      if St^.PressureKpa < ABalancing.PressureInitialKpa then
      begin
        DeficitP := ABalancing.PressureInitialKpa - St^.PressureKpa;
        RepressKpa := Min(DeficitP, PRESSURE_REG_MAX_KPA_HR * HabEff * DtHours);
        ReqO2MakeupKg := ((RepressKpa * 0.21) * Vol) / O2_KG_PER_M3_TO_KPA;
        TakenO2Kg := AStation.ConsumeStationO2(ReqO2MakeupKg);
        if (ReqO2MakeupKg > 1e-9) and (TakenO2Kg > 0.0) then
        begin
          RepressKpa := RepressKpa * (TakenO2Kg / ReqO2MakeupKg);
          St^.PressureKpa := St^.PressureKpa + RepressKpa;
          St^.O2PartialKpa := St^.O2PartialKpa + (RepressKpa * 0.21);
          AResult.TotalO2ConsumedKg := AResult.TotalO2ConsumedKg + TakenO2Kg;
        end;
      end;

      // Replenish metabolically consumed O2 partial pressure toward nominal 21.1 kPa
      if St^.O2PartialKpa < ABalancing.O2PartialInitialKpa then
      begin
        O2DeficitKpa := ABalancing.O2PartialInitialKpa - St^.O2PartialKpa;
        O2MakeupKpa := Min(O2DeficitKpa, O2_REG_MAX_KPA_HR * HabEff * DtHours);
        ReqO2MakeupKg := (O2MakeupKpa * Vol) / O2_KG_PER_M3_TO_KPA;
        TakenO2Kg := AStation.ConsumeStationO2(ReqO2MakeupKg);
        if (ReqO2MakeupKg > 1e-9) and (TakenO2Kg > 0.0) then
        begin
          St^.O2PartialKpa := St^.O2PartialKpa + O2MakeupKpa * (TakenO2Kg / ReqO2MakeupKg);
          AResult.TotalO2ConsumedKg := AResult.TotalO2ConsumedKg + TakenO2Kg;
        end;
      end;
    end;
  end;

  // 7. Equalize pressure, O2, and CO2 across all pressurized modules linked by open bulkheads
  EqualizeConnectedAtmospheres(AStation, ADtSec);

  // 8. Aggregate telemetry, clamp bounds, and evaluate fatal decompression/CO2 conditions
  SumP              := 0.0;
  SumO2             := 0.0;
  SumCO2            := 0.0;
  MinP              := 999.0;
  MinO2             := 999.0;
  MaxCO2            := 0.0;
  PressurizedCount  := 0;
  DecompressedCount := 0;
  AnyCrewFatalEnv   := False;

  for I := 0 to ModCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    ModEnt.ClampPhysicalState;
    if not ModEnt.IsPressurized then
      Continue;

    St := ModEnt.StatePtr;
    Inc(PressurizedCount);

    SumP   := SumP   + St^.PressureKpa;
    SumO2  := SumO2  + St^.O2PartialKpa;
    SumCO2 := SumCO2 + St^.CO2Ppm;

    if St^.PressureKpa  < MinP   then MinP   := St^.PressureKpa;
    if St^.O2PartialKpa < MinO2  then MinO2  := St^.O2PartialKpa;
    if St^.CO2Ppm       > MaxCO2 then MaxCO2 := St^.CO2Ppm;

    // Track per-module fatal decompression countdown (< 40 kPa for > 10 minutes)
    if St^.PressureKpa < ABalancing.FatalDecompressionPressureKpa then
    begin
      St^.DecompressionTimerSec := St^.DecompressionTimerSec + ADtSec;
      Inc(DecompressedCount);
    end
    else
      St^.DecompressionTimerSec := Max(0.0, St^.DecompressionTimerSec - ADtSec * 2.0);

    ModFatalDecomp := (St^.DecompressionTimerSec >= ABalancing.FatalDecompressionGraceSec);

    // Check lethal environment inside modules currently housing crew
    if AStation.CountCrewInModule(ModEnt.UID) > 0 then
    begin
      if ModFatalDecomp or
         (St^.CO2Ppm >= ABalancing.CO2FatalPpm) or
         (St^.O2PartialKpa < FATAL_O2_PARTIAL_KPA) then
        AnyCrewFatalEnv := True;
    end;
  end;

  if PressurizedCount > 0 then
  begin
    AResult.AvgPressureKpa  := SumP   / PressurizedCount;
    AResult.MinPressureKpa  := MinP;
    AResult.AvgO2PartialKpa := SumO2  / PressurizedCount;
    AResult.MinO2PartialKpa := MinO2;
    AResult.AvgCO2Ppm       := SumCO2 / PressurizedCount;
    AResult.MaxCO2Ppm       := MaxCO2;
    AResult.AllHabitableDecompressed := (DecompressedCount = PressurizedCount);
  end
  else
  begin
    AResult.AvgPressureKpa  := 0.0;
    AResult.MinPressureKpa  := 0.0;
    AResult.AvgO2PartialKpa := 0.0;
    AResult.MinO2PartialKpa := 0.0;
    AResult.AvgCO2Ppm       := 0.0;
    AResult.MaxCO2Ppm       := 0.0;
    AResult.AllHabitableDecompressed := True;
  end;

  if AnyCrewFatalEnv then
    FFatalCO2OrHypoxiaSec := FFatalCO2OrHypoxiaSec + ADtSec
  else
    FFatalCO2OrHypoxiaSec := Max(0.0, FFatalCO2OrHypoxiaSec - ADtSec * 2.0);

  AResult.FatalLifeSupportTriggered := (FFatalCO2OrHypoxiaSec >= FATAL_LIFESUPPORT_GRACE_S);
  FLastResult := AResult;
end;

end.

