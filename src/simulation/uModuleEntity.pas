unit uModuleEntity;

{$mode objfpc}{$H+}

interface

uses
  Math,
  uConstants,
  uTypes;

type
  PModuleStateRec = ^TModuleStateRec;

  { TModuleEntity
    Represents a single modular node of HELIOS-IV.
    Embeds TModuleStateRec directly for O(1) zero-allocation snapshot export
    and fast cache locality across physics subsystem passes. }
  TModuleEntity = class
  private
    FSpec: TModuleCatalogEntry;
    FState: TModuleStateRec;

    // Internal simulation flags not persisted directly to SQLite
    FIsPowerShed: Boolean;
    FIsResearchRunning: Boolean;
    FLeakStartPressureKpa: Double;
    FUnpoweredSec: Double;

    function GetStatePtr: PModuleStateRec; inline;
    function GetUID: Integer; inline;
    function GetModuleType: TModuleType; inline;
    function GetPressurized: Boolean; inline;
    function GetEVARepairOnly: Boolean; inline;
    function GetExternalRadiatorEVAOnly: Boolean; inline;
    function GetHasRadiationShelter: Boolean; inline;
    function GetEmergencyShelterSlots: Integer; inline;
    function GetHasMainThrusters: Boolean; inline;
    function GetHasEVAAirlock: Boolean; inline;
    function GetCanFold: Boolean; inline;
    function GetAdjustablePump: Boolean; inline;
    function GetEffectivePowerOnline: Boolean; inline;
    function GetBatteryMaxKwh: Double; inline;
  public
    constructor Create(
      AUID: Integer;
      const ACatalogEntry: TModuleCatalogEntry;
      AGridX, AGridY: Integer;
      const ABalancing: TBalancingConfig
    );

    // Hydrates entity from a saved TModuleStateRec and catalog specification.
    procedure LoadFromState(
      const ASrc: TModuleStateRec;
      const ACatalogEntry: TModuleCatalogEntry
    );

    // Copies flat POD state record into snapshot slot in one Move operation.
    procedure ExportState(out ADest: TModuleStateRec); inline;

    // World-space geometry helpers for renderer & hit-testing.
    function GetWorldCenter: TVec2f; inline;
    function GetWorldBounds: TRectF; inline;

    // Physical & thermodynamic property calculators.
    function GetCurrentMassTon: Double;
    function GetCurrentDragAreaM2: Double;
    function GetThermalCapacityKwhPerC(const ABalancing: TBalancingConfig): Double; inline;
    function CalcRequestedPowerKw: Double;
    function CalcSolarGenerationKw(
      APhase: TOrbitPhase;
      const ABalancing: TBalancingConfig
    ): Double;
    function CalcHeatRejectionCapacityKwt(APhase: TOrbitPhase): Double;
    function GetBatteryThermalThrottleFactor(const ABalancing: TBalancingConfig): Double; inline;

    // Operator control setters (executed via TCommandQueue).
    procedure SetPowerEnabled(AEnabled: Boolean); inline;
    procedure SetPowerShed(AShed: Boolean); inline;
    procedure SetResearchRunning(ARunning: Boolean); inline;
    procedure SetPumpThrottle(AValue: Double; const ABalancing: TBalancingConfig);
    procedure SetSolarAngle(AAngleDeg: Single);
    procedure SetSolarAutoTrack(AAutoTrack: Boolean); inline;
    procedure SetFolded(AFolded: Boolean);

    // Damage, leak, battery wear, and crew repair mutations.
    procedure ApplyDamage(AIntegrityLossPct, AEfficiencyLossPct: Double);
    procedure TriggerLeak(ASeverity: TLeakSeverity; AImmediateDetect: Boolean = False);
    procedure PatchLeak;
    function ApplyRepair(ADeltaPct: Double): Double;
    procedure DegradeBatteryMaxCapacity(ALossKwh: Double);
    function NeedsRepair: Boolean; inline;

    // Local resource storage transfer helpers (return actual transferred amount).
    function AddO2(AAmountKg: Double): Double;
    function ConsumeO2(AAmountKg: Double): Double;
    function AddWater(AAmountL: Double): Double;
    function ConsumeWater(AAmountL: Double): Double;
    function AddHydrazine(AAmountKg: Double): Double;
    function ConsumeHydrazine(AAmountKg: Double): Double;
    function AddSpareParts(AAmountKg: Double): Double;
    function ConsumeSpareParts(AAmountKg: Double): Double;

    // Clamps physical bounds (NaN-safe) and updates HasWarning / HasCritical flags.
    procedure ClampPhysicalState;
    procedure EvaluateAlertStatus(const ABalancing: TBalancingConfig);

    property Spec: TModuleCatalogEntry read FSpec;
    property State: TModuleStateRec read FState;
    property StatePtr: PModuleStateRec read GetStatePtr;
    property UID: Integer read GetUID;
    property ModuleType: TModuleType read GetModuleType;
    property IsPressurized: Boolean read GetPressurized;
    property EVARepairOnly: Boolean read GetEVARepairOnly;
    property ExternalRadiatorEVAOnly: Boolean read GetExternalRadiatorEVAOnly;
    property HasRadiationShelter: Boolean read GetHasRadiationShelter;
    property EmergencyShelterSlots: Integer read GetEmergencyShelterSlots;
    property HasMainThrusters: Boolean read GetHasMainThrusters;
    property HasEVAAirlock: Boolean read GetHasEVAAirlock;
    property CanFold: Boolean read GetCanFold;
    property AdjustablePump: Boolean read GetAdjustablePump;
    property IsPowerShed: Boolean read FIsPowerShed write FIsPowerShed;
    property IsResearchRunning: Boolean read FIsResearchRunning write FIsResearchRunning;
    property EffectivePowerOnline: Boolean read GetEffectivePowerOnline;
    property BatteryMaxKwh: Double read GetBatteryMaxKwh;
    property UnpoweredSec: Double read FUnpoweredSec write FUnpoweredSec;
  end;

