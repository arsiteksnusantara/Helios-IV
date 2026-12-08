unit uDPIHelper;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses
  Windows,
  SysUtils,
  Controls,
  Forms;

const
  BASE_DPI               = 96;
  BASE_DPI_FLOAT: Single = 96.0;
  INV_BASE_DPI: Single   = 1.0 / 96.0;
  WM_DPICHANGED          = $02E0;

type
  { TDPIContext
    Lightweight, zero-allocation stack record caching DPI scale factors for
    forms, custom controls, and Win32 GDI renderers. Avoids repeated Win32 API
    lookups during layout passes and 60 FPS rendering. }
  TDPIContext = record
    DPI: Integer;
    Scale: Single;
    InvScale: Single;

    procedure Init(ADPI: Integer); inline;
    procedure InitForWindow(AWnd: HWND); inline;
    procedure InitForControl(AControl: TControl); inline;

    function Px(AValue: Integer): Integer; inline;
    function PxF(AValue: Single): Single; inline;
    function Unscale(AValue: Integer): Integer; inline;
    function UnscaleF(AValue: Single): Single; inline;
    function Rect(ALeft, ATop, ARight, ABottom: Integer): TRect; inline;
    function ScaleRect(const ARect: TRect): TRect; inline;
    function FontHeight(APointSize: Integer): Integer; inline;
  end;

// =============================================================================
// Process DPI Awareness & System/Window DPI Queries
// =============================================================================
function EnablePerMonitorDPIAware: Boolean;
function GetSystemDPI: Integer; inline;
function GetWindowDPI(AWnd: HWND): Integer;
function GetControlDPI(AControl: TControl): Integer;
function GetScaleFactor(ADPI: Integer): Single; inline;

// =============================================================================
// Inline Zero-Allocation Scaling Primitives
// =============================================================================
function ScalePx(AValue, ADPI: Integer): Integer; inline;
function ScalePxF(AValue: Single; ADPI: Integer): Single; inline;
function UnscalePx(AValue, ADPI: Integer): Integer; inline;
function ScaleBetweenDPI(AValue, AFromDPI, AToDPI: Integer): Integer; inline;
function ScaleRectDPI(const ARect: TRect; ADPI: Integer): TRect; inline;
function CalcFontPixelHeight(APointSize, ADPI: Integer): Integer; inline;

// =============================================================================
// Win32 GDI & LCL Helper Utilities
// =============================================================================
function CreateScaledFont(
  const AFaceName: AnsiString;
  APointSize, ADPI: Integer;
  AWeight: Integer = FW_NORMAL;
  AFixedPitch: Boolean = False
): HFONT;

function ExtractNewDPIFromWParam(AWParam: WPARAM): Integer; inline;
procedure ApplyDPIChangedBounds(AWnd: HWND; ALParam: LPARAM);
procedure ApplyDPIChangedToForm(AForm: TCustomForm; AWParam: WPARAM; ALParam: LPARAM);

implementation

const
  CLEARTYPE_QUALITY                           = 5;
  MDT_EFFECTIVE_DPI                           = 0;
  PROCESS_PER_MONITOR_DPI_AWARE               = 2;
  MONITOR_DEFAULTTONEAREST                    = 2;
  DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2  = Pointer(PtrInt(-4));
  DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE     = Pointer(PtrInt(-3));

type
  TGetDpiForWindowFunc = function(hwnd: HWND): UINT; stdcall;
  TGetDpiForSystemFunc = function: UINT; stdcall;
  TSetProcessDpiAwarenessContextFunc = function(value: Pointer): BOOL; stdcall;
  TSetProcessDPIAwareFunc = function: BOOL; stdcall;
  TMonitorFromWindowFunc = function(hwnd: HWND; dwFlags: DWORD): THandle; stdcall;
  TGetDpiForMonitorFunc = function(hmonitor: THandle; dpiType: DWORD; out dpiX, dpiY: UINT): HRESULT; stdcall;
  TSetProcessDpiAwarenessFunc = function(value: Integer): HRESULT; stdcall;

