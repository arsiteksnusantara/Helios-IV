unit uWorldManager;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  Math,
  uConstants,
  uTypes,
  uSimSnapshot,
  uCommandQueue,
  uConfigLoader,
  uSaveLoadService,
  uModuleEntity,
  uCrewEntity,
  uStationModel,
  uSysPowerEPS,
  uSysThermalATCS,
  uSysLifeSupportECLSS,
  uSysOrbitalGNC,
  uEventDirector;

type
  // Callback routed to simulation thread / audio / log bridge on significant events
  TWorldAlertCallback = procedure(
    ASeverity: TAlertSeverity;
    const AMessage: string;
    ATargetModuleUID: Integer
  ) of object;

  { TWorldManager
    Top-level deterministic simulation orchestrator for HELIOS-IV.
    Owns TStationModel, all physics subsystems (EPS, ATCS, ECLSS, Orbital GNC),
    TEventDirector, research contracts, cargo resupply logistics, crew task/repair
    progression, anti-tamper integrity state, and mission outcome evaluation. }
  TWorldManager = class
  private
    FStation: TStationModel;
    FEPS: TSysPowerEPS;
    FATCS: TSysThermalATCS;
    FECLSS: TSysLifeSupportECLSS;
    FGNC: TSysOrbitalGNC;
    FDirector: TEventDirector;

    FBalancing: TBalancingConfig;
    FModuleCatalog: TModuleCatalogArray;
    FEventConfig: TEventDirectorConfig;
    FConfigIntegrity: TIntegrityState;
    FSessionIntegrity: TIntegrityState;

    FResearch: array[0..MAX_RESEARCH_PROJECTS - 1] of TResearchProjectRec;
    FResearchCount: Integer;
    FSciLabPauseRemSec: Double;

    FSimElapsedSec: Double;
    FSimDay: Integer;
    FTimeScale: Integer;
    FIsPaused: Boolean;
    FMissionState: TMissionState;
    FScenarioType: TOrbitScenarioType;
    FAutoShedPriority: TAutoShedPriority;

    FPerformanceScore: Integer;
    FPerformanceScoreFloat: Double;
    FSafeTimeSec: Double;
    FTotalTrackedSec: Double;

    FNextCargoArrivalSec: Double;
    FNextCargoCapacityKg: Double;
    FCargoDelayPending: Boolean;
    FPendingCargoManifest: TCargoManifest;

    FTelemetryAccumSec: Double;
    FOnAlert: TWorldAlertCallback;

    procedure EmitAlert(
      ASeverity: TAlertSeverity;
      const AMessage: string;
      ATargetModuleUID: Integer = 0
    ); inline;
    procedure HandleDirectorNotice(
      ASeverity: TAlertSeverity;
      const AMessage: string;
      ATargetModuleUID: Integer
    );

    procedure InitDefaultResearchProjects;
    procedure BuildScaledManifest(ACapacityKg: Double; out AManifest: TCargoManifest);
    procedure ScheduleNextRegularCargo;
    procedure ScheduleDelayedCargo(ADelayDays: Integer; ACapacityKg: Double);

    procedure AdjustScore(ADelta: Double); inline;
    procedure AdvanceResearchProject(
      AProjIdx: Integer;
      ADeltaPct: Double;
      ALabUID: Integer
    );
    procedure ProcessCrewTasksAndTransit(
      ADtSec: Double;
      ASolarStormActive: Boolean
    );
    procedure AdvanceCrewTowardModule(
      ACrew: TCrewEntity;
      ATargetModuleUID: Integer;
      ADtSec: Double;
      ARequireOpenBulkheads: Boolean
    );

    procedure UpdateCargoLogistics(ADtSec: Double);
    procedure UpdateSafetyAndScore(
      ADtSec: Double;
      const APwrRes: TPowerStepResult;
      const AThermRes: TThermalStepResult;
      const AEclssRes: TLifeSupportStepResult;
      const AOrbRes: TOrbitalStepResult;
      const AEvtRes: TEventStepResult
    );
    procedure EvaluateMissionOutcome;
    procedure RecordTelemetryIfDue(
      ADtSec: Double;
      const APwrRes: TPowerStepResult;
      const AThermRes: TThermalStepResult;
      const AEclssRes: TLifeSupportStepResult;
      var ASnap: TSimSnapshot
    );

    // Command execution handlers (prefixed Do* to avoid shadowing TSimCommandType enum)
    procedure DoSetTimeScale(AScale: Integer);
    procedure DoToggleModulePower(AModuleUID: Integer; AEnabled: Boolean);
    procedure DoSetBulkheadState(ABulkheadID: Integer; AIsOpen: Boolean);
    procedure DoSetCoolantPump(AModuleUID: Integer; AThrottle: Double);
    procedure DoSetSolarAngle(AModuleUID: Integer; AAngleDeg: Single);
    procedure DoToggleSolarAutoTrack(AModuleUID: Integer; AAutoTrack: Boolean);
    procedure DoToggleFoldModule(AModuleUID: Integer; AFolded: Boolean);
    procedure DoAssignCrewRepair(ACrewID, ATargetModuleUID: Integer);
    procedure DoAssignCrewResearch(ACrewID, AProjectID: Integer);
    procedure DoShelterAllCrew;
    procedure DoSetAutoShedPriority(APriority: TAutoShedPriority);
    procedure DoExecuteReboost(ATargetAltKm: Double);
    procedure DoExecuteDebrisAvoidance;
    procedure DoConfirmCargoResupply;
    procedure DoResolveCargoDelay(AEmergencyLaunch: Boolean);
    procedure DoInstallModule(AModuleTypeOrd, AGridX, AGridY: Integer);
    procedure DoStartResearchProject(AProjectID: Integer);
    procedure DoEnableEndlessMode;
  public
    constructor Create(AConfigLoader: TConfigLoader);
    destructor Destroy; override;

    // Starts a fresh mission under the given orbital scenario.
    procedure StartNewMission(AScenario: TOrbitScenarioType = osNominal);

    // Hydrates full simulation state from a loaded SQLite save game.
    procedure LoadSaveGameState(const ASave: TSaveGameState);

    // Exports complete mission state for atomic SQLite persistence.
    procedure ExportSaveGameState(
      ASlotID: Integer;
      const ASlotName: string;
      const ALogs: array of TLogEntryRec;
      ALogCount: Integer;
      out ASave: TSaveGameState
    );

    // Executes a single UI command on the simulation thread.
    procedure ExecuteCommand(const ACmd: TSimCommand);

    // Advances physics, crew, research, logistics, and events by ADtSec (1 tick = 1s).
    procedure StepSimulation(ADtSec: Double; var ASnap: TSimSnapshot);

    // Populates a flat POD snapshot from current simulation state.
    procedure BuildSnapshot(out ASnap: TSimSnapshot);

    property Station: TStationModel read FStation;
    property TimeScale: Integer read FTimeScale;
    property IsPaused: Boolean read FIsPaused;
    property MissionState: TMissionState read FMissionState;
    property ScenarioType: TOrbitScenarioType read FScenarioType;
    property IntegrityState: TIntegrityState read FSessionIntegrity;
    property SimElapsedSec: Double read FSimElapsedSec;
    property SimDay: Integer read FSimDay;
    property OnAlert: TWorldAlertCallback read FOnAlert write FOnAlert;
  end;

implementation

const
  INV_SECONDS_PER_HOUR      = 1.0 / SECONDS_PER_HOUR;
  INV_SECONDS_PER_DAY       = 1.0 / SECONDS_PER_DAY;
  CREW_TRANSIT_HOP_SEC      = 5.0;
  DEBRIS_AVOID_SCORE_BONUS  = 25.0;
  REBOOST_SCORE_PENALTY     = 5.0;
  SHED_SCORE_PENALTY_HR     = 12.0; // -12 pts/hr per auto-shed module
  UNSAFE_SCORE_DECAY_PTS_HR = 12.0;
  SAFE_SCORE_REGEN_PTS_HR   = 3.0;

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

function ClampI(AVal, AMin, AMax: Integer): Integer; inline;
begin
  if AVal < AMin then
    Result := AMin
  else if AVal > AMax then
    Result := AMax
  else
    Result := AVal;
