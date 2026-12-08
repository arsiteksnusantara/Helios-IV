unit uDarkControls;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  Classes,
  SysUtils,
  Math,
  Graphics,
  Controls,
  Forms,
  LCLType,
  uDPIHelper;

const
  // HELIOS-IV Aerospace Dark HUD Palette ($00BBGGRR = Win32 COLORREF & LCL TColor)
  DARK_COL_BG_WINDOW     = $0018100A; // RGB(10, 16, 24)
  DARK_COL_BG_PANEL      = $0022160E; // RGB(14, 22, 34)
  DARK_COL_BG_HEADER     = $002A1C12; // RGB(18, 28, 42)
  DARK_COL_BG_ELEVATED   = $00322216; // RGB(22, 34, 50)
  DARK_COL_BG_HOVER      = $00422E1E; // RGB(30, 46, 66)
  DARK_COL_BG_PRESSED    = $001A120B; // RGB(11, 18, 26)
  DARK_COL_BG_TRACK      = $001E140C; // RGB(12, 20, 30)

  DARK_COL_BORDER        = $004C3422; // RGB(34, 52, 76)
  DARK_COL_BORDER_HI     = $00765236; // RGB(54, 82, 118)
  DARK_COL_BORDER_FOCUS  = $00FFCC33; // RGB(51, 204, 255)

  DARK_COL_TEXT_PRIMARY  = $00FCF0E4; // RGB(228, 240, 252)
  DARK_COL_TEXT_SECONDARY= $00D4B89E; // RGB(158, 184, 212)
  DARK_COL_TEXT_MUTED    = $00A6886C; // RGB(108, 136, 166)
  DARK_COL_TEXT_DISABLED = $006E5A48; // RGB(72, 90, 110)

  DARK_COL_ACCENT_CYAN   = $00FFD400; // RGB(0, 212, 255)
  DARK_COL_ACCENT_BLUE   = $00FFA84C; // RGB(76, 168, 255)
  DARK_COL_ACCENT_GREEN  = $0086DA3E; // RGB(62, 218, 134)
  DARK_COL_ACCENT_AMBER  = $0034C4FF; // RGB(255, 196, 52)
  DARK_COL_ACCENT_RED    = $004848F5; // RGB(245, 72, 72)

type
  TDarkButtonStyle = (
    dbsDefault,
    dbsPrimary,
    dbsSuccess,
    dbsWarning,
    dbsDanger
  );

  TDarkBadgeStyle = (
    bsNeutral,
    bsNominal,
    bsInfo,
    bsWarning,
    bsCritical
  );

  // ===========================================================================
  // TDarkPanel
  // Flicker-free aerospace container panel with crisp border and optional header.
  // ===========================================================================
  TDarkPanel = class(TCustomControl)
  private
    FHeaderText: string;
    FHeaderWide: UnicodeString;
    FShowHeader: Boolean;
    FHeaderHeightBase: Integer;
    FPanelColor: COLORREF;
    FBorderColor: COLORREF;
    FAccentColor: COLORREF;
    FShowAccentStrip: Boolean;

    procedure SetHeaderText(const AValue: string);
    procedure SetShowHeader(AValue: Boolean);
    procedure SetPanelColor(AValue: COLORREF);
    procedure SetBorderColor(AValue: COLORREF);
    procedure SetAccentColor(AValue: COLORREF);
    procedure SetShowAccentStrip(AValue: Boolean);
  protected
    procedure EraseBackground(DC: HDC); override;
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;

    function GetScaledHeaderHeight: Integer; inline;

    property HeaderText: string read FHeaderText write SetHeaderText;
    property ShowHeader: Boolean read FShowHeader write SetShowHeader;
    property HeaderHeightBase: Integer read FHeaderHeightBase write FHeaderHeightBase;
    property PanelColor: COLORREF read FPanelColor write SetPanelColor;
    property BorderColor: COLORREF read FBorderColor write SetBorderColor;
    property AccentColor: COLORREF read FAccentColor write SetAccentColor;
    property ShowAccentStrip: Boolean read FShowAccentStrip write SetShowAccentStrip;
  published
    property Align;
    property Anchors;
    property Constraints;
    property Enabled;
    property PopupMenu;
    property Visible;
    property OnClick;
    property OnResize;
  end;

  // ===========================================================================
  // TDarkButton
  // Zero-allocation tactile flat HUD button with semantic color styles & active state.
  // ===========================================================================
  TDarkButton = class(TCustomControl)
  private
    FButtonStyle: TDarkButtonStyle;
    FActive: Boolean;
    FHovered: Boolean;
    FPressed: Boolean;
    FShowAccentBar: Boolean;
    FSubCaption: string;
    FCaptionWide: UnicodeString;
    FSubCaptionWide: UnicodeString;
    FFontSizePt: Integer;
    FMonoFont: Boolean;

    procedure SetButtonStyle(AValue: TDarkButtonStyle);
    procedure SetActive(AValue: Boolean);
    procedure SetShowAccentBar(AValue: Boolean);
    procedure SetSubCaption(const AValue: string);
    procedure SetFontSizePt(AValue: Integer);
    procedure SetMonoFont(AValue: Boolean);
    function GetAccentColor: COLORREF; inline;
  protected
    procedure EraseBackground(DC: HDC); override;
    procedure TextChanged; override;
    procedure EnabledChanged; override;
    procedure MouseEnter; override;
    procedure MouseLeave; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoEnter; override;
    procedure DoExit; override;
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;

    property ButtonStyle: TDarkButtonStyle read FButtonStyle write SetButtonStyle;
    property Active: Boolean read FActive write SetActive;
    property ShowAccentBar: Boolean read FShowAccentBar write SetShowAccentBar;
    property SubCaption: string read FSubCaption write SetSubCaption;
    property FontSizePt: Integer read FFontSizePt write SetFontSizePt;
    property MonoFont: Boolean read FMonoFont write SetMonoFont;
  published
    property Align;
    property Anchors;
    property Caption;
    property Constraints;
    property Cursor;
    property Enabled;
    property Hint;
    property ShowHint;
    property TabOrder;
    property TabStop;
    property Tag;
    property Visible;
    property OnClick;
  end;

  // ===========================================================================
  // TDarkProgressBar
  // High-contrast aerospace telemetry gauge with threshold auto-coloring & markers.
  // ===========================================================================
  TDarkProgressBar = class(TCustomControl)
  private
    FMinValue: Double;
    FMaxValue: Double;
    FValue: Double;
    FWarningThreshold: Double;
    FCriticalThreshold: Double;
    FAutoSeverityColor: Boolean;
    FInvertSeverity: Boolean;
    FShowThresholds: Boolean;
    FSegmented: Boolean;
    FBarColor: COLORREF;
    FLabelText: string;
    FValueText: string;
    FLabelWide: UnicodeString;
    FValueWide: UnicodeString;

    procedure SetMinValue(AValue: Double);
    procedure SetMaxValue(AValue: Double);
    procedure SetValue(AValue: Double);
    procedure SetLabelText(const AValue: string);
    procedure SetValueText(const AValue: string);
    procedure SetBarColor(AValue: COLORREF);
    procedure SetAutoSeverityColor(AValue: Boolean);
    procedure SetInvertSeverity(AValue: Boolean);
    procedure SetSegmented(AValue: Boolean);
    function ResolveFillColor: COLORREF; inline;
    function CalcNormalized(AVal: Double): Double; inline;
  protected
    procedure EraseBackground(DC: HDC); override;
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;

    // Updates value and formatted readout with a single dirty-checked repaint.
    procedure SetState(AValue: Double; const AValueText: string);

    property MinValue: Double read FMinValue write SetMinValue;
    property MaxValue: Double read FMaxValue write SetMaxValue;
    property Value: Double read FValue write SetValue;
    property WarningThreshold: Double read FWarningThreshold write FWarningThreshold;
    property CriticalThreshold: Double read FCriticalThreshold write FCriticalThreshold;
    property AutoSeverityColor: Boolean read FAutoSeverityColor write SetAutoSeverityColor;
    property InvertSeverity: Boolean read FInvertSeverity write SetInvertSeverity;
    property ShowThresholds: Boolean read FShowThresholds write FShowThresholds;
    property Segmented: Boolean read FSegmented write SetSegmented;
    property BarColor: COLORREF read FBarColor write SetBarColor;
    property LabelText: string read FLabelText write SetLabelText;
    property ValueText: string read FValueText write SetValueText;
  published
    property Align;
    property Anchors;
    property Constraints;
    property Hint;
    property ShowHint;
    property Visible;
  end;

  // ===========================================================================
  // TDarkSlider
  // Precision horizontal telemetry slider with drag, wheel, and keyboard input.
  // ===========================================================================
  TDarkSlider = class(TCustomControl)
  private
    FMinValue: Double;
    FMaxValue: Double;
    FValue: Double;
    FStepSize: Double;
    FDecimals: Integer;
    FLabelText: string;
    FUnitSuffix: string;
    FLabelWide: UnicodeString;
    FReadoutWide: UnicodeString;
    FAccentColor: COLORREF;
    FHovered: Boolean;
    FDragging: Boolean;
    FOnChange: TNotifyEvent;

    procedure UpdateReadoutCache;
    procedure SetMinValue(AValue: Double);
    procedure SetMaxValue(AValue: Double);
    procedure SetValue(AValue: Double);
    procedure SetValueInternal(AValue: Double; ATriggerEvent: Boolean);
    procedure SetLabelText(const AValue: string);
    procedure SetUnitSuffix(const AValue: string);
    procedure SetDecimals(AValue: Integer);
    procedure SetAccentColor(AValue: COLORREF);
    procedure ApplyMouseX(AX: Integer);
    procedure GetTrackRect(out ARect: TRect); inline;
  protected
    procedure EraseBackground(DC: HDC); override;
    procedure EnabledChanged; override;
    procedure MouseEnter; override;
    procedure MouseLeave; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoEnter; override;
    procedure DoExit; override;
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;

    // Programmatically updates slider position without firing OnChange.
    procedure SetValueSilent(AValue: Double);

    property MinValue: Double read FMinValue write SetMinValue;
    property MaxValue: Double read FMaxValue write SetMaxValue;
    property Value: Double read FValue write SetValue;
    property StepSize: Double read FStepSize write FStepSize;
    property Decimals: Integer read FDecimals write SetDecimals;
    property LabelText: string read FLabelText write SetLabelText;
    property UnitSuffix: string read FUnitSuffix write SetUnitSuffix;
    property AccentColor: COLORREF read FAccentColor write SetAccentColor;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  published
    property Align;
    property Anchors;
    property Constraints;
    property Enabled;
    property Hint;
    property ShowHint;
    property TabOrder;
    property TabStop;
    property Visible;
  end;

  // ===========================================================================
  // TDarkToggleSwitch
  // Aerospace binary rocker switch for power, auto-track, and bulkhead states.
  // ===========================================================================
  TDarkToggleSwitch = class(TCustomControl)
  private
    FChecked: Boolean;
    FHovered: Boolean;
    FOnText: string;
    FOffText: string;
    FOnWide: UnicodeString;
    FOffWide: UnicodeString;
    FCaptionWide: UnicodeString;
    FOnColor: COLORREF;
    FOffColor: COLORREF;
    FOnChange: TNotifyEvent;

    procedure SetChecked(AValue: Boolean);
    procedure SetCheckedInternal(AValue: Boolean; ATriggerEvent: Boolean);
    procedure SetOnText(const AValue: string);
    procedure SetOffText(const AValue: string);
    procedure SetOnColor(AValue: COLORREF);
    procedure SetOffColor(AValue: COLORREF);
  protected
    procedure EraseBackground(DC: HDC); override;
    procedure TextChanged; override;
    procedure EnabledChanged; override;
    procedure MouseEnter; override;
    procedure MouseLeave; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoEnter; override;
    procedure DoExit; override;
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;

    procedure SetCheckedSilent(AValue: Boolean);

    property Checked: Boolean read FChecked write SetChecked;
    property OnText: string read FOnText write SetOnText;
    property OffText: string read FOffText write SetOffText;
    property OnColor: COLORREF read FOnColor write SetOnColor;
    property OffColor: COLORREF read FOffColor write SetOffColor;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  published
    property Align;
    property Anchors;
    property Caption;
    property Constraints;
    property Cursor;
    property Enabled;
    property Hint;
    property ShowHint;
    property TabOrder;
    property TabStop;
    property Visible;
  end;

  // ===========================================================================
  // TDarkStatusBadge
  // Compact telemetry status pill (NOMINAL / WARNING / CRITICAL / OFFLINE).
  // ===========================================================================
  TDarkStatusBadge = class(TCustomControl)
  private
    FBadgeStyle: TDarkBadgeStyle;
    FCaptionWide: UnicodeString;
    FShowDot: Boolean;

    procedure SetBadgeStyle(AValue: TDarkBadgeStyle);
    procedure SetShowDot(AValue: Boolean);
  protected
    procedure EraseBackground(DC: HDC); override;
    procedure TextChanged; override;
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;

    procedure SetStatus(AStyle: TDarkBadgeStyle; const AText: string);

    property BadgeStyle: TDarkBadgeStyle read FBadgeStyle write SetBadgeStyle;
    property ShowDot: Boolean read FShowDot write SetShowDot;
  published
    property Align;
    property Anchors;
    property Caption;
    property Constraints;
    property Visible;
  end;

