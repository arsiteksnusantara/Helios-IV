unit uTypes;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  uConstants;

type
  // ===========================================================================
  // Core Enumerations
  // ===========================================================================

  TModuleType = (
    mtCore,
    mtNode,
    mtHab,
    mtSolar,
    mtATCS,
    mtSciLab,
    mtBioLab,
    mtCryo
  );

  TOverlayMode = (
    omSchematic,
    omThermal,
    omPower,
    omPressure
  );

  TAutoPauseMode = (
    apmNever,
    apmWarning,
    apmCritical
  );

  TAutoShedPriority = (
    aspNonEssential,
    aspResearchFirst,
    aspCryoAndLabs,
    aspManualOnly
  );

  TAlertSeverity = (
    asInfo,
    asWarning,
    asCritical,
    asSystem
  );

  TOrbitPhase = (
    opSunlit,
    opEclipse
  );

  TCrewTaskType = (
    ctIdle,
    ctRest,
    ctRepairInternal,
    ctRepairEVA,
    ctResearch,
    ctShelter
  );

  TEventType = (
    etSolarStorm,
    etMicrometeoroid,
    etMicroLeak,
    etSpaceDebris,
    etCargoDelay
  );

  TLeakSeverity = (
    lsNone,
    lsMinor,
    lsModerate,
    lsSevere
  );

  TMissionState = (
    msRunning,
    msVictory,
    msEndless,
    msGameOverDecompression,
    msGameOverLifeSupport,
    msGameOverBlackout,
    msGameOverDeorbit
  );

  TOrbitScenarioType = (
    osNominal,
    osVeryLow,
    osHighInclination,
    osVeteranCrisis
  );

  TAudioClipId = (
    acAmbientStation,
    acAlarmCritical,
    acAlarmWarning,
    acAirlockSeal,
    acThrusterBurn,
    acUIClick,
    acUIToggle
  );

  // Anti-tamper verification state for configs & save slots
  TIntegrityState = (
    isOfficial,
    isModdedConfig,
    isTamperedSave
  );

  // Thread-safe UI -> Simulation commands
  TSimCommandType = (
    cmdNone,
    cmdSetTimeScale,
    cmdToggleModulePower,
    cmdSetBulkheadState,
    cmdSetCoolantPump,
    cmdSetSolarAngle,
    cmdToggleSolarAutoTrack,
    cmdToggleFoldModule,
    cmdAssignCrewRepair,
    cmdAssignCrewResearch,
    cmdShelterAllCrew,
    cmdSetAutoShedPriority,
    cmdExecuteReboost,
    cmdExecuteDebrisAvoidance,
    cmdConfirmCargoResupply,
    cmdResolveCargoDelay,
    cmdInstallModule,
    cmdStartResearchProject,
    cmdEnableEndlessMode
  );

  // ===========================================================================
  // Lightweight Geometry Primitives (Single-Precision SIMD Friendly)
  // ===========================================================================

  TVec2f = record
    X: Single;
    Y: Single;
  end;

  TRectF = record
    Left: Single;
    Top: Single;
    Right: Single;
    Bottom: Single;
  end;

  // ===========================================================================
  // Zero-Allocation Command Payload (UI Thread -> Simulation Thread)
  // ===========================================================================

  TSimCommand = record
    CmdType: TSimCommandType;
    TargetUID: Integer;     // Module UID, Bulkhead ID, Crew ID, or Project ID
    IntParam1: Integer;     // Generic integer arg (e.g., GridX, TimeScale, Flag)
    IntParam2: Integer;     // Generic integer arg (e.g., GridY, ModuleType ord)
    FloatParam: Double;     // Generic float arg (e.g., PumpThrottle, TargetAlt)
    BoolParam: Boolean;     // Generic boolean arg (e.g., PowerOn, BulkheadOpen)
  end;

  // ===========================================================================
  // Application Settings (Loaded from app_settings.ini)
  // ===========================================================================

  TAppSettings = record
    // [Display]
    WindowWidth: Integer;
    WindowHeight: Integer;
    Maximized: Boolean;
    VSync: Boolean;
    TargetFPS: Integer;
    UIRefreshIntervalMs: Integer;
    MaxLogEntries: Integer;
    // [Simulation]
    ShowGrid: Boolean;
    ShowModuleLabels: Boolean;
    AutoPauseMode: TAutoPauseMode;
    DefaultOverlayMode: TOverlayMode;
    DefaultTimeScale: Integer;
    TelemetryHistoryMinutes: Integer;
    // [Camera]
    DefaultZoom: Single;
    MinZoom: Single;
    MaxZoom: Single;
    ZoomStep: Single;
    PanSpeed: Single;
    // [Audio]
    AudioEnabled: Boolean;
    MasterVolume: Single;
    AmbientVolume: Single;
    SFXVolume: Single;
    EnableAlarmDucking: Boolean;
    AlarmCooldownMs: Integer;
    // [Persistence]
    AutoSaveEnabled: Boolean;
    AutoSaveIntervalSimHours: Integer;
    DatabasePath: string;
    SchemaPath: string;
    // [Paths]
    ConfigDir: string;
    AudioDir: string;
    FontsDir: string;
  end;

  // ===========================================================================
  // Balancing & Catalog Config Records (Loaded from JSON files)
  // ===========================================================================

  TCargoManifest = record
    O2Kg: Double;
    WaterL: Double;
    HydrazineKg: Double;
    SparePartsKg: Double;
  end;

  TBalancingConfig = record
    // Mission
    ContractDurationDays: Integer;
    MinSafetyIndexWin: Double;
    TargetExperimentsWin: Integer;
    CriticalDeorbitAltitudeKm: Double;
    InitialCrewCount: Integer;
    MaxCrewCount: Integer;
    MaxPerformanceScore: Integer;
    InitialPerformanceScore: Integer;
    // Orbital & GNC
    OrbitDurationMin: Double;
    SunlitDurationMin: Double;
    EclipseDurationMin: Double;
    NominalAltitudeKm: Double;
    SafeMinAltitudeKm: Double;
    CriticalAltitudeKm: Double;
    NominalVelocityKms: Double;
    DecayRate420Km: Double;
    DecayRate380Km: Double;
    DecayRate320Km: Double;
    ReboostHydrazinePerTonKm: Double;
    DebrisAvoidHydrazinePerTon: Double;
    DebrisAvoidAltBonusMinKm: Double;
    DebrisAvoidAltBonusMaxKm: Double;
    // Power EPS
    BatteryChargeEfficiency: Double;
    BatteryDegradationSocThreshold: Double;
    BatteryOverheatThresholdC: Double;
    BatteryOverheatDeratingMultiplier: Double;
    SolarFoldedPowerMultiplier: Double;
    SolarEfficiencyWarningThreshold: Double;
    BlackoutFatalGraceSec: Double;
    // Thermal ATCS
    ElectricToHeatRatio: Double;
    CabinAirHeatCapacity: Double;
    CabinTempNominalMinC: Double;
    CabinTempNominalMaxC: Double;
    CabinTempInitialC: Double;
    CabinTempFatalMinC: Double;
    CabinTempFatalMaxC: Double;
    CabinTempFatalGraceSec: Double;
    CoolantTempMaxC: Double;
    PumpThrottleMin: Double;
    PumpThrottleMax: Double;
    // Life Support ECLSS
    PressureNominalMinKpa: Double;
    PressureNominalMaxKpa: Double;
    PressureInitialKpa: Double;
    O2PartialNominalMinKpa: Double;
    O2PartialNominalMaxKpa: Double;
    O2PartialInitialKpa: Double;
    CO2WarningPpm: Double;
    CO2PenaltyPpm: Double;
    CO2FatalPpm: Double;
    CO2FatalGraceSec: Double;
    CO2InitialPpm: Double;
    WaterElectrolysisLPerKgO2: Double;
    HabCO2ScrubRateKgDay: Double;
    HabWaterRecycleEfficiency: Double;
    CryoStandbyO2BoiloffKgDay: Double;
    HypoxiaWarningPressureKpa: Double;
    HypoxiaStaminaDrainPctHr: Double;
    SuitRequiredPressureKpa: Double;
    SuitWorkSpeedPenalty: Double;
    FatalDecompressionPressureKpa: Double;
    FatalDecompressionGraceSec: Double;
    // Crew
    O2ConsumeRestKgDay: Double;
    O2ConsumeWorkKgDay: Double;
    CO2ProduceRestKgDay: Double;
    CO2ProduceWorkKgDay: Double;
    WaterConsumeRestLDay: Double;
    WaterConsumeWorkLDay: Double;
    MetabolicHeatRestKwt: Double;
    MetabolicHeatWorkKwt: Double;
    StaminaRecoveryHabPctHr: Double;
    StaminaDrainIdlePctHr: Double;
    StaminaDrainInternalWorkPctHr: Double;
    StaminaDrainEVAWorkPctHr: Double;
    StaminaFatigueThreshold: Double;
    FatigueWorkSpeedMultiplier: Double;
    RepairRateInternalPctHr: Double;
    RepairRateEVAPctHr: Double;
    RepairSparePartsKgPerPct: Double;
    // Research
    SciLabUnmannedPctDay: Double;
    SciLabMannedPctDay: Double;
    BioLabUnmannedPctDay: Double;
    BioLabMannedPctDay: Double;
    DebrisBurnPauseHours: Double;
    // Daily Degradation
    SolarDegradNormalPct: Double;
    SolarDegradStormUnfoldedPct: Double;
    SolarDegradStormFoldedPct: Double;
    ATCSECLSSDegradFullLoadPct: Double;
    HullSealsDegradPct: Double;
    // Cargo Logistics
    CargoResupplyIntervalDays: Integer;
    CargoStandardCapacityKg: Double;
    CargoEmergencyCapacityKg: Double;
    CargoEmergencyDelayDays: Integer;
    CargoRescheduleMinDays: Integer;
    CargoRescheduleMaxDays: Integer;
    CargoEmergencyScorePenalty: Integer;
    DefaultCargoManifest: TCargoManifest;
  end;

  TModuleCatalogEntry = record
    ModuleType: TModuleType;
    Code: string[16];
    DisplayName: string[48];
    Category: string[32];
    IsStarter: Boolean;
    MaxCount: Integer;
    BuildSparePartsKg: Double;
    Pressurized: Boolean;
    EVARepairOnly: Boolean;
    ExternalRadiatorEVAOnly: Boolean;
    DryMassTon: Double;
    CabinVolumeM3: Double;
    PowerStandbyKw: Double;
    PowerActiveKw: Double;
    SolarGenMaxKw: Double;
    BatteryCapacityKwh: Double;
    HeatStandbyKwt: Double;
    HeatActiveKwt: Double;
    RadiatorSunlitKwt: Double;
    RadiatorEclipseKwt: Double;
    DragAreaNormalM2: Double;
    DragAreaFoldedM2: Double;
    CapO2Kg: Double;
    CapWaterL: Double;
    CapHydrazineKg: Double;
    CapSparePartsKg: Double;
    MaxCrewSlots: Integer;
    EmergencyShelterSlots: Integer;
    HasRadiationShelter: Boolean;
    HasMainThrusters: Boolean;
    HasEVAAirlock: Boolean;
    CanFold: Boolean;
    FoldedPowerMultiplier: Double;
    FoldedRadiatorMultiplier: Double;
    AdjustablePumpSpeed: Boolean;
    ModuleDockingPorts: Integer;
    CargoDockingPorts: Integer;
    ResearchRateUnmannedPctDay: Double;
    ResearchRateCrewedPctDay: Double;
    ActiveWaterConsumeLDay: Double;
    ActiveO2ProduceKgDay: Double;
    ActiveCO2ScrubKgDay: Double;
    StandbyO2BoiloffKgDay: Double;
  end;

  TModuleCatalogArray = array[TModuleType] of TModuleCatalogEntry;

  TOrbitScenarioConfig = record
    ScenarioType: TOrbitScenarioType;
    Code: string[24];
    DisplayName: string[48];
    InitialAltitudeKm: Double;
    GracePeriodDays: Integer;
    GlobalCooldownHours: Double;
    MaxConcurrentEvents: Integer;
    EventMultipliers: array[TEventType] of Double;
  end;

  TEventDirectorConfig = record
    GracePeriodDays: Integer;
    MaxConcurrentEvents: Integer;
    GlobalCooldownHours: Double;
    EvaluationIntervalHours: Double;
    WeeklyEscalationRelPct: Double;
    MaxEscalationMultiplier: Double;
    DroughtThresholdDays: Integer;
    DroughtBonusPctPerDay: Double;
    DroughtMaxBonusPct: Double;
    BlockEVAImpactDuringSolarStorm: Boolean;
    SevereLeakKpaHr: Double;
    SevereLeakO2LossKgHr: Double;
    SevereLeakRepairHours: Double;
    SevereLeakSparePartsKg: Double;
    BaseDailyProb: array[TEventType] of Double;
    CooldownDays: array[TEventType] of Double;
    Scenarios: array[TOrbitScenarioType] of TOrbitScenarioConfig;
  end;

  // ===========================================================================
  // Flat, Copy-Fast Runtime Entity Records (Used by Snapshot & Persistence)
  // ShortString fields avoid heap ref-counting inside TCriticalSection locks.
  // ===========================================================================

  TModuleStateRec = record
    UID: Integer;
    ModuleType: TModuleType;
    GridX: Integer;
    GridY: Integer;
    RotationDeg: Single;
    SolarAngleDeg: Single;
    SolarAutoTrack: Boolean;
    IntegrityPct: Double;
    EfficiencyPct: Double;
    TemperatureC: Double;
    CoolantTempC: Double;
    PressureKpa: Double;
    O2PartialKpa: Double;
    CO2Ppm: Double;
    BatteryChargeKwh: Double;
    BatteryMaxKwh: Double;
    CurrentPowerDrawKw: Double;
    CurrentPowerGenKw: Double;
    CurrentHeatGenKwt: Double;
    CurrentHeatRejectKwt: Double;
    PowerEnabled: Boolean;
    IsFolded: Boolean;
    PumpThrottle: Double;
    O2StoredKg: Double;
    WaterStoredL: Double;
    HydrazineStoredKg: Double;
    SparePartsStoredKg: Double;
    HasLeak: Boolean;
    LeakSeverity: TLeakSeverity;
    LeakDetected: Boolean;
    HasWarning: Boolean;
    HasCritical: Boolean;
    DecompressionTimerSec: Double;
  end;

  TBulkheadStateRec = record
    BulkheadID: Integer;
    ModuleAUID: Integer;
    ModuleBUID: Integer;
    IsOpen: Boolean;
    SealIntegrityPct: Double;
  end;

  TCrewStateRec = record
    CrewID: Integer;
    CrewName: string[32];
    Specialty: string[24];
    CurrentModuleUID: Integer;
    TargetModuleUID: Integer;
    StaminaPct: Double;
    TaskType: TCrewTaskType;
    TaskProgressPct: Double;
    IsEVA: Boolean;
    IsSheltered: Boolean;
    VisualX: Single;
    VisualY: Single;
  end;

  TResearchProjectRec = record
    ProjectID: Integer;
    ProjectCode: string[12];
    Title: string[64];
    RequiredModuleType: TModuleType;
    ProgressPct: Double;
    IsActive: Boolean;
    IsCompleted: Boolean;
  end;

  TActiveEventRec = record
    EventUID: Integer;
    EventType: TEventType;
    Severity: Integer;
    TargetModuleUID: Integer;
    LeadTimeRemSec: Double;
    DurationRemSec: Double;
    CollisionRiskPct: Double;
    IsActive: Boolean;
  end;

  TTelemetrySampleRec = record
    SimElapsedSec: Double;
    PowerGenKw: Single;
    PowerLoadKw: Single;
    MaxTempC: Single;
    AvgO2Pct: Single;
  end;

  TLogEntryRec = record
    LogID: Integer;
    SimTimeLabel: string[16];
    Severity: TAlertSeverity;
    MessageText: string[160];
    TargetModuleUID: Integer;
  end;