end;

{ TWorldManager }

constructor TWorldManager.Create(AConfigLoader: TConfigLoader);
begin
  inherited Create;

  if AConfigLoader <> nil then
  begin
    FBalancing       := AConfigLoader.Balancing;
    FModuleCatalog   := AConfigLoader.ModuleCatalog;
    FEventConfig     := AConfigLoader.EventConfig;
    FConfigIntegrity := AConfigLoader.IntegrityState;
  end
  else
  begin
    FillChar(FBalancing, SizeOf(FBalancing), 0);
    FillChar(FModuleCatalog, SizeOf(FModuleCatalog), 0);
    FillChar(FEventConfig, SizeOf(FEventConfig), 0);
    FConfigIntegrity := isModdedConfig;

    FBalancing.ContractDurationDays      := DEF_CONTRACT_DAYS;
    FBalancing.MinSafetyIndexWin         := DEF_MIN_SAFETY_WIN_PCT;
    FBalancing.TargetExperimentsWin      := DEF_TARGET_EXPERIMENTS;
    FBalancing.CriticalDeorbitAltitudeKm := DEF_DEORBIT_ALT_KM;
    FBalancing.NominalAltitudeKm         := DEF_NOMINAL_ALT_KM;
    FBalancing.SafeMinAltitudeKm         := DEF_SAFE_MIN_ALT_KM;
    FBalancing.CriticalAltitudeKm        := DEF_CRITICAL_ALT_KM;
    FBalancing.NominalVelocityKms        := DEF_NOMINAL_VEL_KMS;
    FBalancing.InitialPerformanceScore   := DEF_INIT_SCORE;
    FBalancing.MaxPerformanceScore       := DEF_MAX_SCORE;
    FBalancing.SciLabUnmannedPctDay      := 10.0;
    FBalancing.SciLabMannedPctDay        := 25.0;
    FBalancing.BioLabUnmannedPctDay      := 8.0;
    FBalancing.BioLabMannedPctDay        := 22.0;
    FBalancing.DebrisBurnPauseHours      := 2.0;
    FBalancing.CargoResupplyIntervalDays := 7;
    FBalancing.CargoStandardCapacityKg   := 1200.0;
    FBalancing.CargoEmergencyCapacityKg  := 750.0;
    FBalancing.CargoEmergencyDelayDays   := 1;
    FBalancing.CargoRescheduleMinDays    := 2;
    FBalancing.CargoRescheduleMaxDays    := 4;
    FBalancing.CargoEmergencyScorePenalty := 40;
    FBalancing.DefaultCargoManifest.O2Kg         := 120.0;
    FBalancing.DefaultCargoManifest.WaterL       := 300.0;
    FBalancing.DefaultCargoManifest.HydrazineKg  := 500.0;
    FBalancing.DefaultCargoManifest.SparePartsKg := 280.0;
  end;

  FSessionIntegrity := FConfigIntegrity;

  FStation  := TStationModel.Create;
  FEPS      := TSysPowerEPS.Create;
  FATCS     := TSysThermalATCS.Create;
  FECLSS    := TSysLifeSupportECLSS.Create;
  FGNC      := TSysOrbitalGNC.Create;
  FDirector := TEventDirector.Create;
  FDirector.OnNotify := @HandleDirectorNotice;

  FOnAlert := nil;
  StartNewMission(osNominal);
end;

destructor TWorldManager.Destroy;
begin
  FDirector.Free;
  FGNC.Free;
  FECLSS.Free;
  FATCS.Free;
  FEPS.Free;
  FStation.Free;
  inherited Destroy;
end;

procedure TWorldManager.EmitAlert(
  ASeverity: TAlertSeverity;
  const AMessage: string;
  ATargetModuleUID: Integer
);
begin
  if Assigned(FOnAlert) then
    FOnAlert(ASeverity, AMessage, ATargetModuleUID);
end;

procedure TWorldManager.HandleDirectorNotice(
  ASeverity: TAlertSeverity;
  const AMessage: string;
  ATargetModuleUID: Integer
);
begin
  EmitAlert(ASeverity, AMessage, ATargetModuleUID);
end;

procedure TWorldManager.AdjustScore(ADelta: Double);
begin
  if IsNan(ADelta) or IsInfinite(ADelta) then
    Exit;
  FPerformanceScoreFloat := SafeClampD(
    FPerformanceScoreFloat + ADelta,
    0.0,
    Double(FBalancing.MaxPerformanceScore),
    FPerformanceScoreFloat
  );
  FPerformanceScore := ClampI(Round(FPerformanceScoreFloat), 0, FBalancing.MaxPerformanceScore);
end;

procedure TWorldManager.InitDefaultResearchProjects;
begin
  FResearchCount := MAX_RESEARCH_PROJECTS;

  FResearch[0].ProjectID := 1;
  FResearch[0].ProjectCode := 'EXP-01';
  FResearch[0].Title := 'Microgravity Alloy Crystallization';
  FResearch[0].RequiredModuleType := mtSciLab;
  FResearch[0].ProgressPct := 0.0;
  FResearch[0].IsActive := False;
  FResearch[0].IsCompleted := False;

  FResearch[1].ProjectID := 2;
  FResearch[1].ProjectCode := 'EXP-02';
  FResearch[1].Title := 'Closed-Loop Algae Oxygenation';
  FResearch[1].RequiredModuleType := mtBioLab;
  FResearch[1].ProgressPct := 0.0;
  FResearch[1].IsActive := False;
  FResearch[1].IsCompleted := False;

  FResearch[2].ProjectID := 3;
  FResearch[2].ProjectCode := 'EXP-03';
  FResearch[2].Title := 'Zero-G Fluid Capillary Dynamics';
  FResearch[2].RequiredModuleType := mtSciLab;
  FResearch[2].ProgressPct := 0.0;
  FResearch[2].IsActive := False;
  FResearch[2].IsCompleted := False;

  FResearch[3].ProjectID := 4;
  FResearch[3].ProjectCode := 'EXP-04';
  FResearch[3].Title := 'Hydroponic Wheat Radiation Assay';
  FResearch[3].RequiredModuleType := mtBioLab;
  FResearch[3].ProgressPct := 0.0;
  FResearch[3].IsActive := False;
  FResearch[3].IsCompleted := False;

  FResearch[4].ProjectID := 5;
  FResearch[4].ProjectCode := 'EXP-05';
  FResearch[4].Title := 'Superconducting Plasma Containment';
  FResearch[4].RequiredModuleType := mtSciLab;
  FResearch[4].ProgressPct := 0.0;
  FResearch[4].IsActive := False;
  FResearch[4].IsCompleted := False;
end;

procedure TWorldManager.BuildScaledManifest(ACapacityKg: Double; out AManifest: TCargoManifest);
var
  Scale: Double;
begin
  if FBalancing.CargoStandardCapacityKg > 1e-6 then
    Scale := SafeClampD(ACapacityKg / FBalancing.CargoStandardCapacityKg, 0.1, 1.0, 1.0)
  else
    Scale := 1.0;

  AManifest.O2Kg         := FBalancing.DefaultCargoManifest.O2Kg * Scale;
  AManifest.WaterL       := FBalancing.DefaultCargoManifest.WaterL * Scale;
  AManifest.HydrazineKg  := FBalancing.DefaultCargoManifest.HydrazineKg * Scale;
  AManifest.SparePartsKg := FBalancing.DefaultCargoManifest.SparePartsKg * Scale;
end;

procedure TWorldManager.ScheduleNextRegularCargo;
var
  IntervalSec: Double;
begin
  if FBalancing.CargoResupplyIntervalDays > 0 then
    IntervalSec := FBalancing.CargoResupplyIntervalDays * SECONDS_PER_DAY
  else
    IntervalSec := 7.0 * SECONDS_PER_DAY;

  FNextCargoArrivalSec := FSimElapsedSec + IntervalSec;
  FNextCargoCapacityKg := FBalancing.CargoStandardCapacityKg;
  FCargoDelayPending   := False;
  BuildScaledManifest(FNextCargoCapacityKg, FPendingCargoManifest);