// =============================================================================
// Win32 Dark Window & Theme Helpers
// =============================================================================
function EnableDarkTitleBar(AWnd: HWND): Boolean;
procedure ApplyDarkThemeToForm(AForm: TCustomForm);

implementation

const
  DWMWA_USE_IMMERSIVE_DARK_MODE_20 = 20;
  DWMWA_USE_IMMERSIVE_DARK_MODE_19 = 19;

  MAX_BRUSH_CACHE = 48;
  MAX_PEN_CACHE   = 32;
  MAX_FONT_CACHE  = 24;

type
  TDwmSetWindowAttributeFunc = function(
    hwnd: HWND;
    dwAttribute: DWORD;
    pvAttribute: Pointer;
    cbAttribute: DWORD
  ): HRESULT; stdcall;

  TBrushCacheSlot = record
    Color: COLORREF;
    Handle: HBRUSH;
  end;

  TPenCacheSlot = record
    Color: COLORREF;
    Width: Integer;
    Handle: HPEN;
  end;

  TFontCacheSlot = record
    DPI: Integer;
    PointSize: Integer;
    Bold: Boolean;
    Mono: Boolean;
    Handle: HFONT;
  end;

var
  // Shared UI-thread GDI resource caches (zero per-paint handle allocation)
  GBrushCache: array[0..MAX_BRUSH_CACHE - 1] of TBrushCacheSlot;
  GBrushCount: Integer = 0;

  GPenCache: array[0..MAX_PEN_CACHE - 1] of TPenCacheSlot;
  GPenCount: Integer = 0;

  GFontCache: array[0..MAX_FONT_CACHE - 1] of TFontCacheSlot;
  GFontCount: Integer = 0;

  // Single shared UI-thread scratch backbuffer for flicker-free leaf controls
  GScratchDC: HDC = 0;
  GScratchBmp: HBITMAP = 0;
  GScratchOldBmp: HGDIOBJ = 0;
  GScratchW: Integer = 0;
  GScratchH: Integer = 0;

  // Dynamic dwmapi.dll binding for Win10/11 dark titlebar
  GDwmChecked: Boolean = False;
  GDwmLib: HMODULE = 0;
  pDwmSetWindowAttribute: TDwmSetWindowAttributeFunc = nil;

function GetCachedBrush(AColor: COLORREF): HBRUSH;
var
  I: Integer;
begin
  for I := 0 to GBrushCount - 1 do
    if GBrushCache[I].Color = AColor then
      Exit(GBrushCache[I].Handle);

  Result := CreateSolidBrush(AColor);
  if GBrushCount < MAX_BRUSH_CACHE then
  begin
    GBrushCache[GBrushCount].Color  := AColor;
    GBrushCache[GBrushCount].Handle := Result;
    Inc(GBrushCount);
  end
  else
  begin
    // Evict oldest slot if cache ever fills
    DeleteObject(GBrushCache[0].Handle);
    GBrushCache[0].Color  := AColor;
    GBrushCache[0].Handle := Result;
  end;