implementation

const
  DEG_TO_RAD                = Pi / 180.0;
  KG_TO_TON                 = 0.001;
  MIN_SOLAR_ALIGN_FACTOR    = 0.15;
  UNPRESSURIZED_HEAT_CAP    = 0.05;   // Structural thermal mass fallback (kWh/C)
  LEAK_DETECT_DROP_KPA      = 1.5;    // Blueprint 9.2 detection delta
  MIN_BATTERY_CAPACITY_FRAC = 0.25;   // Battery never degrades below 25% nominal
  CRITICAL_TEMP_HIGH_C      = 38.0;
  CRITICAL_TEMP_LOW_C       = 5.0;
  CRITICAL_INTEGRITY_PCT    = 40.0;
  WARNING_INTEGRITY_PCT     = 80.0;

function SafeClampD(AVal, AMin, AMax, ADefault: Double): Double; inline;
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

function SafeClampS(AVal, AMin, AMax, ADefault: Single): Single; inline;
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

function IsValidPositive(AVal: Double): Boolean; inline;
begin
  Result := (not IsNan(AVal)) and (not IsInfinite(AVal)) and (AVal > 0.0);
end;

{ TModuleEntity }

constructor TModuleEntity.Create(
  AUID: Integer;
  const ACatalogEntry: TModuleCatalogEntry;
  AGridX, AGridY: Integer;
  const ABalancing: TBalancingConfig
);
begin
  inherited Create;
  FSpec := ACatalogEntry;
  FillChar(FState, SizeOf(FState), 0);

  FState.UID               := Max(1, AUID);
  FState.ModuleType        := ACatalogEntry.ModuleType;
  FState.GridX             := EnsureRange(AGridX, -LIMIT_GRID_COORD_ABS, LIMIT_GRID_COORD_ABS);
  FState.GridY             := EnsureRange(AGridY, -LIMIT_GRID_COORD_ABS, LIMIT_GRID_COORD_ABS);
  FState.RotationDeg       := 0.0;
  FState.SolarAngleDeg     := 0.0;
  FState.SolarAutoTrack    := True;
  FState.IntegrityPct      := 100.0;
  FState.EfficiencyPct     := 100.0;
  FState.TemperatureC      := ABalancing.CabinTempInitialC;
  FState.CoolantTempC      := ABalancing.CabinTempInitialC;
  FState.BatteryMaxKwh     := ACatalogEntry.BatteryCapacityKwh;
  FState.BatteryChargeKwh  := ACatalogEntry.BatteryCapacityKwh;
  FState.PowerEnabled      := True;
  FState.IsFolded          := False;
  FState.PumpThrottle      := 1.0;

  if ACatalogEntry.Pressurized then
  begin
    FState.PressureKpa  := ABalancing.PressureInitialKpa;
    FState.O2PartialKpa := ABalancing.O2PartialInitialKpa;
    FState.CO2Ppm       := ABalancing.CO2InitialPpm;
  end
  else
  begin
    FState.PressureKpa  := 0.0;
    FState.O2PartialKpa := 0.0;
    FState.CO2Ppm       := 0.0;
  end;

  // Initialize module storage tanks to catalog capacity
  FState.O2StoredKg         := ACatalogEntry.CapO2Kg;
  FState.WaterStoredL       := ACatalogEntry.CapWaterL;
  FState.HydrazineStoredKg  := ACatalogEntry.CapHydrazineKg;
  FState.SparePartsStoredKg := ACatalogEntry.CapSparePartsKg;

  FIsPowerShed := False;
  FIsResearchRunning := False;
  FLeakStartPressureKpa := FState.PressureKpa;
  FUnpoweredSec := 0.0;
