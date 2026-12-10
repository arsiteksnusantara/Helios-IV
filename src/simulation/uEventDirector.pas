unit uEventDirector;

{$mode objfpc}{$H+}

interface

uses
  SysUtils,
  Math,
  uConstants,
  uTypes,
  uSimSnapshot,
  uModuleEntity,
  uCrewEntity,
  uStationModel;

type
  // Callback invoked when an event triggers, escalates, impacts, or clears
  TEventDirectorNotifyProc = procedure(
    ASeverity: TAlertSeverity;
    const AMessage: string;
    ATargetModuleUID: Integer
  ) of object;

  { TEventStepResult
    Zero-allocation per-tick summary returned by TEventDirector.Step. }
  TEventStepResult = record
    SolarStormActive: Boolean;
    SolarStormIncoming: Boolean;
    TelemetryNoiseActive: Boolean;
    DebrisWarningActive: Boolean;
    CargoDelayTriggered: Boolean;
    AnyCriticalTriggered: Boolean;
    AnyWarningTriggered: Boolean;
    SafetyPenaltyPoints: Double;
    TriggeredEventCount: Integer;
  end;

  { TEventDirector
    Probabilistic crisis & anomaly director for HELIOS-IV (Blueprint Section 9).
    Enforces per-scenario grace periods, global/per-event cooldowns, capped
    weekly escalation & anti-drought protection, anti-soft-lock EVA guarding
    during solar storms, and orbit-scenario multipliers with zero per-tick
    heap allocations. }
  TEventDirector = class
  private
    FActiveEvents: array[0..MAX_ACTIVE_EVENTS - 1] of TActiveEventRec;
    FActiveEventCount: Integer;

    FEventCooldowns: array[TEventType] of Double;
    FGlobalCooldownSec: Double;
    FDroughtElapsedSec: Double;
    FEvalAccumulatorSec: Double;
    FLastCargoCheckArrivalSec: Double;
    FNextEventUID: Integer;

    FOnNotify: TEventDirectorNotifyProc;
    FLastResult: TEventStepResult;

    procedure EmitNotice(
      ASeverity: TAlertSeverity;
      const AMessage: string;
      ATargetModuleUID: Integer = 0
    ); inline;

    function SafeClampD(AVal, AMin, AMax, ADefault: Double): Double; inline;
    function RandRange(AMin, AMax: Double): Double; inline;
    function HasActiveEventOfType(AEventType: TEventType): Boolean;
    function FindActiveEventIndex(AEventType: TEventType): Integer;
    function AddActiveEvent(
      AEventType: TEventType;
      ASeverity: Integer;
      ATargetModuleUID: Integer;
      ALeadTimeSec, ADurationSec, ACollisionRiskPct: Double
    ): Integer;
    procedure RemoveActiveEventAt(AIndex: Integer);

    function PickRandomModuleByFilter(
      AStation: TStationModel;
      AOnlyPressurized: Boolean;
      AExcludeLeaking: Boolean;
      AMatchTypeA, AMatchTypeB: TModuleType;
      AUseTypeFilter: Boolean
    ): TModuleEntity;

    function TriggerSolarStorm(
      const AConfig: TEventDirectorConfig;
      var AStepRes: TEventStepResult
    ): Boolean;
    function TriggerMicrometeoroid(
      AStation: TStationModel;
      const AConfig: TEventDirectorConfig;
      var AStepRes: TEventStepResult
    ): Boolean;
    function TriggerMicroLeak(
      AStation: TStationModel;
      const AConfig: TEventDirectorConfig;
      var AStepRes: TEventStepResult
    ): Boolean;
    function TriggerSpaceDebris(
      const AConfig: TEventDirectorConfig;
      var AStepRes: TEventStepResult
    ): Boolean;
    procedure ResolveSpaceDebrisImpact(
      AStation: TStationModel;
      ACollisionRiskPct: Double;
      var AStepRes: TEventStepResult
    );

    procedure EvaluateScheduledEvents(
      AStation: TStationModel;
      ASimDay: Integer;
      AScenario: TOrbitScenarioType;
      const AConfig: TEventDirectorConfig;
      var AStepRes: TEventStepResult
    );
  public
    constructor Create;

    // Resets all active events, cooldowns, and accumulators for a new mission.
    procedure Reset;

    // Restores persisted director state from SQLite save data (NaN-safe).
    procedure LoadFromState(
      const ASnap: TSimSnapshot;
      ADroughtElapsedSec, AGlobalCooldownSec: Double;
      const ACooldowns: array of Double
    );

    // Exports active event table and storm/noise flags into ASnap.
    procedure ExportToSnapshot(var ASnap: TSimSnapshot);

    // Copies per-event cooldowns for SQLite persistence.
    procedure ExportCooldowns(out ACooldowns: array of Double);

    // Evaluates H-1 cargo resupply delay roll once per scheduled shipment.
    function EvaluateCargoDelayCheck(
      ASimElapsedSec, ANextCargoArrivalSec: Double;
      AScenario: TOrbitScenarioType;
      const AConfig: TEventDirectorConfig
    ): Boolean;

    // Clears an active space debris conjunction after successful avoidance burn.
    function ClearDebrisWarningAfterAvoidance: Boolean;

    // Clears an active cargo delay event after player selects reschedule/emergency.
    function ClearCargoDelayEvent: Boolean;

    // Returns True if a solar radiation storm is currently active (post lead-time).
    function IsSolarStormActive: Boolean;

    // Returns True if a solar radiation storm is incoming or active.
    function IsSolarStormActiveOrIncoming: Boolean;

    // Returns True if an unresolved space debris conjunction warning is active.
    function IsDebrisWarningActive: Boolean;

    // Executes one fixed-timestep event director pass (1 tick = ADtSec).
    procedure Step(
      AStation: TStationModel;
      ADtSec: Double;
      ASimElapsedSec: Double;
      ASimDay: Integer;
      AScenario: TOrbitScenarioType;
      const AConfig: TEventDirectorConfig;
      out AResult: TEventStepResult
    );

    property ActiveEventCount: Integer read FActiveEventCount;
    property GlobalCooldownSec: Double read FGlobalCooldownSec write FGlobalCooldownSec;
    property DroughtElapsedSec: Double read FDroughtElapsedSec write FDroughtElapsedSec;
    property OnNotify: TEventDirectorNotifyProc read FOnNotify write FOnNotify;
    property LastResult: TEventStepResult read FLastResult;
  end;

