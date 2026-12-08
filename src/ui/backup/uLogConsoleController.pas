unit uLogConsoleController;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  Classes,
  SysUtils,
  Math,
  Graphics,
  Controls,
  LCLType,
  uConstants,
  uTypes,
  uSimThread,
  uAudioManager,
  uDPIHelper,
  uDarkControls;

type
  TLogFilterMode = (
    lfmAll,
    lfmCritical,
    lfmWarning,
    lfmInfo,
    lfmSystem
  );

  TLogJumpModuleEvent = procedure(AModuleUID: Integer) of object;

  { TDarkLogListView
    Zero-allocation, flicker-free Win32 GDI virtual log viewport.
    Renders only visible rows from a flat index buffer into a persistent
    32-bit DIB backbuffer using cached GDI handles and raw ShortString
    TextOutA calls (zero per-frame string or heap allocations). }
  TDarkLogListView = class(TCustomControl)
  private
    FBackBuf: TBitmap;
    FEntriesPtr: ^TLogBatchBuffer;
    FFilteredIndices: array[0..MAX_LOG_ENTRIES - 1] of Integer;
    FFilteredCount: Integer;

    FTopIndex: Integer;
    FHoveredRow: Integer;
    FSelectedRow: Integer;
    FAutoScroll: Boolean;
    FRowHeightPx: Integer;
    FScrollBarW: Integer;
    FDraggingThumb: Boolean;
    FDragOffsetY: Integer;

    // Pre-allocated Win32 GDI resources (rebuilt only on DPI change)
    FLastDPI: Integer;
    FFontMono: HFONT;
    FFontMonoBold: HFONT;
    FBrushBg: HBRUSH;
    FBrushRowAlt: HBRUSH;
    FBrushRowHover: HBRUSH;
    FBrushRowSel: HBRUSH;
    FBrushScrollTrack: HBRUSH;
    FBrushScrollThumb: HBRUSH;
    FBrushScrollThumbHot: HBRUSH;
    FBrushBadgeCrit: HBRUSH;
    FBrushBadgeWarn: HBRUSH;
    FBrushBadgeInfo: HBRUSH;
    FBrushBadgeSys: HBRUSH;
    FPenBorder: HPEN;
    FPenDivider: HPEN;

    FOnJumpModule: TLogJumpModuleEvent;
    FOnAutoScrollChanged: TNotifyEvent;

    procedure EnsureGDIResources(ADPI: Integer);
    procedure DestroyGDIResources;
    procedure EnsureBackBufSize;

    function VisibleRowCapacity: Integer; inline;
    function MaxTopIndex: Integer; inline;
    function HasScrollBar: Boolean; inline;
    procedure GetScrollThumbRect(out AThumbRect: TRect);
    function HitTestRow(AY: Integer): Integer; inline;
    procedure SetTopIndexClamped(AIndex: Integer);
    procedure SetAutoScrollInternal(AEnabled: Boolean);
  protected
    procedure EraseBackground(DC: HDC); override;
    procedure Resize; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    // Binds the flat backing storage array owned by TLogConsoleController.
    procedure BindStorage(AEntriesPtr: Pointer);

    // Replaces the visible row index map and updates scroll position cleanly.
    procedure SetFilteredMap(const AIndices: array of Integer; ACount: Integer; AScrollIfPinned: Boolean);
    procedure ScrollToBottom;
    procedure ResetSelection;

    property AutoScroll: Boolean read FAutoScroll write SetAutoScrollInternal;
    property FilteredCount: Integer read FFilteredCount;
    property OnJumpModule: TLogJumpModuleEvent read FOnJumpModule write FOnJumpModule;
    property OnAutoScrollChanged: TNotifyEvent read FOnAutoScrollChanged write FOnAutoScrollChanged;
  end;

  { TLogConsoleController
    Bottom-docked mission event console controller for HELIOS-IV.
    Polls TSimulationThread with O(1) version dirty checks, maintains a flat
    fixed-capacity ring buffer, applies instant severity filtering, and routes
    clickable alerts directly to the viewport/inspector jump handler. }
  TLogConsoleController = class
  private
    FHostPanel: TDarkPanel;
    FSimThread: TSimulationThread;
    FAudio: TAudioManager;

    // Pre-allocated flat log storage (zero heap allocations during polling)
    FEntries: TLogBatchBuffer;
    FEntryCount: Integer;
    FPollBatch: TLogBatchBuffer;
    FIndexScratch: array[0..MAX_LOG_ENTRIES - 1] of Integer;

    FLastLogID: Integer;
    FLastLogVersion: Cardinal;
    FFilterMode: TLogFilterMode;
    FAutoScroll: Boolean;
    FLastLayoutWidth: Integer;
    FLastLayoutHeight: Integer;
    FLastDPI: Integer;

    // Pre-allocated UI controls owned by FHostPanel
    FBtnAll: TDarkButton;
    FBtnCrit: TDarkButton;
    FBtnWarn: TDarkButton;
    FBtnInfo: TDarkButton;
    FBtnSys: TDarkButton;
    FBtnAutoScroll: TDarkButton;
    FBtnClear: TDarkButton;
    FListView: TDarkLogListView;

    FOnJumpToModule: TLogJumpModuleEvent;

    function CreateToolButton(
      const ACaption: string;
      AStyle: TDarkButtonStyle;
      ATag: PtrInt;
      AOnClick: TNotifyEvent
    ): TDarkButton;
    procedure BuildControls;
    procedure RelayoutIfNeeded;

    function MatchesFilter(ASeverity: TAlertSeverity): Boolean; inline;
    procedure RebuildFilteredView(AScrollIfPinned: Boolean);
    procedure UpdateFilterButtonStates;
    procedure AppendEntryInternal(const AEntry: TLogEntryRec);

    procedure HandleHostResize(Sender: TObject);
    procedure HandleFilterClick(Sender: TObject);
    procedure HandleAutoScrollClick(Sender: TObject);
    procedure HandleClearClick(Sender: TObject);
    procedure HandleListJumpModule(AModuleUID: Integer);
    procedure HandleListAutoScrollChanged(Sender: TObject);
  public
    constructor Create(
      AHostPanel: TDarkPanel;
      ASimThread: TSimulationThread = nil;
      AAudio: TAudioManager = nil
    );
    destructor Destroy; override;

    // Attaches or swaps the background simulation thread source.
    procedure AttachSimThread(ASimThread: TSimulationThread);

    // Lightweight O(1) polling call invoked by the Main Thread UI timer (4-10 Hz).
    procedure PollFromSimThread;

    // Full synchronization (call after StartNewMission or LoadSaveGame).
    procedure SyncAllFromSimThread;

    // Direct local append (e.g., UI-originated system notice).
    procedure AppendEntry(const AEntry: TLogEntryRec);

    // Clears only the local console display buffer (keeps simulation thread history intact).
    procedure ClearDisplay;

    // Filter & scroll controls.
    procedure SetFilterMode(AMode: TLogFilterMode);
    procedure SetAutoScroll(AEnabled: Boolean);
    procedure InvalidateLayout; inline;

    property FilterMode: TLogFilterMode read FFilterMode write SetFilterMode;
    property AutoScroll: Boolean read FAutoScroll write SetAutoScroll;
    property EntryCount: Integer read FEntryCount;
    property OnJumpToModule: TLogJumpModuleEvent read FOnJumpToModule write FOnJumpToModule;
  end;

