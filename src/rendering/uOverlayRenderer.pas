unit uOverlayRenderer;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  Math,
  uConstants,
  uTypes,
  uSimSnapshot,
  uCamera2D;

type
  { TOverlayRenderer
    Zero-allocation Win32 GDI tactical data overlay & HUD layer renderer for
    HELIOS-IV. Renders animated conduit flow vectors (Thermal coolant, EPS
    power bus, ECLSS pressure equalization), pulsing hull leak waves, orbit
    sunlit/eclipse terminator dial, active crisis banners, and overlay legends
    using pre-allocated GDI objects and a 1x1 32-bit alpha DIB section. }
  TOverlayRenderer = class
  private
    // Pre-allocated Win32 GDI pens (zero per-frame handle churn)
    FPenBorderDark: HPEN;
    FPenBorderLight: HPEN;
    FPenFlowPowerPos: HPEN;
    FPenFlowPowerNeg: HPEN;
    FPenFlowCoolant: HPEN;
    FPenFlowHot: HPEN;
    FPenFlowAir: HPEN;
    FPenLeakWave: HPEN;
    FPenWarning: HPEN;
    FPenCritical: HPEN;
    FPenOrbitTrack: HPEN;
    FPenOrbitSunlit: HPEN;
    FPenOrbitEclipse: HPEN;
    FPenOrbitMarker: HPEN;

    // Pre-allocated brushes
    FBrushPanelBg: HBRUSH;
    FBrushLegendStops: array[0..3] of HBRUSH;
    FBrushSunMarker: HBRUSH;
    FBrushEclipseMarker: HBRUSH;
    FBrushWarnAccent: HBRUSH;
    FBrushCritAccent: HBRUSH;

    // Pre-allocated fonts
    FFontTitle: HFONT;
    FFontSmall: HFONT;
    FFontBanner: HFONT;

    // Persistent 1x1 32-bit DIB section for hardware-accelerated AlphaBlend
    FTintDC: HDC;
    FTintBmp: HBITMAP;
    FTintOldBmp: HGDIOBJ;
    FTintPixelPtr: PCardinal;

    // Configuration flags
    FShowConduitFlows: Boolean;
    FShowLegend: Boolean;
    FShowOrbitDial: Boolean;
    FShowCrisisBanners: Boolean;

    procedure CreateGDIResources;
    procedure DestroyGDIResources;

    procedure FillAlphaRect(
      ADestDC: HDC;
      AX, AY, AW, AH: Integer;
      AR, AG, AB, AA: Byte
    ); inline;
    procedure StrokeBox(
      ADestDC: HDC;
      AX, AY, AW, AH: Integer;
      APen: HPEN
    ); inline;
    procedure DrawTextShadow(
      ADestDC: HDC;
      AX, AY: Integer;
      const AText: ShortString;
      AFont: HFONT;
      AColor: COLORREF
    ); inline;
    procedure DrawTextCentered(
      ADestDC: HDC;
      ACenterX, AY: Integer;
      const AText: ShortString;
      AFont: HFONT;
      AColor: COLORREF
    ); inline;

    procedure DrawAnimatedFlowPulse(
      ADestDC: HDC;
      AX1, AY1, AX2, AY2: Single;
      APhase01: Single;
      ADotRadius: Integer;
      APen: HPEN
    ); inline;
    procedure DrawPulsingRing(
      ADestDC: HDC;
      ACX, ACY, ARadius: Integer;
      APen: HPEN
    ); inline;

    procedure RenderPowerFlowOverlay(
      ADestDC: HDC;
      const ASnap: TSimSnapshot;
      ACamera: TCamera2D;
      AAnimTimeSec: Single
    );
    procedure RenderThermalFlowOverlay(
      ADestDC: HDC;
      const ASnap: TSimSnapshot;
      ACamera: TCamera2D;
      AAnimTimeSec: Single
    );
    procedure RenderPressureFlowOverlay(
      ADestDC: HDC;
      const ASnap: TSimSnapshot;
      ACamera: TCamera2D;
      AAnimTimeSec: Single
    );
    procedure RenderActiveLeakPulses(
      ADestDC: HDC;
      const ASnap: TSimSnapshot;
      ACamera: TCamera2D;
      AAnimTimeSec: Single
    );
  public
    constructor Create;
    destructor Destroy; override;

    // Renders world-space tactical overlays (flows, leak waves, hazard rings)
    // and screen-space HUD widgets (legend, orbit dial, active crisis banners).
    procedure RenderOverlays(
      ADestDC: HDC;
      AWidth, AHeight: Integer;
      const ASnap: TSimSnapshot;
      ACamera: TCamera2D;
      AMode: TOverlayMode;
      AAnimTimeSec: Single
    );

    // Renders only the world-space vector overlays (conduit flows + leak waves).
    procedure RenderWorldOverlay(
      ADestDC: HDC;
      const ASnap: TSimSnapshot;
      ACamera: TCamera2D;
      AMode: TOverlayMode;
      AAnimTimeSec: Single
    );

    // Renders the compact overlay color legend in the bottom-left viewport corner.
    procedure RenderLegend(
      ADestDC: HDC;
      AWidth, AHeight: Integer;
      AMode: TOverlayMode
    );

    // Renders the orbital sunlit/eclipse phase dial in the top-right corner.
    procedure RenderOrbitDial(
      ADestDC: HDC;
      AWidth, AHeight: Integer;
      const ASnap: TSimSnapshot
    );

    // Renders compact active crisis banners (Solar Storm, Debris Conjunction, Cargo Delay).
    procedure RenderCrisisBanners(
      ADestDC: HDC;
      AWidth, AHeight: Integer;
      const ASnap: TSimSnapshot;
      AAnimTimeSec: Single
    );

    property ShowConduitFlows: Boolean read FShowConduitFlows write FShowConduitFlows;
    property ShowLegend: Boolean read FShowLegend write FShowLegend;
    property ShowOrbitDial: Boolean read FShowOrbitDial write FShowOrbitDial;
    property ShowCrisisBanners: Boolean read FShowCrisisBanners write FShowCrisisBanners;
  end;