implementation

const
  INV_SECONDS_PER_HOUR          = 1.0 / SECONDS_PER_HOUR;
  INV_SECONDS_PER_DAY           = 1.0 / SECONDS_PER_DAY;

  // Synchronized with events_config.json v2
  STORM_LEAD_TIME_SEC           = 45.0 * SECONDS_PER_MINUTE;
  STORM_DUR_MIN_SEC             = 3.0 * SECONDS_PER_HOUR;
  STORM_DUR_MAX_SEC             = 8.0 * SECONDS_PER_HOUR;
  STORM_SAFETY_PENALTY_PTS_HR   = 15.0;

  MICROMET_DRAG_PROB_PER_M2     = 0.0002;
  LEAK_LOW_INTEG_THRESHOLD_PCT  = 80.0;
  LEAK_LOW_INTEG_BONUS_PROB     = 0.03;

  DEBRIS_LEAD_MIN_SEC           = 45.0 * SECONDS_PER_MINUTE;
  DEBRIS_LEAD_MAX_SEC           = 90.0 * SECONDS_PER_MINUTE;
  DEBRIS_RISK_MIN_PCT           = 25.0;
  DEBRIS_RISK_MAX_PCT           = 45.0;
  DEBRIS_CREW_INJURY_STAMINA    = 50.0;

  CARGO_DELAY_LEAD_SEC          = 24.0 * SECONDS_PER_HOUR;

{ TEventDirector }

constructor TEventDirector.Create;
begin
  inherited Create;
  FOnNotify := nil;
  Reset;
end;

function TEventDirector.SafeClampD(AVal, AMin, AMax, ADefault: Double): Double;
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

procedure TEventDirector.Reset;
begin
  FillChar(FActiveEvents, SizeOf(FActiveEvents), 0);
  FActiveEventCount := 0;
  FillChar(FEventCooldowns, SizeOf(FEventCooldowns), 0);
  FGlobalCooldownSec := 0.0;
  FDroughtElapsedSec := 0.0;
  FEvalAccumulatorSec := 0.0;
  FLastCargoCheckArrivalSec := -1.0;
  FNextEventUID := 1;
  FillChar(FLastResult, SizeOf(FLastResult), 0);
end;

procedure TEventDirector.LoadFromState(
  const ASnap: TSimSnapshot;
  ADroughtElapsedSec, AGlobalCooldownSec: Double;
  const ACooldowns: array of Double
);
var
  I, MaxUID, OutIdx: Integer;
  ET: TEventType;
  Ev: TActiveEventRec;