implementation

const
  ROW_HEIGHT_BASE_PX = 18;
  SCROLLBAR_BASE_W   = 11;
  MIN_THUMB_H_PX     = 18;

  TAG_CRIT: ShortString = 'CRIT';
  TAG_WARN: ShortString = 'WARN';
  TAG_INFO: ShortString = 'INFO';
  TAG_SYS:  ShortString = 'SYS ';
  TAG_JUMP: ShortString = '[LOCATE]';
  EMPTY_MSG: ShortString = 'NO TELEMETRY EVENTS MATCH CURRENT FILTER';

function MakeRect(AL, AT, AR, AB: Integer): TRect; inline;
begin
  Result.Left   := AL;
  Result.Top    := AT;
  Result.Right  := AR;
  Result.Bottom := AB;
end;

{ TDarkLogListView }

constructor TDarkLogListView.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := False;
  TabStop := True;
  Cursor  := crDefault;
  Width   := 400;
  Height  := 120;

  FBackBuf := TBitmap.Create;
  FBackBuf.PixelFormat := pf32bit;

  FEntriesPtr    := nil;
  FFilteredCount := 0;
  FTopIndex      := 0;
  FHoveredRow    := -1;
  FSelectedRow   := -1;
  FAutoScroll    := True;
  FRowHeightPx   := ROW_HEIGHT_BASE_PX;
  FScrollBarW    := SCROLLBAR_BASE_W;
  FDraggingThumb := False;
  FDragOffsetY   := 0;

  FLastDPI             := 0;
  FFontMono            := 0;
  FFontMonoBold        := 0;
  FBrushBg             := 0;
  FBrushRowAlt         := 0;
  FBrushRowHover       := 0;
  FBrushRowSel         := 0;
  FBrushScrollTrack    := 0;
  FBrushScrollThumb    := 0;
  FBrushScrollThumbHot := 0;
  FBrushBadgeCrit      := 0;
  FBrushBadgeWarn      := 0;
  FBrushBadgeInfo      := 0;
  FBrushBadgeSys       := 0;
  FPenBorder           := 0;
  FPenDivider          := 0;

  FOnJumpModule        := nil;
  FOnAutoScrollChanged := nil;
end;

destructor TDarkLogListView.Destroy;
begin
  DestroyGDIResources;
  FBackBuf.Free;
  inherited Destroy;
end;

procedure TDarkLogListView.EnsureGDIResources(ADPI: Integer);
begin
  if ADPI < 48 then
    ADPI := BASE_DPI;

  if (FLastDPI = ADPI) and (FFontMono <> 0) then
    Exit;

  DestroyGDIResources;

  FLastDPI     := ADPI;
  FRowHeightPx := Max(14, ScalePx(ROW_HEIGHT_BASE_PX, ADPI));
  FScrollBarW  := Max(9, ScalePx(SCROLLBAR_BASE_W, ADPI));

  FFontMono     := CreateScaledFont('Consolas', 8, ADPI, FW_NORMAL, True);
  FFontMonoBold := CreateScaledFont('Consolas', 8, ADPI, FW_BOLD,   True);

  FBrushBg             := CreateSolidBrush(DARK_COL_BG_WINDOW);
  FBrushRowAlt         := CreateSolidBrush($001E140C);
  FBrushRowHover       := CreateSolidBrush(DARK_COL_BG_HOVER);
  FBrushRowSel         := CreateSolidBrush(DARK_COL_BG_ELEVATED);
  FBrushScrollTrack    := CreateSolidBrush(DARK_COL_BG_TRACK);
  FBrushScrollThumb    := CreateSolidBrush(DARK_COL_BORDER_HI);
  FBrushScrollThumbHot := CreateSolidBrush(DARK_COL_ACCENT_CYAN);
  FBrushBadgeCrit      := CreateSolidBrush($001E1C58);
  FBrushBadgeWarn      := CreateSolidBrush($00123A4C);
  FBrushBadgeInfo      := CreateSolidBrush($003E2A16);
  FBrushBadgeSys       := CreateSolidBrush($00363C12);

  FPenBorder  := CreatePen(PS_SOLID, 1, DARK_COL_BORDER);
  FPenDivider := CreatePen(PS_SOLID, 1, $00281B12);
