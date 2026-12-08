unit uSimThread;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  Classes,
  SysUtils,
  SyncObjs,
  Math,
  uConstants,
  uTypes,
  uCommandQueue,
  uSimSnapshot,
  uSaveLoadService,
  uAudioManager,
  uWorldManager;

type
  // Fixed-size log transfer buffer for zero-allocation UI console polling
  TLogBatchBuffer = array[0..MAX_LOG_ENTRIES - 1] of TLogEntryRec;

  { TSimulationThread
    Dedicated Win32 background simulation loop running deterministic fixed-step
    physics (1 tick = 1 sim-sec) decoupled from the 60 FPS LCL main thread.
    Handles command draining, snapshot publishing, telemetry history retention,
    thread-safe log buffering, auto-pause triggers, and autosave scheduling. }
  TSimulationThread = class(TThread)
  private
    FWorld: TWorldManager;
    FCommandQueue: TCommandQueue;
    FSnapshotBuffer: TSnapshotBuffer;
    FAudio: TAudioManager;
    FOwnsWorld: Boolean;

    FWorldLock: TCriticalSection;
    FLogLock: TCriticalSection;
    FWakeEvent: TSimpleEvent;

    // Pre-allocated thread-local buffers (zero per-tick heap allocations)
    FCmdBuffer: TSimCommandBuffer;
    FWorkingSnap: TSimSnapshot;

    // Persistent 90-minute telemetry ring buffer preserved across snapshot builds
    FTelemetrySamples: array[0..MAX_TELEMETRY_SAMPLES - 1] of TTelemetrySampleRec;
    FTelemetryCount: Integer;
    FTelemetryWriteIdx: Integer;
    FTelemetryVersion: Cardinal;

    // Thread-safe circular event log buffer for UI console & SQLite saves
    FLogs: TLogBatchBuffer;
    FLogCount: Integer;
    FLogWriteIdx: Integer;
    FNextLogID: Integer;
    FLogVersion: Cardinal;

    // Timing & scheduling state
    FQpcFreq: Int64;
    FAccumulatorSec: Double;
    FAutoPauseMode: TAutoPauseMode;
    FPendingAutoPause: Boolean;
    FLastPaused: Boolean;
    FLastThrusterFiring: Boolean;

    // Auto-save interval tracking (polled by Main Thread)
    FAutoSaveEnabled: Boolean;
    FAutoSaveIntervalSec: Double;
    FLastAutoSaveSimSec: Double;
    FAutoSaveDue: Boolean;

    // Lightweight profiling counters
    FLastTickTimeUs: Cardinal;
    FTicksExecuted: QWord;

    function FormatSimTimeLabel(ASimElapsedSec: Double): ShortString;
    procedure AppendLogInternal(
      const ATimeLabel: ShortString;
      ASeverity: TAlertSeverity;
      const AMessage: string;
      ATargetModuleUID: Integer
    );
    procedure ClearLogsInternal;
    procedure CopyLogsOrderedInternal(out ADest: TLogBatchBuffer; out ACount: Integer);

    procedure ClearTelemetryInternal;
    procedure PushTelemetryInternal(const ASample: TTelemetrySampleRec);
    procedure CopyTelemetryToSnapshot(var ASnap: TSimSnapshot);
    procedure LoadTelemetryFromSnapshot(const ASnap: TSimSnapshot);

    procedure HandleWorldAlert(
      ASeverity: TAlertSeverity;
      const AMessage: string;
      ATargetModuleUID: Integer
    );
    procedure ProcessQueuedCommands;
    procedure PublishWorkingSnapshot;
    procedure SyncAudioTransitions;
  protected
    procedure Execute; override;
  public
    constructor Create(
      AWorld: TWorldManager;
      ACommandQueue: TCommandQueue;
      ASnapshotBuffer: TSnapshotBuffer;
      AAudio: TAudioManager = nil;
      AOwnsWorld: Boolean = False
    );
    destructor Destroy; override;

    // Starts the simulation loop and wakes it cleanly.
    procedure StartSimulation;

    // Signals termination, wakes the sleep event, and joins without deadlock.
    procedure StopAndWait;

    // Wakes the thread immediately after UI enqueues an urgent command.
    procedure WakeUp; inline;

    // Thread-safe mission lifecycle & persistence operations.
    procedure StartNewMission(AScenario: TOrbitScenarioType);
    procedure LoadSaveGame(const ASave: TSaveGameState);
    procedure CaptureSaveGame(
      ASlotID: Integer;
      const ASlotName: string;
      out ASave: TSaveGameState
    );

    // Runtime configuration updates from UI settings dialog.
    procedure SetAutoPauseMode(AMode: TAutoPauseMode);
    procedure SetAutoSaveConfig(AEnabled: Boolean; AIntervalSimHours: Integer);

    // Polled by Main Thread to execute scheduled autosaves on the UI/DB layer.
    function ConsumeAutoSaveRequest: Boolean;

    // Thread-safe log retrieval for Main Thread console refresh (4 Hz).
    function ReadNewLogs(
      var ALastLogID: Integer;
      out AOutLogs: TLogBatchBuffer;
      out ACount: Integer
    ): Boolean;
    procedure CopyAllLogs(out AOutLogs: TLogBatchBuffer; out ACount: Integer);
    function GetLogVersion: Cardinal;

    property LastTickTimeUs: Cardinal read FLastTickTimeUs;
    property TicksExecuted: QWord read FTicksExecuted;
  end;

