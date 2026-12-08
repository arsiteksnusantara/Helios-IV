unit uTelemetryChartRenderer;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  SysUtils,
  Math,
  Graphics,
  uConstants,
  uTypes,
  uSimSnapshot;

type
  TTelemetryChartMode = (
    tcmCombined,
    tcmPower,
    tcmThermal,
    tcmOxygen
  );

  { TTelemetryChartRenderer
    High-efficiency, zero-allocation Win32 GDI telemetry trend chart renderer
    for HELIOS-IV (90-minute orbital window).
    Uses dirty-tracked DIB caching keyed by (TelemetryVersion, Mode, Size) so
    idle frames present via a single BitBlt, with zero per-frame heap churn
    and flicker-free optional hover crosshair inspection. }
  TTelemetryChartRenderer = class
  private
    FWidth: Integer;
    FHeight: Integer;

    FChartCache: TBitmap;
    FHoverBuffer: TBitmap;

    // Dirty tracking keys
    FDirty: Boolean;
    FLastTelemetryVersion: Cardinal;
    FLastTelemetryCount: Integer;
    FLastMode: TTelemetryChartMode;

    // Pre-allocated point buffers (zero per-frame heap allocation)
    FPointsA: array[0..MAX_TELEMETRY_SAMPLES - 1] of TPoint;
    FPointsB: array[0..MAX_TELEMETRY_SAMPLES - 1] of TPoint;
    FSampleCache: array[0..MAX_TELEMETRY_SAMPLES - 1] of TTelemetrySampleRec;
    FSampleCount: Integer;

    // Cached plot bounds for fast O(1) hover hit-testing
    FLastPlotLeft: Integer;
    FLastPlotRight: Integer;
    FLastPlotTop: Integer;
    FLastPlotBottom: Integer;

    // Pre-allocated Win32 GDI handles
    FPenBorder: HPEN;
    FPenGrid: HPEN;
    FPenAxis: HPEN;
    FPenPowerGen: HPEN;
    FPenPowerLoad: HPEN;
    FPenTemp: HPEN;
    FPenOxygen: HPEN;
    FPenThresholdWarn: HPEN;
    FPenThresholdCrit: HPEN;
    FPenCrosshair: HPEN;

    FBrushBg: HBRUSH;
    FBrushPlotBg: HBRUSH;
    FBrushTooltipBg: HBRUSH;
    FBrushSwatchGen: HBRUSH;
    FBrushSwatchLoad: HBRUSH;
    FBrushSwatchTemp: HBRUSH;
    FBrushSwatchO2: HBRUSH;

    FFontHeader: HFONT;
    FFontAxis: HFONT;
    FFontValue: HFONT;

    // Diagnostics
    FCacheRebuilds: Cardinal;

    procedure CreateGDIResources;
    procedure DestroyGDIResources;
    function EnsureSize(AWidth, AHeight: Integer): Boolean;

    procedure ExtractOrderedSamples(const ASnap: TSimSnapshot);
    procedure DrawTextRaw(
      ADC: HDC;
      AX, AY: Integer;
      const AText: ShortString;
      AFont: HFONT;
      AColor: COLORREF
    ); inline;
    procedure DrawTextRight(
      ADC: HDC;
      ARightX, AY: Integer;
      const AText: ShortString;
      AFont: HFONT;
      AColor: COLORREF
    ); inline;
    procedure StrokePointStrip(
      ADC: HDC;
      const APts: array of TPoint;
      ACount: Integer;
      APen: HPEN
    ); inline;
    procedure DrawHorizontalRule(
      ADC: HDC;
      ALeft, ARight, AY: Integer;
      APen: HPEN
    ); inline;
    procedure DrawPanelFrame(
      ADC: HDC;
      const APanelRect: TRect;
      const ATitle: ShortString;
      const ALatestLabel: ShortString;
      ALatestColor: COLORREF;
      out APlotRect: TRect
    );

    procedure RenderPowerPanel(ADC: HDC; const APanelRect: TRect);
    procedure RenderThermalPanel(ADC: HDC; const APanelRect: TRect);
    procedure RenderOxygenPanel(ADC: HDC; const APanelRect: TRect);
    procedure RebuildCache(const ASnap: TSimSnapshot; AMode: TTelemetryChartMode);
    procedure DrawHoverOverlay(ADC: HDC; AHoverX: Integer; AMode: TTelemetryChartMode);
  public
    constructor Create;
    destructor Destroy; override;

    // Forces chart cache redraw on the next RenderChart call.
    procedure Invalidate; inline;

    // Renders telemetry chart directly to a Win32 device context.
    // Pass AHoverX >= 0 to render a live cursor crosshair and value readout.
    procedure RenderChart(
      ATargetDC: HDC;
      AWidth, AHeight: Integer;
      const ASnap: TSimSnapshot;
      AMode: TTelemetryChartMode = tcmCombined;
      AHoverX: Integer = -1
    );

    // Convenience LCL TCanvas wrapper.
    procedure RenderToCanvas(
      ACanvas: TCanvas;
      AWidth, AHeight: Integer;
      const ASnap: TSimSnapshot;
      AMode: TTelemetryChartMode = tcmCombined;
      AHoverX: Integer = -1
    ); inline;

    // Maps a screen X coordinate inside the chart back to the nearest sample.
    function HitTestSample(
      AHoverX: Integer;
      out ASample: TTelemetrySampleRec
    ): Boolean;

    property CacheRebuilds: Cardinal read FCacheRebuilds;
  end;

implementation