end;

procedure TWorldManager.ScheduleDelayedCargo(ADelayDays: Integer; ACapacityKg: Double);
begin
  FNextCargoArrivalSec := FSimElapsedSec + (Max(1, ADelayDays) * SECONDS_PER_DAY);
  FNextCargoCapacityKg := SafeClampD(ACapacityKg, 250.0, FBalancing.CargoStandardCapacityKg, FBalancing.CargoStandardCapacityKg);
  FCargoDelayPending   := False;
  BuildScaledManifest(FNextCargoCapacityKg, FPendingCargoManifest);
end;

procedure TWorldManager.StartNewMission(AScenario: TOrbitScenarioType);
var
  ScenCfg: TOrbitScenarioConfig;
  InitAlt: Double;
begin
  FScenarioType := AScenario;
  FSessionIntegrity := FConfigIntegrity;

  ScenCfg := FEventConfig.Scenarios[AScenario];
  if ScenCfg.InitialAltitudeKm > 100.0 then
    InitAlt := ScenCfg.InitialAltitudeKm
  else
    InitAlt := DEF_NOMINAL_ALT_KM;

  FSimElapsedSec := 0.0;
  FSimDay := 1;
  FTimeScale := TIME_SCALE_1X;
  FIsPaused := False;
  FMissionState := msRunning;
  FAutoShedPriority := aspNonEssential;

  FPerformanceScore := ClampI(FBalancing.InitialPerformanceScore, 0, FBalancing.MaxPerformanceScore);
  FPerformanceScoreFloat := Double(FPerformanceScore);
  FSafeTimeSec := 0.0;
  FTotalTrackedSec := 0.0;
  FTelemetryAccumSec := 0.0;
  FSciLabPauseRemSec := 0.0;

  FStation.InitStarterStation(FModuleCatalog, FBalancing);
  FEPS.Reset;
  FATCS.Reset(FBalancing.CabinTempInitialC);
  FECLSS.Reset;
  FGNC.Reset(InitAlt, 15.0);
  FDirector.Reset;

  InitDefaultResearchProjects;
  ScheduleNextRegularCargo;

  EmitAlert(
    asSystem,
    Format('SYSTEM: HELIOS-IV mission initialized (%s, %.1f km).',
      [string(ScenCfg.DisplayName), InitAlt]),
    1
  );
end;

procedure TWorldManager.LoadSaveGameState(const ASave: TSaveGameState);
var
  I: Integer;
begin
  FSimElapsedSec := SafeClampD(ASave.Snapshot.SimElapsedSec, 0.0, 1e9, 0.0);
  FSimDay := Max(1, ASave.Snapshot.SimDay);
  FTimeScale := TIME_SCALE_1X;
  FIsPaused := True; // Start paused on load so player can inspect telemetry safely
  FMissionState := ASave.Snapshot.MissionState;
  FScenarioType := ASave.Snapshot.ScenarioType;
  FAutoShedPriority := ASave.Snapshot.AutoShedPriority;

  // Combine config and save integrity states
  if (FConfigIntegrity <> isOfficial) then
    FSessionIntegrity := FConfigIntegrity
  else
    FSessionIntegrity := ASave.IntegrityState;

  FPerformanceScore := ClampI(ASave.Snapshot.MissionScore, 0, FBalancing.MaxPerformanceScore);
  FPerformanceScoreFloat := Double(FPerformanceScore);
  FSafeTimeSec := SafeClampD(ASave.SafeTimeSec, 0.0, 1e9, 0.0);
  FTotalTrackedSec := SafeClampD(ASave.TotalTrackedSec, 0.0, 1e9, 0.0);
  FTelemetryAccumSec := 0.0;
  FSciLabPauseRemSec := 0.0;

  FNextCargoArrivalSec := SafeClampD(ASave.Snapshot.NextCargoArrivalSec, 0.0, 1e9, FSimElapsedSec + 604800.0);
  FNextCargoCapacityKg := SafeClampD(ASave.NextCargoCapacityKg, 250.0, FBalancing.CargoStandardCapacityKg, FBalancing.CargoStandardCapacityKg);
  FCargoDelayPending   := ASave.Snapshot.CargoDelayPending;
  BuildScaledManifest(FNextCargoCapacityKg, FPendingCargoManifest);

  FStation.LoadFromSnapshot(ASave.Snapshot, FModuleCatalog);
  FEPS.Reset;
  FATCS.Reset(ASave.Snapshot.AvgCabinTempC);
  FECLSS.Reset;
  FGNC.LoadState(ASave.Snapshot.AltitudeKm, ASave.Snapshot.OrbitAngleDeg);
  FDirector.LoadFromState(
    ASave.Snapshot,
    ASave.DroughtElapsedSec,
    ASave.GlobalEventCooldownSec,
    ASave.EventCooldowns
  );

  if ASave.Snapshot.ResearchCount > 0 then
  begin
    FResearchCount := Min(ASave.Snapshot.ResearchCount, MAX_RESEARCH_PROJECTS);
    for I := 0 to FResearchCount - 1 do
      FResearch[I] := ASave.Snapshot.Research[I];
  end
  else
    InitDefaultResearchProjects;

  if FSessionIntegrity <> isOfficial then
    EmitAlert(asWarning, 'WARNING: Session marked SANDBOX/MODDED due to config or save integrity mismatch.', 0);
end;

procedure TWorldManager.ExportSaveGameState(
  ASlotID: Integer;
  const ASlotName: string;
  const ALogs: array of TLogEntryRec;
  ALogCount: Integer;
  out ASave: TSaveGameState
);
var
  CopyCount, I: Integer;
begin
  InitEmptySaveGameState(ASave);
  ASave.SlotID := ASlotID;
  ASave.SlotName := ASlotName;
  ASave.IntegrityState := FSessionIntegrity;
  ASave.NextCargoCapacityKg := FNextCargoCapacityKg;
  BuildSnapshot(ASave.Snapshot);

  ASave.SafeTimeSec := FSafeTimeSec;
  ASave.TotalTrackedSec := FTotalTrackedSec;
  ASave.DroughtElapsedSec := FDirector.DroughtElapsedSec;
  ASave.GlobalEventCooldownSec := FDirector.GlobalCooldownSec;
  FDirector.ExportCooldowns(ASave.EventCooldowns);

  CopyCount := Min(ALogCount, MAX_LOG_ENTRIES);
  ASave.LogCount := CopyCount;
  for I := 0 to CopyCount - 1 do
    ASave.Logs[I] := ALogs[I];
end;

procedure TWorldManager.AdvanceCrewTowardModule(
  ACrew: TCrewEntity;
  ATargetModuleUID: Integer;
  ADtSec: Double;
  ARequireOpenBulkheads: Boolean
);
var
  NextHopUID: Integer;
  FromMod, ToMod: TModuleEntity;
begin
  if (ACrew = nil) or (ATargetModuleUID <= 0) then
    Exit;

  if ACrew.InTransit then
  begin
    if ACrew.UpdateTransit(ADtSec) then
      FStation.UpdateCrewVisualSlots;
    Exit;
  end;

  if ACrew.CurrentModuleUID = ATargetModuleUID then
    Exit;

  NextHopUID := FStation.FindNextHopModuleUID(
    ACrew.CurrentModuleUID,
    ATargetModuleUID,
    ARequireOpenBulkheads
  );

  if NextHopUID <= 0 then
    Exit;

  FromMod := FStation.FindModuleByUID(ACrew.CurrentModuleUID);
  ToMod   := FStation.FindModuleByUID(NextHopUID);
  if (FromMod <> nil) and (ToMod <> nil) then
    ACrew.BeginTransitHop(NextHopUID, FromMod.GetWorldCenter, ToMod.GetWorldCenter, CREW_TRANSIT_HOP_SEC);
end;