begin
  Reset;
  FDroughtElapsedSec := SafeClampD(ADroughtElapsedSec, 0.0, 1e9, 0.0);
  FGlobalCooldownSec := SafeClampD(AGlobalCooldownSec, 0.0, 1e7, 0.0);

  for ET := Low(TEventType) to High(TEventType) do
    if Ord(ET) <= High(ACooldowns) then
      FEventCooldowns[ET] := SafeClampD(ACooldowns[Ord(ET)], 0.0, 1e7, 0.0);

  MaxUID := 0;
  OutIdx := 0;
  for I := 0 to Min(ASnap.ActiveEventCount, MAX_ACTIVE_EVENTS) - 1 do
  begin
    Ev := ASnap.ActiveEvents[I];
    if (not Ev.IsActive) or
       (Ord(Ev.EventType) < Ord(Low(TEventType))) or
       (Ord(Ev.EventType) > Ord(High(TEventType))) then
      Continue;

    Ev.LeadTimeRemSec   := SafeClampD(Ev.LeadTimeRemSec, 0.0, 1e6, 0.0);
    Ev.DurationRemSec   := SafeClampD(Ev.DurationRemSec, 0.0, 1e6, 0.0);
    Ev.CollisionRiskPct := SafeClampD(Ev.CollisionRiskPct, 0.0, 100.0, 0.0);
    if Ev.EventUID <= 0 then
      Ev.EventUID := MaxUID + 1;
    if Ev.EventUID > MaxUID then
      MaxUID := Ev.EventUID;

    FActiveEvents[OutIdx] := Ev;
    Inc(OutIdx);
  end;

  FActiveEventCount := OutIdx;
  FNextEventUID := MaxUID + 1;
end;

procedure TEventDirector.ExportToSnapshot(var ASnap: TSimSnapshot);
begin
  ASnap.ActiveEventCount := FActiveEventCount;
  if FActiveEventCount > 0 then
    Move(FActiveEvents[0], ASnap.ActiveEvents[0], SizeUInt(FActiveEventCount) * SizeOf(TActiveEventRec));

  ASnap.TelemetryNoiseActive := IsSolarStormActive;
end;

procedure TEventDirector.ExportCooldowns(out ACooldowns: array of Double);
var
  ET: TEventType;
begin
  for ET := Low(TEventType) to High(TEventType) do
    if Ord(ET) <= High(ACooldowns) then
      ACooldowns[Ord(ET)] := FEventCooldowns[ET];
end;

procedure TEventDirector.EmitNotice(
  ASeverity: TAlertSeverity;
  const AMessage: string;
  ATargetModuleUID: Integer
);
begin
  if Assigned(FOnNotify) then
    FOnNotify(ASeverity, AMessage, ATargetModuleUID);
end;

function TEventDirector.RandRange(AMin, AMax: Double): Double;
begin
  Result := AMin + (Random * (AMax - AMin));
end;

function TEventDirector.HasActiveEventOfType(AEventType: TEventType): Boolean;
begin
  Result := FindActiveEventIndex(AEventType) >= 0;
end;

function TEventDirector.FindActiveEventIndex(AEventType: TEventType): Integer;
var
  I: Integer;
begin
  for I := 0 to FActiveEventCount - 1 do
    if FActiveEvents[I].IsActive and (FActiveEvents[I].EventType = AEventType) then
      Exit(I);
  Result := -1;
end;

function TEventDirector.AddActiveEvent(
  AEventType: TEventType;
  ASeverity: Integer;
  ATargetModuleUID: Integer;
  ALeadTimeSec, ADurationSec, ACollisionRiskPct: Double
): Integer;
var
  Idx: Integer;
begin
  if FActiveEventCount >= MAX_ACTIVE_EVENTS then
    Exit(-1);

  Idx := FActiveEventCount;
  with FActiveEvents[Idx] do
  begin
    EventUID         := FNextEventUID;
    EventType        := AEventType;
    Severity         := EnsureRange(ASeverity, 0, 3);
    TargetModuleUID  := Max(0, ATargetModuleUID);
    LeadTimeRemSec   := SafeClampD(ALeadTimeSec, 0.0, 1e6, 0.0);
    DurationRemSec   := SafeClampD(ADurationSec, 0.0, 1e6, 0.0);
    CollisionRiskPct := SafeClampD(ACollisionRiskPct, 0.0, 100.0, 0.0);
    IsActive         := True;
  end;

  Inc(FNextEventUID);
  Inc(FActiveEventCount);
  Result := Idx;
end;

procedure TEventDirector.RemoveActiveEventAt(AIndex: Integer);
var
  I: Integer;
begin
  if (AIndex < 0) or (AIndex >= FActiveEventCount) then
    Exit;

  for I := AIndex to FActiveEventCount - 2 do
    FActiveEvents[I] := FActiveEvents[I + 1];

  Dec(FActiveEventCount);
  FillChar(FActiveEvents[FActiveEventCount], SizeOf(TActiveEventRec), 0);
end;

function TEventDirector.PickRandomModuleByFilter(
  AStation: TStationModel;
  AOnlyPressurized: Boolean;
  AExcludeLeaking: Boolean;
  AMatchTypeA, AMatchTypeB: TModuleType;
  AUseTypeFilter: Boolean
): TModuleEntity;
var
  Candidates: array[0..MAX_STATION_MODULES - 1] of TModuleEntity;
  CandCount, I: Integer;
  ModEnt: TModuleEntity;