const
  CLEARTYPE_QUALITY  = 5;
  PAD_OUTER          = 6;
  PANEL_GAP          = 6;
  PANEL_HEADER_H     = 18;
  AXIS_LEFT_W        = 38;
  AXIS_RIGHT_W       = 8;
  AXIS_BOTTOM_H      = 14;
  GRID_H_DIVS        = 3;
  GRID_V_DIVS        = 4;
  MIN_POWER_CEIL_KW  = 30.0;
  MIN_TEMP_CEIL_C    = 50.0;
  O2_SCALE_MIN_KPA   = 10.0;
  O2_SCALE_MAX_KPA   = 25.0;
  O2_WARN_KPA        = 19.0;

function MakeColorRef(AR, AG, AB: Byte): COLORREF; inline;
begin
  Result := COLORREF(AR) or (COLORREF(AG) shl 8) or (COLORREF(AB) shl 16);
end;

function MakeRect(AL, AT, AR, AB: Integer): TRect; inline;
begin
  Result.Left   := AL;
  Result.Top    := AT;
  Result.Right  := AR;
  Result.Bottom := AB;
end;

function Clamp01(AV: Single): Single; inline;
begin
  if AV < 0.0 then
    Result := 0.0
  else if AV > 1.0 then
    Result := 1.0
  else
    Result := AV;
end;

// Zero-allocation fixed-point 1-decimal formatter into ShortString
procedure FormatFixed1(
  AValue: Double;
  const ASuffix: ShortString;
  out AStr: ShortString
);
var
  Scaled, IntPart, FracPart, Tmp, DigCount, I: Integer;
  Buf: array[0..11] of AnsiChar;
begin
  AStr := '';
  if AValue < 0.0 then
  begin
    AStr := '-';
    AValue := -AValue;
  end;

  Scaled   := Round(AValue * 10.0);
  IntPart  := Scaled div 10;
  FracPart := Scaled mod 10;

  if IntPart = 0 then
    AStr := AStr + '0'
  else
  begin
    DigCount := 0;
    Tmp := IntPart;
    while (Tmp > 0) and (DigCount < 10) do
    begin
      Buf[DigCount] := AnsiChar(Ord('0') + (Tmp mod 10));
      Tmp := Tmp div 10;
      Inc(DigCount);
    end;
    for I := DigCount - 1 downto 0 do
      AStr := AStr + Buf[I];
  end;

  AStr := AStr + '.' + AnsiChar(Ord('0') + FracPart) + ASuffix;
end;

procedure FormatIntSuffix(
  AValue: Integer;
  const ASuffix: ShortString;
  out AStr: ShortString
);
var
  Tmp, DigCount, I: Integer;
  Buf: array[0..11] of AnsiChar;
begin
  AStr := '';
  if AValue < 0 then
  begin
    AStr := '-';
    AValue := -AValue;
  end;

  if AValue = 0 then
    AStr := AStr + '0'
  else
  begin
    DigCount := 0;
    Tmp := AValue;
    while (Tmp > 0) and (DigCount < 10) do
    begin
      Buf[DigCount] := AnsiChar(Ord('0') + (Tmp mod 10));
      Tmp := Tmp div 10;
      Inc(DigCount);
    end;
    for I := DigCount - 1 downto 0 do
      AStr := AStr + Buf[I];
  end;

  AStr := AStr + ASuffix;
end;

procedure FormatClockHHMM(ASimElapsedSec: Double; out AStr: ShortString);
var
  DaySec, H, M: Integer;
begin
  DaySec := Trunc(Max(0.0, ASimElapsedSec)) mod 86400;
  H := DaySec div 3600;
  M := (DaySec mod 3600) div 60;

  SetLength(AStr, 5);
  AStr[1] := AnsiChar(Ord('0') + (H div 10));
  AStr[2] := AnsiChar(Ord('0') + (H mod 10));
  AStr[3] := ':';
  AStr[4] := AnsiChar(Ord('0') + (M div 10));
  AStr[5] := AnsiChar(Ord('0') + (M mod 10));
end;

{ TTelemetryChartRenderer }

constructor TTelemetryChartRenderer.Create;
begin
  inherited Create;

  FWidth  := 0;
  FHeight := 0;

  FChartCache  := TBitmap.Create;
  FHoverBuffer := TBitmap.Create;
  FChartCache.PixelFormat  := pf32bit;
  FHoverBuffer.PixelFormat := pf32bit;

  FDirty                := True;
  FLastTelemetryVersion := 0;
  FLastTelemetryCount   := -1;
  FLastMode             := tcmCombined;
  FSampleCount          := 0;

  FLastPlotLeft   := 0;
  FLastPlotRight  := 0;
  FLastPlotTop    := 0;
  FLastPlotBottom := 0;

  FPenBorder        := 0;
  FPenGrid          := 0;
  FPenAxis          := 0;
  FPenPowerGen      := 0;
  FPenPowerLoad     := 0;
  FPenTemp          := 0;
  FPenOxygen        := 0;
  FPenThresholdWarn := 0;
  FPenThresholdCrit := 0;
  FPenCrosshair     := 0;

  FBrushBg         := 0;
  FBrushPlotBg     := 0;
  FBrushTooltipBg  := 0;
  FBrushSwatchGen  := 0;
  FBrushSwatchLoad := 0;
  FBrushSwatchTemp := 0;
  FBrushSwatchO2   := 0;

  FFontHeader := 0;
  FFontAxis   := 0;
  FFontValue  := 0;

  FCacheRebuilds := 0;

  CreateGDIResources;
end;

destructor TTelemetryChartRenderer.Destroy;
begin
  DestroyGDIResources;
  FHoverBuffer.Free;
  FChartCache.Free;
  inherited Destroy;
end;

