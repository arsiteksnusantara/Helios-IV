unit uCommandQueue;

{$mode objfpc}{$H+}

interface

uses
  Math,
  SyncObjs,
  uConstants,
  uTypes;

type
  // Fixed-size batch buffer for single-lock draining by the simulation thread
  TSimCommandBuffer = array[0..MAX_COMMAND_QUEUE - 1] of TSimCommand;

  { TCommandQueue
    Thread-safe, zero-allocation fixed ring buffer for UI -> Simulation commands.
    Enforces strict command validation/clamping at the queue boundary to prevent
    NaN/Inf physics poisoning, out-of-range exploits, and slider flooding. }
  TCommandQueue = class
  private
    FLock: TCriticalSection;
    FItems: TSimCommandBuffer;
    FHead: Integer;
    FTail: Integer;
    FCount: Integer;
    FDroppedCount: Integer;
    FRejectedCount: Integer;

    function GetCount: Integer;
    function GetIsEmpty: Boolean;
    function GetDroppedCount: Integer;
    function GetRejectedCount: Integer;

    function IsAutoCoalescedCommand(ACmdType: TSimCommandType): Boolean; inline;
    function SanitizeCommand(const AInCmd: TSimCommand; out AOutCmd: TSimCommand): Boolean;
    function PushCoalescedLocked(const ACmd: TSimCommand): Boolean;
    function PushBackLocked(const ACmd: TSimCommand): Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    // Validates and enqueues a command. Continuous commands auto-coalesce.
    // Returns False if invalid or if the ring buffer is full.
    function Enqueue(const ACmd: TSimCommand): Boolean;

    // Convenience helper to build and enqueue a command without boilerplate.
    function EnqueueSimple(
      ACmdType: TSimCommandType;
      ATargetUID: Integer = 0;
      AInt1: Integer = 0;
      AInt2: Integer = 0;
      AFloat: Double = 0.0;
      ABool: Boolean = False
    ): Boolean;

    // Updates an existing queued command with matching CmdType + TargetUID
    // in-place (ideal for slider drags), or enqueues if none exists.
    function EnqueueCoalesced(const ACmd: TSimCommand): Boolean;

    // Pops a single command from the head. Returns False if empty.
    function Dequeue(out ACmd: TSimCommand): Boolean;

    // Drains all queued commands into ABuf under a single lock acquisition.
    // Minimizes lock contention between Main Thread and Simulation Thread.
    function DrainTo(out ABuf: TSimCommandBuffer; out ACount: Integer): Boolean;

    // Discards all pending commands safely.
    procedure Clear;

    property Count: Integer read GetCount;
    property IsEmpty: Boolean read GetIsEmpty;
    property DroppedCount: Integer read GetDroppedCount;
    property RejectedCount: Integer read GetRejectedCount;
  end;

implementation

const
  // Power-of-two bitmask for branchless ring-buffer index wrap-around
  QUEUE_INDEX_MASK = MAX_COMMAND_QUEUE - 1;

{$IF (MAX_COMMAND_QUEUE and (MAX_COMMAND_QUEUE - 1)) <> 0}
  {$FATAL MAX_COMMAND_QUEUE must be a power of two.}
{$ENDIF}

constructor TCommandQueue.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FHead := 0;
  FTail := 0;
  FCount := 0;
  FDroppedCount := 0;
  FRejectedCount := 0;
  FillChar(FItems, SizeOf(FItems), 0);
end;

destructor TCommandQueue.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

function TCommandQueue.GetCount: Integer;
begin
  FLock.Acquire;
  try
    Result := FCount;
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.GetIsEmpty: Boolean;
begin
  FLock.Acquire;
  try
    Result := (FCount = 0);
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.GetDroppedCount: Integer;
begin
  FLock.Acquire;
  try
    Result := FDroppedCount;
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.GetRejectedCount: Integer;
begin
  FLock.Acquire;
  try
    Result := FRejectedCount;
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.IsAutoCoalescedCommand(ACmdType: TSimCommandType): Boolean;
begin
  Result := ACmdType in [
    cmdSetTimeScale,
    cmdSetCoolantPump,
    cmdSetSolarAngle,
    cmdSetAutoShedPriority
  ];