procedure TWorldManager.AdvanceResearchProject(
  AProjIdx: Integer;
  ADeltaPct: Double;
  ALabUID: Integer
);
begin
  if (AProjIdx < 0) or (AProjIdx >= FResearchCount) or (ADeltaPct <= 0.0) then
    Exit;
  if FResearch[AProjIdx].IsCompleted or (not FResearch[AProjIdx].IsActive) then
    Exit;

  FResearch[AProjIdx].ProgressPct := Min(100.0, FResearch[AProjIdx].ProgressPct + ADeltaPct);
  if FResearch[AProjIdx].ProgressPct >= 100.0 then
  begin
    FResearch[AProjIdx].ProgressPct := 100.0;
    FResearch[AProjIdx].IsCompleted := True;
    FResearch[AProjIdx].IsActive    := False;
    AdjustScore(50.0);
    EmitAlert(
      asSystem,
      Format('SYSTEM: Orbital experiment %s (%s) completed!',
        [string(FResearch[AProjIdx].ProjectCode), string(FResearch[AProjIdx].Title)]),
      ALabUID
    );
  end;
end;

procedure TWorldManager.ProcessCrewTasksAndTransit(
  ADtSec: Double;
  ASolarStormActive: Boolean
);
var
  I, J, HabUID, ShelterUID: Integer;
  CrewEnt: TCrewEntity;
  CurMod, TgtMod, LabMod: TModuleEntity;
  DtHours, DayFrac, SpeedMult, RepairRateHr, DeltaPct, PartsNeedKg, PartsUsedKg: Double;
  RatePctDay: Double;
  ResActive, LabHasCrew: Boolean;
  ProjManned: array[0..MAX_RESEARCH_PROJECTS - 1] of Boolean;
begin
  DtHours := ADtSec * INV_SECONDS_PER_HOUR;
  DayFrac := ADtSec * INV_SECONDS_PER_DAY;
  HabUID := FStation.FindPrimaryHabUID;
  ShelterUID := FStation.FindRadiationShelterUID;

  if FSciLabPauseRemSec > 0.0 then
    FSciLabPauseRemSec := Max(0.0, FSciLabPauseRemSec - ADtSec);

  FillChar(ProjManned, SizeOf(ProjManned), 0);

  // Reset active research flag per lab; re-enabled below for manned or unmanned active labs
  for I := 0 to FStation.ModuleCount - 1 do
    if FStation.Modules[I].ModuleType in [mtSciLab, mtBioLab] then
      FStation.Modules[I].SetResearchRunning(False);

  for I := 0 to FStation.CrewCount - 1 do
  begin
    CrewEnt := FStation.Crew[I];
    CurMod := FStation.FindModuleByUID(CrewEnt.CurrentModuleUID);

    // Advance active movement between modules
    if CrewEnt.InTransit then
    begin
      if CrewEnt.UpdateTransit(ADtSec) then
        FStation.UpdateCrewVisualSlots;
      CrewEnt.UpdateStamina(ADtSec, CurMod, ASolarStormActive, FBalancing);
      Continue;
    end;

    // Auto-dispatch to rest when stamina hits critical exhaustion threshold
    if CrewEnt.NeedsRest(FBalancing) and (CrewEnt.TaskType <> ctRest) and (CrewEnt.TaskType <> ctShelter) then
    begin
      if HabUID > 0 then
        CrewEnt.AssignRest(HabUID);
    end;

    case CrewEnt.TaskType of
      ctRest:
        begin
          if (CrewEnt.TargetModuleUID > 0) and (CrewEnt.CurrentModuleUID <> CrewEnt.TargetModuleUID) then
            AdvanceCrewTowardModule(CrewEnt, CrewEnt.TargetModuleUID, ADtSec, True)
          else if CrewEnt.StaminaPct >= 98.0 then
            CrewEnt.AssignIdle;
        end;

      ctShelter:
        begin
          if (ShelterUID > 0) and (CrewEnt.CurrentModuleUID <> ShelterUID) then
            AdvanceCrewTowardModule(CrewEnt, ShelterUID, ADtSec, True);
        end;

      ctRepairInternal, ctRepairEVA:
        begin
          TgtMod := FStation.FindModuleByUID(CrewEnt.TargetModuleUID);
          if (TgtMod = nil) or (not TgtMod.NeedsRepair) then
          begin
            CrewEnt.AssignIdle;
          end
          else if (CrewEnt.TaskType = ctRepairEVA) and ASolarStormActive then
          begin
            // EVA suspended during active radiation storm; seek shelter
            if ShelterUID > 0 then
              CrewEnt.AssignShelter(ShelterUID)
            else
              CrewEnt.AssignIdle;
          end
          else if (not CrewEnt.IsEVA) and (CrewEnt.CurrentModuleUID <> TgtMod.UID) then
          begin
            AdvanceCrewTowardModule(CrewEnt, TgtMod.UID, ADtSec, True);
          end
          else
          begin
            SpeedMult := CrewEnt.GetWorkSpeedMultiplier(CurMod, FBalancing);
            if CrewEnt.IsEVA then
              RepairRateHr := FBalancing.RepairRateEVAPctHr
            else
              RepairRateHr := FBalancing.RepairRateInternalPctHr;

            DeltaPct := RepairRateHr * SpeedMult * DtHours;
            PartsNeedKg := DeltaPct * FBalancing.RepairSparePartsKgPerPct;

            if PartsNeedKg > 0.0 then
            begin
              PartsUsedKg := FStation.ConsumeStationSpareParts(PartsNeedKg);
              if PartsNeedKg > 1e-9 then
                DeltaPct := DeltaPct * (PartsUsedKg / PartsNeedKg);
            end;

            if DeltaPct > 0.0 then
            begin
              TgtMod.ApplyRepair(DeltaPct);
              CrewEnt.StatePtr^.TaskProgressPct := 100.0 - TgtMod.State.IntegrityPct;
              if not TgtMod.NeedsRepair then
              begin
                EmitAlert(
                  asInfo,
                  Format('INFO: Repair completed on module %s.', [ModuleTypeToCode(TgtMod.ModuleType)]),
                  TgtMod.UID
                );
                CrewEnt.AssignIdle;
              end;
            end;
          end;
        end;

      ctResearch:
        begin
          TgtMod := FStation.FindModuleByUID(CrewEnt.TargetModuleUID);
          if (TgtMod = nil) or (not TgtMod.EffectivePowerOnline) then
          begin
            CrewEnt.AssignIdle;
          end
          else if CrewEnt.CurrentModuleUID <> TgtMod.UID then
          begin
            AdvanceCrewTowardModule(CrewEnt, TgtMod.UID, ADtSec, True);
          end
          else if (TgtMod.ModuleType = mtSciLab) and (FSciLabPauseRemSec > 0.0) then
          begin
            // Microgravity disturbance after debris avoidance burn pauses SCILAB temporarily
            TgtMod.SetResearchRunning(False);
          end
          else
          begin
            ResActive := False;
            for J := 0 to FResearchCount - 1 do
            begin
              if FResearch[J].IsActive and (not FResearch[J].IsCompleted) and
                 (FResearch[J].RequiredModuleType = TgtMod.ModuleType) then
              begin
                ResActive := True;
                ProjManned[J] := True;
                SpeedMult := CrewEnt.GetWorkSpeedMultiplier(CurMod, FBalancing);
                if TgtMod.ModuleType = mtSciLab then
                  RatePctDay := FBalancing.SciLabMannedPctDay
                else
                  RatePctDay := FBalancing.BioLabMannedPctDay;

                DeltaPct := RatePctDay * SpeedMult * DayFrac;
                AdvanceResearchProject(J, DeltaPct, TgtMod.UID);
                CrewEnt.StatePtr^.TaskProgressPct := FResearch[J].ProgressPct;
                Break;
              end;
            end;

            TgtMod.SetResearchRunning(ResActive);
            if not ResActive then
              CrewEnt.AssignIdle;
          end;
        end;
    else
      // ctIdle
    end;

    CrewEnt.UpdateStamina(ADtSec, CurMod, ASolarStormActive, FBalancing);
  end;

  // Unmanned automated research progression for online labs with active contracts
  for J := 0 to FResearchCount - 1 do
  begin
    if (not FResearch[J].IsActive) or FResearch[J].IsCompleted or ProjManned[J] then
      Continue;

    LabMod := FStation.FindModuleByType(FResearch[J].RequiredModuleType);
    if (LabMod = nil) or (not LabMod.EffectivePowerOnline) then
      Continue;
    if (LabMod.ModuleType = mtSciLab) and (FSciLabPauseRemSec > 0.0) then
      Continue;

    LabHasCrew := False;
    for I := 0 to FStation.CrewCount - 1 do
      if (FStation.Crew[I].TaskType = ctResearch) and
         (FStation.Crew[I].CurrentModuleUID = LabMod.UID) and
         (not FStation.Crew[I].InTransit) then
      begin
        LabHasCrew := True;
        Break;
      end;

    if not LabHasCrew then
    begin
      LabMod.SetResearchRunning(True);
      if LabMod.ModuleType = mtSciLab then
        RatePctDay := FBalancing.SciLabUnmannedPctDay
      else
        RatePctDay := FBalancing.BioLabUnmannedPctDay;
      AdvanceResearchProject(J, RatePctDay * DayFrac, LabMod.UID);
    end;
  end;