implementation

const
  MAX_REAL_DT_SEC     = 0.25; // Clamp frame spike (e.g. window drag/minimize)
  MAX_ACCUMULATOR_SEC = SIM_FIXED_DT_SEC * SIM_MAX_STEPS_PER_FRAME;

{ TSimulationThread }

constructor TSimulationThread.Create(
  AWorld: TWorldManager;
  ACommandQueue: TCommandQueue;
  ASnapshotBuffer: TSnapshotBuffer;
  AAudio: TAudioManager;
  AOwnsWorld: Boolean
);
begin
  inherited Create(True); // Create suspended so state initializes before Execute
  FreeOnTerminate := False;

  FWorld          := AWorld;
  FCommandQueue   := ACommandQueue;
  FSnapshotBuffer := ASnapshotBuffer;
  FAudio          := AAudio;
  FOwnsWorld      := AOwnsWorld;

  FWorldLock := TCriticalSection.Create;
  FLogLock   := TCriticalSection.Create;
  FWakeEvent := TSimpleEvent.Create;

  FillChar(FCmdBuffer, SizeOf(FCmdBuffer), 0);
  InitEmptySnapshot(FWorkingSnap);
  ClearTelemetryInternal;
  ClearLogsInternal;

  if not QueryPerformanceFrequency(FQpcFreq) then
    FQpcFreq := 1000;

  FAccumulatorSec      := 0.0;
  FAutoPauseMode       := apmCritical;
  FPendingAutoPause    := False;
  FLastPaused          := False;
  FLastThrusterFiring  := False;

  FAutoSaveEnabled     := True;
  FAutoSaveIntervalSec := 6.0 * SECONDS_PER_HOUR;
  FLastAutoSaveSimSec  := 0.0;
  FAutoSaveDue         := False;

  FLastTickTimeUs      := 0;
  FTicksExecuted       := 0;

  if FWorld <> nil then
  begin
    FWorld.OnAlert := @HandleWorldAlert;
    FWorld.BuildSnapshot(FWorkingSnap);
    PublishWorkingSnapshot;
    FLastPaused := FWorld.IsPaused;
  end;
end;

destructor TSimulationThread.Destroy;
begin
  StopAndWait;

  if FWorld <> nil then
  begin
    FWorld.OnAlert := nil;
    if FOwnsWorld then
      FWorld.Free;
    FWorld := nil;
  end;

  FWakeEvent.Free;
  FLogLock.Free;
  FWorldLock.Free;
  inherited Destroy;
end;

function TSimulationThread.FormatSimTimeLabel(ASimElapsedSec: Double): ShortString;
var
  DaySec, H, M, S: Integer;
begin
  DaySec := Trunc(ASimElapsedSec) mod 86400;
  if DaySec < 0 then
    DaySec := 0;

  H := DaySec div 3600;
  M := (DaySec mod 3600) div 60;
  S := DaySec mod 60;

  // Branchless fixed-width "[HH:MM:SS]" formatting with zero heap allocation
  SetLength(Result, 10);
  Result[1]  := '[';
  Result[2]  := Char(Ord('0') + (H div 10));
  Result[3]  := Char(Ord('0') + (H mod 10));
  Result[4]  := ':';
  Result[5]  := Char(Ord('0') + (M div 10));
  Result[6]  := Char(Ord('0') + (M mod 10));
  Result[7]  := ':';
  Result[8]  := Char(Ord('0') + (S div 10));
  Result[9]  := Char(Ord('0') + (S mod 10));
  Result[10] := ']';