var
  GApisInitialized: Boolean = False;
  GCachedSystemDPI: Integer = 0;
  GShcoreLib: HMODULE = 0;

  pGetDpiForWindow: TGetDpiForWindowFunc = nil;
  pGetDpiForSystem: TGetDpiForSystemFunc = nil;
  pSetProcessDpiAwarenessContext: TSetProcessDpiAwarenessContextFunc = nil;
  pSetProcessDPIAware: TSetProcessDPIAwareFunc = nil;
  pMonitorFromWindow: TMonitorFromWindowFunc = nil;
  pGetDpiForMonitor: TGetDpiForMonitorFunc = nil;
  pSetProcessDpiAwareness: TSetProcessDpiAwarenessFunc = nil;

procedure EnsureAPIsLoaded;
var
  hUser32: HMODULE;
begin
  if GApisInitialized then
    Exit;

  GApisInitialized := True;

  hUser32 := GetModuleHandleA('user32.dll');
  if hUser32 <> 0 then
  begin
    Pointer(pGetDpiForWindow)               := GetProcAddress(hUser32, 'GetDpiForWindow');
    Pointer(pGetDpiForSystem)               := GetProcAddress(hUser32, 'GetDpiForSystem');
    Pointer(pSetProcessDpiAwarenessContext) := GetProcAddress(hUser32, 'SetProcessDpiAwarenessContext');
    Pointer(pSetProcessDPIAware)            := GetProcAddress(hUser32, 'SetProcessDPIAware');
    Pointer(pMonitorFromWindow)             := GetProcAddress(hUser32, 'MonitorFromWindow');
  end;

  // Only load shcore.dll if Win10+ user32 DPI APIs are unavailable
  if (not Assigned(pGetDpiForWindow)) or (not Assigned(pSetProcessDpiAwarenessContext)) then
  begin
    GShcoreLib := LoadLibraryA('shcore.dll');
    if GShcoreLib <> 0 then
    begin
      Pointer(pGetDpiForMonitor)      := GetProcAddress(GShcoreLib, 'GetDpiForMonitor');
      Pointer(pSetProcessDpiAwareness) := GetProcAddress(GShcoreLib, 'SetProcessDpiAwareness');
    end;
  end;
end;

function QuerySystemDPIUncached: Integer;
var
  DC: HDC;
begin
  EnsureAPIsLoaded;

  if Assigned(pGetDpiForSystem) then
  begin
    Result := Integer(pGetDpiForSystem());
    if Result >= 48 then
      Exit;
  end;

  DC := GetDC(0);
  if DC <> 0 then
  begin
    Result := GetDeviceCaps(DC, LOGPIXELSX);
    ReleaseDC(0, DC);
  end
  else
    Result := BASE_DPI;

  if Result < 48 then
    Result := BASE_DPI;
end;

function EnablePerMonitorDPIAware: Boolean;
begin
  EnsureAPIsLoaded;

  // Prefer Windows 10 1703+ Per-Monitor V2
  if Assigned(pSetProcessDpiAwarenessContext) then
  begin
    if pSetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) then
      Exit(True);
    if pSetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE) then
      Exit(True);
  end;

  // Fallback to Windows 8.1 Shcore Per-Monitor V1
  if Assigned(pSetProcessDpiAwareness) then
  begin
    if pSetProcessDpiAwareness(PROCESS_PER_MONITOR_DPI_AWARE) = S_OK then
      Exit(True);
  end;

  // Fallback to Vista/Win7 System DPI awareness
  if Assigned(pSetProcessDPIAware) then
    Exit(pSetProcessDPIAware());

  Result := False;
end;

function GetSystemDPI: Integer;
begin
  if GCachedSystemDPI = 0 then
    GCachedSystemDPI := QuerySystemDPIUncached;
  Result := GCachedSystemDPI;
end;

function GetWindowDPI(AWnd: HWND): Integer;
var
  Mon: THandle;
  DpiX, DpiY: UINT;