begin
  Result := nil;
  if (AStation = nil) or (AStation.ModuleCount <= 0) then
    Exit;

  CandCount := 0;
  for I := 0 to AStation.ModuleCount - 1 do
  begin
    ModEnt := AStation.Modules[I];
    if AOnlyPressurized and (not ModEnt.IsPressurized) then
      Continue;
    if AExcludeLeaking and ModEnt.State.HasLeak then
      Continue;
    if AUseTypeFilter and (ModEnt.ModuleType <> AMatchTypeA) and (ModEnt.ModuleType <> AMatchTypeB) then
      Continue;

    Candidates[CandCount] := ModEnt;
    Inc(CandCount);
  end;

  if CandCount > 0 then
    Result := Candidates[Random(CandCount)];
end;

function TEventDirector.TriggerSolarStorm(
  const AConfig: TEventDirectorConfig;
  var AStepRes: TEventStepResult
): Boolean;
var
  DurSec: Double;
begin
  Result := False;
  DurSec := RandRange(STORM_DUR_MIN_SEC, STORM_DUR_MAX_SEC);
  if AddActiveEvent(etSolarStorm, 2, 0, STORM_LEAD_TIME_SEC, DurSec, 0.0) >= 0 then
  begin
    FEventCooldowns[etSolarStorm] := AConfig.CooldownDays[etSolarStorm] * SECONDS_PER_DAY;
    AStepRes.AnyWarningTriggered := True;
    Inc(AStepRes.TriggeredEventCount);
    EmitNotice(
      asWarning,
      'WARNING: Solar radiation storm detected! Impact in 45 min. Shelter crew in CORE and consider folding arrays.',
      0
    );
    Result := True;
  end;
end;

function TEventDirector.TriggerMicrometeoroid(
  AStation: TStationModel;
  const AConfig: TEventDirectorConfig;
  var AStepRes: TEventStepResult
): Boolean;
var
  Roll, LossPct: Double;
  TargetMod: TModuleEntity;
  BlockEVA: Boolean;
begin
  Result := False;
  BlockEVA := AConfig.BlockEVAImpactDuringSolarStorm and IsSolarStormActiveOrIncoming;

  // Prevent unsolvable radiator/solar EVA lockouts during an active or incoming solar storm
  if BlockEVA then
    Roll := 0.85
  else
    Roll := Random;

  if Roll < 0.35 then
  begin
    // Profile 1 (35%): Radiator impact (ATCS or CORE), -25%..-40% integrity
    TargetMod := PickRandomModuleByFilter(AStation, False, False, mtATCS, mtCore, True);
    if TargetMod <> nil then
    begin
      LossPct := RandRange(25.0, 40.0);
      TargetMod.ApplyDamage(LossPct, 0.0);
      AStepRes.AnyCriticalTriggered := True;
      EmitNotice(
        asCritical,
        Format('CRITICAL: Micrometeoroid struck %s radiator (-%.0f%% integrity). EVA repair required.',
          [ModuleTypeToCode(TargetMod.ModuleType), LossPct]),
        TargetMod.UID
      );
      Result := True;
    end;
  end
  else if Roll < 0.70 then
  begin
    // Profile 2 (35%): Solar array impact (SOLAR or CORE), -15%..-25% efficiency
    TargetMod := PickRandomModuleByFilter(AStation, False, False, mtSolar, mtCore, True);
    if TargetMod <> nil then
    begin
      LossPct := RandRange(15.0, 25.0);
      TargetMod.ApplyDamage(0.0, LossPct);
      AStepRes.AnyWarningTriggered := True;
      EmitNotice(
        asWarning,
        Format('WARNING: Micrometeoroid damaged %s solar array (-%.0f%% cell efficiency). EVA repair needed.',
          [ModuleTypeToCode(TargetMod.ModuleType), LossPct]),
        TargetMod.UID
      );
      Result := True;
    end;
  end
  else
  begin
    // Profile 3 (30%): Pressurized hull impact, -20%..-35% integrity, 60% moderate leak chance
    TargetMod := PickRandomModuleByFilter(AStation, True, False, mtCore, mtCore, False);
    if TargetMod <> nil then
    begin
      LossPct := RandRange(20.0, 35.0);
      TargetMod.ApplyDamage(LossPct, 0.0);

      if Random < 0.60 then
      begin
        TargetMod.TriggerLeak(lsModerate, True);
        AStepRes.AnyCriticalTriggered := True;
        EmitNotice(
          asCritical,
          Format('CRITICAL: Micrometeoroid breached %s hull (-%.0f%% integrity) causing a MODERATE cabin leak!',
            [ModuleTypeToCode(TargetMod.ModuleType), LossPct]),
          TargetMod.UID
        );
      end
      else
      begin
        AStepRes.AnyWarningTriggered := True;
        EmitNotice(
          asWarning,
          Format('WARNING: Micrometeoroid struck %s hull (-%.0f%% integrity). No pressure breach detected.',
            [ModuleTypeToCode(TargetMod.ModuleType), LossPct]),
          TargetMod.UID
        );
      end;
      Result := True;
    end;
  end;

  if Result then
  begin
    FEventCooldowns[etMicrometeoroid] := AConfig.CooldownDays[etMicrometeoroid] * SECONDS_PER_DAY;
    Inc(AStepRes.TriggeredEventCount);
  end;