end;

procedure TModuleEntity.LoadFromState(
  const ASrc: TModuleStateRec;
  const ACatalogEntry: TModuleCatalogEntry
);
var
  MinBattCap: Double;
begin
  FSpec := ACatalogEntry;
  FState := ASrc;
  FState.ModuleType := ACatalogEntry.ModuleType;

  // Preserve persisted battery degradation; hydrate only if uninitialized (<= 0)
  if ACatalogEntry.BatteryCapacityKwh > 0.0 then
  begin
    MinBattCap := ACatalogEntry.BatteryCapacityKwh * MIN_BATTERY_CAPACITY_FRAC;
    if (FState.BatteryMaxKwh <= 0.0) or IsNan(FState.BatteryMaxKwh) then
      FState.BatteryMaxKwh := ACatalogEntry.BatteryCapacityKwh
    else
      FState.BatteryMaxKwh := SafeClampD(
        FState.BatteryMaxKwh,
        MinBattCap,
        ACatalogEntry.BatteryCapacityKwh,
        ACatalogEntry.BatteryCapacityKwh
      );
  end
  else
    FState.BatteryMaxKwh := 0.0;

  FIsPowerShed := False;
  FIsResearchRunning := (FState.ModuleType in [mtSciLab, mtBioLab]) and FState.PowerEnabled;
  FLeakStartPressureKpa := FState.PressureKpa;
  FUnpoweredSec := 0.0;
  ClampPhysicalState;
end;

procedure TModuleEntity.ExportState(out ADest: TModuleStateRec);
begin
  ADest := FState;
end;

function TModuleEntity.GetStatePtr: PModuleStateRec;
begin
  Result := @FState;
end;

function TModuleEntity.GetUID: Integer;
begin
  Result := FState.UID;
end;

function TModuleEntity.GetModuleType: TModuleType;
begin
  Result := FState.ModuleType;
end;

function TModuleEntity.GetPressurized: Boolean;
begin
  Result := FSpec.Pressurized;
end;

function TModuleEntity.GetEVARepairOnly: Boolean;
begin
  Result := FSpec.EVARepairOnly;
end;

function TModuleEntity.GetExternalRadiatorEVAOnly: Boolean;
begin
  Result := FSpec.ExternalRadiatorEVAOnly;
end;

function TModuleEntity.GetHasRadiationShelter: Boolean;
begin
  Result := FSpec.HasRadiationShelter;
end;

function TModuleEntity.GetEmergencyShelterSlots: Integer;
begin
  if FSpec.EmergencyShelterSlots > 0 then
    Result := FSpec.EmergencyShelterSlots
  else
    Result := FSpec.MaxCrewSlots;
end;

function TModuleEntity.GetHasMainThrusters: Boolean;
begin
  Result := FSpec.HasMainThrusters;
end;

function TModuleEntity.GetHasEVAAirlock: Boolean;
begin
  Result := FSpec.HasEVAAirlock;
end;

function TModuleEntity.GetCanFold: Boolean;
begin
  Result := FSpec.CanFold;
end;

function TModuleEntity.GetAdjustablePump: Boolean;
begin
  Result := FSpec.AdjustablePumpSpeed;