procedure TTelemetryChartRenderer.CreateGDIResources;
begin
  FPenBorder        := CreatePen(PS_SOLID, 1, MakeColorRef(34, 52, 76));
  FPenGrid          := CreatePen(PS_SOLID, 1, MakeColorRef(20, 34, 50));
  FPenAxis          := CreatePen(PS_SOLID, 1, MakeColorRef(46, 72, 102));
  FPenPowerGen      := CreatePen(PS_SOLID, 2, MakeColorRef(64, 230, 146));
  FPenPowerLoad     := CreatePen(PS_SOLID, 2, MakeColorRef(255, 196, 56));
  FPenTemp          := CreatePen(PS_SOLID, 2, MakeColorRef(255, 118, 66));
  FPenOxygen        := CreatePen(PS_SOLID, 2, MakeColorRef(76, 212, 255));
  FPenThresholdWarn := CreatePen(PS_DOT,   1, MakeColorRef(186, 144, 42));
  FPenThresholdCrit := CreatePen(PS_DOT,   1, MakeColorRef(196, 56, 62));
  FPenCrosshair     := CreatePen(PS_SOLID, 1, MakeColorRef(140, 196, 236));

  FBrushBg         := CreateSolidBrush(MakeColorRef(10, 16, 26));
  FBrushPlotBg     := CreateSolidBrush(MakeColorRef(14, 22, 34));
  FBrushTooltipBg  := CreateSolidBrush(MakeColorRef(18, 30, 46));
  FBrushSwatchGen  := CreateSolidBrush(MakeColorRef(64, 230, 146));
  FBrushSwatchLoad := CreateSolidBrush(MakeColorRef(255, 196, 56));
  FBrushSwatchTemp := CreateSolidBrush(MakeColorRef(255, 118, 66));
  FBrushSwatchO2   := CreateSolidBrush(MakeColorRef(76, 212, 255));

  FFontHeader := CreateFontA(
    -11, 0, 0, 0, FW_BOLD, 0, 0, 0,
    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    CLEARTYPE_QUALITY, DEFAULT_PITCH or FF_SWISS, 'Segoe UI'
  );
  FFontAxis := CreateFontA(
    -10, 0, 0, 0, FW_NORMAL, 0, 0, 0,
    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    CLEARTYPE_QUALITY, FIXED_PITCH or FF_MODERN, 'Consolas'
  );
  FFontValue := CreateFontA(
    -11, 0, 0, 0, FW_BOLD, 0, 0, 0,
    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    CLEARTYPE_QUALITY, FIXED_PITCH or FF_MODERN, 'Consolas'
  );
end;

procedure TTelemetryChartRenderer.DestroyGDIResources;
begin
  if FPenBorder <> 0        then begin DeleteObject(FPenBorder);        FPenBorder := 0;        end;
  if FPenGrid <> 0          then begin DeleteObject(FPenGrid);          FPenGrid := 0;          end;
  if FPenAxis <> 0          then begin DeleteObject(FPenAxis);          FPenAxis := 0;          end;
  if FPenPowerGen <> 0      then begin DeleteObject(FPenPowerGen);      FPenPowerGen := 0;      end;
  if FPenPowerLoad <> 0     then begin DeleteObject(FPenPowerLoad);     FPenPowerLoad := 0;     end;
  if FPenTemp <> 0          then begin DeleteObject(FPenTemp);          FPenTemp := 0;          end;
  if FPenOxygen <> 0        then begin DeleteObject(FPenOxygen);        FPenOxygen := 0;        end;
  if FPenThresholdWarn <> 0 then begin DeleteObject(FPenThresholdWarn); FPenThresholdWarn := 0; end;
  if FPenThresholdCrit <> 0 then begin DeleteObject(FPenThresholdCrit); FPenThresholdCrit := 0; end;
  if FPenCrosshair <> 0     then begin DeleteObject(FPenCrosshair);     FPenCrosshair := 0;     end;

  if FBrushBg <> 0         then begin DeleteObject(FBrushBg);         FBrushBg := 0;         end;
  if FBrushPlotBg <> 0     then begin DeleteObject(FBrushPlotBg);     FBrushPlotBg := 0;     end;
  if FBrushTooltipBg <> 0  then begin DeleteObject(FBrushTooltipBg);  FBrushTooltipBg := 0;  end;
  if FBrushSwatchGen <> 0  then begin DeleteObject(FBrushSwatchGen);  FBrushSwatchGen := 0;  end;
  if FBrushSwatchLoad <> 0 then begin DeleteObject(FBrushSwatchLoad); FBrushSwatchLoad := 0; end;
  if FBrushSwatchTemp <> 0 then begin DeleteObject(FBrushSwatchTemp); FBrushSwatchTemp := 0; end;
  if FBrushSwatchO2 <> 0   then begin DeleteObject(FBrushSwatchO2);   FBrushSwatchO2 := 0;   end;

  if FFontHeader <> 0 then begin DeleteObject(FFontHeader); FFontHeader := 0; end;
  if FFontAxis <> 0   then begin DeleteObject(FFontAxis);   FFontAxis := 0;   end;
  if FFontValue <> 0  then begin DeleteObject(FFontValue);  FFontValue := 0;  end;
end;

function TTelemetryChartRenderer.EnsureSize(AWidth, AHeight: Integer): Boolean;
begin
  if (AWidth <= 0) or (AHeight <= 0) then
    Exit(False);

  if (AWidth <> FWidth) or (AHeight <> FHeight) then
  begin
    FWidth  := AWidth;
    FHeight := AHeight;

    FChartCache.PixelFormat := pf32bit;
    FChartCache.SetSize(FWidth, FHeight);
    if FChartCache.Handle = 0 then;

    FHoverBuffer.PixelFormat := pf32bit;
    FHoverBuffer.SetSize(FWidth, FHeight);
    if FHoverBuffer.Handle = 0 then;

    FDirty := True;
  end;

  Result := True;