end;

procedure TDarkLogListView.DestroyGDIResources;
begin
  if FFontMono <> 0            then begin DeleteObject(FFontMono);            FFontMono := 0;            end;
  if FFontMonoBold <> 0        then begin DeleteObject(FFontMonoBold);        FFontMonoBold := 0;        end;
  if FBrushBg <> 0             then begin DeleteObject(FBrushBg);             FBrushBg := 0;             end;
  if FBrushRowAlt <> 0         then begin DeleteObject(FBrushRowAlt);         FBrushRowAlt := 0;         end;
  if FBrushRowHover <> 0       then begin DeleteObject(FBrushRowHover);       FBrushRowHover := 0;       end;
  if FBrushRowSel <> 0         then begin DeleteObject(FBrushRowSel);         FBrushRowSel := 0;         end;
  if FBrushScrollTrack <> 0    then begin DeleteObject(FBrushScrollTrack);    FBrushScrollTrack := 0;    end;
  if FBrushScrollThumb <> 0    then begin DeleteObject(FBrushScrollThumb);    FBrushScrollThumb := 0;    end;
  if FBrushScrollThumbHot <> 0 then begin DeleteObject(FBrushScrollThumbHot); FBrushScrollThumbHot := 0; end;
  if FBrushBadgeCrit <> 0      then begin DeleteObject(FBrushBadgeCrit);      FBrushBadgeCrit := 0;      end;
  if FBrushBadgeWarn <> 0      then begin DeleteObject(FBrushBadgeWarn);      FBrushBadgeWarn := 0;      end;
  if FBrushBadgeInfo <> 0      then begin DeleteObject(FBrushBadgeInfo);      FBrushBadgeInfo := 0;      end;
  if FBrushBadgeSys <> 0       then begin DeleteObject(FBrushBadgeSys);       FBrushBadgeSys := 0;       end;
  if FPenBorder <> 0           then begin DeleteObject(FPenBorder);           FPenBorder := 0;           end;
  if FPenDivider <> 0          then begin DeleteObject(FPenDivider);          FPenDivider := 0;          end;
  FLastDPI := 0;
end;

procedure TDarkLogListView.EnsureBackBufSize;
begin
  if (Width <= 0) or (Height <= 0) then
    Exit;

  if (FBackBuf.Width <> Width) or (FBackBuf.Height <> Height) then
  begin
    FBackBuf.PixelFormat := pf32bit;
    FBackBuf.SetSize(Width, Height);
    if FBackBuf.Handle = 0 then;
  end;
end;

function TDarkLogListView.VisibleRowCapacity: Integer;
begin
  if FRowHeightPx <= 0 then
    Exit(1);
  Result := Max(1, (Height - 2) div FRowHeightPx);
end;

function TDarkLogListView.MaxTopIndex: Integer;
begin
  Result := Max(0, FFilteredCount - VisibleRowCapacity);
end;

function TDarkLogListView.HasScrollBar: Boolean;
begin
  Result := (FFilteredCount > VisibleRowCapacity);
end;

procedure TDarkLogListView.GetScrollThumbRect(out AThumbRect: TRect);
var
  TrackTop, TrackH, VisRows, ThumbH, ThumbY, MaxTop: Integer;
begin
  TrackTop := 2;
  TrackH   := Max(1, Height - 4);
  VisRows  := VisibleRowCapacity;
  MaxTop   := Max(1, MaxTopIndex);

  ThumbH := Max(MIN_THUMB_H_PX, Round((VisRows / Max(1, FFilteredCount)) * TrackH));
  if ThumbH > TrackH then
    ThumbH := TrackH;

  ThumbY := TrackTop + Round((FTopIndex / MaxTop) * Max(0, TrackH - ThumbH));
  AThumbRect := MakeRect(
    Width - FScrollBarW,
    ThumbY,
    Width - 2,
    ThumbY + ThumbH
  );
end;

function TDarkLogListView.HitTestRow(AY: Integer): Integer;
var
  Idx: Integer;
begin
  if (AY < 1) or (AY >= Height - 1) or (FRowHeightPx <= 0) then
    Exit(-1);

  Idx := FTopIndex + ((AY - 1) div FRowHeightPx);
  if (Idx >= 0) and (Idx < FFilteredCount) then
    Result := Idx
  else
    Result := -1;
end;

procedure TDarkLogListView.SetTopIndexClamped(AIndex: Integer);
var
  Clamped, MaxTop: Integer;