// =============================================================================
// Fast & Safe Identifier Conversion Helpers
// =============================================================================
function ModuleTypeToCode(AModuleType: TModuleType): string; inline;
function TryCodeToModuleType(const ACode: string; out AModuleType: TModuleType): Boolean;
function CodeToModuleType(const ACode: string): TModuleType;

function EventTypeToCode(AEventType: TEventType): string; inline;
function TryCodeToEventType(const ACode: string; out AEventType: TEventType): Boolean;
function CodeToEventType(const ACode: string): TEventType;

function ScenarioTypeToCode(AScenario: TOrbitScenarioType): string; inline;
function TryCodeToScenarioType(const ACode: string; out AScenario: TOrbitScenarioType): Boolean;
function CodeToScenarioType(const ACode: string): TOrbitScenarioType;

function Vec2f(AX, AY: Single): TVec2f; inline;
function RectF(ALeft, ATop, ARight, ABottom: Single): TRectF; inline;
function PointInRectF(const APt: TVec2f; const ARect: TRectF): Boolean; inline;

implementation

const
  MODULE_TYPE_CODES: array[TModuleType] of string = (
    MOD_ID_CORE,
    MOD_ID_NODE,
    MOD_ID_HAB,
    MOD_ID_SOLAR,
    MOD_ID_ATCS,
    MOD_ID_SCILAB,
    MOD_ID_BIOLAB,
    MOD_ID_CRYO
  );

  EVENT_TYPE_CODES: array[TEventType] of string = (
    EVT_ID_SOLAR_STORM,
    EVT_ID_MICROMETEOROID,
    EVT_ID_MICRO_LEAK,
    EVT_ID_SPACE_DEBRIS,
    EVT_ID_CARGO_DELAY
  );

  SCENARIO_TYPE_CODES: array[TOrbitScenarioType] of string = (
    SCEN_ID_NOMINAL,
    SCEN_ID_VERY_LOW,
    SCEN_ID_HIGH_INCL,
    SCEN_ID_VETERAN
  );

