unit uSimSnapshot;

{$mode objfpc}{$H+}

interface

uses
  SyncObjs,
  uConstants,
  uTypes;

type
  { TSimSnapshot
    Flat, Plain-Old-Data (POD) simulation state transfer block (~10 KB).
    Contains ZERO managed types (no AnsiStrings or dynamic arrays) so it can be
    copied atomically via Move() inside a TCriticalSection with zero heap churn. }
  PSimSnapshot = ^TSimSnapshot;
  TSimSnapshot = record
    // Monotonic synchronization & cache invalidation counters
    Version: Cardinal;
    TopologyVersion: Cardinal;
    TelemetryVersion: Cardinal;

    // Simulation Clock & Time Control
    SimElapsedSec: Double;
    SimDay: Integer;
    SimHour: Integer;
    SimMinute: Integer;
    TimeScale: Integer;
    IsPaused: Boolean;

    // Orbital Mechanics & Propulsion (GNC)
    OrbitAngleDeg: Double;
    OrbitPhase: TOrbitPhase;
    PhaseRemainingSec: Double;
    AltitudeKm: Double;
    VelocityKms: Double;
    OrbitDecayRateMDay: Double;
    IsThrusterFiring: Boolean;

    // Mission Status, Scoring & Logistics
    MissionState: TMissionState;
    ScenarioType: TOrbitScenarioType;
    MissionScore: Integer;
    SafetyIndexPct: Double;
    CompletedExperiments: Integer;
    AutoShedPriority: TAutoShedPriority;
    NextCargoArrivalSec: Double;
    CargoDelayPending: Boolean;

    // Global Power (EPS) Summary
    TotalPowerGenKw: Double;
    TotalPowerLoadKw: Double;
    NetPowerKw: Double;
    TotalBatteryChargeKwh: Double;
    TotalBatteryMaxKwh: Double;
    BatterySocPct: Double;

    // Global Thermal (ATCS) & Atmosphere (ECLSS) Summary
    TotalHeatGenKwt: Double;
    TotalHeatRejectKwt: Double;
    MaxModuleTempC: Double;
    AvgCabinTempC: Double;
    AvgPressureKpa: Double;
    AvgO2PartialKpa: Double;
    AvgCO2Ppm: Double;

    // Global Mass, Drag & Stored Consumables
    TotalMassTon: Double;
    TotalDragAreaM2: Double;
    TotalO2StoredKg: Double;
    TotalWaterStoredL: Double;
    TotalHydrazineStoredKg: Double;
    TotalSparePartsStoredKg: Double;

    // Global Alert & Event Indicators (HUD Warning Button & Visual Noise)
    HasAnyWarning: Boolean;
    HasAnyCritical: Boolean;
    AlertModuleUID: Integer;
    ActiveAlertText: string[96];
    TelemetryNoiseActive: Boolean;

    // Fixed-Capacity Entity Tables
    ModuleCount: Integer;
    Modules: array[0..MAX_STATION_MODULES - 1] of TModuleStateRec;

    BulkheadCount: Integer;
    Bulkheads: array[0..MAX_BULKHEADS - 1] of TBulkheadStateRec;

    CrewCount: Integer;
    Crew: array[0..MAX_CREW_MEMBERS - 1] of TCrewStateRec;

    ResearchCount: Integer;
    Research: array[0..MAX_RESEARCH_PROJECTS - 1] of TResearchProjectRec;

    ActiveEventCount: Integer;
    ActiveEvents: array[0..MAX_ACTIVE_EVENTS - 1] of TActiveEventRec;

    // Telemetry Trend Ring Buffer (90-Minute Orbital History)
    TelemetryCount: Integer;
    TelemetryWriteIdx: Integer;
    TelemetrySamples: array[0..MAX_TELEMETRY_SAMPLES - 1] of TTelemetrySampleRec;
  end;

  { TSnapshotBuffer
    Double-buffered state exchanger between TSimulationThread (single writer)
    and Main Thread UI/Renderer (reader). Eliminates Synchronize() stalls. }
  TSnapshotBuffer = class
  private
    FLock: TCriticalSection;
    FSharedState: TSimSnapshot;
    FVersionCounter: Cardinal;
  public
    constructor Create;
    destructor Destroy; override;

    // Resets the shared buffer to a clean zeroed state.
    procedure Reset;

    // Called by TSimulationThread to publish a completed physics tick.
    procedure Publish(const ASrc: TSimSnapshot);

    // Called by Main Thread; skips copy and returns False if version unchanged.
    function ReadIfChanged(var ADest: TSimSnapshot; var ALastVersion: Cardinal): Boolean;

    // Forces an unconditional snapshot copy into ADest.
    procedure ReadForce(out ADest: TSimSnapshot);

    // Returns the latest published version counter.
    function GetCurrentVersion: Cardinal;
  end;