end;

function TModuleEntity.GetEffectivePowerOnline: Boolean;
begin
  Result := FState.PowerEnabled and (not FIsPowerShed);
end;

function TModuleEntity.GetBatteryMaxKwh: Double;
begin
  Result := FState.BatteryMaxKwh;
end;

function TModuleEntity.GetWorldCenter: TVec2f;
begin
  Result.X := FState.GridX * WORLD_TILE_SIZE;
  Result.Y := FState.GridY * WORLD_TILE_SIZE;
end;

function TModuleEntity.GetWorldBounds: TRectF;
var
  HalfTile: Single;
  Center: TVec2f;
begin
  Center := GetWorldCenter;
  HalfTile := WORLD_TILE_SIZE * 0.45;
  Result.Left   := Center.X - HalfTile;
  Result.Top    := Center.Y - HalfTile;
  Result.Right  := Center.X + HalfTile;
  Result.Bottom := Center.Y + HalfTile;
end;

function TModuleEntity.GetCurrentMassTon: Double;
var
  StoredKg: Double;
begin
  // Water density ~1 kg/L; combine all consumables into metric tons
  StoredKg := FState.O2StoredKg + FState.WaterStoredL +
              FState.HydrazineStoredKg + FState.SparePartsStoredKg;
  Result := Max(LIMIT_MIN_DRY_MASS_TON, FSpec.DryMassTon) + (Max(0.0, StoredKg) * KG_TO_TON);
end;

function TModuleEntity.GetCurrentDragAreaM2: Double;
var
  AngleCos: Double;
begin
  if not FSpec.CanFold then
    Exit(FSpec.DragAreaNormalM2);

  if FState.IsFolded then
    Exit(FSpec.DragAreaFoldedM2);

  // Manual panel angle feathering reduces aerodynamic cross-section smoothly
  if (FSpec.SolarGenMaxKw > 0.0) and (not FState.SolarAutoTrack) then
  begin
    AngleCos := Abs(Cos(FState.SolarAngleDeg * DEG_TO_RAD));
    Result := FSpec.DragAreaFoldedM2 +
              (FSpec.DragAreaNormalM2 - FSpec.DragAreaFoldedM2) * AngleCos;
  end
  else
    Result := FSpec.DragAreaNormalM2;
end;

function TModuleEntity.GetThermalCapacityKwhPerC(const ABalancing: TBalancingConfig): Double;
begin
  if FSpec.CabinVolumeM3 > 0.0 then
    Result := (FSpec.CabinVolumeM3 * 0.01) * ABalancing.CabinAirHeatCapacity
  else
    Result := UNPRESSURIZED_HEAT_CAP;

  if Result < 0.02 then
    Result := 0.02;
end;

function TModuleEntity.CalcRequestedPowerKw: Double;
var
  WearPenalty: Double;
  ActiveSpan: Double;
begin
  if not EffectivePowerOnline then
    Exit(0.0);

  // Mechanical wear slightly raises power consumption for the same workload
  WearPenalty := 1.0 + (100.0 - FState.EfficiencyPct) * 0.0025;

  case FState.ModuleType of
    mtATCS:
      begin
        // Pump power scales linearly between standby and active via throttle
        ActiveSpan := FSpec.PowerActiveKw - FSpec.PowerStandbyKw;
        Result := (FSpec.PowerStandbyKw + ActiveSpan * FState.PumpThrottle) * WearPenalty;
      end;
    mtSciLab, mtBioLab:
      begin
        if FIsResearchRunning then
          Result := FSpec.PowerActiveKw * WearPenalty
        else
          Result := FSpec.PowerStandbyKw * WearPenalty;
      end;
  else
    Result := FSpec.PowerActiveKw * WearPenalty;
  end;
end;

function TModuleEntity.CalcSolarGenerationKw(
  APhase: TOrbitPhase;
  const ABalancing: TBalancingConfig
): Double;
var
  AlignFactor: Double;
  FoldFactor: Double;
  EffFactor: Double;