implementation

function Win32AlphaBlend(
  hdcDest: HDC;
  xoriginDest, yoriginDest, wDest, hDest: Integer;
  hdcSrc: HDC;
  xoriginSrc, yoriginSrc, wSrc, hSrc: Integer;
  ftn: TBlendFunction
): BOOL; stdcall; external 'msimg32.dll' name 'AlphaBlend';

const
  CLEARTYPE_QUALITY   = 5;
  DEG_TO_RAD          = Pi / 180.0;
  FLOW_PULSE_COUNT    = 3;
  MIN_FLOW_ZOOM       = 0.45;
  LEGEND_WIDTH        = 228;
  LEGEND_HEIGHT       = 54;
  ORBIT_DIAL_SIZE     = 64;
  BANNER_WIDTH        = 340;
  BANNER_HEIGHT       = 26;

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

// Zero-allocation MM:SS countdown formatter into ShortString
procedure FormatMMSS(ATotalSec: Double; out AStr: ShortString);
var
  SecInt, M, S: Integer;
begin
  SecInt := Round(Max(0.0, ATotalSec));
  M := SecInt div 60;
  if M > 99 then
    M := 99;
  S := SecInt mod 60;

  SetLength(AStr, 5);
  AStr[1] := AnsiChar(Ord('0') + (M div 10));
  AStr[2] := AnsiChar(Ord('0') + (M mod 10));
  AStr[3] := ':';
  AStr[4] := AnsiChar(Ord('0') + (S div 10));
  AStr[5] := AnsiChar(Ord('0') + (S mod 10));
end;

procedure AppendInt2(var ADest: ShortString; AVal: Integer); inline;
var
  V: Integer;
begin
  V := Abs(AVal);
  if V >= 100 then
    ADest := ADest + AnsiChar(Ord('0') + ((V div 100) mod 10));
  if V >= 10 then
    ADest := ADest + AnsiChar(Ord('0') + ((V div 10) mod 10));
  ADest := ADest + AnsiChar(Ord('0') + (V mod 10));
end;

{ TOverlayRenderer }

constructor TOverlayRenderer.Create;
begin
  inherited Create;

  FShowConduitFlows  := True;
  FShowLegend        := True;
  FShowOrbitDial     := True;
  FShowCrisisBanners := True;

  FPenBorderDark   := 0;
  FPenBorderLight  := 0;
  FPenFlowPowerPos := 0;
  FPenFlowPowerNeg := 0;
  FPenFlowCoolant  := 0;
  FPenFlowHot      := 0;
  FPenFlowAir      := 0;
  FPenLeakWave     := 0;
  FPenWarning      := 0;
  FPenCritical     := 0;
  FPenOrbitTrack   := 0;
  FPenOrbitSunlit  := 0;
  FPenOrbitEclipse := 0;
  FPenOrbitMarker  := 0;

  FBrushPanelBg       := 0;
  FBrushSunMarker     := 0;
  FBrushEclipseMarker := 0;
  FBrushWarnAccent    := 0;
  FBrushCritAccent    := 0;
  FillChar(FBrushLegendStops, SizeOf(FBrushLegendStops), 0);

  FFontTitle  := 0;
  FFontSmall  := 0;
  FFontBanner := 0;

  FTintDC       := 0;
  FTintBmp      := 0;
  FTintOldBmp   := 0;
  FTintPixelPtr := nil;

  CreateGDIResources;
end;

destructor TOverlayRenderer.Destroy;
begin
  DestroyGDIResources;
  inherited Destroy;
end;

procedure TOverlayRenderer.CreateGDIResources;
var
  BMI: TBitmapInfo;
  BitsPtr: Pointer;