end;

function GetCachedPen(AColor: COLORREF; AWidth: Integer = 1): HPEN;
var
  I: Integer;
begin
  for I := 0 to GPenCount - 1 do
    if (GPenCache[I].Color = AColor) and (GPenCache[I].Width = AWidth) then
      Exit(GPenCache[I].Handle);

  Result := CreatePen(PS_SOLID, AWidth, AColor);
  if GPenCount < MAX_PEN_CACHE then
  begin
    GPenCache[GPenCount].Color  := AColor;
    GPenCache[GPenCount].Width  := AWidth;
    GPenCache[GPenCount].Handle := Result;
    Inc(GPenCount);
  end
  else
  begin
    DeleteObject(GPenCache[0].Handle);
    GPenCache[0].Color  := AColor;
    GPenCache[0].Width  := AWidth;
    GPenCache[0].Handle := Result;
  end;
end;

function GetCachedFont(ADPI, APointSize: Integer; ABold, AMono: Boolean): HFONT;
var
  I, Weight: Integer;
  FaceName: AnsiString;
begin
  if ADPI < 48 then
    ADPI := BASE_DPI;

  for I := 0 to GFontCount - 1 do
    if (GFontCache[I].DPI = ADPI) and
       (GFontCache[I].PointSize = APointSize) and
       (GFontCache[I].Bold = ABold) and
       (GFontCache[I].Mono = AMono) then
      Exit(GFontCache[I].Handle);

  if ABold then
    Weight := FW_BOLD
  else
    Weight := FW_NORMAL;

  if AMono then
    FaceName := 'Consolas'
  else
    FaceName := 'Segoe UI';

  Result := CreateScaledFont(FaceName, APointSize, ADPI, Weight, AMono);
  if GFontCount < MAX_FONT_CACHE then
  begin
    GFontCache[GFontCount].DPI       := ADPI;
    GFontCache[GFontCount].PointSize := APointSize;
    GFontCache[GFontCount].Bold      := ABold;
    GFontCache[GFontCount].Mono      := AMono;
    GFontCache[GFontCount].Handle    := Result;
    Inc(GFontCount);
  end
  else
  begin
    DeleteObject(GFontCache[0].Handle);
    GFontCache[0].DPI       := ADPI;
    GFontCache[0].PointSize := APointSize;
    GFontCache[0].Bold      := ABold;
    GFontCache[0].Mono      := AMono;
    GFontCache[0].Handle    := Result;
  end;
end;

function AcquireScratchDC(ATargetDC: HDC; AWidth, AHeight: Integer): HDC;
var
  NewW, NewH: Integer;
  NewBmp: HBITMAP;
begin
  if (AWidth <= 0) or (AHeight <= 0) then
    Exit(0);

  if GScratchDC = 0 then
    GScratchDC := CreateCompatibleDC(ATargetDC);

  if (GScratchBmp = 0) or (AWidth > GScratchW) or (AHeight > GScratchH) then
  begin
    NewW := Max(GScratchW, (AWidth + 63) and (not 63));
    NewH := Max(GScratchH, (AHeight + 63) and (not 63));

    NewBmp := CreateCompatibleBitmap(ATargetDC, NewW, NewH);
    if NewBmp <> 0 then
    begin
      if GScratchOldBmp <> 0 then
        SelectObject(GScratchDC, GScratchOldBmp);
      if GScratchBmp <> 0 then
        DeleteObject(GScratchBmp);

      GScratchBmp    := NewBmp;
      GScratchOldBmp := SelectObject(GScratchDC, GScratchBmp);
      GScratchW      := NewW;
      GScratchH      := NewH;
    end;
  end;

  Result := GScratchDC;
end;

procedure CleanupGDICaches;
var
  I: Integer;
begin
  if GScratchDC <> 0 then
  begin
    if GScratchOldBmp <> 0 then
      SelectObject(GScratchDC, GScratchOldBmp);
    DeleteDC(GScratchDC);
    GScratchDC := 0;
  end;
  if GScratchBmp <> 0 then
  begin
    DeleteObject(GScratchBmp);
    GScratchBmp := 0;
  end;
  GScratchOldBmp := 0;
  GScratchW := 0;
  GScratchH := 0;

  for I := 0 to GBrushCount - 1 do
    if GBrushCache[I].Handle <> 0 then
      DeleteObject(GBrushCache[I].Handle);
  GBrushCount := 0;

  for I := 0 to GPenCount - 1 do
    if GPenCache[I].Handle <> 0 then
      DeleteObject(GPenCache[I].Handle);
  GPenCount := 0;

  for I := 0 to GFontCount - 1 do
    if GFontCache[I].Handle <> 0 then
      DeleteObject(GFontCache[I].Handle);
  GFontCount := 0;

  if GDwmLib <> 0 then
  begin
    FreeLibrary(GDwmLib);
    GDwmLib := 0;
  end;
end;

function BlendColor(AColA, AColB: COLORREF; AWeightB: Single): COLORREF; inline;
var
  W, InvW: Single;
  R, G, B: Byte;
begin
  W := EnsureRange(AWeightB, 0.0, 1.0);
  InvW := 1.0 - W;
  R := Byte(Round((AColA and $FF) * InvW + (AColB and $FF) * W));
  G := Byte(Round(((AColA shr 8) and $FF) * InvW + ((AColB shr 8) and $FF) * W));
  B := Byte(Round(((AColA shr 16) and $FF) * InvW + ((AColB shr 16) and $FF) * W));
  Result := COLORREF(R) or (COLORREF(G) shl 8) or (COLORREF(B) shl 16);
end;

procedure FillSolid(ADC: HDC; AL, AT, AR, AB: Integer; AColor: COLORREF); inline;
var
  R: TRect;
begin
  if (AR <= AL) or (AB <= AT) then
    Exit;
  R.Left   := AL;
  R.Top    := AT;
  R.Right  := AR;
  R.Bottom := AB;
  Windows.FillRect(ADC, R, GetCachedBrush(AColor));
end;

procedure FrameSolid(ADC: HDC; AL, AT, AR, AB: Integer; AColor: COLORREF); inline;
var
  R: TRect;
begin
  if (AR <= AL) or (AB <= AT) then
    Exit;
  R.Left   := AL;
  R.Top    := AT;
  R.Right  := AR;
  R.Bottom := AB;
  Windows.FrameRect(ADC, R, GetCachedBrush(AColor));
end;

procedure DrawWideTextBox(
  ADC: HDC;
  const AText: UnicodeString;
  AL, AT, AR, AB: Integer;
  AFont: HFONT;
  AColor: COLORREF;
  AFlags: UINT
); inline;
var
  R: TRect;
  OldFont: HGDIOBJ;
begin
  if Length(AText) = 0 then
    Exit;
  R.Left   := AL;
  R.Top    := AT;
  R.Right  := AR;
  R.Bottom := AB;
  OldFont := SelectObject(ADC, AFont);
  Windows.SetBkMode(ADC, TRANSPARENT);
  Windows.SetTextColor(ADC, AColor);
  Windows.DrawTextW(ADC, PWideChar(AText), Length(AText), R, AFlags);
  SelectObject(ADC, OldFont);
end;

function EnableDarkTitleBar(AWnd: HWND): Boolean;
var
  UseDark: BOOL;
begin
  Result := False;
  if AWnd = 0 then
    Exit;

  if not GDwmChecked then
  begin
    GDwmChecked := True;
    GDwmLib := LoadLibraryA('dwmapi.dll');
    if GDwmLib <> 0 then
      Pointer(pDwmSetWindowAttribute) := GetProcAddress(GDwmLib, 'DwmSetWindowAttribute');
  end;

  if not Assigned(pDwmSetWindowAttribute) then
    Exit;

  UseDark := True;
  if pDwmSetWindowAttribute(AWnd, DWMWA_USE_IMMERSIVE_DARK_MODE_20, @UseDark, SizeOf(UseDark)) = S_OK then
    Exit(True);

  Result := (pDwmSetWindowAttribute(AWnd, DWMWA_USE_IMMERSIVE_DARK_MODE_19, @UseDark, SizeOf(UseDark)) = S_OK);