end;

procedure TTelemetryChartRenderer.Invalidate;
begin
  FDirty := True;
end;

procedure TTelemetryChartRenderer.ExtractOrderedSamples(const ASnap: TSimSnapshot);
var
  I, Cnt: Integer;
begin
  Cnt := Min(ASnap.TelemetryCount, MAX_TELEMETRY_SAMPLES);
  FSampleCount := 0;
  for I := 0 to Cnt - 1 do
    if GetTelemetrySampleOrdered(ASnap, I, FSampleCache[FSampleCount]) then
      Inc(FSampleCount);
end;

procedure TTelemetryChartRenderer.DrawTextRaw(
  ADC: HDC;
  AX, AY: Integer;
  const AText: ShortString;
  AFont: HFONT;
  AColor: COLORREF
);
var
  OldFont: HGDIOBJ;
begin
  if Length(AText) = 0 then
    Exit;

  OldFont := SelectObject(ADC, AFont);
  Windows.SetTextColor(ADC, AColor);
  Windows.TextOutA(ADC, AX, AY, @AText[1], Length(AText));
  SelectObject(ADC, OldFont);
end;

procedure TTelemetryChartRenderer.DrawTextRight(
  ADC: HDC;
  ARightX, AY: Integer;
  const AText: ShortString;
  AFont: HFONT;
  AColor: COLORREF
);
var
  OldFont: HGDIOBJ;
  Sz: TSize;
begin
  if Length(AText) = 0 then
    Exit;

  OldFont := SelectObject(ADC, AFont);
  Sz.cx := 0;
  Sz.cy := 0;
  Windows.GetTextExtentPoint32A(ADC, @AText[1], Length(AText), Sz);
  Windows.SetTextColor(ADC, AColor);
  Windows.TextOutA(ADC, ARightX - Sz.cx, AY, @AText[1], Length(AText));
  SelectObject(ADC, OldFont);
end;

procedure TTelemetryChartRenderer.StrokePointStrip(
  ADC: HDC;
  const APts: array of TPoint;
  ACount: Integer;
  APen: HPEN
);
var
  OldPen: HGDIOBJ;
  I: Integer;
begin
  if ACount <= 0 then
    Exit;

  OldPen := SelectObject(ADC, APen);
  try
    if ACount = 1 then
    begin
      Windows.MoveToEx(ADC, APts[0].X - 1, APts[0].Y, nil);
      Windows.LineTo(ADC, APts[0].X + 2, APts[0].Y);
    end
    else
    begin
      Windows.MoveToEx(ADC, APts[0].X, APts[0].Y, nil);
      for I := 1 to ACount - 1 do
        Windows.LineTo(ADC, APts[I].X, APts[I].Y);
    end;
  finally
    SelectObject(ADC, OldPen);
  end;
end;

procedure TTelemetryChartRenderer.DrawHorizontalRule(
  ADC: HDC;
  ALeft, ARight, AY: Integer;
  APen: HPEN
);
var
  OldPen: HGDIOBJ;
begin
  OldPen := SelectObject(ADC, APen);
  Windows.MoveToEx(ADC, ALeft, AY, nil);
  Windows.LineTo(ADC, ARight, AY);
  SelectObject(ADC, OldPen);
end;

procedure TTelemetryChartRenderer.DrawPanelFrame(
  ADC: HDC;
  const APanelRect: TRect;
  const ATitle: ShortString;
  const ALatestLabel: ShortString;
  ALatestColor: COLORREF;
  out APlotRect: TRect
);
var
  OldPen, OldBrush: HGDIOBJ;
  I, GX, GY, PlotW, PlotH: Integer;
begin
  // Panel outer background & crisp CAD border
  Windows.FillRect(ADC, APanelRect, FBrushBg);
  OldPen   := SelectObject(ADC, FPenBorder);
  OldBrush := SelectObject(ADC, GetStockObject(NULL_BRUSH));
  Windows.Rectangle(ADC, APanelRect.Left, APanelRect.Top, APanelRect.Right, APanelRect.Bottom);
  SelectObject(ADC, OldBrush);
  SelectObject(ADC, OldPen);

  // Header title & live readout on right
  DrawTextRaw(ADC, APanelRect.Left + 8, APanelRect.Top + 3, ATitle, FFontHeader, MakeColorRef(186, 214, 240));
  DrawTextRight(ADC, APanelRect.Right - 8, APanelRect.Top + 3, ALatestLabel, FFontValue, ALatestColor);

  // Inner plot area
  APlotRect.Left   := APanelRect.Left + AXIS_LEFT_W;
  APlotRect.Top    := APanelRect.Top + PANEL_HEADER_H + 2;
  APlotRect.Right  := APanelRect.Right - AXIS_RIGHT_W;
  APlotRect.Bottom := APanelRect.Bottom - AXIS_BOTTOM_H;

  PlotW := APlotRect.Right - APlotRect.Left;
  PlotH := APlotRect.Bottom - APlotRect.Top;
  if (PlotW < 16) or (PlotH < 12) then
    Exit;

  Windows.FillRect(ADC, APlotRect, FBrushPlotBg);

  // Grid subdivisions
  OldPen := SelectObject(ADC, FPenGrid);
  try
    for I := 1 to GRID_H_DIVS - 1 do
    begin
      GY := APlotRect.Top + ((PlotH * I) div GRID_H_DIVS);
      Windows.MoveToEx(ADC, APlotRect.Left, GY, nil);
      Windows.LineTo(ADC, APlotRect.Right, GY);
    end;
    for I := 1 to GRID_V_DIVS - 1 do
    begin
      GX := APlotRect.Left + ((PlotW * I) div GRID_V_DIVS);
      Windows.MoveToEx(ADC, GX, APlotRect.Top, nil);
      Windows.LineTo(ADC, GX, APlotRect.Bottom);
    end;
  finally
    SelectObject(ADC, OldPen);
  end;

  // L-shaped axes
  OldPen := SelectObject(ADC, FPenAxis);
  try
    Windows.MoveToEx(ADC, APlotRect.Left, APlotRect.Top, nil);
    Windows.LineTo(ADC, APlotRect.Left, APlotRect.Bottom);
    Windows.LineTo(ADC, APlotRect.Right, APlotRect.Bottom);
  finally
    SelectObject(ADC, OldPen);
  end;

  // Cache horizontal X span for hover inspection
  FLastPlotLeft  := APlotRect.Left;
  FLastPlotRight := APlotRect.Right;