end;

procedure TSimulationThread.AppendLogInternal(
  const ATimeLabel: ShortString;
  ASeverity: TAlertSeverity;
  const AMessage: string;
  ATargetModuleUID: Integer
);
var
  Entry: TLogEntryRec;
begin
  FLogLock.Acquire;
  try
    Entry.LogID           := FNextLogID;
    Entry.SimTimeLabel    := ATimeLabel;
    Entry.Severity        := ASeverity;
    Entry.MessageText     := ShortString(Copy(AMessage, 1, 160));
    Entry.TargetModuleUID := ATargetModuleUID;

    FLogs[FLogWriteIdx] := Entry;
    Inc(FLogWriteIdx);
    if FLogWriteIdx >= MAX_LOG_ENTRIES then
      FLogWriteIdx := 0;

    if FLogCount < MAX_LOG_ENTRIES then
      Inc(FLogCount);

    Inc(FNextLogID);
    Inc(FLogVersion);
  finally
    FLogLock.Release;
  end;
end;

procedure TSimulationThread.ClearLogsInternal;
begin
  FLogLock.Acquire;
  try
    FillChar(FLogs, SizeOf(FLogs), 0);
    FLogCount    := 0;
    FLogWriteIdx := 0;
    FNextLogID   := 1;
    Inc(FLogVersion);
  finally
    FLogLock.Release;
  end;
end;

procedure TSimulationThread.CopyLogsOrderedInternal(
  out ADest: TLogBatchBuffer;
  out ACount: Integer
);
var
  FirstChunk, SecondChunk: Integer;
begin
  ACount := FLogCount;
  if ACount <= 0 then
    Exit;

  if FLogCount < MAX_LOG_ENTRIES then
  begin
    Move(FLogs[0], ADest[0], SizeUInt(ACount) * SizeOf(TLogEntryRec));
  end
  else
  begin
    FirstChunk := MAX_LOG_ENTRIES - FLogWriteIdx;
    Move(FLogs[FLogWriteIdx], ADest[0], SizeUInt(FirstChunk) * SizeOf(TLogEntryRec));
    SecondChunk := FLogWriteIdx;
    if SecondChunk > 0 then
      Move(FLogs[0], ADest[FirstChunk], SizeUInt(SecondChunk) * SizeOf(TLogEntryRec));
  end;
end;

procedure TSimulationThread.ClearTelemetryInternal;
begin
  FillChar(FTelemetrySamples, SizeOf(FTelemetrySamples), 0);
  FTelemetryCount    := 0;
  FTelemetryWriteIdx := 0;
  Inc(FTelemetryVersion);
end;

procedure TSimulationThread.PushTelemetryInternal(const ASample: TTelemetrySampleRec);
begin
  FTelemetrySamples[FTelemetryWriteIdx] := ASample;
  Inc(FTelemetryWriteIdx);
  if FTelemetryWriteIdx >= MAX_TELEMETRY_SAMPLES then
    FTelemetryWriteIdx := 0;

  if FTelemetryCount < MAX_TELEMETRY_SAMPLES then
    Inc(FTelemetryCount);

  Inc(FTelemetryVersion);
end;

procedure TSimulationThread.CopyTelemetryToSnapshot(var ASnap: TSimSnapshot);
begin
  ASnap.TelemetryCount    := FTelemetryCount;
  ASnap.TelemetryWriteIdx := FTelemetryWriteIdx;
  ASnap.TelemetryVersion  := FTelemetryVersion;
  if FTelemetryCount > 0 then
    Move(
      FTelemetrySamples[0],
      ASnap.TelemetrySamples[0],
      SizeUInt(MAX_TELEMETRY_SAMPLES) * SizeOf(TTelemetrySampleRec)
    );
end;

procedure TSimulationThread.LoadTelemetryFromSnapshot(const ASnap: TSimSnapshot);
var
  I: Integer;
  Sample: TTelemetrySampleRec;
begin
  ClearTelemetryInternal;
  for I := 0 to ASnap.TelemetryCount - 1 do
    if GetTelemetrySampleOrdered(ASnap, I, Sample) then
      PushTelemetryInternal(Sample);
end;