end;

function TCommandQueue.SanitizeCommand(
  const AInCmd: TSimCommand;
  out AOutCmd: TSimCommand
): Boolean;
begin
  AOutCmd := AInCmd;

  // Reject invalid enum ordinals or no-op commands
  if (Ord(AOutCmd.CmdType) <= Ord(cmdNone)) or
     (Ord(AOutCmd.CmdType) > Ord(High(TSimCommandType))) then
    Exit(False);

  // Reject NaN / Inf floating-point payloads before they can poison physics
  if IsNan(AOutCmd.FloatParam) or IsInfinite(AOutCmd.FloatParam) then
    Exit(False);

  case AOutCmd.CmdType of
    cmdSetTimeScale:
      begin
        case AOutCmd.IntParam1 of
          TIME_SCALE_PAUSE,
          TIME_SCALE_1X,
          TIME_SCALE_5X,
          TIME_SCALE_20X,
          TIME_SCALE_60X: ;
        else
          Exit(False);
        end;
      end;

    cmdToggleModulePower,
    cmdSetBulkheadState,
    cmdToggleSolarAutoTrack,
    cmdToggleFoldModule,
    cmdStartResearchProject:
      begin
        if AOutCmd.TargetUID <= 0 then
          Exit(False);
      end;

    cmdSetCoolantPump:
      begin
        if AOutCmd.TargetUID <= 0 then
          Exit(False);
        AOutCmd.FloatParam := EnsureRange(
          AOutCmd.FloatParam,
          DEF_PUMP_THROTTLE_MIN,
          DEF_PUMP_THROTTLE_MAX
        );
      end;

    cmdSetSolarAngle:
      begin
        if AOutCmd.TargetUID <= 0 then
          Exit(False);
        AOutCmd.FloatParam := EnsureRange(AOutCmd.FloatParam, -90.0, 90.0);
      end;

    cmdAssignCrewRepair,
    cmdAssignCrewResearch:
      begin
        if (AOutCmd.TargetUID < 0) or (AOutCmd.IntParam1 <= 0) then
          Exit(False);
      end;

    cmdSetAutoShedPriority:
      begin
        if (AOutCmd.IntParam1 < Ord(Low(TAutoShedPriority))) or
           (AOutCmd.IntParam1 > Ord(High(TAutoShedPriority))) then
          Exit(False);
      end;

    cmdExecuteReboost:
      begin
        AOutCmd.FloatParam := EnsureRange(
          AOutCmd.FloatParam,
          LIMIT_MIN_ALT_KM,
          LIMIT_MAX_ALT_KM
        );
      end;

    cmdInstallModule:
      begin
        // Validate module type ordinal (CORE cannot be manually installed)
        if (AOutCmd.IntParam2 <= Ord(mtCore)) or
           (AOutCmd.IntParam2 > Ord(High(TModuleType))) then
          Exit(False);
        // Validate grid bounds (GridX in IntParam1, GridY in FloatParam or IntParam1/2)
        if (Abs(AOutCmd.IntParam1) > LIMIT_GRID_COORD_ABS) or
           (Abs(Round(AOutCmd.FloatParam)) > LIMIT_GRID_COORD_ABS) then
          Exit(False);
      end;
  end;

  Result := True;
end;

function TCommandQueue.PushBackLocked(const ACmd: TSimCommand): Boolean;
begin
  if FCount >= MAX_COMMAND_QUEUE then
  begin
    Inc(FDroppedCount);
    Exit(False);
  end;

  FItems[FTail] := ACmd;
  FTail := (FTail + 1) and QUEUE_INDEX_MASK;
  Inc(FCount);
  Result := True;
end;

function TCommandQueue.PushCoalescedLocked(const ACmd: TSimCommand): Boolean;
var
  I, Idx: Integer;
