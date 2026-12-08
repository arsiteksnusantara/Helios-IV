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
    for HELIOS-IV. Uses dirty-tracked DIB caching keyed by (TelemetryVersion,
    Mode, Size), subtle tinted area fills beneath trend curves, endpoint glow
    dots, and flicker-free hover crosshair inspection. }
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
    FPolyBuf: array[0..MAX_TELEMETRY_SAMPLES + 1] of TPoint;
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
    FBrushAreaGen: HBRUSH;
    FBrushAreaTemp: HBRUSH;
    FBrushAreaO2: HBRUSH;
    FBrushDotGen: HBRUSH;
    FBrushDotTemp: HBRUSH;
    FBrushDotO2: HBRUSH;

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
    procedure DrawTextCentered(
      ADC: HDC;
      ACenterX, AY: Integer;
      const AText: ShortString;
      AFont: HFONT;
      AColor: COLORREF
    ); inline;
    procedure FillAreaUnderStrip(
      ADC: HDC;
      const APts: array of TPoint;
      ACount, ABottomY: Integer;
      AFillBrush: HBRUSH
    );
    procedure StrokePointStrip(
      ADC: HDC;
      const APts: array of TPoint;
      ACount: Integer;
      APen: HPEN
    ); inline;
    procedure DrawEndDot(
      ADC: HDC;
      AX, AY: Integer;
      ADotBrush: HBRUSH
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
      AShowTimeAxis: Boolean;
      out APlotRect: TRect
    );
    procedure DrawPlotGrid(ADC: HDC; const APlotRect: TRect);

    procedure RenderPowerPanel(ADC: HDC; const APanelRect: TRect; AShowTimeAxis: Boolean);
    procedure RenderThermalPanel(ADC: HDC; const APanelRect: TRect; AShowTimeAxis: Boolean);
    procedure RenderOxygenPanel(ADC: HDC; const APanelRect: TRect; AShowTimeAxis: Boolean);
    procedure RebuildCache(const ASnap: TSimSnapshot; AMode: TTelemetryChartMode);
    procedure DrawHoverOverlay(ADC: HDC; AHoverX: Integer; AMode: TTelemetryChartMode);
  public
    constructor Create;
    destructor Destroy; override;

    procedure Invalidate; inline;

    procedure RenderChart(
      ATargetDC: HDC;
      AWidth, AHeight: Integer;
      const ASnap: TSimSnapshot;
      AMode: TTelemetryChartMode = tcmCombined;
      AHoverX: Integer = -1
    );

    procedure RenderToCanvas(
      ACanvas: TCanvas;
      AWidth, AHeight: Integer;
      const ASnap: TSimSnapshot;
      AMode: TTelemetryChartMode = tcmCombined;
      AHoverX: Integer = -1
    ); inline;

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
  PANEL_GAP          = 5;
  PANEL_HEADER_H     = 17;
  AXIS_LEFT_W        = 10;
  AXIS_RIGHT_W       = 10;
  AXIS_BOTTOM_H      = 14;
  GRID_H_DIVS        = 2;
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

procedure FormatFixed1(
  AValue: Double;
  AShowPlus: Boolean;
  const ASuffix: ShortString;
  out AStr: ShortString
);
var
  Scaled, IntPart, FracPart, Tmp, DigCount, I: Integer;
  Buf: array[0..11] of AnsiChar;
  Neg: Boolean;