procedure TSimulationThread.HandleWorldAlert(
  ASeverity: TAlertSeverity;
  const AMessage: string;
  ATargetModuleUID: Integer
);
var
  TimeLabel: ShortString;
begin
  if FWorld <> nil then
    TimeLabel := FormatSimTimeLabel(FWorld.SimElapsedSec)
  else
    TimeLabel := '[00:00:00]';

  AppendLogInternal(TimeLabel, ASeverity, AMessage, ATargetModuleUID);

  // Trigger audio cues (TAudioManager handles thread safety & debounce cooldowns)
  if FAudio <> nil then
  begin
    case ASeverity of
      asCritical: FAudio.PlaySFX(acAlarmCritical);
      asWarning:  FAudio.PlaySFX(acAlarmWarning);
    end;
  end;

  // Flag auto-pause to be applied cleanly at the end of the current physics step
  if (FAutoPauseMode = apmCritical) and (ASeverity = asCritical) then
    FPendingAutoPause := True
  else if (FAutoPauseMode = apmWarning) and (ASeverity in [asWarning, asCritical]) then
    FPendingAutoPause := True;
end;

procedure TSimulationThread.ProcessQueuedCommands;
var
  CmdCount, I: Integer;
begin
  if (FCommandQueue = nil) or (FWorld = nil) then
    Exit;

  if not FCommandQueue.DrainTo(FCmdBuffer, CmdCount) then
    Exit;

  for I := 0 to CmdCount - 1 do
  begin
    FWorld.ExecuteCommand(FCmdBuffer[I]);

    // Trigger immediate tactile audio feedback for mechanical commands
    if FAudio <> nil then
    begin
      case FCmdBuffer[I].CmdType of
        cmdSetBulkheadState:
          FAudio.PlaySFX(acAirlockSeal);
        cmdExecuteReboost,
        cmdExecuteDebrisAvoidance:
          FAudio.PlaySFX(acThrusterBurn);
      end;
    end;
  end;
end;

procedure TSimulationThread.PublishWorkingSnapshot;
begin
  CopyTelemetryToSnapshot(FWorkingSnap);
  if FSnapshotBuffer <> nil then
    FSnapshotBuffer.Publish(FWorkingSnap);
end;

procedure TSimulationThread.SyncAudioTransitions;
var
  CurPaused, CurThruster: Boolean;
begin
  if (FAudio = nil) or (FWorld = nil) then
    Exit;

  CurPaused := FWorld.IsPaused;
  if CurPaused <> FLastPaused then
  begin
    FLastPaused := CurPaused;
    FAudio.SetSimulationPaused(CurPaused);
  end;

  CurThruster := FWorkingSnap.IsThrusterFiring;
  if CurThruster and (not FLastThrusterFiring) then
    FAudio.PlaySFX(acThrusterBurn);
  FLastThrusterFiring := CurThruster;
end;

procedure TSimulationThread.Execute;
var
  PrevCounter, CurCounter, TickStart, TickEnd: Int64;
  RealDtSec: Double;
  StepsThisLoop, TimeScale: Integer;
  StateChanged: Boolean;
  PauseCmd: TSimCommand;