end;

procedure TTelemetryChartRenderer.RenderPowerPanel(ADC: HDC; const APanelRect: TRect);
var
  PlotRect: TRect;
  I, PlotW, PlotH, XStepDiv: Integer;
  MaxVal, ScaleMax, InvRange: Single;
  GenStr, LoadStr, HeaderVal, YLbl, TStart, TEnd: ShortString;
  SwatchRect: TRect;
begin
  if FSampleCount > 0 then
  begin
    FormatFixed1(FSampleCache[FSampleCount - 1].PowerGenKw, '', GenStr);
    FormatFixed1(FSampleCache[FSampleCount - 1].PowerLoadKw, 'kW', LoadStr);
    HeaderVal := 'G:' + GenStr + ' / L:' + LoadStr;
  end
  else
    HeaderVal := '-- kW';

  DrawPanelFrame(ADC, APanelRect, 'EPS POWER (GEN / LOAD)', HeaderVal, MakeColorRef(110, 238, 172), PlotRect);

  PlotW := PlotRect.Right - PlotRect.Left;
  PlotH := PlotRect.Bottom - PlotRect.Top;
  if (PlotW < 16) or (PlotH < 12) then
    Exit;

  // Auto-scale power Y ceiling to clean 10 kW steps
  MaxVal := MIN_POWER_CEIL_KW;
  for I := 0 to FSampleCount - 1 do
  begin
    if FSampleCache[I].PowerGenKw > MaxVal then
      MaxVal := FSampleCache[I].PowerGenKw;
    if FSampleCache[I].PowerLoadKw > MaxVal then
      MaxVal := FSampleCache[I].PowerLoadKw;
  end;
  ScaleMax := Ceil(MaxVal / 10.0) * 10.0;
  InvRange := 1.0 / Max(1.0, ScaleMax);

  // Y-axis tick labels
  FormatIntSuffix(Round(ScaleMax), '', YLbl);
  DrawTextRight(ADC, PlotRect.Left - 4, PlotRect.Top - 2, YLbl, FFontAxis, MakeColorRef(132, 160, 188));
  FormatIntSuffix(Round(ScaleMax * 0.5), '', YLbl);
  DrawTextRight(ADC, PlotRect.Left - 4, PlotRect.Top + (PlotH shr 1) - 5, YLbl, FFontAxis, MakeColorRef(112, 140, 168));
  DrawTextRight(ADC, PlotRect.Left - 4, PlotRect.Bottom - 9, '0', FFontAxis, MakeColorRef(112, 140, 168));

  // Inline legend swatches inside top-left of plot
  SwatchRect := MakeRect(PlotRect.Left + 6, PlotRect.Top + 5, PlotRect.Left + 14, PlotRect.Top + 8);
  Windows.FillRect(ADC, SwatchRect, FBrushSwatchGen);
  DrawTextRaw(ADC, PlotRect.Left + 17, PlotRect.Top + 2, 'GEN', FFontAxis, MakeColorRef(140, 230, 178));

  SwatchRect := MakeRect(PlotRect.Left + 46, PlotRect.Top + 5, PlotRect.Left + 54, PlotRect.Top + 8);
  Windows.FillRect(ADC, SwatchRect, FBrushSwatchLoad);
  DrawTextRaw(ADC, PlotRect.Left + 57, PlotRect.Top + 2, 'LOAD', FFontAxis, MakeColorRef(255, 210, 108));

  if FSampleCount <= 0 then
    Exit;

  XStepDiv := Max(1, FSampleCount - 1);
  for I := 0 to FSampleCount - 1 do
  begin
    if FSampleCount = 1 then
      FPointsA[I].X := PlotRect.Right
    else
      FPointsA[I].X := PlotRect.Left + ((PlotW * I) div XStepDiv);
    FPointsB[I].X := FPointsA[I].X;

    FPointsA[I].Y := PlotRect.Bottom - Round(Clamp01(FSampleCache[I].PowerGenKw * InvRange) * PlotH);
    FPointsB[I].Y := PlotRect.Bottom - Round(Clamp01(FSampleCache[I].PowerLoadKw * InvRange) * PlotH);
  end;

  StrokePointStrip(ADC, FPointsB, FSampleCount, FPenPowerLoad);
  StrokePointStrip(ADC, FPointsA, FSampleCount, FPenPowerGen);

  // X-axis time span labels
  FormatClockHHMM(FSampleCache[0].SimElapsedSec, TStart);
  FormatClockHHMM(FSampleCache[FSampleCount - 1].SimElapsedSec, TEnd);
  DrawTextRaw(ADC, PlotRect.Left, PlotRect.Bottom + 2, TStart, FFontAxis, MakeColorRef(118, 146, 174));
  DrawTextRight(ADC, PlotRect.Right, PlotRect.Bottom + 2, TEnd, FFontAxis, MakeColorRef(148, 180, 212));