function ModuleTypeToCode(AModuleType: TModuleType): string;
begin
  Result := MODULE_TYPE_CODES[AModuleType];
end;

function TryCodeToModuleType(const ACode: string; out AModuleType: TModuleType): Boolean;
var
  mt: TModuleType;
  UpperCode: string;
begin
  UpperCode := UpperCase(Trim(ACode));
  for mt := Low(TModuleType) to High(TModuleType) do
    if MODULE_TYPE_CODES[mt] = UpperCode then
    begin
      AModuleType := mt;
      Exit(True);
    end;
  AModuleType := mtCore;
  Result := False;
end;

function CodeToModuleType(const ACode: string): TModuleType;
begin
  TryCodeToModuleType(ACode, Result);
end;

function EventTypeToCode(AEventType: TEventType): string;
begin
  Result := EVENT_TYPE_CODES[AEventType];
end;

function TryCodeToEventType(const ACode: string; out AEventType: TEventType): Boolean;
var
  et: TEventType;
  UpperCode: string;
begin
  UpperCode := UpperCase(Trim(ACode));
  for et := Low(TEventType) to High(TEventType) do
    if EVENT_TYPE_CODES[et] = UpperCode then
    begin
      AEventType := et;
      Exit(True);
    end;
  AEventType := etSolarStorm;
  Result := False;