begin
  MaxTop  := MaxTopIndex;
  Clamped := EnsureRange(AIndex, 0, MaxTop);
  if FTopIndex <> Clamped then
  begin
    FTopIndex := Clamped;
    Invalidate;
  end;

  // Automatically disengage auto-scroll when user scrolls upward; re-engage at bottom
  if (Clamped < MaxTop) and FAutoScroll then
    SetAutoScrollInternal(False)
  else if (Clamped = MaxTop) and (MaxTop > 0) and (not FAutoScroll) then
    SetAutoScrollInternal(True);
end;

procedure TDarkLogListView.SetAutoScrollInternal(AEnabled: Boolean);
begin
  if FAutoScroll = AEnabled then
    Exit;
  FAutoScroll := AEnabled;
  if FAutoScroll then
    ScrollToBottom;
  if Assigned(FOnAutoScrollChanged) then
    FOnAutoScrollChanged(Self);
end;

procedure TDarkLogListView.BindStorage(AEntriesPtr: Pointer);
begin
  FEntriesPtr := AEntriesPtr;
end;

procedure TDarkLogListView.SetFilteredMap(
  const AIndices: array of Integer;
  ACount: Integer;
  AScrollIfPinned: Boolean
);
var
  CopyCnt: Integer;
begin
  CopyCnt := EnsureRange(ACount, 0, MAX_LOG_ENTRIES);
  FFilteredCount := CopyCnt;
  if CopyCnt > 0 then
    Move(AIndices[0], FFilteredIndices[0], SizeUInt(CopyCnt) * SizeOf(Integer));

  if FHoveredRow >= FFilteredCount then
    FHoveredRow := -1;
  if FSelectedRow >= FFilteredCount then
    FSelectedRow := -1;

  if AScrollIfPinned and FAutoScroll then
    FTopIndex := MaxTopIndex
  else if FTopIndex > MaxTopIndex then
    FTopIndex := MaxTopIndex;

  Invalidate;
end;

procedure TDarkLogListView.ScrollToBottom;
var
  MaxTop: Integer;
begin
  MaxTop := MaxTopIndex;
  if FTopIndex <> MaxTop then
  begin
    FTopIndex := MaxTop;
    Invalidate;
  end;
end;

procedure TDarkLogListView.ResetSelection;
begin
  FHoveredRow  := -1;
  FSelectedRow := -1;
  FTopIndex    := 0;
  Invalidate;
end;

procedure TDarkLogListView.EraseBackground(DC: HDC);
begin
end;

procedure TDarkLogListView.Resize;
begin
  inherited Resize;
  if FAutoScroll then
    FTopIndex := MaxTopIndex
  else if FTopIndex > MaxTopIndex then
    FTopIndex := MaxTopIndex;
  Invalidate;
end;

procedure TDarkLogListView.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  NewRow, TrackH, ThumbH, Travel, MaxTop, NewTop: Integer;
  ThumbRect: TRect;
  EntryIdx: Integer;
begin
  inherited MouseMove(Shift, X, Y);

  if FDraggingThumb and HasScrollBar then
  begin
    GetScrollThumbRect(ThumbRect);
    ThumbH := ThumbRect.Bottom - ThumbRect.Top;
    TrackH := Max(1, Height - 4);
    Travel := Max(1, TrackH - ThumbH);
    MaxTop := MaxTopIndex;
    NewTop := Round(((Y - FDragOffsetY - 2) / Travel) * MaxTop);
    SetTopIndexClamped(NewTop);
    Exit;
  end;

  if HasScrollBar and (X >= Width - FScrollBarW - 2) then
  begin
    if FHoveredRow <> -1 then
    begin
      FHoveredRow := -1;
      Invalidate;
    end;
    Cursor := crDefault;
    Exit;
  end;

  NewRow := HitTestRow(Y);
  if NewRow <> FHoveredRow then
  begin
    FHoveredRow := NewRow;
    Invalidate;
  end;

  if (NewRow >= 0) and (FEntriesPtr <> nil) then
  begin
    EntryIdx := FFilteredIndices[NewRow];
    if FEntriesPtr^[EntryIdx].TargetModuleUID > 0 then
      Cursor := crHandPoint
    else
      Cursor := crDefault;
  end
  else
    Cursor := crDefault;
end;

procedure TDarkLogListView.MouseLeave;
begin
  inherited MouseLeave;
  if FHoveredRow <> -1 then
  begin
    FHoveredRow := -1;
    Invalidate;
  end;
  Cursor := crDefault;
end;

procedure TDarkLogListView.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  ThumbRect: TRect;
  RowIdx, EntryIdx, TargetUID: Integer;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Button <> mbLeft then
    Exit;

  if CanFocus then
    SetFocus;

  // Scrollbar interaction
  if HasScrollBar and (X >= Width - FScrollBarW - 2) then
  begin
    GetScrollThumbRect(ThumbRect);
    if (Y >= ThumbRect.Top) and (Y <= ThumbRect.Bottom) then
    begin
      FDraggingThumb := True;
      FDragOffsetY   := Y - ThumbRect.Top;
      Invalidate;
    end
    else if Y < ThumbRect.Top then
      SetTopIndexClamped(FTopIndex - VisibleRowCapacity)
    else
      SetTopIndexClamped(FTopIndex + VisibleRowCapacity);
    Exit;
  end;

  RowIdx := HitTestRow(Y);
  if RowIdx <> FSelectedRow then
  begin
    FSelectedRow := RowIdx;
    Invalidate;
  end;

  if (RowIdx >= 0) and (FEntriesPtr <> nil) then
  begin
    EntryIdx  := FFilteredIndices[RowIdx];
    TargetUID := FEntriesPtr^[EntryIdx].TargetModuleUID;
    if (TargetUID > 0) and Assigned(FOnJumpModule) then
      FOnJumpModule(TargetUID);
  end;