begin
  QueryPerformanceCounter(PrevCounter);

  while not Terminated do
  begin
    QueryPerformanceCounter(CurCounter);
    if FQpcFreq > 0 then
      RealDtSec := Double(CurCounter - PrevCounter) / Double(FQpcFreq)
    else
      RealDtSec := 0.016;
    PrevCounter := CurCounter;

    if RealDtSec < 0.0 then
      RealDtSec := 0.0
    else if RealDtSec > MAX_REAL_DT_SEC then
      RealDtSec := MAX_REAL_DT_SEC;

    StateChanged := False;
    QueryPerformanceCounter(TickStart);

    FWorldLock.Acquire;
    try
      if FWorld <> nil then
      begin
        // 1. Drain and apply all pending UI commands under single lock
        if (FCommandQueue <> nil) and (not FCommandQueue.IsEmpty) then
        begin
          ProcessQueuedCommands;
          StateChanged := True;
        end;

        // 2. Step fixed-timestep physics accumulator if unpaused
        if (not FWorld.IsPaused) and (FWorld.TimeScale > TIME_SCALE_PAUSE) then
        begin
          TimeScale := FWorld.TimeScale;
          FAccumulatorSec := FAccumulatorSec + (RealDtSec * TimeScale);
          if FAccumulatorSec > MAX_ACCUMULATOR_SEC then
            FAccumulatorSec := MAX_ACCUMULATOR_SEC;

          StepsThisLoop := 0;
          while (FAccumulatorSec >= SIM_FIXED_DT_SEC) and
                (StepsThisLoop < SIM_MAX_STEPS_PER_FRAME) and
                (not FWorld.IsPaused) and
                (not Terminated) do
          begin
            FWorld.StepSimulation(SIM_FIXED_DT_SEC, FWorkingSnap);

            // Capture any telemetry sample recorded during this tick into persistent ring
            if FWorkingSnap.TelemetryCount > 0 then
              PushTelemetryInternal(FWorkingSnap.TelemetrySamples[0]);

            FAccumulatorSec := FAccumulatorSec - SIM_FIXED_DT_SEC;
            Inc(StepsThisLoop);
            Inc(FTicksExecuted);
            StateChanged := True;

            // Apply deferred auto-pause cleanly at tick boundary
            if FPendingAutoPause then
            begin
              FPendingAutoPause := False;
              FillChar(PauseCmd, SizeOf(PauseCmd), 0);
              PauseCmd.CmdType := cmdSetTimeScale;
              PauseCmd.IntParam1 := TIME_SCALE_PAUSE;
              FWorld.ExecuteCommand(PauseCmd);
              FWorld.BuildSnapshot(FWorkingSnap);
              FAccumulatorSec := 0.0;
              Break;
            end;
          end;

          // Check periodic simulation-time autosave trigger
          if FAutoSaveEnabled and (FAutoSaveIntervalSec > 0.0) and
             ((FWorld.SimElapsedSec - FLastAutoSaveSimSec) >= FAutoSaveIntervalSec) then
          begin
            FLastAutoSaveSimSec := FWorld.SimElapsedSec;
            FAutoSaveDue := True;
          end;
        end
        else
        begin
          // Keep accumulator clean while paused; refresh snapshot if commands changed state
          FAccumulatorSec := 0.0;
          FPendingAutoPause := False;
          if StateChanged then
            FWorld.BuildSnapshot(FWorkingSnap);
        end;

        // 3. Publish updated flat POD snapshot for Main Thread renderer/HUD
        if StateChanged then
        begin
          PublishWorkingSnapshot;
          SyncAudioTransitions;
        end;
      end;
    finally
      FWorldLock.Release;
    end;

    QueryPerformanceCounter(TickEnd);
    if FQpcFreq > 0 then
      FLastTickTimeUs := Cardinal(((TickEnd - TickStart) * 1000000) div FQpcFreq);

    // Yield slice efficiently; wakes early if StopAndWait or WakeUp is signaled
    if not Terminated then
    begin
      FWakeEvent.WaitFor(SIM_THREAD_SLEEP_MS);
      FWakeEvent.ResetEvent;
    end;
  end;
end;

procedure TSimulationThread.StartSimulation;
begin
  if Suspended then
    Start;
  WakeUp;
end;

procedure TSimulationThread.StopAndWait;
begin
  if not Terminated then
    Terminate;

  FWakeEvent.SetEvent;

  if Suspended then
    Start;

  if ThreadID <> 0 then
    WaitFor;
end;

procedure TSimulationThread.WakeUp;
begin
  FWakeEvent.SetEvent;
end;

procedure TSimulationThread.StartNewMission(AScenario: TOrbitScenarioType);
begin
  FWorldLock.Acquire;
  try
    if FCommandQueue <> nil then
      FCommandQueue.Clear;

    ClearTelemetryInternal;
    ClearLogsInternal;
    FAccumulatorSec     := 0.0;
    FPendingAutoPause   := False;
    FLastAutoSaveSimSec := 0.0;
    FAutoSaveDue        := False;

    if FWorld <> nil then
    begin
      FWorld.StartNewMission(AScenario);
      FWorld.BuildSnapshot(FWorkingSnap);
      PublishWorkingSnapshot;
      SyncAudioTransitions;
    end;
  finally
    FWorldLock.Release;
  end;

  WakeUp;
end;

procedure TSimulationThread.LoadSaveGame(const ASave: TSaveGameState);
var
  I, MaxLogID: Integer;