// =============================================================================
// Fast Snapshot Utility & Lookup Helpers
// =============================================================================
procedure InitEmptySnapshot(out ASnap: TSimSnapshot); inline;
function FindModuleIndexByUID(const ASnap: TSimSnapshot; AUID: Integer): Integer;
function FindBulkheadIndexByID(const ASnap: TSimSnapshot; ABulkheadID: Integer): Integer;
function FindCrewIndexByID(const ASnap: TSimSnapshot; ACrewID: Integer): Integer;
procedure PushTelemetrySample(var ASnap: TSimSnapshot; const ASample: TTelemetrySampleRec);
function GetTelemetrySampleOrdered(
  const ASnap: TSimSnapshot;
  AChronoIndex: Integer;
  out ASample: TTelemetrySampleRec
): Boolean; inline;

implementation

procedure InitEmptySnapshot(out ASnap: TSimSnapshot);
begin
  FillChar(ASnap, SizeOf(TSimSnapshot), 0);
  ASnap.SimDay := 1;
  ASnap.TimeScale := TIME_SCALE_1X;
  ASnap.AltitudeKm := DEF_NOMINAL_ALT_KM;
  ASnap.VelocityKms := DEF_NOMINAL_VEL_KMS;
  ASnap.MissionState := msRunning;
  ASnap.ScenarioType := osNominal;
  ASnap.MissionScore := 900;
  ASnap.SafetyIndexPct := 100.0;
end;

function FindModuleIndexByUID(const ASnap: TSimSnapshot; AUID: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to ASnap.ModuleCount - 1 do
    if ASnap.Modules[I].UID = AUID then
      Exit(I);
  Result := -1;
end;

function FindBulkheadIndexByID(const ASnap: TSimSnapshot; ABulkheadID: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to ASnap.BulkheadCount - 1 do
    if ASnap.Bulkheads[I].BulkheadID = ABulkheadID then
      Exit(I);
  Result := -1;
end;

function FindCrewIndexByID(const ASnap: TSimSnapshot; ACrewID: Integer): Integer;
var
  I: Integer;
begin
  for I := 0 to ASnap.CrewCount - 1 do
    if ASnap.Crew[I].CrewID = ACrewID then
      Exit(I);
  Result := -1;
end;

procedure PushTelemetrySample(var ASnap: TSimSnapshot; const ASample: TTelemetrySampleRec);
begin
  ASnap.TelemetrySamples[ASnap.TelemetryWriteIdx] := ASample;
  Inc(ASnap.TelemetryWriteIdx);
  if ASnap.TelemetryWriteIdx >= MAX_TELEMETRY_SAMPLES then
    ASnap.TelemetryWriteIdx := 0;

  if ASnap.TelemetryCount < MAX_TELEMETRY_SAMPLES then
    Inc(ASnap.TelemetryCount);

  Inc(ASnap.TelemetryVersion);
end;

function GetTelemetrySampleOrdered(
  const ASnap: TSimSnapshot;
  AChronoIndex: Integer;
  out ASample: TTelemetrySampleRec
): Boolean;
var
  RingIdx: Integer;
begin
  if (AChronoIndex < 0) or (AChronoIndex >= ASnap.TelemetryCount) then
    Exit(False);

  if ASnap.TelemetryCount < MAX_TELEMETRY_SAMPLES then
    RingIdx := AChronoIndex
  else
  begin
    RingIdx := ASnap.TelemetryWriteIdx + AChronoIndex;
    if RingIdx >= MAX_TELEMETRY_SAMPLES then
      Dec(RingIdx, MAX_TELEMETRY_SAMPLES);
  end;

  ASample := ASnap.TelemetrySamples[RingIdx];
  Result := True;
end;

{ TSnapshotBuffer }

constructor TSnapshotBuffer.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FVersionCounter := 0;
  InitEmptySnapshot(FSharedState);
end;

destructor TSnapshotBuffer.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

procedure TSnapshotBuffer.Reset;
begin
  FLock.Acquire;
  try
    InitEmptySnapshot(FSharedState);
    Inc(FVersionCounter);
    FSharedState.Version := FVersionCounter;
  finally
    FLock.Release;
  end;
end;

procedure TSnapshotBuffer.Publish(const ASrc: TSimSnapshot);
begin
  FLock.Acquire;
  try
    Move(ASrc, FSharedState, SizeOf(TSimSnapshot));
    Inc(FVersionCounter);
    FSharedState.Version := FVersionCounter;
  finally
    FLock.Release;
  end;
end;

function TSnapshotBuffer.ReadIfChanged(var ADest: TSimSnapshot; var ALastVersion: Cardinal): Boolean;
begin
  FLock.Acquire;
  try
    if FSharedState.Version = ALastVersion then
      Exit(False);

    Move(FSharedState, ADest, SizeOf(TSimSnapshot));
    ALastVersion := FSharedState.Version;
    Result := True;
  finally
    FLock.Release;
  end;
end;

procedure TSnapshotBuffer.ReadForce(out ADest: TSimSnapshot);
begin
  FLock.Acquire;
  try
    Move(FSharedState, ADest, SizeOf(TSimSnapshot));
  finally
    FLock.Release;
  end;
end;

function TSnapshotBuffer.GetCurrentVersion: Cardinal;
begin
  FLock.Acquire;
  try
    Result := FSharedState.Version;
  finally
    FLock.Release;
  end;
end;

end.