end;

function CodeToEventType(const ACode: string): TEventType;
begin
  TryCodeToEventType(ACode, Result);
end;

function ScenarioTypeToCode(AScenario: TOrbitScenarioType): string;
begin
  Result := SCENARIO_TYPE_CODES[AScenario];
end;

function TryCodeToScenarioType(const ACode: string; out AScenario: TOrbitScenarioType): Boolean;
var
  sc: TOrbitScenarioType;
  UpperCode: string;
begin
  UpperCode := UpperCase(Trim(ACode));
  for sc := Low(TOrbitScenarioType) to High(TOrbitScenarioType) do
    if SCENARIO_TYPE_CODES[sc] = UpperCode then
    begin
      AScenario := sc;
      Exit(True);
    end;
  AScenario := osNominal;
  Result := False;
end;

function CodeToScenarioType(const ACode: string): TOrbitScenarioType;
begin
  TryCodeToScenarioType(ACode, Result);
end;

function Vec2f(AX, AY: Single): TVec2f;
begin
  Result.X := AX;
  Result.Y := AY;
end;

function RectF(ALeft, ATop, ARight, ABottom: Single): TRectF;
begin
  Result.Left := ALeft;
  Result.Top := ATop;
  Result.Right := ARight;
  Result.Bottom := ABottom;
end;

function PointInRectF(const APt: TVec2f; const ARect: TRectF): Boolean;
begin
  Result := (APt.X >= ARect.Left) and (APt.X <= ARect.Right) and
            (APt.Y >= ARect.Top)  and (APt.Y <= ARect.Bottom);
end;

end.