begin
  if (FSpec.SolarGenMaxKw <= 0.0) or (APhase = opEclipse) then
    Exit(0.0);

  if FState.SolarAutoTrack then
    AlignFactor := 1.0
  else
  begin
    AlignFactor := Abs(Cos(FState.SolarAngleDeg * DEG_TO_RAD));
    if AlignFactor < MIN_SOLAR_ALIGN_FACTOR then
      AlignFactor := MIN_SOLAR_ALIGN_FACTOR;
  end;

  if FState.IsFolded then
  begin
    if FSpec.FoldedPowerMultiplier > 0.0 then
      FoldFactor := FSpec.FoldedPowerMultiplier
    else
      FoldFactor := ABalancing.SolarFoldedPowerMultiplier;
  end
  else
    FoldFactor := 1.0;

  // Both cell efficiency and physical structural integrity scale output
  EffFactor := (FState.EfficiencyPct * 0.01) * (0.4 + 0.6 * (FState.IntegrityPct * 0.01));
  Result := FSpec.SolarGenMaxKw * AlignFactor * FoldFactor * EffFactor;
end;

function TModuleEntity.CalcHeatRejectionCapacityKwt(APhase: TOrbitPhase): Double;
var
  BaseReject: Double;
  HealthFactor: Double;
  PumpFactor: Double;
  FoldFactor: Double;
begin
  if APhase = opSunlit then
    BaseReject := FSpec.RadiatorSunlitKwt
  else
    BaseReject := FSpec.RadiatorEclipseKwt;

  if BaseReject <= 0.0 then
    Exit(0.0);

  // Radiator effectiveness depends on integrity & pump efficiency
  HealthFactor := (FState.IntegrityPct * 0.01) * (FState.EfficiencyPct * 0.01);

  if FSpec.AdjustablePumpSpeed then
  begin
    if EffectivePowerOnline then
      PumpFactor := FState.PumpThrottle
    else
      PumpFactor := 0.15; // Passive radiative dissipation only when pumps unpowered
  end
  else
    PumpFactor := 1.0;

  // Folding ATCS radiator truss reduces heat rejection via catalog multiplier (closes drag exploit)
  if FState.IsFolded and (FState.ModuleType = mtATCS) then
  begin
    if FSpec.FoldedRadiatorMultiplier > 0.0 then
      FoldFactor := FSpec.FoldedRadiatorMultiplier
    else
      FoldFactor := DEF_RADIATOR_FOLDED_MULT;
  end
  else
    FoldFactor := 1.0;

  Result := BaseReject * HealthFactor * PumpFactor * FoldFactor;
end;

function TModuleEntity.GetBatteryThermalThrottleFactor(const ABalancing: TBalancingConfig): Double;
var
  ExcessTemp, FloorFactor: Double;
begin
  // Blueprint section 3: above 45 C, battery output throttles down to prevent permanent damage
  if FState.TemperatureC <= ABalancing.BatteryOverheatThresholdC then
    Exit(1.0);

  FloorFactor := SafeClampD(
    ABalancing.BatteryOverheatDeratingMultiplier,
    0.20,
    0.95,
    DEF_BATTERY_OVERHEAT_DERATE
  );
  ExcessTemp := FState.TemperatureC - ABalancing.BatteryOverheatThresholdC;
  Result := SafeClampD(1.0 - (ExcessTemp * 0.04), FloorFactor, 1.0, FloorFactor);
end;

procedure TModuleEntity.SetPowerEnabled(AEnabled: Boolean);
begin
  FState.PowerEnabled := AEnabled;
  if not AEnabled then
    FIsPowerShed := False;
end;

procedure TModuleEntity.SetPowerShed(AShed: Boolean);
begin
  FIsPowerShed := AShed;
end;

procedure TModuleEntity.SetResearchRunning(ARunning: Boolean);
begin
  if FState.ModuleType in [mtSciLab, mtBioLab] then
    FIsResearchRunning := ARunning;
end;

procedure TModuleEntity.SetPumpThrottle(AValue: Double; const ABalancing: TBalancingConfig);
begin
  FState.PumpThrottle := SafeClampD(
    AValue,
    ABalancing.PumpThrottleMin,
    ABalancing.PumpThrottleMax,
    1.0
  );
end;

procedure TModuleEntity.SetSolarAngle(AAngleDeg: Single);
begin
  FState.SolarAngleDeg := SafeClampS(AAngleDeg, -90.0, 90.0, 0.0);
end;

procedure TModuleEntity.SetSolarAutoTrack(AAutoTrack: Boolean);
begin
  FState.SolarAutoTrack := AAutoTrack;