begin
  FPenBorderDark   := CreatePen(PS_SOLID, 1, MakeColorRef(36, 56, 82));
  FPenBorderLight  := CreatePen(PS_SOLID, 1, MakeColorRef(76, 128, 174));
  FPenFlowPowerPos := CreatePen(PS_SOLID, 2, MakeColorRef(74, 240, 152));
  FPenFlowPowerNeg := CreatePen(PS_SOLID, 2, MakeColorRef(255, 204, 68));
  FPenFlowCoolant  := CreatePen(PS_SOLID, 2, MakeColorRef(76, 206, 255));
  FPenFlowHot      := CreatePen(PS_SOLID, 2, MakeColorRef(255, 118, 62));
  FPenFlowAir      := CreatePen(PS_SOLID, 2, MakeColorRef(110, 240, 218));
  FPenLeakWave     := CreatePen(PS_SOLID, 2, MakeColorRef(255, 82, 92));
  FPenWarning      := CreatePen(PS_SOLID, 1, MakeColorRef(255, 198, 48));
  FPenCritical     := CreatePen(PS_SOLID, 2, MakeColorRef(255, 68, 68));
  FPenOrbitTrack   := CreatePen(PS_SOLID, 2, MakeColorRef(42, 62, 86));
  FPenOrbitSunlit  := CreatePen(PS_SOLID, 3, MakeColorRef(255, 204, 68));
  FPenOrbitEclipse := CreatePen(PS_SOLID, 3, MakeColorRef(68, 122, 210));
  FPenOrbitMarker  := CreatePen(PS_SOLID, 1, MakeColorRef(230, 246, 255));

  FBrushPanelBg        := CreateSolidBrush(MakeColorRef(12, 20, 32));
  FBrushLegendStops[0] := CreateSolidBrush(MakeColorRef(42, 160, 240));
  FBrushLegendStops[1] := CreateSolidBrush(MakeColorRef(56, 218, 156));
  FBrushLegendStops[2] := CreateSolidBrush(MakeColorRef(255, 194, 54));
  FBrushLegendStops[3] := CreateSolidBrush(MakeColorRef(245, 72, 72));
  FBrushSunMarker      := CreateSolidBrush(MakeColorRef(255, 224, 96));
  FBrushEclipseMarker  := CreateSolidBrush(MakeColorRef(110, 186, 255));
  FBrushWarnAccent     := CreateSolidBrush(MakeColorRef(255, 194, 48));
  FBrushCritAccent     := CreateSolidBrush(MakeColorRef(245, 64, 64));

  FFontTitle := CreateFontA(
    -11, 0, 0, 0, FW_BOLD, 0, 0, 0,
    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    CLEARTYPE_QUALITY, DEFAULT_PITCH or FF_SWISS, 'Segoe UI'
  );
  FFontSmall := CreateFontA(
    -10, 0, 0, 0, FW_NORMAL, 0, 0, 0,
    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    CLEARTYPE_QUALITY, FIXED_PITCH or FF_MODERN, 'Consolas'
  );
  FFontBanner := CreateFontA(
    -12, 0, 0, 0, FW_BOLD, 0, 0, 0,
    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    CLEARTYPE_QUALITY, FIXED_PITCH or FF_MODERN, 'Consolas'
  );

  // Persistent 1x1 32-bit DIB section for zero-allocation alpha overlays
  FillChar(BMI, SizeOf(BMI), 0);
  BMI.bmiHeader.biSize        := SizeOf(TBitmapInfoHeader);
  BMI.bmiHeader.biWidth       := 1;
  BMI.bmiHeader.biHeight      := -1;
  BMI.bmiHeader.biPlanes      := 1;
  BMI.bmiHeader.biBitCount    := 32;
  BMI.bmiHeader.biCompression := BI_RGB;

  FTintDC := CreateCompatibleDC(0);
  BitsPtr := nil;
  FTintBmp := CreateDIBSection(FTintDC, BMI, DIB_RGB_COLORS, BitsPtr, 0, 0);
  if (FTintDC <> 0) and (FTintBmp <> 0) then
  begin
    FTintOldBmp   := SelectObject(FTintDC, FTintBmp);
    FTintPixelPtr := PCardinal(BitsPtr);
  end;
end;

procedure TOverlayRenderer.DestroyGDIResources;
var
  I: Integer;
begin
  if FTintDC <> 0 then
  begin
    if FTintOldBmp <> 0 then
      SelectObject(FTintDC, FTintOldBmp);
    DeleteDC(FTintDC);
    FTintDC := 0;
  end;
  if FTintBmp <> 0 then
  begin
    DeleteObject(FTintBmp);
    FTintBmp := 0;
  end;
  FTintOldBmp   := 0;
  FTintPixelPtr := nil;

  if FPenBorderDark <> 0   then begin DeleteObject(FPenBorderDark);   FPenBorderDark := 0;   end;
  if FPenBorderLight <> 0  then begin DeleteObject(FPenBorderLight);  FPenBorderLight := 0;  end;
  if FPenFlowPowerPos <> 0 then begin DeleteObject(FPenFlowPowerPos); FPenFlowPowerPos := 0; end;
  if FPenFlowPowerNeg <> 0 then begin DeleteObject(FPenFlowPowerNeg); FPenFlowPowerNeg := 0; end;
  if FPenFlowCoolant <> 0  then begin DeleteObject(FPenFlowCoolant);  FPenFlowCoolant := 0;  end;
  if FPenFlowHot <> 0      then begin DeleteObject(FPenFlowHot);      FPenFlowHot := 0;      end;
  if FPenFlowAir <> 0      then begin DeleteObject(FPenFlowAir);      FPenFlowAir := 0;      end;
  if FPenLeakWave <> 0     then begin DeleteObject(FPenLeakWave);     FPenLeakWave := 0;     end;
  if FPenWarning <> 0      then begin DeleteObject(FPenWarning);      FPenWarning := 0;      end;
  if FPenCritical <> 0     then begin DeleteObject(FPenCritical);     FPenCritical := 0;     end;
  if FPenOrbitTrack <> 0   then begin DeleteObject(FPenOrbitTrack);   FPenOrbitTrack := 0;   end;
  if FPenOrbitSunlit <> 0  then begin DeleteObject(FPenOrbitSunlit);  FPenOrbitSunlit := 0;  end;
  if FPenOrbitEclipse <> 0 then begin DeleteObject(FPenOrbitEclipse); FPenOrbitEclipse := 0; end;
  if FPenOrbitMarker <> 0  then begin DeleteObject(FPenOrbitMarker);  FPenOrbitMarker := 0;  end;

  if FBrushPanelBg <> 0       then begin DeleteObject(FBrushPanelBg);       FBrushPanelBg := 0;       end;
  if FBrushSunMarker <> 0     then begin DeleteObject(FBrushSunMarker);     FBrushSunMarker := 0;     end;
  if FBrushEclipseMarker <> 0 then begin DeleteObject(FBrushEclipseMarker); FBrushEclipseMarker := 0; end;
  if FBrushWarnAccent <> 0    then begin DeleteObject(FBrushWarnAccent);    FBrushWarnAccent := 0;    end;
  if FBrushCritAccent <> 0    then begin DeleteObject(FBrushCritAccent);    FBrushCritAccent := 0;    end;
  for I := 0 to 3 do
    if FBrushLegendStops[I] <> 0 then
    begin
      DeleteObject(FBrushLegendStops[I]);
      FBrushLegendStops[I] := 0;
    end;

  if FFontTitle <> 0  then begin DeleteObject(FFontTitle);  FFontTitle := 0;  end;
  if FFontSmall <> 0  then begin DeleteObject(FFontSmall);  FFontSmall := 0;  end;
  if FFontBanner <> 0 then begin DeleteObject(FFontBanner); FFontBanner := 0; end;