begin
  if AWnd = 0 then
    Exit(GetSystemDPI);

  EnsureAPIsLoaded;

  // Fast Win10 1607+ path
  if Assigned(pGetDpiForWindow) then
  begin
    Result := Integer(pGetDpiForWindow(AWnd));
    if Result >= 48 then
      Exit;
  end;

  // Win8.1 per-monitor fallback
  if Assigned(pMonitorFromWindow) and Assigned(pGetDpiForMonitor) then
  begin
    Mon := pMonitorFromWindow(AWnd, MONITOR_DEFAULTTONEAREST);
    if (Mon <> 0) and (pGetDpiForMonitor(Mon, MDT_EFFECTIVE_DPI, DpiX, DpiY) = S_OK) and (DpiX >= 48) then
      Exit(Integer(DpiX));
  end;

  Result := GetSystemDPI;
end;

function GetControlDPI(AControl: TControl): Integer;
var
  ParentForm: TCustomForm;
begin
  if AControl = nil then
    Exit(GetSystemDPI);

  if (AControl is TWinControl) and TWinControl(AControl).HandleAllocated then
    Exit(GetWindowDPI(TWinControl(AControl).Handle));

  ParentForm := GetParentForm(AControl);
  if ParentForm <> nil then
  begin
    if ParentForm.HandleAllocated then
      Exit(GetWindowDPI(ParentForm.Handle));
    if ParentForm.PixelsPerInch >= 48 then
      Exit(ParentForm.PixelsPerInch);
  end;

  Result := GetSystemDPI;
end;

function GetScaleFactor(ADPI: Integer): Single;
begin
  if ADPI <= 0 then
    Result := 1.0
  else
    Result := Single(ADPI) * INV_BASE_DPI;
end;

function ScalePx(AValue, ADPI: Integer): Integer;
begin
  if (AValue = 0) or (ADPI = BASE_DPI) or (ADPI <= 0) then
    Exit(AValue);

  if AValue > 0 then
    Result := (AValue * ADPI + 48) div BASE_DPI
  else
    Result := (AValue * ADPI - 48) div BASE_DPI;
end;

function ScalePxF(AValue: Single; ADPI: Integer): Single;
begin
  if (ADPI = BASE_DPI) or (ADPI <= 0) then
    Result := AValue
  else
    Result := AValue * (Single(ADPI) * INV_BASE_DPI);
end;

function UnscalePx(AValue, ADPI: Integer): Integer;
var
  HalfDPI: Integer;
begin
  if (AValue = 0) or (ADPI = BASE_DPI) or (ADPI <= 0) then
    Exit(AValue);

  HalfDPI := ADPI shr 1;
  if AValue > 0 then
    Result := (AValue * BASE_DPI + HalfDPI) div ADPI
  else
    Result := (AValue * BASE_DPI - HalfDPI) div ADPI;
end;

function ScaleBetweenDPI(AValue, AFromDPI, AToDPI: Integer): Integer;
var
  HalfFrom: Integer;
begin
  if (AValue = 0) or (AFromDPI = AToDPI) or (AFromDPI <= 0) or (AToDPI <= 0) then
    Exit(AValue);

  HalfFrom := AFromDPI shr 1;
  if AValue > 0 then
    Result := (AValue * AToDPI + HalfFrom) div AFromDPI
  else
    Result := (AValue * AToDPI - HalfFrom) div AFromDPI;
end;

function ScaleRectDPI(const ARect: TRect; ADPI: Integer): TRect;
begin
  Result.Left   := ScalePx(ARect.Left, ADPI);
  Result.Top    := ScalePx(ARect.Top, ADPI);
  Result.Right  := ScalePx(ARect.Right, ADPI);
  Result.Bottom := ScalePx(ARect.Bottom, ADPI);
end;

function CalcFontPixelHeight(APointSize, ADPI: Integer): Integer;
begin
  if ADPI <= 0 then
    ADPI := BASE_DPI;
  Result := -((Abs(APointSize) * ADPI + 36) div 72);
end;

function CreateScaledFont(
  const AFaceName: AnsiString;
  APointSize, ADPI: Integer;
  AWeight: Integer;
  AFixedPitch: Boolean
): HFONT;
var
  PitchAndFamily: DWORD;