end;

procedure TTelemetryChartRenderer.RenderThermalPanel(ADC: HDC; const APanelRect: TRect);
var
  PlotRect: TRect;
  I, PlotW, PlotH, XStepDiv, WarnY, CritY: Integer;
  MaxVal, ScaleMax, InvRange: Single;
  HeaderVal, YLbl, TStart, TEnd: ShortString;
  ValCol: COLORREF;
begin
  ValCol := MakeColorRef(255, 168, 108);
  if FSampleCount > 0 then
  begin
    FormatFixed1(FSampleCache[FSampleCount - 1].MaxTempC, ' C', HeaderVal);
    if FSampleCache[FSampleCount - 1].MaxTempC >= 38.0 then
      ValCol := MakeColorRef(255, 92, 92)
    else if FSampleCache[FSampleCount - 1].MaxTempC > DEF_CABIN_TEMP_MAX_C then
      ValCol := MakeColorRef(255, 204, 72)
    else
      ValCol := MakeColorRef(120, 232, 180);
  end
  else
    HeaderVal := '-- C';

  DrawPanelFrame(ADC, APanelRect, 'ATCS PEAK TEMP (C)', HeaderVal, ValCol, PlotRect);

  PlotW := PlotRect.Right - PlotRect.Left;
  PlotH := PlotRect.Bottom - PlotRect.Top;
  if (PlotW < 16) or (PlotH < 12) then
    Exit;

  MaxVal := MIN_TEMP_CEIL_C;
  for I := 0 to FSampleCount - 1 do
    if FSampleCache[I].MaxTempC > MaxVal then
      MaxVal := FSampleCache[I].MaxTempC;
  ScaleMax := Ceil(MaxVal / 10.0) * 10.0;
  InvRange := 1.0 / Max(1.0, ScaleMax);

  // Y-axis labels
  FormatIntSuffix(Round(ScaleMax), '', YLbl);
  DrawTextRight(ADC, PlotRect.Left - 4, PlotRect.Top - 2, YLbl, FFontAxis, MakeColorRef(132, 160, 188));
  FormatIntSuffix(Round(ScaleMax * 0.5), '', YLbl);
  DrawTextRight(ADC, PlotRect.Left - 4, PlotRect.Top + (PlotH shr 1) - 5, YLbl, FFontAxis, MakeColorRef(112, 140, 168));
  DrawTextRight(ADC, PlotRect.Left - 4, PlotRect.Bottom - 9, '0', FFontAxis, MakeColorRef(112, 140, 168));

  // Nominal upper ceiling (26C) and critical overheat (38C) guide lines
  WarnY := PlotRect.Bottom - Round(Clamp01(Single(DEF_CABIN_TEMP_MAX_C) * InvRange) * PlotH);
  CritY := PlotRect.Bottom - Round(Clamp01(38.0 * InvRange) * PlotH);
  DrawHorizontalRule(ADC, PlotRect.Left + 1, PlotRect.Right - 1, WarnY, FPenThresholdWarn);
  DrawHorizontalRule(ADC, PlotRect.Left + 1, PlotRect.Right - 1, CritY, FPenThresholdCrit);

  if FSampleCount <= 0 then
    Exit;

  XStepDiv := Max(1, FSampleCount - 1);
  for I := 0 to FSampleCount - 1 do
  begin
    if FSampleCount = 1 then
      FPointsA[I].X := PlotRect.Right
    else
      FPointsA[I].X := PlotRect.Left + ((PlotW * I) div XStepDiv);
    FPointsA[I].Y := PlotRect.Bottom - Round(Clamp01(FSampleCache[I].MaxTempC * InvRange) * PlotH);
  end;

  StrokePointStrip(ADC, FPointsA, FSampleCount, FPenTemp);

  FormatClockHHMM(FSampleCache[0].SimElapsedSec, TStart);
  FormatClockHHMM(FSampleCache[FSampleCount - 1].SimElapsedSec, TEnd);
  DrawTextRaw(ADC, PlotRect.Left, PlotRect.Bottom + 2, TStart, FFontAxis, MakeColorRef(118, 146, 174));
  DrawTextRight(ADC, PlotRect.Right, PlotRect.Bottom + 2, TEnd, FFontAxis, MakeColorRef(148, 180, 212));
end;

procedure TTelemetryChartRenderer.RenderOxygenPanel(ADC: HDC; const APanelRect: TRect);
var
  PlotRect: TRect;
  I, PlotW, PlotH, XStepDiv, WarnY: Integer;
  InvRange, NormY: Single;
  HeaderVal, TStart, TEnd: ShortString;
  ValCol: COLORREF;