begin
  // Search backwards from newest item to coalesce rapid slider/angle updates
  for I := FCount - 1 downto 0 do
  begin
    Idx := (FHead + I) and QUEUE_INDEX_MASK;
    if (FItems[Idx].CmdType = ACmd.CmdType) and
       (FItems[Idx].TargetUID = ACmd.TargetUID) then
    begin
      FItems[Idx] := ACmd;
      Exit(True);
    end;
  end;

  Result := PushBackLocked(ACmd);
end;

function TCommandQueue.Enqueue(const ACmd: TSimCommand): Boolean;
var
  CleanCmd: TSimCommand;
begin
  if not SanitizeCommand(ACmd, CleanCmd) then
  begin
    FLock.Acquire;
    try
      Inc(FRejectedCount);
    finally
      FLock.Release;
    end;
    Exit(False);
  end;

  FLock.Acquire;
  try
    if IsAutoCoalescedCommand(CleanCmd.CmdType) then
      Result := PushCoalescedLocked(CleanCmd)
    else
      Result := PushBackLocked(CleanCmd);
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.EnqueueSimple(
  ACmdType: TSimCommandType;
  ATargetUID: Integer;
  AInt1: Integer;
  AInt2: Integer;
  AFloat: Double;
  ABool: Boolean
): Boolean;
var
  Cmd: TSimCommand;
begin
  Cmd.CmdType := ACmdType;
  Cmd.TargetUID := ATargetUID;
  Cmd.IntParam1 := AInt1;
  Cmd.IntParam2 := AInt2;
  Cmd.FloatParam := AFloat;
  Cmd.BoolParam := ABool;
  Result := Enqueue(Cmd);
end;

function TCommandQueue.EnqueueCoalesced(const ACmd: TSimCommand): Boolean;
var
  CleanCmd: TSimCommand;
begin
  if not SanitizeCommand(ACmd, CleanCmd) then
  begin
    FLock.Acquire;
    try
      Inc(FRejectedCount);
    finally
      FLock.Release;
    end;
    Exit(False);
  end;

  FLock.Acquire;
  try
    Result := PushCoalescedLocked(CleanCmd);
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.Dequeue(out ACmd: TSimCommand): Boolean;
begin
  FLock.Acquire;
  try
    if FCount = 0 then
    begin
      ACmd := Default(TSimCommand);
      Exit(False);
    end;

    ACmd := FItems[FHead];
    FHead := (FHead + 1) and QUEUE_INDEX_MASK;
    Dec(FCount);
    Result := True;
  finally
    FLock.Release;
  end;
end;

function TCommandQueue.DrainTo(out ABuf: TSimCommandBuffer; out ACount: Integer): Boolean;
var
  FirstChunk: Integer;
  SecondChunk: Integer;
begin
  ACount := 0;

  FLock.Acquire;
  try
    if FCount = 0 then
      Exit(False);

    ACount := FCount;
    FirstChunk := MAX_COMMAND_QUEUE - FHead;

    // Bulk copy in 1 or 2 contiguous Move operations (safe for unmanaged records)
    if FirstChunk >= ACount then
    begin
      Move(FItems[FHead], ABuf[0], SizeUInt(ACount) * SizeOf(TSimCommand));
    end
    else
    begin
      Move(FItems[FHead], ABuf[0], SizeUInt(FirstChunk) * SizeOf(TSimCommand));
      SecondChunk := ACount - FirstChunk;
      Move(FItems[0], ABuf[FirstChunk], SizeUInt(SecondChunk) * SizeOf(TSimCommand));
    end;

    FHead := 0;
    FTail := 0;
    FCount := 0;
    Result := True;
  finally
    FLock.Release;
  end;
end;

procedure TCommandQueue.Clear;
begin
  FLock.Acquire;
  try
    FHead := 0;
    FTail := 0;
    FCount := 0;
  finally
    FLock.Release;
  end;
end;

end.