end;

procedure TWorldManager.UpdateCargoLogistics(ADtSec: Double);
var
  TriggeredDelay: Boolean;
begin
  if FCargoDelayPending then
    Exit;

  // Evaluate H-1 cargo delay roll once before arrival
  TriggeredDelay := FDirector.EvaluateCargoDelayCheck(
    FSimElapsedSec,
    FNextCargoArrivalSec,
    FScenarioType,
    FEventConfig
  );
  if TriggeredDelay then
  begin
    FCargoDelayPending := True;
    Exit;
  end;

  // Dock resupply automatically when scheduled arrival time is reached
  if FSimElapsedSec >= FNextCargoArrivalSec then
  begin
    FStation.ApplyCargoManifest(FPendingCargoManifest);
    EmitAlert(
      asInfo,
      Format('INFO: Cargo resupply docked! Delivered %.0f kg O2, %.0f L H2O, %.0f kg fuel, %.0f kg spares.',
        [FPendingCargoManifest.O2Kg, FPendingCargoManifest.WaterL,
         FPendingCargoManifest.HydrazineKg, FPendingCargoManifest.SparePartsKg]),
      2
    );
    ScheduleNextRegularCargo;
  end;
end;

procedure TWorldManager.UpdateSafetyAndScore(
  ADtSec: Double;
  const APwrRes: TPowerStepResult;
  const AThermRes: TThermalStepResult;
  const AEclssRes: TLifeSupportStepResult;
  const AOrbRes: TOrbitalStepResult;
  const AEvtRes: TEventStepResult
);
var
  IsSafeTick: Boolean;
  ScoreDelta: Double;
begin
  FTotalTrackedSec := FTotalTrackedSec + ADtSec;

  IsSafeTick := (not APwrRes.IsBlackout) and
                (not APwrRes.IsBrownout) and
                (not AThermRes.CoolantCritical) and
                (AThermRes.MaxModuleTempC <= FBalancing.CabinTempNominalMaxC) and
                (AEclssRes.AvgPressureKpa >= FBalancing.HypoxiaWarningPressureKpa) and
                (AEclssRes.MaxCO2Ppm < FBalancing.CO2PenaltyPpm) and
                (not AOrbRes.AltitudeCritical);

  if IsSafeTick then
  begin
    FSafeTimeSec := FSafeTimeSec + ADtSec;
    ScoreDelta := SAFE_SCORE_REGEN_PTS_HR * (ADtSec * INV_SECONDS_PER_HOUR);
  end
  else
  begin
    ScoreDelta := -(UNSAFE_SCORE_DECAY_PTS_HR * (ADtSec * INV_SECONDS_PER_HOUR));
  end;

  if AEvtRes.SafetyPenaltyPoints > 0.0 then
    ScoreDelta := ScoreDelta - AEvtRes.SafetyPenaltyPoints;

  if APwrRes.ShedModuleCount > 0 then
    ScoreDelta := ScoreDelta - (SHED_SCORE_PENALTY_HR * APwrRes.ShedModuleCount * (ADtSec * INV_SECONDS_PER_HOUR));

  AdjustScore(ScoreDelta);
end;

procedure TWorldManager.EvaluateMissionOutcome;
var
  CompletedCount: Integer;
  SafetyPct: Double;
  I: Integer;
begin
  if not (FMissionState in [msRunning, msEndless]) then
    Exit;

  // Survival failure conditions apply in BOTH standard contract and Endless mode
  if FECLSS.LastResult.FatalLifeSupportTriggered or FECLSS.LastResult.AllHabitableDecompressed then
  begin
    FMissionState := msGameOverDecompression;
    FIsPaused := True;
    EmitAlert(asCritical, 'CRITICAL: Mission failed — catastrophic cabin decompression / life support loss.', 0);
    Exit;
  end;

  if FEPS.LastResult.FatalBlackoutTriggered then
  begin
    FMissionState := msGameOverBlackout;
    FIsPaused := True;
    EmitAlert(asCritical, 'CRITICAL: Mission failed — prolonged total station blackout.', 0);
    Exit;
  end;

  if FATCS.LastResult.FatalThermalTriggered then
  begin
    FMissionState := msGameOverLifeSupport;
    FIsPaused := True;
    EmitAlert(asCritical, 'CRITICAL: Mission failed — fatal cabin thermal exposure.', 0);
    Exit;
  end;

  if FGNC.LastResult.DeorbitTriggered then
  begin
    FMissionState := msGameOverDeorbit;
    FIsPaused := True;
    EmitAlert(asCritical, 'CRITICAL: Mission failed — orbital decay reached critical deorbit altitude.', 0);
    Exit;
  end;

  // Victory check only applies during the primary 30-day contract
  if (FMissionState = msRunning) and (FSimDay > FBalancing.ContractDurationDays) then
  begin
    CompletedCount := 0;
    for I := 0 to FResearchCount - 1 do
      if FResearch[I].IsCompleted then
        Inc(CompletedCount);

    if FTotalTrackedSec > 0.0 then
      SafetyPct := (FSafeTimeSec / FTotalTrackedSec) * 100.0
    else
      SafetyPct := 100.0;

    if (CompletedCount >= FBalancing.TargetExperimentsWin) and
       (SafetyPct >= FBalancing.MinSafetyIndexWin) then
    begin
      FMissionState := msVictory;
      FIsPaused := True;
      EmitAlert(
        asSystem,
        Format('SYSTEM: 30-day contract VICTORY! %d/%d experiments complete, %.1f%% safety index.',
          [CompletedCount, FBalancing.TargetExperimentsWin, SafetyPct]),
        1
      );
    end
    else
    begin
      FMissionState := msGameOverDeorbit;
      FIsPaused := True;
      EmitAlert(
        asCritical,
        Format('CRITICAL: Contract failed at Day %d (%d/%d experiments, %.1f%% safety index).',
          [FSimDay - 1, CompletedCount, FBalancing.TargetExperimentsWin, SafetyPct]),
        1
      );
    end;
  end;
end;

procedure TWorldManager.RecordTelemetryIfDue(
  ADtSec: Double;
  const APwrRes: TPowerStepResult;
  const AThermRes: TThermalStepResult;
  const AEclssRes: TLifeSupportStepResult;
  var ASnap: TSimSnapshot
);
var
  Sample: TTelemetrySampleRec;
begin
  FTelemetryAccumSec := FTelemetryAccumSec + ADtSec;
  if FTelemetryAccumSec < TELEMETRY_SAMPLE_STEP_SEC then
    Exit;

  FTelemetryAccumSec := FTelemetryAccumSec - TELEMETRY_SAMPLE_STEP_SEC;
  Sample.SimElapsedSec := FSimElapsedSec;
  Sample.PowerGenKw    := Single(APwrRes.TotalPowerGenKw);
  Sample.PowerLoadKw   := Single(APwrRes.TotalPowerLoadKw);
  Sample.MaxTempC      := Single(AThermRes.MaxModuleTempC);
  Sample.AvgO2Pct      := Single(AEclssRes.AvgO2PartialKpa);
  PushTelemetrySample(ASnap, Sample);
end;