begin
  ValCol := MakeColorRef(102, 224, 255);
  if FSampleCount > 0 then
  begin
    FormatFixed1(FSampleCache[FSampleCount - 1].AvgO2Pct, ' kPa', HeaderVal);
    if FSampleCache[FSampleCount - 1].AvgO2Pct < 16.0 then
      ValCol := MakeColorRef(255, 92, 92)
    else if FSampleCache[FSampleCount - 1].AvgO2Pct < O2_WARN_KPA then
      ValCol := MakeColorRef(255, 204, 72);
  end
  else
    HeaderVal := '-- kPa';

  DrawPanelFrame(ADC, APanelRect, 'ECLSS O2 PARTIAL (kPa)', HeaderVal, ValCol, PlotRect);

  PlotW := PlotRect.Right - PlotRect.Left;
  PlotH := PlotRect.Bottom - PlotRect.Top;
  if (PlotW < 16) or (PlotH < 12) then
    Exit;

  InvRange := 1.0 / (O2_SCALE_MAX_KPA - O2_SCALE_MIN_KPA);

  // Fixed physiological Y-axis range (10..25 kPa)
  DrawTextRight(ADC, PlotRect.Left - 4, PlotRect.Top - 2, '25', FFontAxis, MakeColorRef(132, 160, 188));
  DrawTextRight(ADC, PlotRect.Left - 4, PlotRect.Top + (PlotH shr 1) - 5, '18', FFontAxis, MakeColorRef(112, 140, 168));
  DrawTextRight(ADC, PlotRect.Left - 4, PlotRect.Bottom - 9, '10', FFontAxis, MakeColorRef(112, 140, 168));

  // Minimum nominal O2 partial pressure threshold (19.0 kPa)
  WarnY := PlotRect.Bottom - Round(Clamp01((O2_WARN_KPA - O2_SCALE_MIN_KPA) * InvRange) * PlotH);
  DrawHorizontalRule(ADC, PlotRect.Left + 1, PlotRect.Right - 1, WarnY, FPenThresholdWarn);

  if FSampleCount <= 0 then
    Exit;

  XStepDiv := Max(1, FSampleCount - 1);
  for I := 0 to FSampleCount - 1 do
  begin
    if FSampleCount = 1 then
      FPointsA[I].X := PlotRect.Right
    else
      FPointsA[I].X := PlotRect.Left + ((PlotW * I) div XStepDiv);

    NormY := Clamp01((FSampleCache[I].AvgO2Pct - O2_SCALE_MIN_KPA) * InvRange);
    FPointsA[I].Y := PlotRect.Bottom - Round(NormY * PlotH);
  end;

  StrokePointStrip(ADC, FPointsA, FSampleCount, FPenOxygen);

  FormatClockHHMM(FSampleCache[0].SimElapsedSec, TStart);
  FormatClockHHMM(FSampleCache[FSampleCount - 1].SimElapsedSec, TEnd);
  DrawTextRaw(ADC, PlotRect.Left, PlotRect.Bottom + 2, TStart, FFontAxis, MakeColorRef(118, 146, 174));
  DrawTextRight(ADC, PlotRect.Right, PlotRect.Bottom + 2, TEnd, FFontAxis, MakeColorRef(148, 180, 212));
end;

procedure TTelemetryChartRenderer.RebuildCache(
  const ASnap: TSimSnapshot;
  AMode: TTelemetryChartMode
);
var
  DC: HDC;
  FullRect, R1, R2, R3: TRect;
  AvailH, PanelH: Integer;
begin
  ExtractOrderedSamples(ASnap);

  DC := FChartCache.Canvas.Handle;
  FullRect := MakeRect(0, 0, FWidth, FHeight);
  Windows.FillRect(DC, FullRect, FBrushBg);
  Windows.SetBkMode(DC, TRANSPARENT);

  FLastPlotTop    := PAD_OUTER;
  FLastPlotBottom := FHeight - PAD_OUTER;

  case AMode of
    tcmPower:
      begin
        R1 := MakeRect(PAD_OUTER, PAD_OUTER, FWidth - PAD_OUTER, FHeight - PAD_OUTER);
        RenderPowerPanel(DC, R1);
      end;

    tcmThermal:
      begin
        R1 := MakeRect(PAD_OUTER, PAD_OUTER, FWidth - PAD_OUTER, FHeight - PAD_OUTER);
        RenderThermalPanel(DC, R1);
      end;

    tcmOxygen:
      begin
        R1 := MakeRect(PAD_OUTER, PAD_OUTER, FWidth - PAD_OUTER, FHeight - PAD_OUTER);
        RenderOxygenPanel(DC, R1);
      end;
  else
    // tcmCombined: 3 stacked telemetry charts sharing a synchronized time axis
    AvailH := FHeight - (PAD_OUTER * 2) - (PANEL_GAP * 2);
    PanelH := Max(48, AvailH div 3);

    R1 := MakeRect(PAD_OUTER, PAD_OUTER, FWidth - PAD_OUTER, PAD_OUTER + PanelH);
    R2 := MakeRect(PAD_OUTER, R1.Bottom + PANEL_GAP, FWidth - PAD_OUTER, R1.Bottom + PANEL_GAP + PanelH);
    R3 := MakeRect(PAD_OUTER, R2.Bottom + PANEL_GAP, FWidth - PAD_OUTER, FHeight - PAD_OUTER);

    RenderPowerPanel(DC, R1);
    RenderThermalPanel(DC, R2);
    RenderOxygenPanel(DC, R3);
  end;

  FLastTelemetryVersion := ASnap.TelemetryVersion;
  FLastTelemetryCount   := ASnap.TelemetryCount;
  FLastMode             := AMode;
  FDirty                := False;
  Inc(FCacheRebuilds);
end;

function TTelemetryChartRenderer.HitTestSample(
  AHoverX: Integer;
  out ASample: TTelemetrySampleRec
): Boolean;
var
  Span, Idx: Integer;
begin
  if (FSampleCount <= 0) or (AHoverX < FLastPlotLeft) or (AHoverX > FLastPlotRight) then
  begin
    FillChar(ASample, SizeOf(ASample), 0);
    Exit(False);
  end;

  if FSampleCount = 1 then
    Idx := 0
  else
  begin
    Span := Max(1, FLastPlotRight - FLastPlotLeft);
    Idx  := Round(((AHoverX - FLastPlotLeft) / Span) * (FSampleCount - 1));
    if Idx < 0 then
      Idx := 0
    else if Idx >= FSampleCount then
      Idx := FSampleCount - 1;
  end;

  ASample := FSampleCache[Idx];
  Result := True;