end;

procedure ApplyDarkThemeToForm(AForm: TCustomForm);
begin
  if AForm = nil then
    Exit;

  AForm.Color := TColor(DARK_COL_BG_WINDOW);
  AForm.Font.Name := 'Segoe UI';
  AForm.Font.Color := TColor(DARK_COL_TEXT_PRIMARY);
  if AForm.HandleAllocated then
    EnableDarkTitleBar(AForm.Handle);
end;

{ TDarkPanel }

constructor TDarkPanel.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csAcceptsControls, csOpaque];
  DoubleBuffered := False;
  Width  := 240;
  Height := 160;

  FHeaderText       := '';
  FHeaderWide       := '';
  FShowHeader       := False;
  FHeaderHeightBase := 24;
  FPanelColor       := DARK_COL_BG_PANEL;
  FBorderColor      := DARK_COL_BORDER;
  FAccentColor      := DARK_COL_ACCENT_CYAN;
  FShowAccentStrip  := False;
end;

procedure TDarkPanel.SetHeaderText(const AValue: string);
begin
  if FHeaderText = AValue then
    Exit;
  FHeaderText := AValue;
  FHeaderWide := UTF8Decode(AValue);
  Invalidate;
end;

procedure TDarkPanel.SetShowHeader(AValue: Boolean);
begin
  if FShowHeader = AValue then
    Exit;
  FShowHeader := AValue;
  Invalidate;
end;

procedure TDarkPanel.SetPanelColor(AValue: COLORREF);
begin
  if FPanelColor = AValue then
    Exit;
  FPanelColor := AValue;
  Invalidate;
end;

procedure TDarkPanel.SetBorderColor(AValue: COLORREF);
begin
  if FBorderColor = AValue then
    Exit;
  FBorderColor := AValue;
  Invalidate;
end;

procedure TDarkPanel.SetAccentColor(AValue: COLORREF);
begin
  if FAccentColor = AValue then
    Exit;
  FAccentColor := AValue;
  Invalidate;
end;

procedure TDarkPanel.SetShowAccentStrip(AValue: Boolean);
begin
  if FShowAccentStrip = AValue then
    Exit;
  FShowAccentStrip := AValue;
  Invalidate;
end;

function TDarkPanel.GetScaledHeaderHeight: Integer;
begin
  if not FShowHeader then
    Exit(0);
  Result := ScalePx(FHeaderHeightBase, GetControlDPI(Self));
end;

procedure TDarkPanel.EraseBackground(DC: HDC);
begin
  // Fully opaque Paint suppresses Win32 background flicker
end;

procedure TDarkPanel.Paint;
var
  DC: HDC;
  DPI, HdrH, PadX, StripW: Integer;
  FontHdr: HFONT;
begin
  DC := Canvas.Handle;
  DPI := GetControlDPI(Self);

  FillSolid(DC, 0, 0, Width, Height, FPanelColor);

  if FShowHeader then
  begin
    HdrH := ScalePx(FHeaderHeightBase, DPI);
    FillSolid(DC, 1, 1, Width - 1, HdrH, DARK_COL_BG_HEADER);
    FillSolid(DC, 1, HdrH, Width - 1, HdrH + 1, FBorderColor);

    if FShowAccentStrip then
    begin
      StripW := Max(2, ScalePx(3, DPI));
      FillSolid(DC, 1, 1, 1 + StripW, HdrH, FAccentColor);
      PadX := StripW + ScalePx(7, DPI);
    end
    else
      PadX := ScalePx(8, DPI);

    FontHdr := GetCachedFont(DPI, 9, True, False);
    DrawWideTextBox(
      DC, FHeaderWide,
      PadX, 1, Width - ScalePx(6, DPI), HdrH,
      FontHdr, DARK_COL_TEXT_PRIMARY,
      DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS
    );
  end
  else if FShowAccentStrip then
  begin
    StripW := Max(2, ScalePx(3, DPI));
    FillSolid(DC, 1, 1, 1 + StripW, Height - 1, FAccentColor);
  end;

  FrameSolid(DC, 0, 0, Width, Height, FBorderColor);
end;

{ TDarkButton }

constructor TDarkButton.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := False;
  TabStop := True;
  Cursor  := crHandPoint;
  Width   := 110;
  Height  := 30;

  FButtonStyle    := dbsDefault;
  FActive         := False;
  FHovered        := False;
  FPressed        := False;
  FShowAccentBar  := False;
  FSubCaption     := '';
  FCaptionWide    := '';
  FSubCaptionWide := '';
  FFontSizePt     := 9;
  FMonoFont       := False;
end;

procedure TDarkButton.SetButtonStyle(AValue: TDarkButtonStyle);
begin
  if FButtonStyle = AValue then
    Exit;
  FButtonStyle := AValue;
  Invalidate;
end;

procedure TDarkButton.SetActive(AValue: Boolean);
begin
  if FActive = AValue then
    Exit;
  FActive := AValue;
  Invalidate;
end;

procedure TDarkButton.SetShowAccentBar(AValue: Boolean);
begin
  if FShowAccentBar = AValue then
    Exit;
  FShowAccentBar := AValue;
  Invalidate;
end;

procedure TDarkButton.SetSubCaption(const AValue: string);
begin
  if FSubCaption = AValue then
    Exit;
  FSubCaption := AValue;
  FSubCaptionWide := UTF8Decode(AValue);
  Invalidate;
end;

procedure TDarkButton.SetFontSizePt(AValue: Integer);
begin
  if (AValue < 6) or (FFontSizePt = AValue) then
    Exit;
  FFontSizePt := AValue;
  Invalidate;
end;

procedure TDarkButton.SetMonoFont(AValue: Boolean);
begin
  if FMonoFont = AValue then
    Exit;
  FMonoFont := AValue;
  Invalidate;
end;

function TDarkButton.GetAccentColor: COLORREF;
begin
  case FButtonStyle of
    dbsPrimary: Result := DARK_COL_ACCENT_CYAN;
    dbsSuccess: Result := DARK_COL_ACCENT_GREEN;
    dbsWarning: Result := DARK_COL_ACCENT_AMBER;
    dbsDanger:  Result := DARK_COL_ACCENT_RED;
  else
    Result := DARK_COL_ACCENT_BLUE;
  end;
end;

procedure TDarkButton.EraseBackground(DC: HDC);
begin
end;

procedure TDarkButton.TextChanged;
begin
  inherited TextChanged;
  FCaptionWide := UTF8Decode(Caption);
  Invalidate;
end;

procedure TDarkButton.EnabledChanged;
begin
  inherited EnabledChanged;
  if not Enabled then
  begin
    FHovered := False;
    FPressed := False;
  end;
  Invalidate;
end;

procedure TDarkButton.MouseEnter;
begin
  inherited MouseEnter;
  if Enabled and (not FHovered) then
  begin
    FHovered := True;
    Invalidate;
  end;
end;

procedure TDarkButton.MouseLeave;
begin
  inherited MouseLeave;
  if FHovered or FPressed then
  begin
    FHovered := False;
    FPressed := False;
    Invalidate;
  end;
end;

procedure TDarkButton.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Enabled and (Button = mbLeft) then
  begin
    if CanFocus then
      SetFocus;
    FPressed := True;
    Invalidate;
  end;
end;

procedure TDarkButton.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  WasPressed: Boolean;
begin
  WasPressed := FPressed;
  if FPressed then
  begin
    FPressed := False;
    Invalidate;
  end;
  inherited MouseUp(Button, Shift, X, Y);
  if WasPressed and Enabled and (Button = mbLeft) and
     (X >= 0) and (Y >= 0) and (X < Width) and (Y < Height) then
    Click;
end;

procedure TDarkButton.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited KeyDown(Key, Shift);
  if Enabled and ((Key = VK_SPACE) or (Key = VK_RETURN)) then
  begin
    Key := 0;
    Click;
  end;
end;

procedure TDarkButton.DoEnter;
begin
  inherited DoEnter;
  Invalidate;
end;

procedure TDarkButton.DoExit;
begin
  inherited DoExit;
  Invalidate;
end;