end;

procedure TModuleEntity.SetFolded(AFolded: Boolean);
begin
  if FSpec.CanFold then
    FState.IsFolded := AFolded;
end;

procedure TModuleEntity.ApplyDamage(AIntegrityLossPct, AEfficiencyLossPct: Double);
begin
  if IsValidPositive(AIntegrityLossPct) then
    FState.IntegrityPct := SafeClampD(FState.IntegrityPct - AIntegrityLossPct, 0.0, 100.0, FState.IntegrityPct);
  if IsValidPositive(AEfficiencyLossPct) then
    FState.EfficiencyPct := SafeClampD(FState.EfficiencyPct - AEfficiencyLossPct, 5.0, 100.0, FState.EfficiencyPct);
end;

procedure TModuleEntity.TriggerLeak(ASeverity: TLeakSeverity; AImmediateDetect: Boolean);
begin
  if (not FSpec.Pressurized) or (ASeverity = lsNone) then
    Exit;

  // Escalate severity if an existing leak is already present
  if (not FState.HasLeak) or (Ord(ASeverity) > Ord(FState.LeakSeverity)) then
  begin
    if not FState.HasLeak then
      FLeakStartPressureKpa := FState.PressureKpa;
    FState.HasLeak := True;
    FState.LeakSeverity := ASeverity;
    if AImmediateDetect or (ASeverity >= lsModerate) then
      FState.LeakDetected := True;
  end;
end;

procedure TModuleEntity.PatchLeak;
begin
  FState.HasLeak := False;
  FState.LeakSeverity := lsNone;
  FState.LeakDetected := False;
end;

function TModuleEntity.ApplyRepair(ADeltaPct: Double): Double;
var
  DeficitInteg, DeficitEff, Applied: Double;
begin
  Result := 0.0;
  if not IsValidPositive(ADeltaPct) then
    Exit;

  DeficitInteg := 100.0 - FState.IntegrityPct;
  DeficitEff   := 100.0 - FState.EfficiencyPct;

  // Restore both structural integrity and component efficiency concurrently
  if (DeficitInteg > 0.0) or (DeficitEff > 0.0) then
  begin
    Applied := Min(ADeltaPct, Max(DeficitInteg, DeficitEff));
    FState.IntegrityPct  := SafeClampD(FState.IntegrityPct + ADeltaPct, 0.0, 100.0, 100.0);
    FState.EfficiencyPct := SafeClampD(FState.EfficiencyPct + ADeltaPct, 5.0, 100.0, 100.0);
    Result := Applied;
  end
  else if FState.HasLeak then
  begin
    // Charge spare parts / work progress even when patching a leak on a high-integrity hull
    Result := ADeltaPct;
  end;

  // Patching integrity above 90% seals hull leaks once repair work is applied
  if FState.HasLeak and (FState.IntegrityPct >= 90.0) then
    PatchLeak;
end;

procedure TModuleEntity.DegradeBatteryMaxCapacity(ALossKwh: Double);
var
  MinCap: Double;
begin
  if (not IsValidPositive(ALossKwh)) or (FSpec.BatteryCapacityKwh <= 0.0) then
    Exit;

  MinCap := FSpec.BatteryCapacityKwh * MIN_BATTERY_CAPACITY_FRAC;
  FState.BatteryMaxKwh := SafeClampD(
    FState.BatteryMaxKwh - ALossKwh,
    MinCap,
    FSpec.BatteryCapacityKwh,
    FSpec.BatteryCapacityKwh
  );
  if FState.BatteryChargeKwh > FState.BatteryMaxKwh then
    FState.BatteryChargeKwh := FState.BatteryMaxKwh;
end;

function TModuleEntity.NeedsRepair: Boolean;
begin
  Result := (FState.IntegrityPct < 99.5) or
            (FState.EfficiencyPct < 99.5) or
            (FState.HasLeak and FState.LeakDetected);
end;

function TModuleEntity.AddO2(AAmountKg: Double): Double;
var
  FreeCap: Double;
begin
  if (not IsValidPositive(AAmountKg)) or (FSpec.CapO2Kg <= 0.0) then
    Exit(0.0);
  FreeCap := FSpec.CapO2Kg - FState.O2StoredKg;
  if FreeCap <= 0.0 then
    Exit(0.0);
  Result := Min(AAmountKg, FreeCap);
  FState.O2StoredKg := FState.O2StoredKg + Result;