end;

procedure TTelemetryChartRenderer.DrawHoverOverlay(
  ADC: HDC;
  AHoverX: Integer;
  AMode: TTelemetryChartMode
);
var
  Sample: TTelemetrySampleRec;
  OldPen, OldBrush: HGDIOBJ;
  TipW, TipH, TipX, TipY: Integer;
  TipRect: TRect;
  TimeStr, S1, S2, Line1, Line2: ShortString;
begin
  if not HitTestSample(AHoverX, Sample) then
    Exit;

  // Vertical inspection crosshair across cached plot area
  OldPen := SelectObject(ADC, FPenCrosshair);
  Windows.MoveToEx(ADC, AHoverX, FLastPlotTop, nil);
  Windows.LineTo(ADC, AHoverX, FLastPlotBottom);
  SelectObject(ADC, OldPen);

  FormatClockHHMM(Sample.SimElapsedSec, TimeStr);
  case AMode of
    tcmPower:
      begin
        FormatFixed1(Sample.PowerGenKw, 'kW', S1);
        FormatFixed1(Sample.PowerLoadKw, 'kW', S2);
        Line1 := 'T ' + TimeStr + '  G:' + S1;
        Line2 := 'LOAD: ' + S2;
      end;
    tcmThermal:
      begin
        FormatFixed1(Sample.MaxTempC, 'C', S1);
        Line1 := 'T ' + TimeStr;
        Line2 := 'PEAK: ' + S1;
      end;
    tcmOxygen:
      begin
        FormatFixed1(Sample.AvgO2Pct, 'kPa', S1);
        Line1 := 'T ' + TimeStr;
        Line2 := 'O2: ' + S1;
      end;
  else
    FormatFixed1(Sample.PowerGenKw, '', S1);
    FormatFixed1(Sample.MaxTempC, 'C', S2);
    Line1 := TimeStr + '  P:' + S1 + 'kW';
    FormatFixed1(Sample.AvgO2Pct, 'kPa', S1);
    Line2 := 'T:' + S2 + '  O2:' + S1;
  end;

  TipW := 136;
  TipH := 32;
  TipX := AHoverX + 10;
  if (TipX + TipW) > (FWidth - 6) then
    TipX := AHoverX - TipW - 10;
  if TipX < 6 then
    TipX := 6;
  TipY := 24;

  TipRect := MakeRect(TipX, TipY, TipX + TipW, TipY + TipH);
  Windows.FillRect(ADC, TipRect, FBrushTooltipBg);

  OldPen   := SelectObject(ADC, FPenCrosshair);
  OldBrush := SelectObject(ADC, GetStockObject(NULL_BRUSH));
  Windows.Rectangle(ADC, TipRect.Left, TipRect.Top, TipRect.Right, TipRect.Bottom);
  SelectObject(ADC, OldBrush);
  SelectObject(ADC, OldPen);

  Windows.SetBkMode(ADC, TRANSPARENT);
  DrawTextRaw(ADC, TipX + 6, TipY + 3, Line1, FFontAxis, MakeColorRef(216, 236, 255));
  DrawTextRaw(ADC, TipX + 6, TipY + 16, Line2, FFontAxis, MakeColorRef(150, 214, 245));
end;

procedure TTelemetryChartRenderer.RenderChart(
  ATargetDC: HDC;
  AWidth, AHeight: Integer;
  const ASnap: TSimSnapshot;
  AMode: TTelemetryChartMode;
  AHoverX: Integer
);
var
  HoverDC: HDC;
begin
  if (ATargetDC = 0) or (not EnsureSize(AWidth, AHeight)) then
    Exit;

  // Rebuild cached plot ONLY when telemetry data, chart mode, or viewport changes
  if FDirty or
     (ASnap.TelemetryVersion <> FLastTelemetryVersion) or
     (ASnap.TelemetryCount <> FLastTelemetryCount) or
     (AMode <> FLastMode) then
    RebuildCache(ASnap, AMode);

  // Fast path: zero extra copy when no hover crosshair is active
  if (AHoverX < FLastPlotLeft) or (AHoverX > FLastPlotRight) or (FSampleCount <= 0) then
  begin
    Windows.BitBlt(
      ATargetDC,
      0, 0, FWidth, FHeight,
      FChartCache.Canvas.Handle,
      0, 0,
      SRCCOPY
    );
    Exit;
  end;

  // Composite crosshair onto FHoverBuffer for flicker-free presentation
  HoverDC := FHoverBuffer.Canvas.Handle;
  Windows.BitBlt(
    HoverDC,
    0, 0, FWidth, FHeight,
    FChartCache.Canvas.Handle,
    0, 0,
    SRCCOPY
  );
  DrawHoverOverlay(HoverDC, AHoverX, AMode);

  Windows.BitBlt(
    ATargetDC,
    0, 0, FWidth, FHeight,
    HoverDC,
    0, 0,
    SRCCOPY
  );
end;

procedure TTelemetryChartRenderer.RenderToCanvas(
  ACanvas: TCanvas;
  AWidth, AHeight: Integer;
  const ASnap: TSimSnapshot;
  AMode: TTelemetryChartMode;
  AHoverX: Integer
);
begin
  if ACanvas <> nil then
    RenderChart(ACanvas.Handle, AWidth, AHeight, ASnap, AMode, AHoverX);
end;

end.