begin
  if AFixedPitch then
    PitchAndFamily := FIXED_PITCH or FF_MODERN
  else
    PitchAndFamily := DEFAULT_PITCH or FF_SWISS;

  Result := CreateFontA(
    CalcFontPixelHeight(APointSize, ADPI),
    0, 0, 0,
    AWeight,
    0, 0, 0,
    DEFAULT_CHARSET,
    OUT_DEFAULT_PRECIS,
    CLIP_DEFAULT_PRECIS,
    CLEARTYPE_QUALITY,
    PitchAndFamily,
    PAnsiChar(AFaceName)
  );
end;

function ExtractNewDPIFromWParam(AWParam: WPARAM): Integer;
begin
  Result := Integer(LoWord(AWParam));
  if Result < 48 then
    Result := BASE_DPI;
end;

procedure ApplyDPIChangedBounds(AWnd: HWND; ALParam: LPARAM);
var
  NewRect: PRect;
begin
  if (AWnd = 0) or (ALParam = 0) then
    Exit;

  NewRect := PRect(PtrUInt(ALParam));
  SetWindowPos(
    AWnd,
    0,
    NewRect^.Left,
    NewRect^.Top,
    NewRect^.Right - NewRect^.Left,
    NewRect^.Bottom - NewRect^.Top,
    SWP_NOZORDER or SWP_NOACTIVATE
  );
end;

procedure ApplyDPIChangedToForm(AForm: TCustomForm; AWParam: WPARAM; ALParam: LPARAM);
var
  NewDPI, OldDPI: Integer;
begin
  if AForm = nil then
    Exit;

  NewDPI := ExtractNewDPIFromWParam(AWParam);
  OldDPI := AForm.PixelsPerInch;
  if OldDPI <= 0 then
    OldDPI := BASE_DPI;

  if AForm.HandleAllocated then
    ApplyDPIChangedBounds(AForm.Handle, ALParam);

  if NewDPI <> OldDPI then
    AForm.AutoAdjustLayout(lapAutoAdjustForDPI, OldDPI, NewDPI, AForm.Width, AForm.Height);
end;

{ TDPIContext }

procedure TDPIContext.Init(ADPI: Integer);
begin
  if ADPI < 48 then
    DPI := BASE_DPI
  else
    DPI := ADPI;
  Scale    := Single(DPI) * INV_BASE_DPI;
  InvScale := BASE_DPI_FLOAT / Single(DPI);
end;

procedure TDPIContext.InitForWindow(AWnd: HWND);
begin
  Init(GetWindowDPI(AWnd));
end;

procedure TDPIContext.InitForControl(AControl: TControl);
begin
  Init(GetControlDPI(AControl));
end;

function TDPIContext.Px(AValue: Integer): Integer;
begin
  Result := ScalePx(AValue, DPI);
end;

function TDPIContext.PxF(AValue: Single): Single;
begin
  Result := AValue * Scale;
end;

function TDPIContext.Unscale(AValue: Integer): Integer;
begin
  Result := UnscalePx(AValue, DPI);
end;

function TDPIContext.UnscaleF(AValue: Single): Single;
begin
  Result := AValue * InvScale;
end;

function TDPIContext.Rect(ALeft, ATop, ARight, ABottom: Integer): TRect;
begin
  Result.Left   := ScalePx(ALeft, DPI);
  Result.Top    := ScalePx(ATop, DPI);
  Result.Right  := ScalePx(ARight, DPI);
  Result.Bottom := ScalePx(ABottom, DPI);
end;

function TDPIContext.ScaleRect(const ARect: TRect): TRect;
begin
  Result := ScaleRectDPI(ARect, DPI);
end;

function TDPIContext.FontHeight(APointSize: Integer): Integer;
begin
  Result := CalcFontPixelHeight(APointSize, DPI);
end;

finalization
  if GShcoreLib <> 0 then
  begin
    FreeLibrary(GShcoreLib);
    GShcoreLib := 0;
  end;

end.