procedure TDarkButton.Paint;
var
  TargetDC, DC: HDC;
  DPI, AccentW, TextLeft, MidY: Integer;
  BgCol, BorderCol, TextCol, AccentCol: COLORREF;
  MainFont, SubFont: HFONT;
begin
  if (Width <= 0) or (Height <= 0) then
    Exit;

  TargetDC := Canvas.Handle;
  DC := AcquireScratchDC(TargetDC, Width, Height);
  if DC = 0 then
    DC := TargetDC;

  DPI := GetControlDPI(Self);
  AccentCol := GetAccentColor;

  if not Enabled then
  begin
    BgCol     := DARK_COL_BG_PRESSED;
    BorderCol := DARK_COL_BORDER;
    TextCol   := DARK_COL_TEXT_DISABLED;
  end
  else if FPressed then
  begin
    BgCol     := BlendColor(DARK_COL_BG_PRESSED, AccentCol, 0.22);
    BorderCol := AccentCol;
    TextCol   := DARK_COL_TEXT_PRIMARY;
  end
  else if FActive then
  begin
    BgCol     := BlendColor(DARK_COL_BG_ELEVATED, AccentCol, 0.28);
    BorderCol := AccentCol;
    TextCol   := DARK_COL_TEXT_PRIMARY;
  end
  else if FHovered then
  begin
    if FButtonStyle = dbsDefault then
    begin
      BgCol     := DARK_COL_BG_HOVER;
      BorderCol := DARK_COL_BORDER_HI;
    end
    else
    begin
      BgCol     := BlendColor(DARK_COL_BG_HOVER, AccentCol, 0.24);
      BorderCol := AccentCol;
    end;
    TextCol := DARK_COL_TEXT_PRIMARY;
  end
  else
  begin
    if FButtonStyle = dbsDefault then
    begin
      BgCol     := DARK_COL_BG_ELEVATED;
      BorderCol := DARK_COL_BORDER;
    end
    else
    begin
      BgCol     := BlendColor(DARK_COL_BG_ELEVATED, AccentCol, 0.14);
      BorderCol := BlendColor(DARK_COL_BORDER, AccentCol, 0.45);
    end;
    TextCol := DARK_COL_TEXT_PRIMARY;
  end;

  if Focused and Enabled then
    BorderCol := DARK_COL_BORDER_FOCUS;

  FillSolid(DC, 0, 0, Width, Height, BgCol);

  TextLeft := ScalePx(6, DPI);
  if (FShowAccentBar or FActive) and Enabled then
  begin
    AccentW := Max(2, ScalePx(3, DPI));
    FillSolid(DC, 1, 1, 1 + AccentW, Height - 1, AccentCol);
    Inc(TextLeft, AccentW);
  end;

  FrameSolid(DC, 0, 0, Width, Height, BorderCol);

  MainFont := GetCachedFont(DPI, FFontSizePt, True, FMonoFont);
  if Length(FSubCaptionWide) = 0 then
  begin
    DrawWideTextBox(
      DC, FCaptionWide,
      TextLeft, 1, Width - ScalePx(6, DPI), Height - 1,
      MainFont, TextCol,
      DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS
    );
  end
  else
  begin
    MidY := (Height * 56) div 100;
    SubFont := GetCachedFont(DPI, Max(7, FFontSizePt - 2), False, True);
    DrawWideTextBox(
      DC, FCaptionWide,
      TextLeft, 2, Width - ScalePx(6, DPI), MidY,
      MainFont, TextCol,
      DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS
    );
    DrawWideTextBox(
      DC, FSubCaptionWide,
      TextLeft, MidY - 1, Width - ScalePx(6, DPI), Height - 2,
      SubFont, DARK_COL_TEXT_MUTED,
      DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS
    );
  end;

  if DC <> TargetDC then
    Windows.BitBlt(TargetDC, 0, 0, Width, Height, DC, 0, 0, SRCCOPY);
end;

{ TDarkProgressBar }

constructor TDarkProgressBar.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := False;
  Width  := 180;
  Height := 26;

  FMinValue          := 0.0;
  FMaxValue          := 100.0;
  FValue             := 0.0;
  FWarningThreshold  := 35.0;
  FCriticalThreshold := 15.0;
  FAutoSeverityColor := True;
  FInvertSeverity    := False;
  FShowThresholds    := False;
  FSegmented         := False;
  FBarColor          := DARK_COL_ACCENT_CYAN;
  FLabelText         := '';
  FValueText         := '';
  FLabelWide         := '';
  FValueWide         := '';
end;

procedure TDarkProgressBar.SetMinValue(AValue: Double);
begin
  if FMinValue = AValue then
    Exit;
  FMinValue := AValue;
  Invalidate;
end;

procedure TDarkProgressBar.SetMaxValue(AValue: Double);
begin
  if FMaxValue = AValue then
    Exit;
  FMaxValue := AValue;
  Invalidate;
end;

procedure TDarkProgressBar.SetValue(AValue: Double);
begin
  if SameValue(FValue, AValue, 1e-4) then
    Exit;
  FValue := AValue;
  Invalidate;
end;

procedure TDarkProgressBar.SetLabelText(const AValue: string);
begin
  if FLabelText = AValue then
    Exit;
  FLabelText := AValue;
  FLabelWide := UTF8Decode(AValue);
  Invalidate;
end;

procedure TDarkProgressBar.SetValueText(const AValue: string);
begin
  if FValueText = AValue then
    Exit;
  FValueText := AValue;
  FValueWide := UTF8Decode(AValue);
  Invalidate;
end;

procedure TDarkProgressBar.SetBarColor(AValue: COLORREF);
begin
  if FBarColor = AValue then
    Exit;
  FBarColor := AValue;
  Invalidate;
end;

procedure TDarkProgressBar.SetAutoSeverityColor(AValue: Boolean);
begin
  if FAutoSeverityColor = AValue then
    Exit;
  FAutoSeverityColor := AValue;
  Invalidate;
end;

procedure TDarkProgressBar.SetInvertSeverity(AValue: Boolean);
begin
  if FInvertSeverity = AValue then
    Exit;
  FInvertSeverity := AValue;
  Invalidate;
end;

procedure TDarkProgressBar.SetSegmented(AValue: Boolean);
begin
  if FSegmented = AValue then
    Exit;
  FSegmented := AValue;
  Invalidate;
end;

procedure TDarkProgressBar.SetState(AValue: Double; const AValueText: string);
var
  AChanged: Boolean;
begin
  AChanged := (not SameValue(FValue, AValue, 1e-4)) or (FValueText <> AValueText);
  if not AChanged then
    Exit;
  FValue     := AValue;
  FValueText := AValueText;
  FValueWide := UTF8Decode(AValueText);
  Invalidate;
end;

function TDarkProgressBar.CalcNormalized(AVal: Double): Double;
var
  Span: Double;
begin
  Span := FMaxValue - FMinValue;
  if Span <= 1e-9 then
    Exit(0.0);
  Result := EnsureRange((AVal - FMinValue) / Span, 0.0, 1.0);
end;

function TDarkProgressBar.ResolveFillColor: COLORREF;
begin
  if not FAutoSeverityColor then
    Exit(FBarColor);

  if FInvertSeverity then
  begin
    // Higher is worse (e.g. Temperature, CO2 ppm)
    if FValue >= FCriticalThreshold then
      Result := DARK_COL_ACCENT_RED
    else if FValue >= FWarningThreshold then
      Result := DARK_COL_ACCENT_AMBER
    else
      Result := DARK_COL_ACCENT_GREEN;
  end
  else
  begin
    // Lower is worse (e.g. Integrity, Battery SoC, O2, Stamina)
    if FValue <= FCriticalThreshold then
      Result := DARK_COL_ACCENT_RED
    else if FValue <= FWarningThreshold then
      Result := DARK_COL_ACCENT_AMBER
    else
      Result := DARK_COL_ACCENT_GREEN;
  end;
end;

procedure TDarkProgressBar.EraseBackground(DC: HDC);
begin
end;

procedure TDarkProgressBar.Paint;
var
  TargetDC, DC: HDC;
  DPI, BarTop, BarH, FillW, SegStep, SX, MarkX: Integer;
  FillCol: COLORREF;
  HasHeader: Boolean;
  LblFont, ValFont: HFONT;
