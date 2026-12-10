unit uCommandQueue;

{$mode objfpc}{$H+}

interface

uses
  SyncObjs,
  uConstants,
  uTypes;

type
  // Fixed-size batch buffer for single-lock draining by the simulation thread
  TSimCommandBuffer = array[0..MAX_COMMAND_QUEUE - 1] of TSimCommand;

  { TCommandQueue
    Thread-safe, zero-allocation fixed ring buffer for UI -> Simulation commands.
    Uses a Win32 TCriticalSection and plain value records to avoid heap churn. }
  TCommandQueue = class
  private
    FLock: TCriticalSection;
    FItems: TSimCommandBuffer;
    FHead: Integer;
    FTail: Integer;
    FCount: Integer;
    FDroppedCount: Integer;
    function GetCount: Integer;
    function GetIsEmpty: Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    // Appends a command to the tail of the ring buffer. Returns False if full.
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
    property DroppedCount: Integer read FDroppedCount;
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

function TCommandQueue.Enqueue(const ACmd: TSimCommand): Boolean;
begin
  if ACmd.CmdType = cmdNone then
    Exit(False);

  FLock.Acquire;
  try
    if FCount >= MAX_COMMAND_QUEUE then
    begin
      Inc(FDroppedCount);
      Exit(False);
    end;

    FItems[FTail] := ACmd;
    FTail := (FTail + 1) and QUEUE_INDEX_MASK;
    Inc(FCount);
    Result := True;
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
  I, Idx: Integer;
begin
  if ACmd.CmdType = cmdNone then
    Exit(False);

  FLock.Acquire;
  try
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

    if FCount >= MAX_COMMAND_QUEUE then
    begin
      Inc(FDroppedCount);
      Exit(False);
    end;

    FItems[FTail] := ACmd;
    FTail := (FTail + 1) and QUEUE_INDEX_MASK;
    Inc(FCount);
    Result := True;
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