end;

function TModuleEntity.ConsumeO2(AAmountKg: Double): Double;
begin
  if (not IsValidPositive(AAmountKg)) or (FState.O2StoredKg <= 0.0) then
    Exit(0.0);
  Result := Min(AAmountKg, FState.O2StoredKg);
  FState.O2StoredKg := FState.O2StoredKg - Result;
end;

function TModuleEntity.AddWater(AAmountL: Double): Double;
var
  FreeCap: Double;
begin
  if (not IsValidPositive(AAmountL)) or (FSpec.CapWaterL <= 0.0) then
    Exit(0.0);
  FreeCap := FSpec.CapWaterL - FState.WaterStoredL;
  if FreeCap <= 0.0 then
    Exit(0.0);
  Result := Min(AAmountL, FreeCap);
  FState.WaterStoredL := FState.WaterStoredL + Result;
end;

function TModuleEntity.ConsumeWater(AAmountL: Double): Double;
begin
  if (not IsValidPositive(AAmountL)) or (FState.WaterStoredL <= 0.0) then
    Exit(0.0);
  Result := Min(AAmountL, FState.WaterStoredL);
  FState.WaterStoredL := FState.WaterStoredL - Result;
end;

function TModuleEntity.AddHydrazine(AAmountKg: Double): Double;
var
  FreeCap: Double;
begin
  if (not IsValidPositive(AAmountKg)) or (FSpec.CapHydrazineKg <= 0.0) then
    Exit(0.0);
  FreeCap := FSpec.CapHydrazineKg - FState.HydrazineStoredKg;
  if FreeCap <= 0.0 then
    Exit(0.0);
  Result := Min(AAmountKg, FreeCap);
  FState.HydrazineStoredKg := FState.HydrazineStoredKg + Result;
end;

function TModuleEntity.ConsumeHydrazine(AAmountKg: Double): Double;
begin
  if (not IsValidPositive(AAmountKg)) or (FState.HydrazineStoredKg <= 0.0) then
    Exit(0.0);
  Result := Min(AAmountKg, FState.HydrazineStoredKg);
  FState.HydrazineStoredKg := FState.HydrazineStoredKg - Result;
end;

function TModuleEntity.AddSpareParts(AAmountKg: Double): Double;
var
  FreeCap: Double;
begin
  if (not IsValidPositive(AAmountKg)) or (FSpec.CapSparePartsKg <= 0.0) then
    Exit(0.0);
  FreeCap := FSpec.CapSparePartsKg - FState.SparePartsStoredKg;
  if FreeCap <= 0.0 then
    Exit(0.0);
  Result := Min(AAmountKg, FreeCap);
  FState.SparePartsStoredKg := FState.SparePartsStoredKg + Result;
end;

function TModuleEntity.ConsumeSpareParts(AAmountKg: Double): Double;
begin
  if (not IsValidPositive(AAmountKg)) or (FState.SparePartsStoredKg <= 0.0) then
    Exit(0.0);
  Result := Min(AAmountKg, FState.SparePartsStoredKg);
  FState.SparePartsStoredKg := FState.SparePartsStoredKg - Result;
end;