end;

function TEventDirector.TriggerMicroLeak(
  AStation: TStationModel;
  const AConfig: TEventDirectorConfig;
  var AStepRes: TEventStepResult
): Boolean;
var
  TargetMod: TModuleEntity;
  Sev: TLeakSeverity;
begin
  Result := False;
  TargetMod := PickRandomModuleByFilter(AStation, True, True, mtCore, mtCore, False);
  if TargetMod = nil then
    Exit;

  // Blueprint 9.3C: 75% Minor, 25% Moderate
  if Random < 0.75 then
    Sev := lsMinor
  else
    Sev := lsModerate;

  // Minor leak remains silent until pressure drops 1.5 kPa; Moderate alerts immediately
  TargetMod.TriggerLeak(Sev, Sev = lsModerate);
  FEventCooldowns[etMicroLeak] := AConfig.CooldownDays[etMicroLeak] * SECONDS_PER_DAY;
  Inc(AStepRes.TriggeredEventCount);

  if Sev = lsModerate then
  begin
    AStepRes.AnyCriticalTriggered := True;
    EmitNotice(
      asCritical,
      Format('CRITICAL: Moderate hull pressure leak detected in %s! Isolate bulkheads and dispatch crew.',
        [ModuleTypeToCode(TargetMod.ModuleType)]),
      TargetMod.UID
    );
  end
  else
  begin
    AStepRes.AnyWarningTriggered := True;
    EmitNotice(
      asWarning,
      Format('WARNING: Minor pressure anomaly developing in %s. Monitor cabin telemetry.',
        [ModuleTypeToCode(TargetMod.ModuleType)]),
      TargetMod.UID
    );
  end;

  Result := True;
end;

function TEventDirector.TriggerSpaceDebris(
  const AConfig: TEventDirectorConfig;
  var AStepRes: TEventStepResult
): Boolean;
var
  LeadSec, RiskPct: Double;
begin
  Result := False;
  LeadSec := RandRange(DEBRIS_LEAD_MIN_SEC, DEBRIS_LEAD_MAX_SEC);
  RiskPct := RandRange(DEBRIS_RISK_MIN_PCT, DEBRIS_RISK_MAX_PCT);

  if AddActiveEvent(etSpaceDebris, 2, 0, LeadSec, 0.0, RiskPct) >= 0 then
  begin
    FEventCooldowns[etSpaceDebris] := AConfig.CooldownDays[etSpaceDebris] * SECONDS_PER_DAY;
    AStepRes.AnyCriticalTriggered := True;
    Inc(AStepRes.TriggeredEventCount);
    EmitNotice(
      asCritical,
      Format('CRITICAL: Space debris conjunction in %.0f min (%.0f%% impact risk)! Execute avoidance maneuver.',
        [LeadSec / 60.0, RiskPct]),
      0
    );
    Result := True;
  end;
end;

procedure TEventDirector.ResolveSpaceDebrisImpact(
  AStation: TStationModel;
  ACollisionRiskPct: Double;
  var AStepRes: TEventStepResult
);
var
  TargetMod: TModuleEntity;
  LossPct, SafeRisk: Double;
  I: Integer;
begin
  SafeRisk := SafeClampD(ACollisionRiskPct, 0.0, 100.0, DEBRIS_RISK_MIN_PCT);
  if (Random * 100.0) >= SafeRisk then
  begin
    EmitNotice(
      asInfo,
      'INFO: Orbital debris passed clear of HELIOS-IV without contact.',
      0
    );
    Exit;
  end;

  // Synchronized with events_config.json v2 (-55..-80% integrity, severe leak, power cut, -50% crew stamina)
  TargetMod := PickRandomModuleByFilter(AStation, False, False, mtCore, mtCore, False);
  if TargetMod = nil then
    Exit;

  LossPct := RandRange(55.0, 80.0);
  TargetMod.ApplyDamage(LossPct, LossPct * 0.5);
  TargetMod.SetPowerEnabled(False);

  if TargetMod.IsPressurized then
    TargetMod.TriggerLeak(lsSevere, True);

  // Injure any crew currently inside the struck module
  for I := 0 to AStation.CrewCount - 1 do
    if (not AStation.Crew[I].IsActivelyOutsideEVA) and
       (AStation.Crew[I].CurrentModuleUID = TargetMod.UID) then
      AStation.Crew[I].ApplyInjury(DEBRIS_CREW_INJURY_STAMINA);

  AStepRes.AnyCriticalTriggered := True;
  EmitNotice(
    asCritical,
    Format('CRITICAL: SPACE DEBRIS IMPACT on %s (-%.0f%% integrity, power lost, severe breach)!',
      [ModuleTypeToCode(TargetMod.ModuleType), LossPct]),
    TargetMod.UID
  );