begin
  FWorldLock.Acquire;
  try
    if FCommandQueue <> nil then
      FCommandQueue.Clear;

    FAccumulatorSec   := 0.0;
    FPendingAutoPause := False;
    FAutoSaveDue      := False;

    // Restore persisted telemetry ring buffer
    LoadTelemetryFromSnapshot(ASave.Snapshot);

    // Restore persisted event logs
    FLogLock.Acquire;
    try
      FillChar(FLogs, SizeOf(FLogs), 0);
      FLogCount    := Min(ASave.LogCount, MAX_LOG_ENTRIES);
      FLogWriteIdx := FLogCount mod MAX_LOG_ENTRIES;
      MaxLogID     := 0;

      for I := 0 to FLogCount - 1 do
      begin
        FLogs[I] := ASave.Logs[I];
        if FLogs[I].LogID > MaxLogID then
          MaxLogID := FLogs[I].LogID;
      end;

      FNextLogID := MaxLogID + 1;
      Inc(FLogVersion);
    finally
      FLogLock.Release;
    end;

    if FWorld <> nil then
    begin
      FWorld.LoadSaveGameState(ASave);
      FLastAutoSaveSimSec := FWorld.SimElapsedSec;
      FWorld.BuildSnapshot(FWorkingSnap);
      PublishWorkingSnapshot;
      SyncAudioTransitions;
    end;
  finally
    FWorldLock.Release;
  end;

  WakeUp;
end;

procedure TSimulationThread.CaptureSaveGame(
  ASlotID: Integer;
  const ASlotName: string;
  out ASave: TSaveGameState
);
var
  LogCopy: TLogBatchBuffer;
  LogCnt: Integer;
begin
  InitEmptySaveGameState(ASave);

  FWorldLock.Acquire;
  try
    CopyAllLogs(LogCopy, LogCnt);

    if FWorld <> nil then
    begin
      FWorld.ExportSaveGameState(ASlotID, ASlotName, LogCopy, LogCnt, ASave);
      CopyTelemetryToSnapshot(ASave.Snapshot);
    end;
  finally
    FWorldLock.Release;
  end;
end;

procedure TSimulationThread.SetAutoPauseMode(AMode: TAutoPauseMode);
begin
  FWorldLock.Acquire;
  try
    FAutoPauseMode := AMode;
    if AMode = apmNever then
      FPendingAutoPause := False;
  finally
    FWorldLock.Release;
  end;
end;

procedure TSimulationThread.SetAutoSaveConfig(AEnabled: Boolean; AIntervalSimHours: Integer);
begin
  FWorldLock.Acquire;
  try
    FAutoSaveEnabled := AEnabled;
    if AIntervalSimHours > 0 then
      FAutoSaveIntervalSec := AIntervalSimHours * SECONDS_PER_HOUR
    else
      FAutoSaveIntervalSec := 6.0 * SECONDS_PER_HOUR;
  finally
    FWorldLock.Release;
  end;
end;

function TSimulationThread.ConsumeAutoSaveRequest: Boolean;
begin
  FWorldLock.Acquire;
  try
    Result := FAutoSaveDue;
    FAutoSaveDue := False;
  finally
    FWorldLock.Release;
  end;
end;

function TSimulationThread.ReadNewLogs(
  var ALastLogID: Integer;
  out AOutLogs: TLogBatchBuffer;
  out ACount: Integer
): Boolean;
var
  Ordered: TLogBatchBuffer;
  TotalCount, I: Integer;
begin
  ACount := 0;
  FLogLock.Acquire;
  try
    if FLogCount = 0 then
      Exit(False);

    CopyLogsOrderedInternal(Ordered, TotalCount);
    for I := 0 to TotalCount - 1 do
    begin
      if Ordered[I].LogID > ALastLogID then
      begin
        AOutLogs[ACount] := Ordered[I];
        Inc(ACount);
      end;
    end;

    if ACount > 0 then
      ALastLogID := AOutLogs[ACount - 1].LogID;

    Result := (ACount > 0);
  finally
    FLogLock.Release;
  end;
end;

procedure TSimulationThread.CopyAllLogs(out AOutLogs: TLogBatchBuffer; out ACount: Integer);
begin
  FLogLock.Acquire;
  try
    CopyLogsOrderedInternal(AOutLogs, ACount);
  finally
    FLogLock.Release;
  end;
end;

function TSimulationThread.GetLogVersion: Cardinal;
begin
  FLogLock.Acquire;
  try
    Result := FLogVersion;
  finally
    FLogLock.Release;
  end;
end;

end.