end;

procedure TOverlayRenderer.FillAlphaRect(
  ADestDC: HDC;
  AX, AY, AW, AH: Integer;
  AR, AG, AB, AA: Byte
);
var
  PR, PG, PB: Cardinal;
  BF: TBlendFunction;
begin
  if (FTintPixelPtr = nil) or (AW <= 0) or (AH <= 0) or (AA = 0) then
    Exit;

  PR := (Cardinal(AR) * AA + 127) div 255;
  PG := (Cardinal(AG) * AA + 127) div 255;
  PB := (Cardinal(AB) * AA + 127) div 255;
  FTintPixelPtr^ := (Cardinal(AA) shl 24) or (PR shl 16) or (PG shl 8) or PB;

  BF.BlendOp             := AC_SRC_OVER;
  BF.BlendFlags          := 0;
  BF.SourceConstantAlpha := 255;
  BF.AlphaFormat         := AC_SRC_ALPHA;

  Win32AlphaBlend(ADestDC, AX, AY, AW, AH, FTintDC, 0, 0, 1, 1, BF);
end;

procedure TOverlayRenderer.StrokeBox(
  ADestDC: HDC;
  AX, AY, AW, AH: Integer;
  APen: HPEN
);
var
  OldPen, OldBrush: HGDIOBJ;
begin
  OldPen   := SelectObject(ADestDC, APen);
  OldBrush := SelectObject(ADestDC, GetStockObject(NULL_BRUSH));
  Windows.Rectangle(ADestDC, AX, AY, AX + AW, AY + AH);
  SelectObject(ADestDC, OldBrush);
  SelectObject(ADestDC, OldPen);
end;