end;

procedure TDarkLogListView.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if FDraggingThumb and (Button = mbLeft) then
  begin
    FDraggingThumb := False;
    Invalidate;
  end;
end;

function TDarkLogListView.DoMouseWheel(
  Shift: TShiftState;
  WheelDelta: Integer;
  MousePos: TPoint
): Boolean;
var
  StepRows: Integer;
begin
  Result := inherited DoMouseWheel(Shift, WheelDelta, MousePos);
  if WheelDelta = 0 then
    Exit;

  StepRows := 3;
  if WheelDelta > 0 then
    SetTopIndexClamped(FTopIndex - StepRows)
  else
    SetTopIndexClamped(FTopIndex + StepRows);

  Result := True;
end;

procedure TDarkLogListView.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited KeyDown(Key, Shift);
  case Key of
    VK_UP:    begin SetTopIndexClamped(FTopIndex - 1);                  Key := 0; end;
    VK_DOWN:  begin SetTopIndexClamped(FTopIndex + 1);                  Key := 0; end;
    VK_PRIOR: begin SetTopIndexClamped(FTopIndex - VisibleRowCapacity); Key := 0; end;
    VK_NEXT:  begin SetTopIndexClamped(FTopIndex + VisibleRowCapacity); Key := 0; end;
    VK_HOME:  begin SetTopIndexClamped(0);                              Key := 0; end;
    VK_END:   begin SetTopIndexClamped(MaxTopIndex);                    Key := 0; end;
  end;
end;

procedure TDarkLogListView.Paint;
var
  DC: HDC;
  DPI, RightEdge, VisRows, EndRow, I, RowY, TextY: Integer;
  TimeX, BadgeX, BadgeW, MsgX, JumpW, JumpX: Integer;
  EntryIdx: Integer;
  E: TLogEntryRec;
  RowRect, BadgeRect, TrackRect, ThumbRect, ClipRect: TRect;
  OldFont, OldPen, OldBrush: HGDIOBJ;
  BadgeBrush: HBRUSH;
  TagCol, MsgCol: COLORREF;
  TagStr: ShortString;