procedure TWorldManager.StepSimulation(ADtSec: Double; var ASnap: TSimSnapshot);
var
  PwrRes: TPowerStepResult;
  ThermRes: TThermalStepResult;
  EclssRes: TLifeSupportStepResult;
  OrbRes: TOrbitalStepResult;
  EvtRes: TEventStepResult;
  StormActive, ValidDt: Boolean;
begin
  ValidDt := (not IsNan(ADtSec)) and (not IsInfinite(ADtSec)) and (ADtSec > 0.0);

  if (not FIsPaused) and ValidDt and
     (FMissionState in [msRunning, msEndless]) then
  begin
    FSimElapsedSec := FSimElapsedSec + ADtSec;
    FSimDay := Max(1, Trunc(FSimElapsedSec * INV_SECONDS_PER_DAY) + 1);

    StormActive := FDirector.IsSolarStormActive;

    // 1. Orbital GNC & sunlit/eclipse phase
    FGNC.Step(FStation, ADtSec, FBalancing, OrbRes);

    // 2. Electrical Power Subsystem (EPS)
    FEPS.Step(
      FStation,
      ADtSec,
      OrbRes.OrbitPhase,
      StormActive,
      FAutoShedPriority,
      FBalancing,
      PwrRes
    );

    // 3. Active Thermal Control Subsystem (ATCS)
    FATCS.Step(FStation, ADtSec, OrbRes.OrbitPhase, FBalancing, ThermRes);

    // 4. Life Support Subsystem (ECLSS)
    FECLSS.Step(FStation, ADtSec, FBalancing, EclssRes);

    // 5. Crew tasks, repairs, research & transit
    ProcessCrewTasksAndTransit(ADtSec, StormActive);

    // 6. Cargo resupply logistics
    UpdateCargoLogistics(ADtSec);

    // 7. Crisis & anomaly event director
    FDirector.Step(
      FStation,
      ADtSec,
      FSimElapsedSec,
      FSimDay,
      FScenarioType,
      FEventConfig,
      EvtRes
    );

    // 8. Evaluate module alert flags, safety index, score & mission outcome
    UpdateSafetyAndScore(ADtSec, PwrRes, ThermRes, EclssRes, OrbRes, EvtRes);
    EvaluateMissionOutcome;
  end;

  BuildSnapshot(ASnap);
  if (not FIsPaused) and ValidDt then
    RecordTelemetryIfDue(ADtSec, FEPS.LastResult, FATCS.LastResult, FECLSS.LastResult, ASnap);
end;

procedure TWorldManager.BuildSnapshot(out ASnap: TSimSnapshot);
var
  I, DaySec, CompCount, FirstAlertUID: Integer;
  HasWarn, HasCrit: Boolean;
  AlertMsg: string[96];
  PwrRes: TPowerStepResult;
  ThermRes: TThermalStepResult;
  EclssRes: TLifeSupportStepResult;
  OrbRes: TOrbitalStepResult;
begin
  InitEmptySnapshot(ASnap);

  ASnap.SimElapsedSec := FSimElapsedSec;
  ASnap.SimDay := FSimDay;
  DaySec := Trunc(FSimElapsedSec) mod 86400;
  if DaySec < 0 then
    DaySec := 0;
  ASnap.SimHour := DaySec div 3600;
  ASnap.SimMinute := (DaySec mod 3600) div 60;

  ASnap.TimeScale := FTimeScale;
  ASnap.IsPaused := FIsPaused;
  ASnap.MissionState := FMissionState;
  ASnap.ScenarioType := FScenarioType;
  ASnap.AutoShedPriority := FAutoShedPriority;

  ASnap.NextCargoArrivalSec := FNextCargoArrivalSec;
  ASnap.CargoDelayPending := FCargoDelayPending;

  OrbRes := FGNC.LastResult;
  ASnap.OrbitAngleDeg := FGNC.OrbitAngleDeg;
  ASnap.OrbitPhase := OrbRes.OrbitPhase;
  ASnap.PhaseRemainingSec := OrbRes.PhaseRemainingSec;
  ASnap.AltitudeKm := FGNC.AltitudeKm;
  ASnap.VelocityKms := OrbRes.VelocityKms;
  ASnap.OrbitDecayRateMDay := OrbRes.OrbitDecayRateMDay;
  ASnap.IsThrusterFiring := OrbRes.IsThrusterFiring;

  PwrRes := FEPS.LastResult;
  ASnap.TotalPowerGenKw := PwrRes.TotalPowerGenKw;
  ASnap.TotalPowerLoadKw := PwrRes.TotalPowerLoadKw;
  ASnap.NetPowerKw := PwrRes.NetPowerKw;
  ASnap.TotalBatteryChargeKwh := PwrRes.TotalBatteryChargeKwh;
  ASnap.TotalBatteryMaxKwh := PwrRes.TotalBatteryMaxKwh;
  ASnap.BatterySocPct := PwrRes.BatterySocPct;

  ThermRes := FATCS.LastResult;
  ASnap.TotalHeatGenKwt := ThermRes.TotalHeatGenKwt;
  ASnap.TotalHeatRejectKwt := ThermRes.TotalHeatRejectKwt;
  ASnap.MaxModuleTempC := ThermRes.MaxModuleTempC;
  ASnap.AvgCabinTempC := ThermRes.AvgCabinTempC;

  EclssRes := FECLSS.LastResult;
  ASnap.AvgPressureKpa := EclssRes.AvgPressureKpa;
  ASnap.AvgO2PartialKpa := EclssRes.AvgO2PartialKpa;
  ASnap.AvgCO2Ppm := EclssRes.AvgCO2Ppm;

  FStation.ExportToSnapshot(ASnap);
  FDirector.ExportToSnapshot(ASnap);

  // Evaluate per-module alerts and find highest-severity target module for HUD button
  HasWarn := False;
  HasCrit := False;
  FirstAlertUID := 0;
  AlertMsg := '';

  for I := 0 to FStation.ModuleCount - 1 do
  begin
    FStation.Modules[I].EvaluateAlertStatus(FBalancing);
    FStation.Modules[I].ExportState(ASnap.Modules[I]);

    if ASnap.Modules[I].HasCritical then
    begin
      HasCrit := True;
      HasWarn := True;
      if FirstAlertUID = 0 then
      begin
        FirstAlertUID := ASnap.Modules[I].UID;
        AlertMsg := ShortString(Format('CRITICAL ALERT: %s requires immediate action',
          [ModuleTypeToCode(ASnap.Modules[I].ModuleType)]));
      end;
    end
    else if ASnap.Modules[I].HasWarning then
    begin
      HasWarn := True;
      if (FirstAlertUID = 0) and (AlertMsg = '') then
      begin
        FirstAlertUID := ASnap.Modules[I].UID;
        AlertMsg := ShortString(Format('WARNING: %s operating outside nominal range',
          [ModuleTypeToCode(ASnap.Modules[I].ModuleType)]));
      end;
    end;
  end;

  if OrbRes.AltitudeCritical or FDirector.IsDebrisWarningActive then
  begin
    HasCrit := True;
    HasWarn := True;
    if AlertMsg = '' then
      AlertMsg := 'CRITICAL ALERT: Orbital / conjunction hazard active';
  end
  else if OrbRes.AltitudeWarning or FDirector.IsSolarStormActive or FCargoDelayPending then
  begin
    HasWarn := True;
    if AlertMsg = '' then
      AlertMsg := 'WARNING: Active operational advisory';
  end;

  ASnap.HasAnyWarning := HasWarn;
  ASnap.HasAnyCritical := HasCrit;
  ASnap.AlertModuleUID := FirstAlertUID;
  ASnap.ActiveAlertText := AlertMsg;

  if FTotalTrackedSec > 0.0 then
    ASnap.SafetyIndexPct := SafeClampD((FSafeTimeSec / FTotalTrackedSec) * 100.0, 0.0, 100.0, 100.0)
  else
    ASnap.SafetyIndexPct := 100.0;

  ASnap.MissionScore := FPerformanceScore;

  CompCount := 0;
  ASnap.ResearchCount := FResearchCount;
  for I := 0 to FResearchCount - 1 do
  begin
    ASnap.Research[I] := FResearch[I];
    if FResearch[I].IsCompleted then
      Inc(CompCount);
  end;
  ASnap.CompletedExperiments := CompCount;