procedure TOverlayRenderer.DrawTextShadow(
  ADestDC: HDC;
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

  OldFont := SelectObject(ADestDC, AFont);
  Windows.SetTextColor(ADestDC, MakeColorRef(6, 10, 16));
  Windows.TextOutA(ADestDC, AX + 1, AY + 1, @AText[1], Length(AText));
  Windows.SetTextColor(ADestDC, AColor);
  Windows.TextOutA(ADestDC, AX, AY, @AText[1], Length(AText));
  SelectObject(ADestDC, OldFont);
end;

procedure TOverlayRenderer.DrawTextCentered(
  ADestDC: HDC;
  ACenterX, AY: Integer;
  const AText: ShortString;
  AFont: HFONT;
  AColor: COLORREF
);
var
  OldFont: HGDIOBJ;
  Sz: TSize;
  DrawX: Integer;
begin
  if Length(AText) = 0 then
    Exit;

  OldFont := SelectObject(ADestDC, AFont);
  Sz.cx := 0;
  Sz.cy := 0;
  Windows.GetTextExtentPoint32A(ADestDC, @AText[1], Length(AText), Sz);
  DrawX := ACenterX - (Sz.cx shr 1);

  Windows.SetTextColor(ADestDC, MakeColorRef(6, 10, 16));
  Windows.TextOutA(ADestDC, DrawX + 1, AY + 1, @AText[1], Length(AText));
  Windows.SetTextColor(ADestDC, AColor);
  Windows.TextOutA(ADestDC, DrawX, AY, @AText[1], Length(AText));
  SelectObject(ADestDC, OldFont);
end;

procedure TOverlayRenderer.DrawAnimatedFlowPulse(
  ADestDC: HDC;
  AX1, AY1, AX2, AY2: Single;
  APhase01: Single;
  ADotRadius: Integer;
  APen: HPEN
);
var
  I, PX, PY: Integer;
  T, StepFrac: Single;
  OldPen, OldBrush: HGDIOBJ;
begin
  StepFrac := 1.0 / FLOW_PULSE_COUNT;
  OldPen   := SelectObject(ADestDC, APen);
  OldBrush := SelectObject(ADestDC, GetStockObject(NULL_BRUSH));

  for I := 0 to FLOW_PULSE_COUNT - 1 do
  begin
    T := Frac(APhase01 + (I * StepFrac));
    PX := Round(AX1 + (AX2 - AX1) * T);
    PY := Round(AY1 + (AY2 - AY1) * T);
    Windows.Ellipse(
      ADestDC,
      PX - ADotRadius, PY - ADotRadius,
      PX + ADotRadius, PY + ADotRadius
    );
  end;

  SelectObject(ADestDC, OldBrush);
  SelectObject(ADestDC, OldPen);
end;

procedure TOverlayRenderer.DrawPulsingRing(
  ADestDC: HDC;
  ACX, ACY, ARadius: Integer;
  APen: HPEN
);
var
  OldPen, OldBrush: HGDIOBJ;
begin
  if ARadius <= 2 then
    Exit;

  OldPen   := SelectObject(ADestDC, APen);
  OldBrush := SelectObject(ADestDC, GetStockObject(NULL_BRUSH));
  Windows.Ellipse(
    ADestDC,
    ACX - ARadius, ACY - ARadius,
    ACX + ARadius, ACY + ARadius
  );
  SelectObject(ADestDC, OldBrush);
  SelectObject(ADestDC, OldPen);
end;

procedure TOverlayRenderer.RenderPowerFlowOverlay(
  ADestDC: HDC;
  const ASnap: TSimSnapshot;
  ACamera: TCamera2D;
  AAnimTimeSec: Single
);
var
  I, IdxA, IdxB, Rad: Integer;
  AX, AY, BX, BY, Phase: Single;
  NetA, NetB: Double;
  FlowPen: HPEN;
begin
  if (not FShowConduitFlows) or (ACamera.Zoom < MIN_FLOW_ZOOM) then
    Exit;

  Rad   := Max(2, Round(3.0 * ACamera.Zoom));
  Phase := Frac(AAnimTimeSec * 0.75);

  for I := 0 to ASnap.BulkheadCount - 1 do
  begin
    IdxA := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[I].ModuleAUID);
    IdxB := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[I].ModuleBUID);
    if (IdxA < 0) or (IdxB < 0) then
      Continue;

    if (not ASnap.Modules[IdxA].PowerEnabled) and (not ASnap.Modules[IdxB].PowerEnabled) then
      Continue;

    ACamera.WorldToScreenXY(
      ASnap.Modules[IdxA].GridX * WORLD_TILE_SIZE,
      ASnap.Modules[IdxA].GridY * WORLD_TILE_SIZE,
      AX, AY
    );
    ACamera.WorldToScreenXY(
      ASnap.Modules[IdxB].GridX * WORLD_TILE_SIZE,
      ASnap.Modules[IdxB].GridY * WORLD_TILE_SIZE,
      BX, BY
    );

    NetA := ASnap.Modules[IdxA].CurrentPowerGenKw - ASnap.Modules[IdxA].CurrentPowerDrawKw;
    NetB := ASnap.Modules[IdxB].CurrentPowerGenKw - ASnap.Modules[IdxB].CurrentPowerDrawKw;

    if (NetA > 0.0) or (NetB > 0.0) then
      FlowPen := FPenFlowPowerPos
    else
      FlowPen := FPenFlowPowerNeg;

    // Direct current flow from higher net-supply node to net-consumer node
    if NetA >= NetB then
      DrawAnimatedFlowPulse(ADestDC, AX, AY, BX, BY, Phase, Rad, FlowPen)
    else
      DrawAnimatedFlowPulse(ADestDC, BX, BY, AX, AY, Phase, Rad, FlowPen);
  end;
end;

procedure TOverlayRenderer.RenderThermalFlowOverlay(
  ADestDC: HDC;
  const ASnap: TSimSnapshot;
  ACamera: TCamera2D;
  AAnimTimeSec: Single
);
var
  I, IdxA, IdxB, Rad: Integer;
  AX, AY, BX, BY, Phase: Single;
  TempA, TempB: Double;
  FlowPen: HPEN;
begin
  if (not FShowConduitFlows) or (ACamera.Zoom < MIN_FLOW_ZOOM) then
    Exit;

  Rad   := Max(2, Round(3.0 * ACamera.Zoom));
  Phase := Frac(AAnimTimeSec * 0.55);

  for I := 0 to ASnap.BulkheadCount - 1 do
  begin
    IdxA := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[I].ModuleAUID);
    IdxB := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[I].ModuleBUID);
    if (IdxA < 0) or (IdxB < 0) then
      Continue;

    TempA := ASnap.Modules[IdxA].TemperatureC;
    TempB := ASnap.Modules[IdxB].TemperatureC;
    if Abs(TempA - TempB) < 0.4 then
      Continue;

    ACamera.WorldToScreenXY(
      ASnap.Modules[IdxA].GridX * WORLD_TILE_SIZE,
      ASnap.Modules[IdxA].GridY * WORLD_TILE_SIZE,
      AX, AY
    );
    ACamera.WorldToScreenXY(
      ASnap.Modules[IdxB].GridX * WORLD_TILE_SIZE,
      ASnap.Modules[IdxB].GridY * WORLD_TILE_SIZE,
      BX, BY
    );

    if Max(TempA, TempB) > DEF_CABIN_TEMP_MAX_C then
      FlowPen := FPenFlowHot
    else
      FlowPen := FPenFlowCoolant;

    // Heat flows down thermal gradient from hotter module toward cooler radiator sink
    if TempA >= TempB then
      DrawAnimatedFlowPulse(ADestDC, AX, AY, BX, BY, Phase, Rad, FlowPen)
    else
      DrawAnimatedFlowPulse(ADestDC, BX, BY, AX, AY, Phase, Rad, FlowPen);
  end;