begin
  if (Width <= 0) or (Height <= 0) then
    Exit;

  DPI := GetControlDPI(Self);
  EnsureGDIResources(DPI);
  EnsureBackBufSize;

  DC := FBackBuf.Canvas.Handle;
  Windows.FillRect(DC, MakeRect(0, 0, Width, Height), FBrushBg);
  Windows.SetBkMode(DC, TRANSPARENT);

  if HasScrollBar then
    RightEdge := Width - FScrollBarW - 2
  else
    RightEdge := Width - 1;

  // Empty state notice
  if (FFilteredCount <= 0) or (FEntriesPtr = nil) then
  begin
    OldFont := SelectObject(DC, FFontMono);
    Windows.SetTextColor(DC, DARK_COL_TEXT_MUTED);
    Windows.TextOutA(DC, ScalePx(10, DPI), ScalePx(8, DPI), @EMPTY_MSG[1], Length(EMPTY_MSG));
    SelectObject(DC, OldFont);
  end
  else
  begin
    VisRows := VisibleRowCapacity + 1;
    EndRow  := Min(FFilteredCount - 1, FTopIndex + VisRows - 1);

    TimeX  := ScalePx(6, DPI);
    BadgeX := TimeX + ScalePx(76, DPI);
    BadgeW := ScalePx(36, DPI);
    MsgX   := BadgeX + BadgeW + ScalePx(8, DPI);
    JumpW  := ScalePx(58, DPI);
    JumpX  := RightEdge - JumpW - ScalePx(4, DPI);

    for I := FTopIndex to EndRow do
    begin
      RowY := 1 + (I - FTopIndex) * FRowHeightPx;
      if RowY >= (Height - 1) then
        Break;

      RowRect := MakeRect(1, RowY, RightEdge, Min(Height - 1, RowY + FRowHeightPx));

      if I = FHoveredRow then
        Windows.FillRect(DC, RowRect, FBrushRowHover)
      else if I = FSelectedRow then
        Windows.FillRect(DC, RowRect, FBrushRowSel)
      else if (I and 1) = 1 then
        Windows.FillRect(DC, RowRect, FBrushRowAlt);

      EntryIdx := FFilteredIndices[I];
      E := FEntriesPtr^[EntryIdx];

      case E.Severity of
        asCritical:
          begin
            BadgeBrush := FBrushBadgeCrit;
            TagCol     := DARK_COL_ACCENT_RED;
            MsgCol     := $00DCDCF8;
            TagStr     := TAG_CRIT;
          end;
        asWarning:
          begin
            BadgeBrush := FBrushBadgeWarn;
            TagCol     := DARK_COL_ACCENT_AMBER;
            MsgCol     := $00B8E8FF;
            TagStr     := TAG_WARN;
          end;
        asSystem:
          begin
            BadgeBrush := FBrushBadgeSys;
            TagCol     := DARK_COL_ACCENT_CYAN;
            MsgCol     := $00F4E8C6;
            TagStr     := TAG_SYS;
          end;
      else
        BadgeBrush := FBrushBadgeInfo;
        TagCol     := DARK_COL_ACCENT_BLUE;
        MsgCol     := DARK_COL_TEXT_PRIMARY;
        TagStr     := TAG_INFO;
      end;

      TextY := RowY + Max(1, (FRowHeightPx - ScalePx(13, DPI)) shr 1);

      // 1. Simulation timestamp "[HH:MM:SS]"
      OldFont := SelectObject(DC, FFontMono);
      Windows.SetTextColor(DC, DARK_COL_TEXT_MUTED);
      if Length(E.SimTimeLabel) > 0 then
        Windows.TextOutA(DC, TimeX, TextY, @E.SimTimeLabel[1], Length(E.SimTimeLabel));

      // 2. Severity pill badge
      BadgeRect := MakeRect(BadgeX, RowY + 2, BadgeX + BadgeW, RowRect.Bottom - 2);
      Windows.FillRect(DC, BadgeRect, BadgeBrush);
      SelectObject(DC, FFontMonoBold);
      Windows.SetTextColor(DC, TagCol);
      Windows.TextOutA(DC, BadgeX + ScalePx(4, DPI), TextY, @TagStr[1], Length(TagStr));

      // 3. Log message body clipped cleanly before jump tag / scrollbar
      SelectObject(DC, FFontMono);
      Windows.SetTextColor(DC, MsgCol);
      if (E.TargetModuleUID > 0) and (JumpX > MsgX + 32) then
        ClipRect := MakeRect(MsgX, RowY, JumpX - ScalePx(4, DPI), RowRect.Bottom)
      else
        ClipRect := MakeRect(MsgX, RowY, RightEdge - ScalePx(4, DPI), RowRect.Bottom);

      if (Length(E.MessageText) > 0) and (ClipRect.Right > ClipRect.Left) then
        Windows.ExtTextOutA(
          DC,
          MsgX, TextY,
          ETO_CLIPPED,
          @ClipRect,
          @E.MessageText[1],
          Length(E.MessageText),
          nil
        );

      // 4. Clickable "[LOCATE]" cue for module-targeted alerts
      if (E.TargetModuleUID > 0) and (JumpX > MsgX + 32) then
      begin
        SelectObject(DC, FFontMonoBold);
        if I = FHoveredRow then
          Windows.SetTextColor(DC, DARK_COL_ACCENT_CYAN)
        else
          Windows.SetTextColor(DC, DARK_COL_TEXT_SECONDARY);
        Windows.TextOutA(DC, JumpX, TextY, @TAG_JUMP[1], Length(TAG_JUMP));
      end;

      SelectObject(DC, OldFont);
    end;
  end;

  // Custom slim dark scrollbar
  if HasScrollBar then
  begin
    TrackRect := MakeRect(RightEdge, 1, Width - 1, Height - 1);
    Windows.FillRect(DC, TrackRect, FBrushScrollTrack);

    GetScrollThumbRect(ThumbRect);
    if FDraggingThumb then
      Windows.FillRect(DC, ThumbRect, FBrushScrollThumbHot)
    else
      Windows.FillRect(DC, ThumbRect, FBrushScrollThumb);
  end;

  // Crisp outer frame
  OldPen   := SelectObject(DC, FPenBorder);
  OldBrush := SelectObject(DC, GetStockObject(NULL_BRUSH));
  Windows.Rectangle(DC, 0, 0, Width, Height);
  SelectObject(DC, OldBrush);
  SelectObject(DC, OldPen);

  Windows.BitBlt(Canvas.Handle, 0, 0, Width, Height, DC, 0, 0, SRCCOPY);
end;

{ TLogConsoleController }

constructor TLogConsoleController.Create(
  AHostPanel: TDarkPanel;
  ASimThread: TSimulationThread;
  AAudio: TAudioManager
);
begin
  inherited Create;
  FHostPanel := AHostPanel;
  FSimThread := ASimThread;
  FAudio     := AAudio;

  FillChar(FEntries, SizeOf(FEntries), 0);
  FillChar(FPollBatch, SizeOf(FPollBatch), 0);
  FillChar(FIndexScratch, SizeOf(FIndexScratch), 0);

  FEntryCount       := 0;
  FLastLogID        := 0;
  FLastLogVersion   := 0;
  FFilterMode       := lfmAll;
  FAutoScroll       := True;
  FLastLayoutWidth  := -1;
  FLastLayoutHeight := -1;
  FLastDPI          := -1;
  FOnJumpToModule   := nil;

  if FHostPanel <> nil then
  begin
    FHostPanel.ShowHeader      := True;
    FHostPanel.ShowAccentStrip := True;
    FHostPanel.AccentColor     := DARK_COL_ACCENT_BLUE;
    FHostPanel.HeaderText      := 'MISSION EVENT LOG';
    FHostPanel.OnResize        := @HandleHostResize;
    BuildControls;
    RelayoutIfNeeded;
  end;

  if FSimThread <> nil then
    SyncAllFromSimThread;
end;

destructor TLogConsoleController.Destroy;
begin
  if FHostPanel <> nil then
    FHostPanel.OnResize := nil;
  inherited Destroy;
end;