procedure TModuleEntity.ClampPhysicalState;
begin
  FState.GridX              := EnsureRange(FState.GridX, -LIMIT_GRID_COORD_ABS, LIMIT_GRID_COORD_ABS);
  FState.GridY              := EnsureRange(FState.GridY, -LIMIT_GRID_COORD_ABS, LIMIT_GRID_COORD_ABS);
  FState.SolarAngleDeg      := SafeClampS(FState.SolarAngleDeg, -90.0, 90.0, 0.0);
  FState.IntegrityPct       := SafeClampD(FState.IntegrityPct, 0.0, 100.0, 100.0);
  FState.EfficiencyPct      := SafeClampD(FState.EfficiencyPct, 5.0, 100.0, 100.0);
  FState.TemperatureC       := SafeClampD(FState.TemperatureC, -80.0, 140.0, DEF_CABIN_TEMP_INIT_C);
  FState.CoolantTempC       := SafeClampD(FState.CoolantTempC, -40.0, 120.0, DEF_CABIN_TEMP_INIT_C);
  FState.BatteryMaxKwh      := SafeClampD(FState.BatteryMaxKwh, 0.0, FSpec.BatteryCapacityKwh, FSpec.BatteryCapacityKwh);
  FState.BatteryChargeKwh   := SafeClampD(FState.BatteryChargeKwh, 0.0, FState.BatteryMaxKwh, FState.BatteryMaxKwh);
  FState.PumpThrottle       := SafeClampD(FState.PumpThrottle, DEF_PUMP_THROTTLE_MIN, DEF_PUMP_THROTTLE_MAX, 1.0);
  FState.O2StoredKg         := SafeClampD(FState.O2StoredKg, 0.0, FSpec.CapO2Kg, 0.0);
  FState.WaterStoredL       := SafeClampD(FState.WaterStoredL, 0.0, FSpec.CapWaterL, 0.0);
  FState.HydrazineStoredKg  := SafeClampD(FState.HydrazineStoredKg, 0.0, FSpec.CapHydrazineKg, 0.0);
  FState.SparePartsStoredKg := SafeClampD(FState.SparePartsStoredKg, 0.0, FSpec.CapSparePartsKg, 0.0);

  if FSpec.Pressurized then
  begin
    FState.PressureKpa  := SafeClampD(FState.PressureKpa, 0.0, 120.0, DEF_PRESSURE_INIT_KPA);
    FState.O2PartialKpa := SafeClampD(FState.O2PartialKpa, 0.0, FState.PressureKpa, DEF_O2_PARTIAL_INIT_KPA);
    FState.CO2Ppm       := SafeClampD(FState.CO2Ppm, 0.0, 20000.0, DEF_CO2_INIT_PPM);
  end
  else
  begin
    FState.PressureKpa  := 0.0;
    FState.O2PartialKpa := 0.0;
    FState.CO2Ppm       := 0.0;
  end;
end;

procedure TModuleEntity.EvaluateAlertStatus(const ABalancing: TBalancingConfig);
var
  Warn, Crit: Boolean;
begin
  // Auto-detect micro-hull leak once pressure drops by 1.5 kPa from leak onset
  if FState.HasLeak and (not FState.LeakDetected) then
  begin
    if (FLeakStartPressureKpa - FState.PressureKpa) >= LEAK_DETECT_DROP_KPA then
      FState.LeakDetected := True;
  end;

  Warn := False;
  Crit := False;

  // Structural & efficiency health checks
  if FState.IntegrityPct < CRITICAL_INTEGRITY_PCT then
    Crit := True
  else if (FState.IntegrityPct < WARNING_INTEGRITY_PCT) or
          (FState.EfficiencyPct < WARNING_INTEGRITY_PCT) then
    Warn := True;

  // Thermal checks (including battery overheat protection)
  if (FState.TemperatureC > ABalancing.BatteryOverheatThresholdC) or
     (FState.CoolantTempC >= ABalancing.CoolantTempMaxC) then
    Crit := True
  else if FState.CoolantTempC >= (ABalancing.CoolantTempMaxC * 0.85) then
    Warn := True;

  // Pressurized cabin habitability checks
  if FSpec.Pressurized then
  begin
    if (FState.PressureKpa < ABalancing.HypoxiaWarningPressureKpa) or
       (FState.CO2Ppm >= ABalancing.CO2PenaltyPpm) or
       (FState.TemperatureC >= CRITICAL_TEMP_HIGH_C) or
       (FState.TemperatureC <= CRITICAL_TEMP_LOW_C) or
       (FState.HasLeak and (FState.LeakSeverity >= lsSevere)) then
      Crit := True
    else if (FState.PressureKpa < ABalancing.PressureNominalMinKpa) or
            (FState.O2PartialKpa < ABalancing.O2PartialNominalMinKpa) or
            (FState.CO2Ppm >= ABalancing.CO2WarningPpm) or
            (FState.TemperatureC > ABalancing.CabinTempNominalMaxC) or
            (FState.TemperatureC < ABalancing.CabinTempNominalMinC) or
            (FState.HasLeak and FState.LeakDetected) then
      Warn := True;
  end;

  FState.HasCritical := Crit;
  FState.HasWarning := Warn or Crit;
end;

end.