end;

procedure TOverlayRenderer.RenderPressureFlowOverlay(
  ADestDC: HDC;
  const ASnap: TSimSnapshot;
  ACamera: TCamera2D;
  AAnimTimeSec: Single
);
var
  I, IdxA, IdxB, Rad: Integer;
  AX, AY, BX, BY, Phase: Single;
  PresA, PresB: Double;
begin
  if (not FShowConduitFlows) or (ACamera.Zoom < MIN_FLOW_ZOOM) then
    Exit;

  Rad   := Max(2, Round(3.0 * ACamera.Zoom));
  Phase := Frac(AAnimTimeSec * 0.85);

  for I := 0 to ASnap.BulkheadCount - 1 do
  begin
    // Atmosphere only equalizes across OPEN bulkheads
    if not ASnap.Bulkheads[I].IsOpen then
      Continue;

    IdxA := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[I].ModuleAUID);
    IdxB := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[I].ModuleBUID);
    if (IdxA < 0) or (IdxB < 0) then
      Continue;

    PresA := ASnap.Modules[IdxA].PressureKpa;
    PresB := ASnap.Modules[IdxB].PressureKpa;
    if Abs(PresA - PresB) < 0.25 then
      Continue;

    ACamera.WorldToScreenXY(
      ASnap.Modules[IdxA].GridX * WORLD_TILE_SIZE,
      ASnap.Modules[IdxA].GridY * WORLD_TILE_SIZE,
      AX, AY
    );
    ACamera.WorldToScreenXY(
      ASnap.Modules[IdxB].GridX * WORLD_TILE_SIZE,
      ASnap.Modules[IdxB].GridY * WORLD_TILE_SIZE,
      BX, BY
    );

    // Airflow moves from higher pressure module to lower pressure (leaking) module
    if PresA >= PresB then
      DrawAnimatedFlowPulse(ADestDC, AX, AY, BX, BY, Phase, Rad, FPenFlowAir)
    else
      DrawAnimatedFlowPulse(ADestDC, BX, BY, AX, AY, Phase, Rad, FPenFlowAir);
  end;
end;

procedure TOverlayRenderer.RenderActiveLeakPulses(
  ADestDC: HDC;
  const ASnap: TSimSnapshot;
  ACamera: TCamera2D;
  AAnimTimeSec: Single
);
var
  I, CX, CY, R1, R2: Integer;
  SX, SY, BaseR, Wave1, Wave2: Single;
begin
  BaseR := (WORLD_TILE_SIZE * 0.45) * ACamera.Zoom;
  Wave1 := Frac(AAnimTimeSec * 1.15);
  Wave2 := Frac(AAnimTimeSec * 1.15 + 0.50);

  for I := 0 to ASnap.ModuleCount - 1 do
  begin
    if not (ASnap.Modules[I].HasLeak and ASnap.Modules[I].LeakDetected) then
      Continue;

    ACamera.WorldToScreenXY(
      ASnap.Modules[I].GridX * WORLD_TILE_SIZE,
      ASnap.Modules[I].GridY * WORLD_TILE_SIZE,
      SX, SY
    );
    CX := Round(SX);
    CY := Round(SY);

    R1 := Round(BaseR * (0.55 + 0.85 * Wave1));
    R2 := Round(BaseR * (0.55 + 0.85 * Wave2));
    DrawPulsingRing(ADestDC, CX, CY, R1, FPenLeakWave);
    DrawPulsingRing(ADestDC, CX, CY, R2, FPenWarning);
  end;
end;

procedure TOverlayRenderer.RenderWorldOverlay(
  ADestDC: HDC;
  const ASnap: TSimSnapshot;
  ACamera: TCamera2D;
  AMode: TOverlayMode;
  AAnimTimeSec: Single
);
begin
  if (ADestDC = 0) or (ACamera = nil) then
    Exit;

  case AMode of
    omPower:    RenderPowerFlowOverlay(ADestDC, ASnap, ACamera, AAnimTimeSec);
    omThermal:  RenderThermalFlowOverlay(ADestDC, ASnap, ACamera, AAnimTimeSec);
    omPressure: RenderPressureFlowOverlay(ADestDC, ASnap, ACamera, AAnimTimeSec);
  end;

  // Always show expanding breach rings on detected cabin leaks for immediate visibility
  RenderActiveLeakPulses(ADestDC, ASnap, ACamera, AAnimTimeSec);
end;

procedure TOverlayRenderer.RenderLegend(
  ADestDC: HDC;
  AWidth, AHeight: Integer;
  AMode: TOverlayMode
);
var
  X, Y, BarX, BarY, SegW, I: Integer;
  TitleStr, MinLbl, MidLbl, MaxLbl: ShortString;
  SegRect: TRect;