function TLogConsoleController.CreateToolButton(
  const ACaption: string;
  AStyle: TDarkButtonStyle;
  ATag: PtrInt;
  AOnClick: TNotifyEvent
): TDarkButton;
begin
  Result := TDarkButton.Create(FHostPanel);
  Result.Parent      := FHostPanel;
  Result.Caption     := ACaption;
  Result.ButtonStyle := AStyle;
  Result.FontSizePt  := 8;
  Result.MonoFont    := True;
  Result.Tag         := ATag;
  Result.OnClick     := AOnClick;
end;

procedure TLogConsoleController.BuildControls;
begin
  FBtnAll  := CreateToolButton('ALL',  dbsPrimary, Ord(lfmAll),      @HandleFilterClick);
  FBtnCrit := CreateToolButton('CRIT', dbsDanger,  Ord(lfmCritical), @HandleFilterClick);
  FBtnWarn := CreateToolButton('WARN', dbsWarning, Ord(lfmWarning),  @HandleFilterClick);
  FBtnInfo := CreateToolButton('INFO', dbsDefault, Ord(lfmInfo),     @HandleFilterClick);
  FBtnSys  := CreateToolButton('SYS',  dbsSuccess, Ord(lfmSystem),   @HandleFilterClick);

  FBtnAutoScroll := CreateToolButton('TAIL', dbsPrimary, 0, @HandleAutoScrollClick);
  FBtnAutoScroll.Active := True;
  FBtnClear      := CreateToolButton('CLR',  dbsDefault, 0, @HandleClearClick);

  FListView := TDarkLogListView.Create(FHostPanel);
  FListView.Parent := FHostPanel;
  FListView.BindStorage(@FEntries);
  FListView.AutoScroll := FAutoScroll;
  FListView.OnJumpModule := @HandleListJumpModule;
  FListView.OnAutoScrollChanged := @HandleListAutoScrollChanged;

  UpdateFilterButtonStates;
end;

procedure TLogConsoleController.RelayoutIfNeeded;
var
  DPI: TDPIContext;
  W, H, HdrH, BtnH, BtnY, BtnW, Gap, X, RightX, Pad: Integer;
begin
  if FHostPanel = nil then
    Exit;

  W := FHostPanel.ClientWidth;
  H := FHostPanel.ClientHeight;
  if (W <= 0) or (H <= 0) then
    Exit;

  DPI.InitForControl(FHostPanel);
  if (W = FLastLayoutWidth) and (H = FLastLayoutHeight) and (DPI.DPI = FLastDPI) then
    Exit;

  FLastLayoutWidth  := W;
  FLastLayoutHeight := H;
  FLastDPI          := DPI.DPI;

  HdrH := FHostPanel.GetScaledHeaderHeight;
  Pad  := DPI.Px(6);
  Gap  := DPI.Px(4);
  BtnH := Max(16, HdrH - DPI.Px(4));
  BtnY := Max(2, (HdrH - BtnH) shr 1);
  BtnW := DPI.Px(44);

  // Right-aligned utility buttons inside panel header strip
  RightX := W - Pad;

  Dec(RightX, DPI.Px(38));
  FBtnClear.SetBounds(RightX, BtnY, DPI.Px(38), BtnH);

  Dec(RightX, Gap + DPI.Px(44));
  FBtnAutoScroll.SetBounds(RightX, BtnY, DPI.Px(44), BtnH);

  // Severity filter pills tucked left of utility controls
  Dec(RightX, Gap * 2 + BtnW);
  FBtnSys.SetBounds(RightX, BtnY, BtnW, BtnH);

  Dec(RightX, Gap + BtnW);
  FBtnInfo.SetBounds(RightX, BtnY, BtnW, BtnH);

  Dec(RightX, Gap + BtnW);
  FBtnWarn.SetBounds(RightX, BtnY, BtnW, BtnH);

  Dec(RightX, Gap + BtnW);
  FBtnCrit.SetBounds(RightX, BtnY, BtnW, BtnH);

  Dec(RightX, Gap + BtnW);
  X := RightX;
  FBtnAll.SetBounds(X, BtnY, BtnW, BtnH);

  // Main virtual log viewport occupies full panel body beneath header
  FListView.SetBounds(
    Pad,
    HdrH + DPI.Px(4),
    Max(32, W - (Pad * 2)),
    Max(24, H - HdrH - DPI.Px(8))
  );
end;

function TLogConsoleController.MatchesFilter(ASeverity: TAlertSeverity): Boolean;
begin
  case FFilterMode of
    lfmCritical: Result := (ASeverity = asCritical);
    lfmWarning:  Result := (ASeverity = asWarning);
    lfmInfo:     Result := (ASeverity = asInfo);
    lfmSystem:   Result := (ASeverity = asSystem);
  else
    Result := True;
  end;
end;

procedure TLogConsoleController.RebuildFilteredView(AScrollIfPinned: Boolean);
var
  I, OutCnt: Integer;
begin
  OutCnt := 0;
  for I := 0 to FEntryCount - 1 do
    if MatchesFilter(FEntries[I].Severity) then
    begin
      FIndexScratch[OutCnt] := I;
      Inc(OutCnt);
    end;

  if FListView <> nil then
    FListView.SetFilteredMap(FIndexScratch, OutCnt, AScrollIfPinned);
end;

procedure TLogConsoleController.UpdateFilterButtonStates;
begin
  if FBtnAll = nil then
    Exit;

  FBtnAll.Active        := (FFilterMode = lfmAll);
  FBtnCrit.Active       := (FFilterMode = lfmCritical);
  FBtnWarn.Active       := (FFilterMode = lfmWarning);
  FBtnInfo.Active       := (FFilterMode = lfmInfo);
  FBtnSys.Active        := (FFilterMode = lfmSystem);
  FBtnAutoScroll.Active := FAutoScroll;