end;

procedure TEventDirector.EvaluateScheduledEvents(
  AStation: TStationModel;
  ASimDay: Integer;
  AScenario: TOrbitScenarioType;
  const AConfig: TEventDirectorConfig;
  var AStepRes: TEventStepResult
);
var
  ScenCfg: TOrbitScenarioConfig;
  MaxConc, WeekIdx, LowIntegMods, I, StartSlot, Slot: Integer;
  ChecksPerDay, EscalationMult, MaxEscMult, DroughtDays, DroughtBonus, MaxDroughtBonus: Double;
  DailyProb, StepProb: Double;
  Triggered: Boolean;
begin
  ScenCfg := AConfig.Scenarios[AScenario];
  MaxConc := ScenCfg.MaxConcurrentEvents;
  if MaxConc <= 0 then
    MaxConc := AConfig.MaxConcurrentEvents;

  if (FActiveEventCount >= MaxConc) or (FGlobalCooldownSec > 0.0) then
    Exit;

  // Divide daily probability evenly across evaluations/day (default: 4 checks every 6h)
  ChecksPerDay := 24.0 / Max(1.0, AConfig.EvaluationIntervalHours);

  // Capped weekly escalation (+15% relative per week starting Week 2, capped for Endless mode)
  WeekIdx := Max(0, (ASimDay - 1) div 7);
  MaxEscMult := Max(1.0, AConfig.MaxEscalationMultiplier);
  EscalationMult := Min(MaxEscMult, 1.0 + (WeekIdx * (AConfig.WeeklyEscalationRelPct * 0.01)));

  // Capped drought protection (+2% daily prob per day past threshold)
  DroughtDays := FDroughtElapsedSec * INV_SECONDS_PER_DAY;
  MaxDroughtBonus := Max(0.0, AConfig.DroughtMaxBonusPct * 0.01);
  if DroughtDays >= AConfig.DroughtThresholdDays then
    DroughtBonus := Min(
      MaxDroughtBonus,
      (DroughtDays - AConfig.DroughtThresholdDays + 1.0) * (AConfig.DroughtBonusPctPerDay * 0.01)
    )
  else
    DroughtBonus := 0.0;

  // Randomize evaluation order to eliminate positional bias toward earlier event types
  StartSlot := Random(4);
  Triggered := False;

  for I := 0 to 3 do
  begin
    if Triggered then
      Break;

    Slot := (StartSlot + I) and 3;
    case Slot of
      0: // Solar Radiation Storm
        if (FEventCooldowns[etSolarStorm] <= 0.0) and
           (not HasActiveEventOfType(etSolarStorm)) then
        begin
          DailyProb := (AConfig.BaseDailyProb[etSolarStorm] + DroughtBonus) *
                       ScenCfg.EventMultipliers[etSolarStorm] * EscalationMult;
          StepProb := Min(0.85, DailyProb / ChecksPerDay);
          if Random < StepProb then
            Triggered := TriggerSolarStorm(AConfig, AStepRes);
        end;

      1: // Micrometeoroid Impact (scales with station aerodynamic drag area)
        if FEventCooldowns[etMicrometeoroid] <= 0.0 then
        begin
          DailyProb := (AConfig.BaseDailyProb[etMicrometeoroid] +
                        (AStation.GetTotalDragAreaM2 * MICROMET_DRAG_PROB_PER_M2) +
                        DroughtBonus) *
                       ScenCfg.EventMultipliers[etMicrometeoroid] * EscalationMult;
          StepProb := Min(0.85, DailyProb / ChecksPerDay);
          if Random < StepProb then
            Triggered := TriggerMicrometeoroid(AStation, AConfig, AStepRes);
        end;

      2: // Micro-Hull Leak (bonus +3% per pressurized module below 80% integrity)
        if FEventCooldowns[etMicroLeak] <= 0.0 then
        begin
          LowIntegMods := 0;
          for Slot := 0 to AStation.ModuleCount - 1 do
            if AStation.Modules[Slot].IsPressurized and
               (AStation.Modules[Slot].State.IntegrityPct < LEAK_LOW_INTEG_THRESHOLD_PCT) then
              Inc(LowIntegMods);

          DailyProb := (AConfig.BaseDailyProb[etMicroLeak] +
                        (LowIntegMods * LEAK_LOW_INTEG_BONUS_PROB) +
                        DroughtBonus) *
                       ScenCfg.EventMultipliers[etMicroLeak] * EscalationMult;
          StepProb := Min(0.85, DailyProb / ChecksPerDay);
          if Random < StepProb then
            Triggered := TriggerMicroLeak(AStation, AConfig, AStepRes);
        end;

      3: // Space Debris Conjunction
        if (FEventCooldowns[etSpaceDebris] <= 0.0) and
           (not HasActiveEventOfType(etSpaceDebris)) then
        begin
          DailyProb := (AConfig.BaseDailyProb[etSpaceDebris] + DroughtBonus) *
                       ScenCfg.EventMultipliers[etSpaceDebris] * EscalationMult;
          StepProb := Min(0.85, DailyProb / ChecksPerDay);
          if Random < StepProb then
            Triggered := TriggerSpaceDebris(AConfig, AStepRes);
        end;
    end;
  end;

  if Triggered then
  begin
    FDroughtElapsedSec := 0.0;
    FGlobalCooldownSec := ScenCfg.GlobalCooldownHours * SECONDS_PER_HOUR;
  end;