begin
  if (Width <= 0) or (Height <= 0) then
    Exit;

  TargetDC := Canvas.Handle;
  DC := AcquireScratchDC(TargetDC, Width, Height);
  if DC = 0 then
    DC := TargetDC;

  DPI := GetControlDPI(Self);
  FillSolid(DC, 0, 0, Width, Height, DARK_COL_BG_PANEL);

  HasHeader := (Length(FLabelWide) > 0) or (Length(FValueWide) > 0);
  if HasHeader then
  begin
    BarTop := ScalePx(15, DPI);
    BarH   := Max(ScalePx(6, DPI), Height - BarTop - 1);
    LblFont := GetCachedFont(DPI, 8, False, False);
    ValFont := GetCachedFont(DPI, 8, True, True);

    if Length(FLabelWide) > 0 then
      DrawWideTextBox(
        DC, FLabelWide,
        0, 0, (Width * 65) div 100, BarTop - 1,
        LblFont, DARK_COL_TEXT_SECONDARY,
        DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS
      );

    if Length(FValueWide) > 0 then
      DrawWideTextBox(
        DC, FValueWide,
        (Width * 35) div 100, 0, Width, BarTop - 1,
        ValFont, DARK_COL_TEXT_PRIMARY,
        DT_RIGHT or DT_VCENTER or DT_SINGLELINE
      );
  end
  else
  begin
    BarTop := 0;
    BarH   := Height;
  end;

  // Bar trough & border
  FillSolid(DC, 0, BarTop, Width, BarTop + BarH, DARK_COL_BG_TRACK);
  FrameSolid(DC, 0, BarTop, Width, BarTop + BarH, DARK_COL_BORDER);

  // Active fill
  FillCol := ResolveFillColor;
  FillW := Round((Width - 2) * CalcNormalized(FValue));
  if FillW > 0 then
    FillSolid(DC, 1, BarTop + 1, 1 + FillW, BarTop + BarH - 1, FillCol);

  // Optional CAD segment divider ticks
  if FSegmented and (Width > 20) then
  begin
    SegStep := Max(6, ScalePx(10, DPI));
    SX := SegStep;
    while SX < (Width - 2) do
    begin
      FillSolid(DC, SX, BarTop + 1, SX + 1, BarTop + BarH - 1, DARK_COL_BG_PANEL);
      Inc(SX, SegStep);
    end;
  end;

  // Optional threshold markers
  if FShowThresholds and (Width > 8) then
  begin
    MarkX := 1 + Round((Width - 2) * CalcNormalized(FWarningThreshold));
    FillSolid(DC, MarkX, BarTop + 1, MarkX + 1, BarTop + BarH - 1, DARK_COL_ACCENT_AMBER);
    MarkX := 1 + Round((Width - 2) * CalcNormalized(FCriticalThreshold));
    FillSolid(DC, MarkX, BarTop + 1, MarkX + 1, BarTop + BarH - 1, DARK_COL_ACCENT_RED);
  end;

  if DC <> TargetDC then
    Windows.BitBlt(TargetDC, 0, 0, Width, Height, DC, 0, 0, SRCCOPY);
end;

{ TDarkSlider }

constructor TDarkSlider.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := False;
  TabStop := True;
  Cursor  := crHandPoint;
  Width   := 180;
  Height  := 34;

  FMinValue    := 0.0;
  FMaxValue    := 100.0;
  FValue       := 50.0;
  FStepSize    := 1.0;
  FDecimals    := 0;
  FLabelText   := '';
  FUnitSuffix  := '';
  FLabelWide   := '';
  FAccentColor := DARK_COL_ACCENT_CYAN;
  FHovered     := False;
  FDragging    := False;
  FOnChange    := nil;
  UpdateReadoutCache;
end;

procedure TDarkSlider.UpdateReadoutCache;
var
  FmtStr: string;
begin
  if FDecimals <= 0 then
    FmtStr := IntToStr(Round(FValue)) + FUnitSuffix
  else
    FmtStr := FloatToStrF(FValue, ffFixed, 8, FDecimals) + FUnitSuffix;
  FReadoutWide := UTF8Decode(FmtStr);
end;

procedure TDarkSlider.SetMinValue(AValue: Double);
begin
  if FMinValue = AValue then
    Exit;
  FMinValue := AValue;
  if FValue < FMinValue then
    SetValueInternal(FMinValue, False)
  else
    Invalidate;
end;

procedure TDarkSlider.SetMaxValue(AValue: Double);
begin
  if FMaxValue = AValue then
    Exit;
  FMaxValue := AValue;
  if FValue > FMaxValue then
    SetValueInternal(FMaxValue, False)
  else
    Invalidate;
end;

procedure TDarkSlider.SetValue(AValue: Double);
begin
  SetValueInternal(AValue, True);
end;

procedure TDarkSlider.SetValueSilent(AValue: Double);
begin
  SetValueInternal(AValue, False);
end;

procedure TDarkSlider.SetValueInternal(AValue: Double; ATriggerEvent: Boolean);
var
  Clamped: Double;
begin
  Clamped := EnsureRange(AValue, FMinValue, FMaxValue);
  if FStepSize > 1e-9 then
    Clamped := EnsureRange(
      FMinValue + Round((Clamped - FMinValue) / FStepSize) * FStepSize,
      FMinValue,
      FMaxValue
    );

  if SameValue(FValue, Clamped, 1e-6) then
    Exit;

  FValue := Clamped;
  UpdateReadoutCache;
  Invalidate;

  if ATriggerEvent and Assigned(FOnChange) then
    FOnChange(Self);
end;

procedure TDarkSlider.SetLabelText(const AValue: string);
begin
  if FLabelText = AValue then
    Exit;
  FLabelText := AValue;
  FLabelWide := UTF8Decode(AValue);
  Invalidate;
end;

procedure TDarkSlider.SetUnitSuffix(const AValue: string);
begin
  if FUnitSuffix = AValue then
    Exit;
  FUnitSuffix := AValue;
  UpdateReadoutCache;
  Invalidate;
end;

procedure TDarkSlider.SetDecimals(AValue: Integer);
begin
  AValue := EnsureRange(AValue, 0, 4);
  if FDecimals = AValue then
    Exit;
  FDecimals := AValue;
  UpdateReadoutCache;
  Invalidate;
end;

procedure TDarkSlider.SetAccentColor(AValue: COLORREF);
begin
  if FAccentColor = AValue then
    Exit;
  FAccentColor := AValue;
  Invalidate;
end;

procedure TDarkSlider.GetTrackRect(out ARect: TRect);
var
  DPI, PadX, TrackY, TrackH: Integer;
begin
  DPI    := GetControlDPI(Self);
  PadX   := ScalePx(6, DPI);
  TrackH := Max(4, ScalePx(5, DPI));
  if Length(FLabelWide) > 0 then
    TrackY := ScalePx(22, DPI)
  else
    TrackY := (Height - TrackH) shr 1;

  ARect.Left   := PadX;
  ARect.Top    := TrackY;
  ARect.Right  := Max(PadX + 8, Width - PadX);
  ARect.Bottom := TrackY + TrackH;
end;

procedure TDarkSlider.ApplyMouseX(AX: Integer);
var
  TR: TRect;
  Span: Integer;
  Frac01: Double;
begin
  GetTrackRect(TR);
  Span := Max(1, TR.Right - TR.Left);
  Frac01 := EnsureRange((AX - TR.Left) / Span, 0.0, 1.0);
  SetValueInternal(FMinValue + Frac01 * (FMaxValue - FMinValue), True);
end;

procedure TDarkSlider.EraseBackground(DC: HDC);
begin
end;

procedure TDarkSlider.EnabledChanged;
begin
  inherited EnabledChanged;
  if not Enabled then
  begin
    FHovered  := False;
    FDragging := False;
  end;
  Invalidate;
end;

procedure TDarkSlider.MouseEnter;
begin
  inherited MouseEnter;
  if Enabled and (not FHovered) then
  begin
    FHovered := True;
    Invalidate;
  end;
end;

procedure TDarkSlider.MouseLeave;
begin
  inherited MouseLeave;
  if FHovered then
  begin
    FHovered := False;
    Invalidate;
  end;
end;