end;

procedure TLogConsoleController.AppendEntryInternal(const AEntry: TLogEntryRec);
begin
  if FEntryCount < MAX_LOG_ENTRIES then
  begin
    FEntries[FEntryCount] := AEntry;
    Inc(FEntryCount);
  end
  else
  begin
    // Fixed-capacity FIFO slide (MAX_LOG_ENTRIES = 128, ~24 KB single Move)
    Move(FEntries[1], FEntries[0], SizeUInt(MAX_LOG_ENTRIES - 1) * SizeOf(TLogEntryRec));
    FEntries[MAX_LOG_ENTRIES - 1] := AEntry;
  end;
end;

procedure TLogConsoleController.AttachSimThread(ASimThread: TSimulationThread);
begin
  FSimThread      := ASimThread;
  FLastLogID      := 0;
  FLastLogVersion := 0;
  if FSimThread <> nil then
    SyncAllFromSimThread
  else
    ClearDisplay;
end;

procedure TLogConsoleController.PollFromSimThread;
var
  CurVer: Cardinal;
  NewCount, I: Integer;
begin
  RelayoutIfNeeded;

  if FSimThread = nil then
    Exit;

  // O(1) lock-light check: skip all copying when no new logs were generated
  CurVer := FSimThread.GetLogVersion;
  if CurVer = FLastLogVersion then
    Exit;

  if FSimThread.ReadNewLogs(FLastLogID, FPollBatch, NewCount) and (NewCount > 0) then
  begin
    for I := 0 to NewCount - 1 do
      AppendEntryInternal(FPollBatch[I]);

    FLastLogVersion := CurVer;
    RebuildFilteredView(True);
  end
  else
  begin
    // Log ID counter reset (e.g., StartNewMission or LoadSaveGame): perform clean resync
    SyncAllFromSimThread;
  end;
end;

procedure TLogConsoleController.SyncAllFromSimThread;
var
  TotalCount: Integer;
begin
  RelayoutIfNeeded;

  if FSimThread = nil then
  begin
    ClearDisplay;
    Exit;
  end;

  FSimThread.CopyAllLogs(FEntries, TotalCount);
  FEntryCount     := EnsureRange(TotalCount, 0, MAX_LOG_ENTRIES);
  FLastLogVersion := FSimThread.GetLogVersion;

  if FEntryCount > 0 then
    FLastLogID := FEntries[FEntryCount - 1].LogID
  else
    FLastLogID := 0;

  if FListView <> nil then
    FListView.ResetSelection;

  RebuildFilteredView(True);
end;

procedure TLogConsoleController.AppendEntry(const AEntry: TLogEntryRec);
begin
  AppendEntryInternal(AEntry);
  if AEntry.LogID > FLastLogID then
    FLastLogID := AEntry.LogID;
  RebuildFilteredView(True);
end;

procedure TLogConsoleController.ClearDisplay;
begin
  FEntryCount := 0;
  if FListView <> nil then
    FListView.ResetSelection;
  RebuildFilteredView(False);
end;

procedure TLogConsoleController.SetFilterMode(AMode: TLogFilterMode);
begin
  if FFilterMode = AMode then
    Exit;
  FFilterMode := AMode;
  UpdateFilterButtonStates;
  RebuildFilteredView(True);
end;

procedure TLogConsoleController.SetAutoScroll(AEnabled: Boolean);
begin
  if FAutoScroll = AEnabled then
    Exit;
  FAutoScroll := AEnabled;
  if FListView <> nil then
    FListView.AutoScroll := FAutoScroll;
  UpdateFilterButtonStates;
end;

procedure TLogConsoleController.InvalidateLayout;
begin
  FLastLayoutWidth  := -1;
  FLastLayoutHeight := -1;
  FLastDPI          := -1;
  RelayoutIfNeeded;
end;

procedure TLogConsoleController.HandleHostResize(Sender: TObject);
begin
  RelayoutIfNeeded;
end;

procedure TLogConsoleController.HandleFilterClick(Sender: TObject);
begin
  if not (Sender is TDarkButton) then
    Exit;

  if FAudio <> nil then
    FAudio.PlaySFX(acUIClick);

  SetFilterMode(TLogFilterMode(TDarkButton(Sender).Tag));
end;

procedure TLogConsoleController.HandleAutoScrollClick(Sender: TObject);
begin
  if FAudio <> nil then
    FAudio.PlaySFX(acUIToggle);

  SetAutoScroll(not FAutoScroll);
end;

procedure TLogConsoleController.HandleClearClick(Sender: TObject);
begin
  if FAudio <> nil then
    FAudio.PlaySFX(acUIClick);

  ClearDisplay;
end;

procedure TLogConsoleController.HandleListJumpModule(AModuleUID: Integer);
begin
  if FAudio <> nil then
    FAudio.PlaySFX(acUIClick);

  if Assigned(FOnJumpToModule) then
    FOnJumpToModule(AModuleUID);
end;

procedure TLogConsoleController.HandleListAutoScrollChanged(Sender: TObject);
begin
  if FListView <> nil then
  begin
    FAutoScroll := FListView.AutoScroll;
    UpdateFilterButtonStates;
  end;
end;

end.