begin
  Neg := AValue < 0.0;
  Scaled   := Round(Abs(AValue) * 10.0);
  IntPart  := Scaled div 10;
  FracPart := Scaled mod 10;

  AStr := '';
  if Neg then
    AStr := '-'
  else if AShowPlus and (Scaled > 0) then
    AStr := '+';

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

  FBrushBg        := 0;
  FBrushPlotBg    := 0;
  FBrushTooltipBg := 0;
  FBrushAreaGen   := 0;
  FBrushAreaTemp  := 0;
  FBrushAreaO2    := 0;
  FBrushDotGen    := 0;
  FBrushDotTemp   := 0;
  FBrushDotO2     := 0;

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
  FPenBorder        := CreatePen(PS_SOLID, 1, MakeColorRef(30, 46, 68));
  FPenGrid          := CreatePen(PS_SOLID, 1, MakeColorRef(22, 36, 54));
  FPenAxis          := CreatePen(PS_SOLID, 1, MakeColorRef(42, 66, 94));
  FPenPowerGen      := CreatePen(PS_SOLID, 2, MakeColorRef(56, 214, 245));
  FPenPowerLoad     := CreatePen(PS_SOLID, 2, MakeColorRef(245, 168, 52));
  FPenTemp          := CreatePen(PS_SOLID, 2, MakeColorRef(245, 162, 54));
  FPenOxygen        := CreatePen(PS_SOLID, 2, MakeColorRef(62, 224, 148));
  FPenThresholdWarn := CreatePen(PS_DOT,   1, MakeColorRef(156, 120, 38));
  FPenThresholdCrit := CreatePen(PS_DOT,   1, MakeColorRef(176, 52, 58));
  FPenCrosshair     := CreatePen(PS_SOLID, 1, MakeColorRef(140, 196, 236));

  FBrushBg        := CreateSolidBrush(MakeColorRef(11, 18, 28));
  FBrushPlotBg    := CreateSolidBrush(MakeColorRef(14, 23, 35));
  FBrushTooltipBg := CreateSolidBrush(MakeColorRef(18, 30, 46));
  FBrushAreaGen   := CreateSolidBrush(MakeColorRef(18, 46, 64));
  FBrushAreaTemp  := CreateSolidBrush(MakeColorRef(48, 34, 20));
  FBrushAreaO2    := CreateSolidBrush(MakeColorRef(16, 48, 38));
  FBrushDotGen    := CreateSolidBrush(MakeColorRef(92, 232, 255));
  FBrushDotTemp   := CreateSolidBrush(MakeColorRef(255, 188, 76));
  FBrushDotO2     := CreateSolidBrush(MakeColorRef(96, 245, 174));

  FFontHeader := CreateFontA(
    -11, 0, 0, 0, FW_SEMIBOLD, 0, 0, 0,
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

  if FBrushBg <> 0        then begin DeleteObject(FBrushBg);        FBrushBg := 0;        end;
  if FBrushPlotBg <> 0    then begin DeleteObject(FBrushPlotBg);    FBrushPlotBg := 0;    end;
  if FBrushTooltipBg <> 0 then begin DeleteObject(FBrushTooltipBg); FBrushTooltipBg := 0; end;
  if FBrushAreaGen <> 0   then begin DeleteObject(FBrushAreaGen);   FBrushAreaGen := 0;   end;
  if FBrushAreaTemp <> 0  then begin DeleteObject(FBrushAreaTemp);  FBrushAreaTemp := 0;  end;
  if FBrushAreaO2 <> 0    then begin DeleteObject(FBrushAreaO2);    FBrushAreaO2 := 0;    end;
  if FBrushDotGen <> 0    then begin DeleteObject(FBrushDotGen);    FBrushDotGen := 0;    end;
  if FBrushDotTemp <> 0   then begin DeleteObject(FBrushDotTemp);   FBrushDotTemp := 0;   end;
  if FBrushDotO2 <> 0     then begin DeleteObject(FBrushDotO2);     FBrushDotO2 := 0;     end;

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

procedure TTelemetryChartRenderer.DrawTextCentered(
  ADC: HDC;
  ACenterX, AY: Integer;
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
  Windows.TextOutA(ADC, ACenterX - (Sz.cx shr 1), AY, @AText[1], Length(AText));
  SelectObject(ADC, OldFont);
end;

procedure TTelemetryChartRenderer.FillAreaUnderStrip(
  ADC: HDC;
  const APts: array of TPoint;
  ACount, ABottomY: Integer;
  AFillBrush: HBRUSH
);
var
  I: Integer;
  OldPen, OldBrush: HGDIOBJ;
begin
  if ACount < 2 then
    Exit;

  for I := 0 to ACount - 1 do
    FPolyBuf[I] := APts[I];

  FPolyBuf[ACount].X     := APts[ACount - 1].X;
  FPolyBuf[ACount].Y     := ABottomY;
  FPolyBuf[ACount + 1].X := APts[0].X;
  FPolyBuf[ACount + 1].Y := ABottomY;

  OldPen   := SelectObject(ADC, GetStockObject(NULL_PEN));
  OldBrush := SelectObject(ADC, AFillBrush);
  Windows.Polygon(ADC, @FPolyBuf[0], ACount + 2);
  SelectObject(ADC, OldBrush);
  SelectObject(ADC, OldPen);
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

procedure TTelemetryChartRenderer.DrawEndDot(
  ADC: HDC;
  AX, AY: Integer;
  ADotBrush: HBRUSH
);
var
  OldPen, OldBrush: HGDIOBJ;
begin
  OldPen   := SelectObject(ADC, GetStockObject(NULL_PEN));
  OldBrush := SelectObject(ADC, ADotBrush);
  Windows.Ellipse(ADC, AX - 3, AY - 3, AX + 4, AY + 4);
  SelectObject(ADC, OldBrush);
  SelectObject(ADC, OldPen);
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

procedure TTelemetryChartRenderer.DrawPlotGrid(ADC: HDC; const APlotRect: TRect);
var
  OldPen: HGDIOBJ;
  I, GX, GY, PlotW, PlotH: Integer;
begin
  PlotW := APlotRect.Right - APlotRect.Left;
  PlotH := APlotRect.Bottom - APlotRect.Top;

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

  OldPen := SelectObject(ADC, FPenAxis);
  try
    Windows.MoveToEx(ADC, APlotRect.Left, APlotRect.Bottom, nil);
    Windows.LineTo(ADC, APlotRect.Right, APlotRect.Bottom);
  finally
    SelectObject(ADC, OldPen);
  end;
end;

procedure TTelemetryChartRenderer.DrawPanelFrame(
  ADC: HDC;
  const APanelRect: TRect;
  const ATitle: ShortString;
  const ALatestLabel: ShortString;
  ALatestColor: COLORREF;
  AShowTimeAxis: Boolean;
  out APlotRect: TRect
);
var
  OldPen, OldBrush: HGDIOBJ;
  PlotW, PlotH, BotPad: Integer;
begin
  Windows.FillRect(ADC, APanelRect, FBrushBg);
  OldPen   := SelectObject(ADC, FPenBorder);
  OldBrush := SelectObject(ADC, GetStockObject(NULL_BRUSH));
  Windows.Rectangle(ADC, APanelRect.Left, APanelRect.Top, APanelRect.Right, APanelRect.Bottom);
  SelectObject(ADC, OldBrush);
  SelectObject(ADC, OldPen);

  DrawTextRaw(ADC, APanelRect.Left + 8, APanelRect.Top + 2, ATitle, FFontHeader, MakeColorRef(178, 206, 232));
  DrawTextRight(ADC, APanelRect.Right - 8, APanelRect.Top + 2, ALatestLabel, FFontValue, ALatestColor);

  if AShowTimeAxis then
    BotPad := AXIS_BOTTOM_H
  else
    BotPad := 4;

  APlotRect.Left   := APanelRect.Left + AXIS_LEFT_W;
  APlotRect.Top    := APanelRect.Top + PANEL_HEADER_H + 1;
  APlotRect.Right  := APanelRect.Right - AXIS_RIGHT_W;
  APlotRect.Bottom := APanelRect.Bottom - BotPad;

  PlotW := APlotRect.Right - APlotRect.Left;
  PlotH := APlotRect.Bottom - APlotRect.Top;
  if (PlotW < 16) or (PlotH < 10) then
    Exit;

  Windows.FillRect(ADC, APlotRect, FBrushPlotBg);

  FLastPlotLeft  := APlotRect.Left;
  FLastPlotRight := APlotRect.Right;

  if AShowTimeAxis then
  begin
    DrawTextRaw(ADC, APlotRect.Left, APlotRect.Bottom + 2, '-30m', FFontAxis, MakeColorRef(118, 146, 174));
    DrawTextCentered(ADC, (APlotRect.Left + APlotRect.Right) shr 1, APlotRect.Bottom + 2, '-15m', FFontAxis, MakeColorRef(118, 146, 174));
    DrawTextRight(ADC, APlotRect.Right, APlotRect.Bottom + 2, '0m', FFontAxis, MakeColorRef(156, 188, 218));
  end;
end;

procedure TTelemetryChartRenderer.RenderPowerPanel(
  ADC: HDC;
  const APanelRect: TRect;
  AShowTimeAxis: Boolean
);
var
  PlotRect: TRect;
  I, PlotW, PlotH, XStepDiv: Integer;
  MaxVal, ScaleMax, InvRange: Single;
  NetKw: Double;
  HeaderVal: ShortString;
  ValCol: COLORREF;
begin
  ValCol := MakeColorRef(82, 224, 250);
  if FSampleCount > 0 then
  begin
    NetKw := FSampleCache[FSampleCount - 1].PowerGenKw - FSampleCache[FSampleCount - 1].PowerLoadKw;
    FormatFixed1(NetKw, True, ' kW', HeaderVal);
    if NetKw < 0.0 then
      ValCol := MakeColorRef(255, 196, 68)
    else
      ValCol := MakeColorRef(82, 224, 250);
  end
  else
    HeaderVal := '-- kW';

  DrawPanelFrame(ADC, APanelRect, 'Daya Surya vs Beban', HeaderVal, ValCol, AShowTimeAxis, PlotRect);

  PlotW := PlotRect.Right - PlotRect.Left;
  PlotH := PlotRect.Bottom - PlotRect.Top;
  if (PlotW < 16) or (PlotH < 10) then
    Exit;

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

  if FSampleCount > 0 then
  begin
    XStepDiv := Max(1, FSampleCount - 1);
    for I := 0 to FSampleCount - 1 do
    begin
      if FSampleCount = 1 then
        FPointsA[I].X := PlotRect.Right - 4
      else
        FPointsA[I].X := PlotRect.Left + ((PlotW * I) div XStepDiv);
      FPointsB[I].X := FPointsA[I].X;

      FPointsA[I].Y := PlotRect.Bottom - Round(Clamp01(FSampleCache[I].PowerGenKw * InvRange) * (PlotH - 3)) - 1;
      FPointsB[I].Y := PlotRect.Bottom - Round(Clamp01(FSampleCache[I].PowerLoadKw * InvRange) * (PlotH - 3)) - 1;
    end;

    FillAreaUnderStrip(ADC, FPointsA, FSampleCount, PlotRect.Bottom, FBrushAreaGen);
  end;

  DrawPlotGrid(ADC, PlotRect);

  if FSampleCount > 0 then
  begin
    StrokePointStrip(ADC, FPointsB, FSampleCount, FPenPowerLoad);
    StrokePointStrip(ADC, FPointsA, FSampleCount, FPenPowerGen);
    DrawEndDot(ADC, FPointsA[FSampleCount - 1].X, FPointsA[FSampleCount - 1].Y, FBrushDotGen);
  end;
end;

procedure TTelemetryChartRenderer.RenderThermalPanel(
  ADC: HDC;
  const APanelRect: TRect;
  AShowTimeAxis: Boolean
);
var
  PlotRect: TRect;
  I, PlotW, PlotH, XStepDiv, WarnY: Integer;
  MaxVal, ScaleMax, InvRange: Single;
  HeaderVal: ShortString;
  ValCol: COLORREF;
begin
  ValCol := MakeColorRef(255, 178, 72);
  if FSampleCount > 0 then
  begin
    FormatFixed1(FSampleCache[FSampleCount - 1].MaxTempC, False, ' C', HeaderVal);
    if FSampleCache[FSampleCount - 1].MaxTempC >= 38.0 then
      ValCol := MakeColorRef(255, 92, 92)
    else if FSampleCache[FSampleCount - 1].MaxTempC > DEF_CABIN_TEMP_MAX_C then
      ValCol := MakeColorRef(255, 198, 64)
    else
      ValCol := MakeColorRef(255, 178, 72);
  end
  else
    HeaderVal := '-- C';

  DrawPanelFrame(ADC, APanelRect, 'Suhu Maks', HeaderVal, ValCol, AShowTimeAxis, PlotRect);

  PlotW := PlotRect.Right - PlotRect.Left;
  PlotH := PlotRect.Bottom - PlotRect.Top;
  if (PlotW < 16) or (PlotH < 10) then
    Exit;

  MaxVal := MIN_TEMP_CEIL_C;
  for I := 0 to FSampleCount - 1 do
    if FSampleCache[I].MaxTempC > MaxVal then
      MaxVal := FSampleCache[I].MaxTempC;
  ScaleMax := Ceil(MaxVal / 10.0) * 10.0;
  InvRange := 1.0 / Max(1.0, ScaleMax);

  if FSampleCount > 0 then
  begin
    XStepDiv := Max(1, FSampleCount - 1);
    for I := 0 to FSampleCount - 1 do
    begin
      if FSampleCount = 1 then
        FPointsA[I].X := PlotRect.Right - 4
      else
        FPointsA[I].X := PlotRect.Left + ((PlotW * I) div XStepDiv);
      FPointsA[I].Y := PlotRect.Bottom - Round(Clamp01(FSampleCache[I].MaxTempC * InvRange) * (PlotH - 3)) - 1;
    end;

    FillAreaUnderStrip(ADC, FPointsA, FSampleCount, PlotRect.Bottom, FBrushAreaTemp);
  end;

  DrawPlotGrid(ADC, PlotRect);

  WarnY := PlotRect.Bottom - Round(Clamp01(Single(DEF_CABIN_TEMP_MAX_C) * InvRange) * (PlotH - 3)) - 1;
  DrawHorizontalRule(ADC, PlotRect.Left + 1, PlotRect.Right - 1, WarnY, FPenThresholdWarn);

  if FSampleCount > 0 then
  begin
    StrokePointStrip(ADC, FPointsA, FSampleCount, FPenTemp);
    DrawEndDot(ADC, FPointsA[FSampleCount - 1].X, FPointsA[FSampleCount - 1].Y, FBrushDotTemp);
  end;
end;

procedure TTelemetryChartRenderer.RenderOxygenPanel(
  ADC: HDC;
  const APanelRect: TRect;
  AShowTimeAxis: Boolean
);
var
  PlotRect: TRect;
  I, PlotW, PlotH, XStepDiv, WarnY: Integer;
  InvRange, NormY: Single;
  HeaderVal: ShortString;
  ValCol: COLORREF;
begin
  ValCol := MakeColorRef(76, 232, 156);
  if FSampleCount > 0 then
  begin
    FormatFixed1(FSampleCache[FSampleCount - 1].AvgO2Pct, False, ' kPa', HeaderVal);
    if FSampleCache[FSampleCount - 1].AvgO2Pct < 16.0 then
      ValCol := MakeColorRef(255, 92, 92)
    else if FSampleCache[FSampleCount - 1].AvgO2Pct < O2_WARN_KPA then
      ValCol := MakeColorRef(255, 204, 72);
  end
  else
    HeaderVal := '-- kPa';

  DrawPanelFrame(ADC, APanelRect, 'Oksigen', HeaderVal, ValCol, AShowTimeAxis, PlotRect);

  PlotW := PlotRect.Right - PlotRect.Left;
  PlotH := PlotRect.Bottom - PlotRect.Top;
  if (PlotW < 16) or (PlotH < 10) then
    Exit;

  InvRange := 1.0 / (O2_SCALE_MAX_KPA - O2_SCALE_MIN_KPA);

  if FSampleCount > 0 then
  begin
    XStepDiv := Max(1, FSampleCount - 1);
    for I := 0 to FSampleCount - 1 do
    begin
      if FSampleCount = 1 then
        FPointsA[I].X := PlotRect.Right - 4
      else
        FPointsA[I].X := PlotRect.Left + ((PlotW * I) div XStepDiv);

      NormY := Clamp01((FSampleCache[I].AvgO2Pct - O2_SCALE_MIN_KPA) * InvRange);
      FPointsA[I].Y := PlotRect.Bottom - Round(NormY * (PlotH - 3)) - 1;
    end;

    FillAreaUnderStrip(ADC, FPointsA, FSampleCount, PlotRect.Bottom, FBrushAreaO2);
  end;

  DrawPlotGrid(ADC, PlotRect);

  WarnY := PlotRect.Bottom - Round(Clamp01((O2_WARN_KPA - O2_SCALE_MIN_KPA) * InvRange) * (PlotH - 3)) - 1;
  DrawHorizontalRule(ADC, PlotRect.Left + 1, PlotRect.Right - 1, WarnY, FPenThresholdWarn);

  if FSampleCount > 0 then
  begin
    StrokePointStrip(ADC, FPointsA, FSampleCount, FPenOxygen);
    DrawEndDot(ADC, FPointsA[FSampleCount - 1].X, FPointsA[FSampleCount - 1].Y, FBrushDotO2);
  end;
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
        RenderPowerPanel(DC, R1, True);
      end;

    tcmThermal:
      begin
        R1 := MakeRect(PAD_OUTER, PAD_OUTER, FWidth - PAD_OUTER, FHeight - PAD_OUTER);
        RenderThermalPanel(DC, R1, True);
      end;

    tcmOxygen:
      begin
        R1 := MakeRect(PAD_OUTER, PAD_OUTER, FWidth - PAD_OUTER, FHeight - PAD_OUTER);
        RenderOxygenPanel(DC, R1, True);
      end;
  else
    // tcmCombined: 3 stacked telemetry charts; bottom chart carries shared time axis
    AvailH := FHeight - (PAD_OUTER * 2) - (PANEL_GAP * 2);
    PanelH := Max(42, (AvailH - 10) div 3);

    R1 := MakeRect(PAD_OUTER, PAD_OUTER, FWidth - PAD_OUTER, PAD_OUTER + PanelH);
    R2 := MakeRect(PAD_OUTER, R1.Bottom + PANEL_GAP, FWidth - PAD_OUTER, R1.Bottom + PANEL_GAP + PanelH);
    R3 := MakeRect(PAD_OUTER, R2.Bottom + PANEL_GAP, FWidth - PAD_OUTER, FHeight - PAD_OUTER);

    RenderPowerPanel(DC, R1, False);
    RenderThermalPanel(DC, R2, False);
    RenderOxygenPanel(DC, R3, True);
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

  OldPen := SelectObject(ADC, FPenCrosshair);
  Windows.MoveToEx(ADC, AHoverX, FLastPlotTop, nil);
  Windows.LineTo(ADC, AHoverX, FLastPlotBottom);
  SelectObject(ADC, OldPen);

  FormatClockHHMM(Sample.SimElapsedSec, TimeStr);
  case AMode of
    tcmPower:
      begin
        FormatFixed1(Sample.PowerGenKw, False, 'kW', S1);
        FormatFixed1(Sample.PowerLoadKw, False, 'kW', S2);
        Line1 := 'WAKTU ' + TimeStr + '  G:' + S1;
        Line2 := 'BEBAN: ' + S2;
      end;
    tcmThermal:
      begin
        FormatFixed1(Sample.MaxTempC, False, 'C', S1);
        Line1 := 'WAKTU ' + TimeStr;
        Line2 := 'SUHU MAKS: ' + S1;
      end;
    tcmOxygen:
      begin
        FormatFixed1(Sample.AvgO2Pct, False, 'kPa', S1);
        Line1 := 'WAKTU ' + TimeStr;
        Line2 := 'OKSIGEN: ' + S1;
      end;
  else
    FormatFixed1(Sample.PowerGenKw - Sample.PowerLoadKw, True, 'kW', S1);
    FormatFixed1(Sample.MaxTempC, False, 'C', S2);
    Line1 := TimeStr + '  NET:' + S1;
    FormatFixed1(Sample.AvgO2Pct, False, 'kPa', S1);
    Line2 := 'T:' + S2 + '  O2:' + S1;
  end;

  TipW := 148;
  TipH := 32;
  TipX := AHoverX + 10;
  if (TipX + TipW) > (FWidth - 6) then
    TipX := AHoverX - TipW - 10;
  if TipX < 6 then
    TipX := 6;
  TipY := 22;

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

  if FDirty or
     (ASnap.TelemetryVersion <> FLastTelemetryVersion) or
     (ASnap.TelemetryCount <> FLastTelemetryCount) or
     (AMode <> FLastMode) then
    RebuildCache(ASnap, AMode);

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