end;

procedure TWorldManager.DoSetTimeScale(AScale: Integer);
begin
  if AScale <= TIME_SCALE_PAUSE then
  begin
    FTimeScale := TIME_SCALE_PAUSE;
    FIsPaused := True;
  end
  else
  begin
    case AScale of
      TIME_SCALE_1X,
      TIME_SCALE_5X,
      TIME_SCALE_20X,
      TIME_SCALE_60X: FTimeScale := AScale;
    else
      FTimeScale := TIME_SCALE_1X;
    end;
    FIsPaused := False;
  end;
end;

procedure TWorldManager.DoToggleModulePower(AModuleUID: Integer; AEnabled: Boolean);
var
  ModEnt: TModuleEntity;
begin
  ModEnt := FStation.FindModuleByUID(AModuleUID);
  if ModEnt = nil then
    Exit;

  ModEnt.SetPowerEnabled(AEnabled);
  if not AEnabled then
    ModEnt.SetResearchRunning(False);

  EmitAlert(
    asInfo,
    Format('INFO: %s power %s.', [ModuleTypeToCode(ModEnt.ModuleType), BoolToStr(AEnabled, 'ONLINE', 'OFFLINE')]),
    ModEnt.UID
  );
end;

procedure TWorldManager.DoSetBulkheadState(ABulkheadID: Integer; AIsOpen: Boolean);
begin
  if FStation.SetBulkheadOpen(ABulkheadID, AIsOpen) then
    EmitAlert(
      asInfo,
      Format('INFO: Bulkhead #%d %s.', [ABulkheadID, BoolToStr(AIsOpen, 'OPENED', 'SEALED')]),
      0
    );
end;

procedure TWorldManager.DoSetCoolantPump(AModuleUID: Integer; AThrottle: Double);
var
  ModEnt: TModuleEntity;
begin
  ModEnt := FStation.FindModuleByUID(AModuleUID);
  if ModEnt <> nil then
    ModEnt.SetPumpThrottle(AThrottle, FBalancing);
end;

procedure TWorldManager.DoSetSolarAngle(AModuleUID: Integer; AAngleDeg: Single);
var
  ModEnt: TModuleEntity;
begin
  ModEnt := FStation.FindModuleByUID(AModuleUID);
  if ModEnt <> nil then
  begin
    ModEnt.SetSolarAutoTrack(False);
    ModEnt.SetSolarAngle(AAngleDeg);
  end;
end;

procedure TWorldManager.DoToggleSolarAutoTrack(AModuleUID: Integer; AAutoTrack: Boolean);
var
  ModEnt: TModuleEntity;
begin
  ModEnt := FStation.FindModuleByUID(AModuleUID);
  if ModEnt <> nil then
    ModEnt.SetSolarAutoTrack(AAutoTrack);
end;

procedure TWorldManager.DoToggleFoldModule(AModuleUID: Integer; AFolded: Boolean);
var
  ModEnt: TModuleEntity;
begin
  ModEnt := FStation.FindModuleByUID(AModuleUID);
  if (ModEnt <> nil) and ModEnt.CanFold then
  begin
    ModEnt.SetFolded(AFolded);
    EmitAlert(
      asInfo,
      Format('INFO: %s arrays/radiators %s.',
        [ModuleTypeToCode(ModEnt.ModuleType), BoolToStr(AFolded, 'FOLDED', 'DEPLOYED')]),
      ModEnt.UID
    );
  end;
end;

procedure TWorldManager.DoAssignCrewRepair(ACrewID, ATargetModuleUID: Integer);
var
  CrewEnt: TCrewEntity;
  TgtMod: TModuleEntity;
  UseEVA: Boolean;
begin
  TgtMod := FStation.FindModuleByUID(ATargetModuleUID);
  if (TgtMod = nil) or (not TgtMod.NeedsRepair) then
    Exit;

  UseEVA := TgtMod.EVARepairOnly or (not TgtMod.IsPressurized);
  if UseEVA and FDirector.IsSolarStormActive then
  begin
    EmitAlert(asWarning, 'WARNING: EVA repair blocked during active Solar Radiation Storm!', TgtMod.UID);
    Exit;
  end;

  if ACrewID > 0 then
    CrewEnt := FStation.FindCrewByID(ACrewID)
  else
    CrewEnt := FStation.FindBestCrewForRepair(
      ATargetModuleUID,
      UseEVA,
      FDirector.IsSolarStormActive,
      FBalancing
    );

  if CrewEnt <> nil then
  begin
    CrewEnt.AssignRepair(ATargetModuleUID, UseEVA);
    EmitAlert(
      asInfo,
      Format('INFO: Crew #%d assigned to %s repair on %s.',
        [CrewEnt.StatePtr^.CrewID, BoolToStr(UseEVA, 'EVA', 'internal'), ModuleTypeToCode(TgtMod.ModuleType)]),
      TgtMod.UID
    );
  end;
end;

procedure TWorldManager.DoAssignCrewResearch(ACrewID, AProjectID: Integer);
var
  ProjIdx: Integer;
  LabMod: TModuleEntity;
  CrewEnt: TCrewEntity;
begin
  for ProjIdx := 0 to FResearchCount - 1 do
    if FResearch[ProjIdx].ProjectID = AProjectID then
    begin
      if FResearch[ProjIdx].IsCompleted then
        Exit;

      LabMod := FStation.FindModuleByType(FResearch[ProjIdx].RequiredModuleType);
      if (LabMod = nil) or (not LabMod.EffectivePowerOnline) then
      begin
        EmitAlert(
          asWarning,
          Format('WARNING: Required %s module is missing or offline for %s.',
            [ModuleTypeToCode(FResearch[ProjIdx].RequiredModuleType), string(FResearch[ProjIdx].ProjectCode)]),
          0
        );
        Exit;
      end;

      FResearch[ProjIdx].IsActive := True;
      if ACrewID > 0 then
        CrewEnt := FStation.FindCrewByID(ACrewID)
      else
        CrewEnt := FStation.FindBestCrewForResearch(LabMod.UID);

      if CrewEnt <> nil then
      begin
        CrewEnt.AssignResearch(LabMod.UID);
        EmitAlert(
          asInfo,
          Format('INFO: Crew #%d assigned to experiment %s in %s.',
            [CrewEnt.StatePtr^.CrewID, string(FResearch[ProjIdx].ProjectCode), ModuleTypeToCode(LabMod.ModuleType)]),
          LabMod.UID
        );
      end;
      Exit;
    end;
end;

procedure TWorldManager.DoShelterAllCrew;
var
  ShelterUID, I: Integer;
begin
  ShelterUID := FStation.FindRadiationShelterUID;
  if ShelterUID <= 0 then
    Exit;

  for I := 0 to FStation.CrewCount - 1 do
    FStation.Crew[I].AssignShelter(ShelterUID);

  EmitAlert(asInfo, 'INFO: All crew ordered to radiation shelter.', ShelterUID);
end;

procedure TWorldManager.DoSetAutoShedPriority(APriority: TAutoShedPriority);
begin
  FAutoShedPriority := APriority;
end;

procedure TWorldManager.DoExecuteReboost(ATargetAltKm: Double);
begin
  if FGNC.StartReboost(FStation, ATargetAltKm, FBalancing) then
  begin
    AdjustScore(-REBOOST_SCORE_PENALTY);
    EmitAlert(asInfo, Format('INFO: Thruster reboost burn initiated toward %.1f km.', [FGNC.TargetAltitudeKm]), 1);
  end
  else
    EmitAlert(asWarning, 'WARNING: Reboost unavailable (check thrusters online and hydrazine fuel).', 1);
end;

procedure TWorldManager.DoExecuteDebrisAvoidance;
var
  BonusKm: Double;