end;

function TEventDirector.EvaluateCargoDelayCheck(
  ASimElapsedSec, ANextCargoArrivalSec: Double;
  AScenario: TOrbitScenarioType;
  const AConfig: TEventDirectorConfig
): Boolean;
var
  TimeToCargoSec, TriggerProb: Double;
  ScenCfg: TOrbitScenarioConfig;
begin
  Result := False;
  if HasActiveEventOfType(etCargoDelay) or (FEventCooldowns[etCargoDelay] > 0.0) then
    Exit;

  // Evaluate once per scheduled shipment at H-1 (24 sim-hours before arrival)
  TimeToCargoSec := ANextCargoArrivalSec - ASimElapsedSec;
  if (TimeToCargoSec > CARGO_DELAY_LEAD_SEC) or (TimeToCargoSec <= 0.0) then
    Exit;

  if Abs(ANextCargoArrivalSec - FLastCargoCheckArrivalSec) < 60.0 then
    Exit;

  FLastCargoCheckArrivalSec := ANextCargoArrivalSec;

  ScenCfg := AConfig.Scenarios[AScenario];
  TriggerProb := Min(0.85, AConfig.BaseDailyProb[etCargoDelay] * ScenCfg.EventMultipliers[etCargoDelay]);

  if Random < TriggerProb then
  begin
    if AddActiveEvent(etCargoDelay, 1, 0, 0.0, 0.0, 0.0) >= 0 then
    begin
      FEventCooldowns[etCargoDelay] := AConfig.CooldownDays[etCargoDelay] * SECONDS_PER_DAY;
      EmitNotice(
        asWarning,
        'WARNING: Launch range weather hold! Resupply cargo delayed. Confirm reschedule or request emergency launch.',
        0
      );
      Result := True;
    end;
  end;
end;

function TEventDirector.ClearDebrisWarningAfterAvoidance: Boolean;
var
  Idx: Integer;
begin
  Idx := FindActiveEventIndex(etSpaceDebris);
  if Idx < 0 then
    Exit(False);

  RemoveActiveEventAt(Idx);
  EmitNotice(asInfo, 'INFO: Debris avoidance burn complete. Conjunction risk reduced to 0%.', 0);
  Result := True;
end;

function TEventDirector.ClearCargoDelayEvent: Boolean;
var
  Idx: Integer;
begin
  Idx := FindActiveEventIndex(etCargoDelay);
  if Idx < 0 then
    Exit(False);

  RemoveActiveEventAt(Idx);
  Result := True;
end;

function TEventDirector.IsSolarStormActive: Boolean;
var
  Idx: Integer;
begin
  Idx := FindActiveEventIndex(etSolarStorm);
  Result := (Idx >= 0) and (FActiveEvents[Idx].LeadTimeRemSec <= 0.0);
end;

function TEventDirector.IsSolarStormActiveOrIncoming: Boolean;
begin
  Result := FindActiveEventIndex(etSolarStorm) >= 0;
end;

function TEventDirector.IsDebrisWarningActive: Boolean;
begin
  Result := FindActiveEventIndex(etSpaceDebris) >= 0;
end;

procedure TEventDirector.Step(
  AStation: TStationModel;
  ADtSec: Double;
  ASimElapsedSec: Double;
  ASimDay: Integer;
  AScenario: TOrbitScenarioType;
  const AConfig: TEventDirectorConfig;
  out AResult: TEventStepResult
);
var
  I, GraceDays: Integer;
  ET: TEventType;
  EvalIntervalSec: Double;
  ModEnt: TModuleEntity;
  PrevLead: Double;