begin
  if (not FShowLegend) or (AMode = omSchematic) or (AWidth < LEGEND_WIDTH + 24) or (AHeight < LEGEND_HEIGHT + 24) then
    Exit;

  case AMode of
    omThermal:
      begin
        TitleStr := 'THERMAL OVERLAY (C)';
        MinLbl   := '5C';
        MidLbl   := '22C';
        MaxLbl   := '45C+';
      end;
    omPower:
      begin
        TitleStr := 'POWER BUS OVERLAY';
        MinLbl   := 'LOAD';
        MidLbl   := 'GEN';
        MaxLbl   := 'HEAVY';
      end;
    omPressure:
      begin
        TitleStr := 'PRESSURE OVERLAY (kPa)';
        MinLbl   := 'VAC';
        MidLbl   := '101kPa';
        MaxLbl   := 'BREACH';
      end;
  else
    Exit;
  end;

  X := 14;
  Y := AHeight - LEGEND_HEIGHT - 14;

  // Translucent dark HUD panel
  FillAlphaRect(ADestDC, X, Y, LEGEND_WIDTH, LEGEND_HEIGHT, 10, 18, 30, 210);
  StrokeBox(ADestDC, X, Y, LEGEND_WIDTH, LEGEND_HEIGHT, FPenBorderDark);

  Windows.SetBkMode(ADestDC, TRANSPARENT);
  DrawTextShadow(ADestDC, X + 10, Y + 6, TitleStr, FFontTitle, MakeColorRef(196, 224, 248));

  BarX := X + 10;
  BarY := Y + 24;
  SegW := (LEGEND_WIDTH - 20) div 4;

  for I := 0 to 3 do
  begin
    SegRect := MakeRect(BarX + I * SegW, BarY, BarX + (I + 1) * SegW - 1, BarY + 9);
    Windows.FillRect(ADestDC, SegRect, FBrushLegendStops[I]);
  end;

  DrawTextShadow(ADestDC, BarX, Y + 37, MinLbl, FFontSmall, MakeColorRef(156, 184, 212));
  DrawTextCentered(ADestDC, X + (LEGEND_WIDTH shr 1), Y + 37, MidLbl, FFontSmall, MakeColorRef(186, 216, 240));
  DrawTextShadow(ADestDC, X + LEGEND_WIDTH - 46, Y + 37, MaxLbl, FFontSmall, MakeColorRef(255, 168, 152));
end;

procedure TOverlayRenderer.RenderOrbitDial(
  ADestDC: HDC;
  AWidth, AHeight: Integer;
  const ASnap: TSimSnapshot
);
var
  PanelX, PanelY, PanelW, PanelH: Integer;
  CX, CY, Rad, MX, MY: Integer;
  AngRad: Single;
  OldPen, OldBrush: HGDIOBJ;
  PhaseStr, TimeStr, LineStr: ShortString;
  PhaseCol: COLORREF;
begin
  if (not FShowOrbitDial) or (AWidth < 180) or (AHeight < 120) then
    Exit;

  PanelW := 132;
  PanelH := 76;
  PanelX := AWidth - PanelW - 14;
  PanelY := 14;

  FillAlphaRect(ADestDC, PanelX, PanelY, PanelW, PanelH, 10, 18, 30, 205);
  StrokeBox(ADestDC, PanelX, PanelY, PanelW, PanelH, FPenBorderDark);

  CX  := PanelX + 34;
  CY  := PanelY + 38;
  Rad := 22;

  OldPen   := SelectObject(ADestDC, FPenOrbitTrack);
  OldBrush := SelectObject(ADestDC, GetStockObject(NULL_BRUSH));
  // Full circular orbital track
  Windows.Ellipse(ADestDC, CX - Rad, CY - Rad, CX + Rad, CY + Rad);

  // Inner Earth body disc
  SelectObject(ADestDC, FPenBorderLight);
  SelectObject(ADestDC, FBrushPanelBg);
  Windows.Ellipse(ADestDC, CX - 10, CY - 10, CX + 10, CY + 10);

  // Highlight active orbital half-arc (Sunlit amber vs Eclipse cobalt)
  if ASnap.OrbitPhase = opSunlit then
  begin
    SelectObject(ADestDC, FPenOrbitSunlit);
    SelectObject(ADestDC, FBrushSunMarker);
    PhaseStr := 'SUNLIT';
    PhaseCol := MakeColorRef(255, 214, 88);
  end
  else
  begin
    SelectObject(ADestDC, FPenOrbitEclipse);
    SelectObject(ADestDC, FBrushEclipseMarker);
    PhaseStr := 'ECLIPSE';
    PhaseCol := MakeColorRef(118, 192, 255);
  end;

  // Station orbital position marker along 360-degree ring
  AngRad := Single((ASnap.OrbitAngleDeg - 90.0) * DEG_TO_RAD);
  MX := CX + Round(Cos(AngRad) * Rad);
  MY := CY + Round(Sin(AngRad) * Rad);

  SelectObject(ADestDC, FPenOrbitMarker);
  Windows.Ellipse(ADestDC, MX - 4, MY - 4, MX + 4, MY + 4);

  SelectObject(ADestDC, OldBrush);
  SelectObject(ADestDC, OldPen);

  // Phase label and remaining phase countdown
  Windows.SetBkMode(ADestDC, TRANSPARENT);
  DrawTextShadow(ADestDC, PanelX + 66, PanelY + 14, PhaseStr, FFontTitle, PhaseCol);

  FormatMMSS(ASnap.PhaseRemainingSec, TimeStr);
  LineStr := 'T-' + TimeStr;
  DrawTextShadow(ADestDC, PanelX + 66, PanelY + 31, LineStr, FFontSmall, MakeColorRef(206, 228, 248));

  LineStr := 'ALT ';
  AppendInt2(LineStr, Round(ASnap.AltitudeKm));
  LineStr := LineStr + 'km';
  DrawTextShadow(ADestDC, PanelX + 66, PanelY + 47, LineStr, FFontSmall, MakeColorRef(154, 186, 216));