procedure TDarkSlider.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Enabled and (Button = mbLeft) then
  begin
    if CanFocus then
      SetFocus;
    FDragging := True;
    ApplyMouseX(X);
  end;
end;

procedure TDarkSlider.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseMove(Shift, X, Y);
  if Enabled and FDragging then
    ApplyMouseX(X);
end;

procedure TDarkSlider.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if FDragging and (Button = mbLeft) then
  begin
    FDragging := False;
    Invalidate;
  end;
end;

function TDarkSlider.DoMouseWheel(
  Shift: TShiftState;
  WheelDelta: Integer;
  MousePos: TPoint
): Boolean;
var
  Step: Double;
begin
  Result := inherited DoMouseWheel(Shift, WheelDelta, MousePos);
  if (not Enabled) or (WheelDelta = 0) then
    Exit;

  if FStepSize > 1e-9 then
    Step := FStepSize
  else
    Step := (FMaxValue - FMinValue) * 0.05;

  if WheelDelta > 0 then
    SetValueInternal(FValue + Step, True)
  else
    SetValueInternal(FValue - Step, True);

  Result := True;
end;

procedure TDarkSlider.KeyDown(var Key: Word; Shift: TShiftState);
var
  Step: Double;
begin
  inherited KeyDown(Key, Shift);
  if not Enabled then
    Exit;

  if FStepSize > 1e-9 then
    Step := FStepSize
  else
    Step := (FMaxValue - FMinValue) * 0.05;

  case Key of
    VK_LEFT, VK_DOWN:
      begin
        SetValueInternal(FValue - Step, True);
        Key := 0;
      end;
    VK_RIGHT, VK_UP:
      begin
        SetValueInternal(FValue + Step, True);
        Key := 0;
      end;
    VK_HOME:
      begin
        SetValueInternal(FMinValue, True);
        Key := 0;
      end;
    VK_END:
      begin
        SetValueInternal(FMaxValue, True);
        Key := 0;
      end;
  end;
end;

procedure TDarkSlider.DoEnter;
begin
  inherited DoEnter;
  Invalidate;
end;

procedure TDarkSlider.DoExit;
begin
  inherited DoExit;
  Invalidate;
end;

procedure TDarkSlider.Paint;
var
  TargetDC, DC: HDC;
  DPI, ThumbX, ThumbW, ThumbH, ThumbY, FillR: Integer;
  TR: TRect;
  Span, Norm: Double;
  ActiveCol, ThumbBg, ThumbBorder: COLORREF;
  LblFont, ValFont: HFONT;
begin
  if (Width <= 0) or (Height <= 0) then
    Exit;

  TargetDC := Canvas.Handle;
  DC := AcquireScratchDC(TargetDC, Width, Height);
  if DC = 0 then
    DC := TargetDC;

  DPI := GetControlDPI(Self);
  FillSolid(DC, 0, 0, Width, Height, DARK_COL_BG_PANEL);

  // Header label & live numeric readout
  if Length(FLabelWide) > 0 then
  begin
    LblFont := GetCachedFont(DPI, 8, False, False);
    ValFont := GetCachedFont(DPI, 8, True, True);
    DrawWideTextBox(
      DC, FLabelWide,
      ScalePx(2, DPI), 0, (Width * 68) div 100, ScalePx(15, DPI),
      LblFont, DARK_COL_TEXT_SECONDARY,
      DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS
    );
    DrawWideTextBox(
      DC, FReadoutWide,
      (Width * 45) div 100, 0, Width - ScalePx(2, DPI), ScalePx(15, DPI),
      ValFont, DARK_COL_TEXT_PRIMARY,
      DT_RIGHT or DT_VCENTER or DT_SINGLELINE
    );
  end;

  GetTrackRect(TR);
  Span := FMaxValue - FMinValue;
  if Span > 1e-9 then
    Norm := EnsureRange((FValue - FMinValue) / Span, 0.0, 1.0)
  else
    Norm := 0.0;

  if Enabled then
    ActiveCol := FAccentColor
  else
    ActiveCol := DARK_COL_TEXT_DISABLED;

  // Recessed track background & border
  FillSolid(DC, TR.Left, TR.Top, TR.Right, TR.Bottom, DARK_COL_BG_TRACK);
  FrameSolid(DC, TR.Left, TR.Top, TR.Right, TR.Bottom, DARK_COL_BORDER);

  // Active filled track segment
  ThumbX := TR.Left + Round((TR.Right - TR.Left) * Norm);
  FillR  := Max(TR.Left + 1, ThumbX);
  if FillR > (TR.Left + 1) then
    FillSolid(DC, TR.Left + 1, TR.Top + 1, FillR, TR.Bottom - 1, ActiveCol);

  // Precision rectangular aerospace thumb handle
  ThumbW := Max(8, ScalePx(10, DPI));
  ThumbH := Max(12, ScalePx(14, DPI));
  ThumbY := ((TR.Top + TR.Bottom) shr 1) - (ThumbH shr 1);

  if not Enabled then
  begin
    ThumbBg     := DARK_COL_BG_ELEVATED;
    ThumbBorder := DARK_COL_BORDER;
  end
  else if FDragging or FHovered or Focused then
  begin
    ThumbBg     := DARK_COL_TEXT_PRIMARY;
    ThumbBorder := ActiveCol;
  end
  else
  begin
    ThumbBg     := DARK_COL_TEXT_SECONDARY;
    ThumbBorder := ActiveCol;
  end;

  FillSolid(DC, ThumbX - (ThumbW shr 1), ThumbY, ThumbX + (ThumbW shr 1), ThumbY + ThumbH, ThumbBg);
  FrameSolid(DC, ThumbX - (ThumbW shr 1), ThumbY, ThumbX + (ThumbW shr 1), ThumbY + ThumbH, ThumbBorder);

  if DC <> TargetDC then
    Windows.BitBlt(TargetDC, 0, 0, Width, Height, DC, 0, 0, SRCCOPY);
end;

{ TDarkToggleSwitch }

constructor TDarkToggleSwitch.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := False;
  TabStop := True;
  Cursor  := crHandPoint;
  Width   := 160;
  Height  := 26;

  FChecked     := False;
  FHovered     := False;
  FOnText      := 'ON';
  FOffText     := 'OFF';
  FOnWide      := 'ON';
  FOffWide     := 'OFF';
  FCaptionWide := '';
  FOnColor     := DARK_COL_ACCENT_GREEN;
  FOffColor    := DARK_COL_TEXT_MUTED;
  FOnChange    := nil;
end;

procedure TDarkToggleSwitch.SetChecked(AValue: Boolean);
begin
  SetCheckedInternal(AValue, True);
end;

procedure TDarkToggleSwitch.SetCheckedSilent(AValue: Boolean);
begin
  SetCheckedInternal(AValue, False);
end;

procedure TDarkToggleSwitch.SetCheckedInternal(AValue: Boolean; ATriggerEvent: Boolean);
begin
  if FChecked = AValue then
    Exit;
  FChecked := AValue;
  Invalidate;
  if ATriggerEvent and Assigned(FOnChange) then
    FOnChange(Self);
end;

procedure TDarkToggleSwitch.SetOnText(const AValue: string);
begin
  if FOnText = AValue then
    Exit;
  FOnText := AValue;
  FOnWide := UTF8Decode(AValue);
  Invalidate;
end;

procedure TDarkToggleSwitch.SetOffText(const AValue: string);
begin
  if FOffText = AValue then
    Exit;
  FOffText := AValue;
  FOffWide := UTF8Decode(AValue);
  Invalidate;
end;

procedure TDarkToggleSwitch.SetOnColor(AValue: COLORREF);
begin
  if FOnColor = AValue then
    Exit;
  FOnColor := AValue;
  Invalidate;
end;

procedure TDarkToggleSwitch.SetOffColor(AValue: COLORREF);
begin
  if FOffColor = AValue then
    Exit;
  FOffColor := AValue;
  Invalidate;
end;

procedure TDarkToggleSwitch.EraseBackground(DC: HDC);
begin
end;

procedure TDarkToggleSwitch.TextChanged;
begin
  inherited TextChanged;
  FCaptionWide := UTF8Decode(Caption);
  Invalidate;
end;