begin
  // Guard against farming score/altitude when no conjunction warning is active
  if not FDirector.IsDebrisWarningActive then
  begin
    EmitAlert(asWarning, 'WARNING: No active debris conjunction warning to avoid.', 1);
    Exit;
  end;

  if FGNC.ExecuteDebrisAvoidance(FStation, FBalancing, BonusKm) then
  begin
    FDirector.ClearDebrisWarningAfterAvoidance;
    AdjustScore(DEBRIS_AVOID_SCORE_BONUS);
    FSciLabPauseRemSec := Max(FSciLabPauseRemSec, FBalancing.DebrisBurnPauseHours * SECONDS_PER_HOUR);
    EmitAlert(
      asInfo,
      Format('INFO: Debris avoidance maneuver completed (+%.2f km altitude; SCILAB paused %.1fh).',
        [BonusKm, FBalancing.DebrisBurnPauseHours]),
      1
    );
  end
  else
    EmitAlert(asWarning, 'WARNING: Debris avoidance burn failed — insufficient hydrazine or thrusters offline.', 1);
end;

procedure TWorldManager.DoConfirmCargoResupply;
begin
  if (not FCargoDelayPending) and (FSimElapsedSec >= FNextCargoArrivalSec) then
  begin
    FStation.ApplyCargoManifest(FPendingCargoManifest);
    EmitAlert(asInfo, 'INFO: Cargo resupply manifest transferred to station stores.', 2);
    ScheduleNextRegularCargo;
  end;
end;

procedure TWorldManager.DoResolveCargoDelay(AEmergencyLaunch: Boolean);
var
  DelayDays, Span: Integer;
begin
  if not FCargoDelayPending then
    Exit;

  FDirector.ClearCargoDelayEvent;
  if AEmergencyLaunch then
  begin
    AdjustScore(-Double(FBalancing.CargoEmergencyScorePenalty));
    ScheduleDelayedCargo(
      FBalancing.CargoEmergencyDelayDays,
      FBalancing.CargoEmergencyCapacityKg
    );
    EmitAlert(
      asWarning,
      Format('WARNING: Emergency launch ordered (+%d day arrival, %.0f kg payload, -%d score).',
        [FBalancing.CargoEmergencyDelayDays, FNextCargoCapacityKg,
         FBalancing.CargoEmergencyScorePenalty]),
      2
    );
  end
  else
  begin
    Span := Max(0, FBalancing.CargoRescheduleMaxDays - FBalancing.CargoRescheduleMinDays);
    DelayDays := FBalancing.CargoRescheduleMinDays + Random(Span + 1);
    ScheduleDelayedCargo(DelayDays, FBalancing.CargoStandardCapacityKg);
    EmitAlert(
      asInfo,
      Format('INFO: Cargo resupply rescheduled (+%d days, full %.0f kg standard manifest).',
        [DelayDays, FNextCargoCapacityKg]),
      2
    );
  end;
end;

procedure TWorldManager.DoInstallModule(AModuleTypeOrd, AGridX, AGridY: Integer);
var
  MT: TModuleType;
  CostKg: Double;
  AddedMod: TModuleEntity;
begin
  // Disallow invalid ordinals and manual CORE duplication
  if (AModuleTypeOrd <= Ord(mtCore)) or (AModuleTypeOrd > Ord(High(TModuleType))) then
    Exit;

  MT := TModuleType(AModuleTypeOrd);
  if not FStation.CanInstallModule(MT, AGridX, AGridY, FModuleCatalog) then
  begin
    EmitAlert(
      asWarning,
      Format('WARNING: Cannot install %s at (%d, %d) — invalid slot or module cap reached.',
        [ModuleTypeToCode(MT), AGridX, AGridY]),
      0
    );
    Exit;
  end;

  CostKg := Max(0.0, FModuleCatalog[MT].BuildSparePartsKg);
  if (CostKg > 0.0) and (FStation.GetTotalSparePartsKg < CostKg) then
  begin
    EmitAlert(
      asWarning,
      Format('WARNING: Insufficient spare parts to install %s (requires %.0f kg).',
        [ModuleTypeToCode(MT), CostKg]),
      0
    );
    Exit;
  end;

  if CostKg > 0.0 then
    FStation.ConsumeStationSpareParts(CostKg);

  AddedMod := FStation.AddModule(MT, AGridX, AGridY, FModuleCatalog, FBalancing);
  if AddedMod <> nil then
    EmitAlert(
      asSystem,
      Format('SYSTEM: Module %s installed at grid (%d, %d) (-%.0f kg spares).',
        [ModuleTypeToCode(MT), AGridX, AGridY, CostKg]),
      AddedMod.UID
    )
  else if CostKg > 0.0 then
    FStation.DistributeSpareParts(CostKg);
end;

procedure TWorldManager.DoStartResearchProject(AProjectID: Integer);
var
  I: Integer;
  LabMod: TModuleEntity;
  CrewEnt: TCrewEntity;
begin
  for I := 0 to FResearchCount - 1 do
    if FResearch[I].ProjectID = AProjectID then
    begin
      if FResearch[I].IsCompleted then
        Exit;

      LabMod := FStation.FindModuleByType(FResearch[I].RequiredModuleType);
      if (LabMod = nil) or (not LabMod.EffectivePowerOnline) then
      begin
        EmitAlert(
          asWarning,
          Format('WARNING: Cannot start %s — requires online %s module.',
            [string(FResearch[I].ProjectCode), ModuleTypeToCode(FResearch[I].RequiredModuleType)]),
          0
        );
        Exit;
      end;

      FResearch[I].IsActive := True;
      CrewEnt := FStation.FindBestCrewForResearch(LabMod.UID);
      if CrewEnt <> nil then
        CrewEnt.AssignResearch(LabMod.UID);

      EmitAlert(
        asInfo,
        Format('INFO: Research project %s (%s) activated.',
          [string(FResearch[I].ProjectCode), string(FResearch[I].Title)]),
        LabMod.UID
      );
      Exit;
    end;
end;

procedure TWorldManager.DoEnableEndlessMode;
begin
  // Only allow transitioning into Endless mode after earning contract victory
  if FMissionState <> msVictory then
    Exit;

  FMissionState := msEndless;
  FIsPaused := False;
  if FTimeScale = TIME_SCALE_PAUSE then
    FTimeScale := TIME_SCALE_1X;
  EmitAlert(asSystem, 'SYSTEM: Endless orbital operations mode enabled.', 1);
end;

procedure TWorldManager.ExecuteCommand(const ACmd: TSimCommand);
begin
  case ACmd.CmdType of
    cmdSetTimeScale:           DoSetTimeScale(ACmd.IntParam1);
    cmdToggleModulePower:      DoToggleModulePower(ACmd.TargetUID, ACmd.BoolParam);
    cmdSetBulkheadState:       DoSetBulkheadState(ACmd.TargetUID, ACmd.BoolParam);
    cmdSetCoolantPump:         DoSetCoolantPump(ACmd.TargetUID, ACmd.FloatParam);
    cmdSetSolarAngle:          DoSetSolarAngle(ACmd.TargetUID, Single(ACmd.FloatParam));
    cmdToggleSolarAutoTrack:   DoToggleSolarAutoTrack(ACmd.TargetUID, ACmd.BoolParam);
    cmdToggleFoldModule:       DoToggleFoldModule(ACmd.TargetUID, ACmd.BoolParam);
    cmdAssignCrewRepair:       DoAssignCrewRepair(ACmd.TargetUID, ACmd.IntParam1);
    cmdAssignCrewResearch:     DoAssignCrewResearch(ACmd.TargetUID, ACmd.IntParam1);
    cmdShelterAllCrew:         DoShelterAllCrew;
    cmdSetAutoShedPriority:    DoSetAutoShedPriority(TAutoShedPriority(ACmd.IntParam1));
    cmdExecuteReboost:         DoExecuteReboost(ACmd.FloatParam);
    cmdExecuteDebrisAvoidance: DoExecuteDebrisAvoidance;
    cmdConfirmCargoResupply:   DoConfirmCargoResupply;
    cmdResolveCargoDelay:      DoResolveCargoDelay(ACmd.BoolParam);
    cmdInstallModule:          DoInstallModule(ACmd.IntParam2, ACmd.IntParam1, Round(ACmd.FloatParam));
    cmdStartResearchProject:   DoStartResearchProject(ACmd.TargetUID);
    cmdEnableEndlessMode:      DoEnableEndlessMode;
  end;
end;

end.