end;

procedure TOverlayRenderer.RenderCrisisBanners(
  ADestDC: HDC;
  AWidth, AHeight: Integer;
  const ASnap: TSimSnapshot;
  AAnimTimeSec: Single
);
var
  I, BannerX, BannerY, DrawCount: Integer;
  Evt: TActiveEventRec;
  BannerText, TimeStr: ShortString;
  IsCrit, FlashOn: Boolean;
  BorderPen: HPEN;
  AccentBrush: HBRUSH;
  TextCol: COLORREF;
  AccentRect: TRect;
begin
  if (not FShowCrisisBanners) or (ASnap.ActiveEventCount <= 0) or (AWidth < BANNER_WIDTH + 32) then
    Exit;

  FlashOn   := (Frac(AAnimTimeSec * 2.0) < 0.65);
  BannerX   := (AWidth - BANNER_WIDTH) shr 1;
  BannerY   := 14;
  DrawCount := 0;

  Windows.SetBkMode(ADestDC, TRANSPARENT);

  for I := 0 to ASnap.ActiveEventCount - 1 do
  begin
    Evt := ASnap.ActiveEvents[I];
    if not Evt.IsActive then
      Continue;

    IsCrit := False;
    BannerText := '';

    case Evt.EventType of
      etSolarStorm:
        begin
          if Evt.LeadTimeRemSec > 0.0 then
          begin
            FormatMMSS(Evt.LeadTimeRemSec, TimeStr);
            BannerText := 'SOLAR STORM INBOUND  T-' + TimeStr;
          end
          else
          begin
            IsCrit := True;
            FormatMMSS(Evt.DurationRemSec, TimeStr);
            BannerText := 'SOLAR RADIATION STORM ACTIVE  ' + TimeStr;
          end;
        end;

      etSpaceDebris:
        begin
          IsCrit := True;
          FormatMMSS(Evt.LeadTimeRemSec, TimeStr);
          BannerText := 'DEBRIS CONJUNCTION  T-' + TimeStr + ' (';
          AppendInt2(BannerText, Round(Evt.CollisionRiskPct));
          BannerText := BannerText + '% RISK)';
        end;

      etCargoDelay:
        begin
          BannerText := 'CARGO LAUNCH WEATHER HOLD - ACTION REQ';
        end;
    else
      Continue;
    end;

    if IsCrit then
    begin
      if FlashOn then
        FillAlphaRect(ADestDC, BannerX, BannerY, BANNER_WIDTH, BANNER_HEIGHT, 92, 16, 22, 225)
      else
        FillAlphaRect(ADestDC, BannerX, BannerY, BANNER_WIDTH, BANNER_HEIGHT, 62, 14, 20, 215);
      BorderPen   := FPenCritical;
      AccentBrush := FBrushCritAccent;
      TextCol     := MakeColorRef(255, 226, 226);
    end
    else
    begin
      FillAlphaRect(ADestDC, BannerX, BannerY, BANNER_WIDTH, BANNER_HEIGHT, 68, 48, 12, 215);
      BorderPen   := FPenWarning;
      AccentBrush := FBrushWarnAccent;
      TextCol     := MakeColorRef(255, 234, 158);
    end;

    StrokeBox(ADestDC, BannerX, BannerY, BANNER_WIDTH, BANNER_HEIGHT, BorderPen);
    AccentRect := MakeRect(BannerX + 1, BannerY + 1, BannerX + 6, BannerY + BANNER_HEIGHT - 1);
    Windows.FillRect(ADestDC, AccentRect, AccentBrush);

    DrawTextCentered(
      ADestDC,
      BannerX + (BANNER_WIDTH shr 1) + 2,
      BannerY + 6,
      BannerText,
      FFontBanner,
      TextCol
    );

    Inc(BannerY, BANNER_HEIGHT + 6);
    Inc(DrawCount);
    if DrawCount >= 3 then
      Break;
  end;
end;

procedure TOverlayRenderer.RenderOverlays(
  ADestDC: HDC;
  AWidth, AHeight: Integer;
  const ASnap: TSimSnapshot;
  ACamera: TCamera2D;
  AMode: TOverlayMode;
  AAnimTimeSec: Single
);
begin
  if (ADestDC = 0) or (AWidth <= 0) or (AHeight <= 0) then
    Exit;

  RenderWorldOverlay(ADestDC, ASnap, ACamera, AMode, AAnimTimeSec);
  RenderLegend(ADestDC, AWidth, AHeight, AMode);
  RenderOrbitDial(ADestDC, AWidth, AHeight, ASnap);
  RenderCrisisBanners(ADestDC, AWidth, AHeight, ASnap, AAnimTimeSec);
end;

end.