procedure TDarkToggleSwitch.EnabledChanged;
begin
  inherited EnabledChanged;
  if not Enabled then
    FHovered := False;
  Invalidate;
end;

procedure TDarkToggleSwitch.MouseEnter;
begin
  inherited MouseEnter;
  if Enabled and (not FHovered) then
  begin
    FHovered := True;
    Invalidate;
  end;
end;

procedure TDarkToggleSwitch.MouseLeave;
begin
  inherited MouseLeave;
  if FHovered then
  begin
    FHovered := False;
    Invalidate;
  end;
end;

procedure TDarkToggleSwitch.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Enabled and (Button = mbLeft) then
  begin
    if CanFocus then
      SetFocus;
    SetCheckedInternal(not FChecked, True);
  end;
end;

procedure TDarkToggleSwitch.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited KeyDown(Key, Shift);
  if Enabled and ((Key = VK_SPACE) or (Key = VK_RETURN)) then
  begin
    Key := 0;
    SetCheckedInternal(not FChecked, True);
  end;
end;

procedure TDarkToggleSwitch.DoEnter;
begin
  inherited DoEnter;
  Invalidate;
end;

procedure TDarkToggleSwitch.DoExit;
begin
  inherited DoExit;
  Invalidate;
end;

procedure TDarkToggleSwitch.Paint;
var
  TargetDC, DC: HDC;
  DPI, SwW, SwH, SwX, SwY, KnobW, KnobX: Integer;
  BgCol, BorderCol, StateCol, TextCol: COLORREF;
  LblFont, StateFont: HFONT;
  StateWide: UnicodeString;
begin
  if (Width <= 0) or (Height <= 0) then
    Exit;

  TargetDC := Canvas.Handle;
  DC := AcquireScratchDC(TargetDC, Width, Height);
  if DC = 0 then
    DC := TargetDC;

  DPI := GetControlDPI(Self);
  FillSolid(DC, 0, 0, Width, Height, DARK_COL_BG_PANEL);

  SwW := ScalePx(52, DPI);
  SwH := Min(Height - 2, ScalePx(18, DPI));
  SwX := Width - SwW - 1;
  SwY := (Height - SwH) shr 1;

  if Length(FCaptionWide) > 0 then
  begin
    LblFont := GetCachedFont(DPI, 9, False, False);
    if Enabled then
      TextCol := DARK_COL_TEXT_PRIMARY
    else
      TextCol := DARK_COL_TEXT_DISABLED;

    DrawWideTextBox(
      DC, FCaptionWide,
      2, 0, SwX - ScalePx(6, DPI), Height,
      LblFont, TextCol,
      DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS
    );
  end;

  if FChecked then
  begin
    StateCol  := FOnColor;
    StateWide := FOnWide;
  end
  else
  begin
    StateCol  := FOffColor;
    StateWide := FOffWide;
  end;

  if not Enabled then
  begin
    BgCol     := DARK_COL_BG_PRESSED;
    BorderCol := DARK_COL_BORDER;
    StateCol  := DARK_COL_TEXT_DISABLED;
  end
  else
  begin
    if FChecked then
      BgCol := BlendColor(DARK_COL_BG_TRACK, StateCol, 0.24)
    else
      BgCol := DARK_COL_BG_TRACK;

    if Focused then
      BorderCol := DARK_COL_BORDER_FOCUS
    else if FHovered or FChecked then
      BorderCol := StateCol
    else
      BorderCol := DARK_COL_BORDER_HI;
  end;

  FillSolid(DC, SwX, SwY, SwX + SwW, SwY + SwH, BgCol);
  FrameSolid(DC, SwX, SwY, SwX + SwW, SwY + SwH, BorderCol);

  KnobW := Max(10, ScalePx(14, DPI));
  if FChecked then
    KnobX := SwX + SwW - KnobW - 2
  else
    KnobX := SwX + 2;

  FillSolid(DC, KnobX, SwY + 2, KnobX + KnobW, SwY + SwH - 2, StateCol);

  StateFont := GetCachedFont(DPI, 7, True, True);
  if FChecked then
    DrawWideTextBox(
      DC, StateWide,
      SwX + 3, SwY, KnobX - 1, SwY + SwH,
      StateFont, DARK_COL_TEXT_PRIMARY,
      DT_CENTER or DT_VCENTER or DT_SINGLELINE
    )
  else
    DrawWideTextBox(
      DC, StateWide,
      KnobX + KnobW + 1, SwY, SwX + SwW - 2, SwY + SwH,
      StateFont, DARK_COL_TEXT_MUTED,
      DT_CENTER or DT_VCENTER or DT_SINGLELINE
    );

  if DC <> TargetDC then
    Windows.BitBlt(TargetDC, 0, 0, Width, Height, DC, 0, 0, SRCCOPY);
end;

{ TDarkStatusBadge }

constructor TDarkStatusBadge.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := False;
  Width  := 96;
  Height := 22;

  FBadgeStyle  := bsNeutral;
  FCaptionWide := '';
  FShowDot     := True;
end;

procedure TDarkStatusBadge.SetBadgeStyle(AValue: TDarkBadgeStyle);
begin
  if FBadgeStyle = AValue then
    Exit;
  FBadgeStyle := AValue;
  Invalidate;
end;

procedure TDarkStatusBadge.SetShowDot(AValue: Boolean);
begin
  if FShowDot = AValue then
    Exit;
  FShowDot := AValue;
  Invalidate;
end;

procedure TDarkStatusBadge.SetStatus(AStyle: TDarkBadgeStyle; const AText: string);
begin
  if (FBadgeStyle = AStyle) and (Caption = AText) then
    Exit;
  FBadgeStyle := AStyle;
  Caption     := AText;
  Invalidate;
end;

procedure TDarkStatusBadge.EraseBackground(DC: HDC);
begin
end;

procedure TDarkStatusBadge.TextChanged;
begin
  inherited TextChanged;
  FCaptionWide := UTF8Decode(Caption);
  Invalidate;
end;

procedure TDarkStatusBadge.Paint;
var
  TargetDC, DC: HDC;
  DPI, DotSz, DotX, DotY, TextL: Integer;
  AccentCol, BgCol, TextCol: COLORREF;
  BadgeFont: HFONT;
begin
  if (Width <= 0) or (Height <= 0) then
    Exit;

  TargetDC := Canvas.Handle;
  DC := AcquireScratchDC(TargetDC, Width, Height);
  if DC = 0 then
    DC := TargetDC;

  DPI := GetControlDPI(Self);

  case FBadgeStyle of
    bsNominal:  AccentCol := DARK_COL_ACCENT_GREEN;
    bsInfo:     AccentCol := DARK_COL_ACCENT_CYAN;
    bsWarning:  AccentCol := DARK_COL_ACCENT_AMBER;
    bsCritical: AccentCol := DARK_COL_ACCENT_RED;
  else
    AccentCol := DARK_COL_TEXT_MUTED;
  end;

  BgCol   := BlendColor(DARK_COL_BG_PANEL, AccentCol, 0.18);
  TextCol := BlendColor(DARK_COL_TEXT_PRIMARY, AccentCol, 0.35);

  FillSolid(DC, 0, 0, Width, Height, BgCol);
  FrameSolid(DC, 0, 0, Width, Height, BlendColor(DARK_COL_BORDER, AccentCol, 0.65));

  TextL := ScalePx(6, DPI);
  if FShowDot then
  begin
    DotSz := Max(4, ScalePx(6, DPI));
    DotX  := ScalePx(6, DPI);
    DotY  := (Height - DotSz) shr 1;
    FillSolid(DC, DotX, DotY, DotX + DotSz, DotY + DotSz, AccentCol);
    TextL := DotX + DotSz + ScalePx(5, DPI);
  end;

  BadgeFont := GetCachedFont(DPI, 8, True, True);
  DrawWideTextBox(
    DC, FCaptionWide,
    TextL, 1, Width - ScalePx(4, DPI), Height - 1,
    BadgeFont, TextCol,
    DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS
  );

  if DC <> TargetDC then
    Windows.BitBlt(TargetDC, 0, 0, Width, Height, DC, 0, 0, SRCCOPY);
end;

finalization
  CleanupGDICaches;

end.