begin
  FillChar(AResult, SizeOf(AResult), 0);
  if (AStation = nil) or IsNan(ADtSec) or IsInfinite(ADtSec) or (ADtSec <= 0.0) then
    Exit;

  GraceDays := AConfig.Scenarios[AScenario].GracePeriodDays;
  if GraceDays <= 0 then
    GraceDays := AConfig.GracePeriodDays;

  // 1. Tick down global & per-event cooldowns
  if FGlobalCooldownSec > 0.0 then
    FGlobalCooldownSec := Max(0.0, FGlobalCooldownSec - ADtSec);

  for ET := Low(TEventType) to High(TEventType) do
    if FEventCooldowns[ET] > 0.0 then
      FEventCooldowns[ET] := Max(0.0, FEventCooldowns[ET] - ADtSec);

  // Track quiet drought duration only after scenario grace period
  if (ASimDay > GraceDays) and (FActiveEventCount = 0) then
    FDroughtElapsedSec := FDroughtElapsedSec + ADtSec;

  // 2. Advance active timed events (walk backwards so removals are safe)
  for I := FActiveEventCount - 1 downto 0 do
  begin
    if not FActiveEvents[I].IsActive then
    begin
      RemoveActiveEventAt(I);
      Continue;
    end;

    case FActiveEvents[I].EventType of
      etSolarStorm:
        begin
          if FActiveEvents[I].LeadTimeRemSec > 0.0 then
          begin
            PrevLead := FActiveEvents[I].LeadTimeRemSec;
            FActiveEvents[I].LeadTimeRemSec := Max(0.0, FActiveEvents[I].LeadTimeRemSec - ADtSec);
            if (PrevLead > 0.0) and (FActiveEvents[I].LeadTimeRemSec <= 0.0) then
            begin
              AResult.AnyCriticalTriggered := True;
              EmitNotice(
                asCritical,
                'CRITICAL: Solar radiation storm has reached HELIOS-IV! EVA locked; telemetry noise active.',
                0
              );
            end
            else
              AResult.SolarStormIncoming := True;
          end
          else
          begin
            AResult.SolarStormActive := True;
            AResult.TelemetryNoiseActive := True;
            FActiveEvents[I].DurationRemSec := Max(0.0, FActiveEvents[I].DurationRemSec - ADtSec);
            if FActiveEvents[I].DurationRemSec <= 0.0 then
            begin
              RemoveActiveEventAt(I);
              EmitNotice(asInfo, 'INFO: Solar radiation storm subsided. Radiation levels nominal.', 0);
            end;
          end;
        end;

      etSpaceDebris:
        begin
          AResult.DebrisWarningActive := True;
          FActiveEvents[I].LeadTimeRemSec := Max(0.0, FActiveEvents[I].LeadTimeRemSec - ADtSec);
          if FActiveEvents[I].LeadTimeRemSec <= 0.0 then
          begin
            ResolveSpaceDebrisImpact(AStation, FActiveEvents[I].CollisionRiskPct, AResult);
            RemoveActiveEventAt(I);
          end;
        end;
    else
      // etCargoDelay waits until resolved by player command
    end;
  end;

  // 3. Apply radiation storm safety score penalty for any crew outside CORE shelter or in transit
  if AResult.SolarStormActive then
  begin
    for I := 0 to AStation.CrewCount - 1 do
    begin
      ModEnt := AStation.FindModuleByUID(AStation.Crew[I].CurrentModuleUID);
      if AStation.Crew[I].InTransit or
         AStation.Crew[I].IsActivelyOutsideEVA or
         (ModEnt = nil) or
         (not ModEnt.HasRadiationShelter) then
        AResult.SafetyPenaltyPoints := AResult.SafetyPenaltyPoints +
          (STORM_SAFETY_PENALTY_PTS_HR * (ADtSec * INV_SECONDS_PER_HOUR));
    end;
  end;

  // 4. Periodic probabilistic evaluation (every 6 sim-hours post-grace)
  if ASimDay > GraceDays then
  begin
    EvalIntervalSec := Max(60.0, AConfig.EvaluationIntervalHours * SECONDS_PER_HOUR);
    FEvalAccumulatorSec := FEvalAccumulatorSec + ADtSec;
    if FEvalAccumulatorSec >= EvalIntervalSec then
    begin
      FEvalAccumulatorSec := FEvalAccumulatorSec - EvalIntervalSec;
      EvaluateScheduledEvents(AStation, ASimDay, AScenario, AConfig, AResult);
    end;
  end;

  FLastResult := AResult;
end;

end.
