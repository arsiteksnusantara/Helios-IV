unit uStationRenderer;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  Classes,
  SysUtils,
  Math,
  Graphics,
  uConstants,
  uTypes,
  uSimSnapshot,
  uCamera2D,
  uAssetSprites,
  uLayerCache;

type
  { TStationRenderer
    High-performance 60 FPS Win32 orthographic schematic renderer for HELIOS-IV.
    Composes dirty-tracked static layers (TLayerCache), premultiplied alpha
    sprites (TAssetSprites), vertical solar/radiator wings, blueprint corner
    selection brackets ("TERPILIH"), floating module/alert callout pills, and
    zero-allocation 1x1 DIB overlay heatmaps. }
  TStationRenderer = class
  private
    FCamera: TCamera2D;
    FSprites: TAssetSprites;
    FLayerCache: TLayerCache;
    FOwnsCamera: Boolean;
    FOwnsSprites: Boolean;

    // Display & interaction state
    FOverlayMode: TOverlayMode;
    FShowGrid: Boolean;
    FShowModuleLabels: Boolean;
    FSelectedModuleUID: Integer;
    FHoveredModuleUID: Integer;
    FSelectedBulkheadID: Integer;
    FHoveredBulkheadID: Integer;

    // Build / module installation ghost preview state
    FPlacementActive: Boolean;
    FPlacementModType: TModuleType;
    FPlacementGridX: Integer;
    FPlacementGridY: Integer;
    FPlacementValid: Boolean;

    // Animation & deterministic telemetry-noise state
    FAnimTimeSec: Single;
    FNoiseSeed: Cardinal;

    // Pre-allocated Win32 GDI handles (zero per-frame creation/destruction)
    FPenSelect: HPEN;
    FPenHover: HPEN;
    FPenWarning: HPEN;
    FPenCritical: HPEN;
    FPenBuildValid: HPEN;
    FPenBuildInvalid: HPEN;
    FPenNoise: HPEN;
    FPenBarBorder: HPEN;

    FBrushBarBg: HBRUSH;
    FBrushBarGreen: HBRUSH;
    FBrushBarAmber: HBRUSH;
    FBrushBarRed: HBRUSH;
    FBrushBarCyan: HBRUSH;

    FFontLabel: HFONT;
    FFontMetric: HFONT;

    // 1x1 32-bit DIB section for hardware-accelerated translucent overlay rects
    FTintDC: HDC;
    FTintBmp: HBITMAP;
    FTintOldBmp: HGDIOBJ;
    FTintPixelPtr: PCardinal;

    procedure CreateGDIResources;
    procedure DestroyGDIResources;

    procedure FillAlphaRect(
      ADestDC: HDC;
      AX, AY, AW, AH: Integer;
      AR, AG, AB, AA: Byte
    ); inline;
    procedure StrokeRectGDI(
      ADestDC: HDC;
      const ARect: TRect;
      APen: HPEN
    ); inline;
    procedure DrawCornerBrackets(
      ADestDC: HDC;
      const ARect: TRect;
      ACornerLen: Integer;
      APen: HPEN
    );
    procedure DrawCalloutPill(
      ADestDC: HDC;
      ACenterX, ATopY: Integer;
      const AText: ShortString;
      AR, AG, AB, AA: Byte;
      ABorderPen: HPEN;
      ATextColor: COLORREF
    );
    procedure DrawMiniBar(
      ADestDC: HDC;
      AX, AY, AW, AH: Integer;
      AFrac: Single;
      AFillBrush: HBRUSH
    ); inline;
    procedure DrawCenteredText(
      ADestDC: HDC;
      ACenterX, AY: Integer;
      const AText: ShortString;
      AFont: HFONT;
      AColor: COLORREF
    ); inline;

    procedure ComputeOverlayTint(
      const AMod: TModuleStateRec;
      out AR, AG, AB, AA: Byte
    );
    procedure FormatOverlayMetric(
      const AMod: TModuleStateRec;
      out AText: ShortString;
      out AColor: COLORREF
    );

    procedure RenderPlacementGhost(ADestDC: HDC);
    procedure RenderAppendages(ADestDC: HDC; const ASnap: TSimSnapshot);
    procedure RenderModules(ADestDC: HDC; const ASnap: TSimSnapshot);
    procedure RenderBulkheads(ADestDC: HDC; const ASnap: TSimSnapshot);
    procedure RenderCrew(ADestDC: HDC; const ASnap: TSimSnapshot);
    procedure RenderTelemetryNoise(ADestDC: HDC; AWidth, AHeight: Integer);

    function GetModuleScreenRect(const AMod: TModuleStateRec): TRect; inline;
    function GetBulkheadScreenCenter(
      const ASnap: TSimSnapshot;
      AIndex: Integer;
      out ASX, ASY: Single
    ): Boolean; inline;
  public
    constructor Create(
      ACamera: TCamera2D = nil;
      ASprites: TAssetSprites = nil
    );
    destructor Destroy; override;

    procedure Initialize(const ASpritesDir: string = '');
    procedure ApplySettings(const ASettings: TAppSettings);
    function UpdateAnimation(ADtSec: Single): Boolean;

    procedure RenderFrame(
      ATargetDC: HDC;
      AWidth, AHeight: Integer;
      const ASnap: TSimSnapshot
    );

    procedure InvalidateCache; inline;

    procedure SetPlacementPreview(
      AActive: Boolean;
      AModType: TModuleType;
      AGridX, AGridY: Integer;
      AValid: Boolean
    ); inline;

    procedure FocusOnStation(const ASnap: TSimSnapshot; AImmediate: Boolean = False);
    procedure FocusOnModule(
      const ASnap: TSimSnapshot;
      AModuleUID: Integer;
      AImmediate: Boolean = False
    );

    function HitTestBulkhead(
      const ASnap: TSimSnapshot;
      AScreenX, AScreenY: Single
    ): Integer;
    function HitTestModule(
      const ASnap: TSimSnapshot;
      AScreenX, AScreenY: Single
    ): Integer;
    function HitTestCrew(
      const ASnap: TSimSnapshot;
      AScreenX, AScreenY: Single
    ): Integer;
    procedure ScreenToGridCell(
      AScreenX, AScreenY: Single;
      out AGridX, AGridY: Integer
    ); inline;

    property Camera: TCamera2D read FCamera;
    property Sprites: TAssetSprites read FSprites;
    property LayerCache: TLayerCache read FLayerCache;
    property OverlayMode: TOverlayMode read FOverlayMode write FOverlayMode;
    property ShowGrid: Boolean read FShowGrid write FShowGrid;
    property ShowModuleLabels: Boolean read FShowModuleLabels write FShowModuleLabels;
    property SelectedModuleUID: Integer read FSelectedModuleUID write FSelectedModuleUID;
    property HoveredModuleUID: Integer read FHoveredModuleUID write FHoveredModuleUID;
    property SelectedBulkheadID: Integer read FSelectedBulkheadID write FSelectedBulkheadID;
    property HoveredBulkheadID: Integer read FHoveredBulkheadID write FHoveredBulkheadID;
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
  CLEARTYPE_QUALITY     = 5;
  DEG_TO_RAD            = Pi / 180.0;
  MODULE_DRAW_RATIO     = 0.90;
  BULKHEAD_HIT_RADIUS   = 14.0;
  CREW_HIT_RADIUS       = 12.0;
  LABEL_MIN_ZOOM        = 0.50;
  DETAIL_BAR_MIN_ZOOM   = 0.60;
  NOISE_BAND_COUNT      = 14;

  BADGE_SELECTED: ShortString  = 'TERPILIH';
  BADGE_TEMP_WARN: ShortString = '! PERINGATAN SUHU';
  BADGE_WARN: ShortString      = '! PERINGATAN';
  BADGE_CRIT: ShortString      = '! KRITIS';

function MakeColorRef(AR, AG, AB: Byte): COLORREF; inline;
begin
  Result := COLORREF(AR) or (COLORREF(AG) shl 8) or (COLORREF(AB) shl 16);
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

function ClampByte(AV: Integer): Byte; inline;
begin
  if AV < 0 then
    Result := 0
  else if AV > 255 then
    Result := 255
  else
    Result := Byte(AV);
end;

function NextNoiseRand(var AState: Cardinal): Cardinal; inline;
begin
  AState := AState xor (AState shl 13);
  AState := AState xor (AState shr 17);
  AState := AState xor (AState shl 5);
  Result := AState;
end;

procedure AppendFixed1(
  var S: ShortString;
  AValue: Double;
  AShowPlus: Boolean;
  const ASuffix: ShortString
);
var
  Scaled, IntPart, FracPart, Tmp, DigCount: Integer;
  Buf: array[0..11] of AnsiChar;
  Neg: Boolean;
  I: Integer;
begin
  Neg := AValue < 0.0;
  Scaled := Round(Abs(AValue) * 10.0);
  IntPart := Scaled div 10;
  FracPart := Scaled mod 10;

  S := '';
  if Neg then
    S := '-'
  else if AShowPlus and (Scaled > 0) then
    S := '+';

  if IntPart = 0 then
    S := S + '0'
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
      S := S + Buf[I];
  end;

  S := S + '.' + AnsiChar(Ord('0') + FracPart) + ASuffix;
end;

procedure AppendIntStr(var S: ShortString; AValue: Integer; const ASuffix: ShortString);
var
  Tmp, DigCount, I: Integer;
  Buf: array[0..11] of AnsiChar;
begin
  S := '';
  if AValue < 0 then
  begin
    S := '-';
    AValue := -AValue;
  end;

  if AValue = 0 then
    S := S + '0'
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
      S := S + Buf[I];
  end;

  S := S + ASuffix;
end;

{ TStationRenderer }

constructor TStationRenderer.Create(
  ACamera: TCamera2D;
  ASprites: TAssetSprites
);
begin
  inherited Create;

  if ACamera <> nil then
  begin
    FCamera := ACamera;
    FOwnsCamera := False;
  end
  else
  begin
    FCamera := TCamera2D.Create;
    FOwnsCamera := True;
  end;

  if ASprites <> nil then
  begin
    FSprites := ASprites;
    FOwnsSprites := False;
  end
  else
  begin
    FSprites := TAssetSprites.Create;
    FOwnsSprites := True;
  end;

  FLayerCache := TLayerCache.Create;

  FOverlayMode        := omSchematic;
  FShowGrid           := True;
  FShowModuleLabels   := True;
  FSelectedModuleUID  := 0;
  FHoveredModuleUID   := 0;
  FSelectedBulkheadID := 0;
  FHoveredBulkheadID  := 0;

  FPlacementActive  := False;
  FPlacementModType := mtSolar;
  FPlacementGridX   := 0;
  FPlacementGridY   := 0;
  FPlacementValid   := False;

  FAnimTimeSec := 0.0;
  FNoiseSeed   := $52414434;

  FPenSelect       := 0;
  FPenHover        := 0;
  FPenWarning      := 0;
  FPenCritical     := 0;
  FPenBuildValid   := 0;
  FPenBuildInvalid := 0;
  FPenNoise        := 0;
  FPenBarBorder    := 0;

  FBrushBarBg    := 0;
  FBrushBarGreen := 0;
  FBrushBarAmber := 0;
  FBrushBarRed   := 0;
  FBrushBarCyan  := 0;

  FFontLabel  := 0;
  FFontMetric := 0;

  FTintDC       := 0;
  FTintBmp      := 0;
  FTintOldBmp   := 0;
  FTintPixelPtr := nil;

  CreateGDIResources;
end;

destructor TStationRenderer.Destroy;
begin
  DestroyGDIResources;
  FLayerCache.Free;
  if FOwnsSprites then
    FSprites.Free;
  if FOwnsCamera then
    FCamera.Free;
  inherited Destroy;
end;

procedure TStationRenderer.CreateGDIResources;
var
  BMI: TBitmapInfo;
  BitsPtr: Pointer;
begin
  FPenSelect       := CreatePen(PS_SOLID, 2, MakeColorRef(0, 224, 255));
  FPenHover        := CreatePen(PS_SOLID, 1, MakeColorRef(155, 205, 240));
  FPenWarning      := CreatePen(PS_SOLID, 2, MakeColorRef(255, 168, 52));
  FPenCritical     := CreatePen(PS_SOLID, 2, MakeColorRef(255, 68, 68));
  FPenBuildValid   := CreatePen(PS_SOLID, 2, MakeColorRef(64, 232, 148));
  FPenBuildInvalid := CreatePen(PS_SOLID, 2, MakeColorRef(255, 76, 76));
  FPenNoise        := CreatePen(PS_SOLID, 1, MakeColorRef(170, 230, 255));
  FPenBarBorder    := CreatePen(PS_SOLID, 1, MakeColorRef(64, 96, 128));

  FBrushBarBg    := CreateSolidBrush(MakeColorRef(16, 24, 36));
  FBrushBarGreen := CreateSolidBrush(MakeColorRef(62, 218, 134));
  FBrushBarAmber := CreateSolidBrush(MakeColorRef(255, 194, 52));
  FBrushBarRed   := CreateSolidBrush(MakeColorRef(245, 72, 72));
  FBrushBarCyan  := CreateSolidBrush(MakeColorRef(72, 206, 250));

  FFontLabel := CreateFontA(
    -11, 0, 0, 0, FW_BOLD, 0, 0, 0,
    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    CLEARTYPE_QUALITY, DEFAULT_PITCH or FF_SWISS, 'Segoe UI'
  );
  FFontMetric := CreateFontA(
    -11, 0, 0, 0, FW_SEMIBOLD, 0, 0, 0,
    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    CLEARTYPE_QUALITY, FIXED_PITCH or FF_MODERN, 'Consolas'
  );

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

procedure TStationRenderer.DestroyGDIResources;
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

  if FPenSelect <> 0       then begin DeleteObject(FPenSelect);       FPenSelect := 0;       end;
  if FPenHover <> 0        then begin DeleteObject(FPenHover);        FPenHover := 0;        end;
  if FPenWarning <> 0      then begin DeleteObject(FPenWarning);      FPenWarning := 0;      end;
  if FPenCritical <> 0     then begin DeleteObject(FPenCritical);     FPenCritical := 0;     end;
  if FPenBuildValid <> 0   then begin DeleteObject(FPenBuildValid);   FPenBuildValid := 0;   end;
  if FPenBuildInvalid <> 0 then begin DeleteObject(FPenBuildInvalid); FPenBuildInvalid := 0; end;
  if FPenNoise <> 0        then begin DeleteObject(FPenNoise);        FPenNoise := 0;        end;
  if FPenBarBorder <> 0    then begin DeleteObject(FPenBarBorder);    FPenBarBorder := 0;    end;

  if FBrushBarBg <> 0    then begin DeleteObject(FBrushBarBg);    FBrushBarBg := 0;    end;
  if FBrushBarGreen <> 0 then begin DeleteObject(FBrushBarGreen); FBrushBarGreen := 0; end;
  if FBrushBarAmber <> 0 then begin DeleteObject(FBrushBarAmber); FBrushBarAmber := 0; end;
  if FBrushBarRed <> 0   then begin DeleteObject(FBrushBarRed);   FBrushBarRed := 0;   end;
  if FBrushBarCyan <> 0  then begin DeleteObject(FBrushBarCyan);  FBrushBarCyan := 0;  end;

  if FFontLabel <> 0  then begin DeleteObject(FFontLabel);  FFontLabel := 0;  end;
  if FFontMetric <> 0 then begin DeleteObject(FFontMetric); FFontMetric := 0; end;
end;

procedure TStationRenderer.Initialize(const ASpritesDir: string);
begin
  if not FSprites.IsInitialized then
    FSprites.Initialize(ASpritesDir);
end;

procedure TStationRenderer.ApplySettings(const ASettings: TAppSettings);
begin
  FShowGrid         := ASettings.ShowGrid;
  FShowModuleLabels := ASettings.ShowModuleLabels;
  FOverlayMode      := ASettings.DefaultOverlayMode;
  FCamera.ApplySettings(ASettings);
  FLayerCache.InvalidateAll;
end;

function TStationRenderer.UpdateAnimation(ADtSec: Single): Boolean;
begin
  if ADtSec > 0.0 then
  begin
    FAnimTimeSec := FAnimTimeSec + ADtSec;
    if FAnimTimeSec > 3600.0 then
      FAnimTimeSec := FAnimTimeSec - 3600.0;
  end;
  Result := FCamera.Update(ADtSec);
end;

procedure TStationRenderer.InvalidateCache;
begin
  FLayerCache.InvalidateAll;
end;

procedure TStationRenderer.SetPlacementPreview(
  AActive: Boolean;
  AModType: TModuleType;
  AGridX, AGridY: Integer;
  AValid: Boolean
);
begin
  FPlacementActive  := AActive;
  FPlacementModType := AModType;
  FPlacementGridX   := AGridX;
  FPlacementGridY   := AGridY;
  FPlacementValid   := AValid;
end;

procedure TStationRenderer.FillAlphaRect(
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

procedure TStationRenderer.StrokeRectGDI(
  ADestDC: HDC;
  const ARect: TRect;
  APen: HPEN
);
var
  OldPen: HGDIOBJ;
  OldBrush: HGDIOBJ;
begin
  OldPen   := SelectObject(ADestDC, APen);
  OldBrush := SelectObject(ADestDC, GetStockObject(NULL_BRUSH));
  Windows.Rectangle(ADestDC, ARect.Left, ARect.Top, ARect.Right, ARect.Bottom);
  SelectObject(ADestDC, OldBrush);
  SelectObject(ADestDC, OldPen);
end;

procedure TStationRenderer.DrawCornerBrackets(
  ADestDC: HDC;
  const ARect: TRect;
  ACornerLen: Integer;
  APen: HPEN
);
var
  OldPen: HGDIOBJ;
  L, T, R, B, C: Integer;
begin
  L := ARect.Left;
  T := ARect.Top;
  R := ARect.Right;
  B := ARect.Bottom;
  C := Min(ACornerLen, Min((R - L) div 3, (B - T) div 3));
  if C < 4 then
    C := 4;

  OldPen := SelectObject(ADestDC, APen);
  try
    // Top-Left
    Windows.MoveToEx(ADestDC, L, T + C, nil);
    Windows.LineTo(ADestDC, L, T);
    Windows.LineTo(ADestDC, L + C, T);

    // Top-Right
    Windows.MoveToEx(ADestDC, R - C, T, nil);
    Windows.LineTo(ADestDC, R, T);
    Windows.LineTo(ADestDC, R, T + C);

    // Bottom-Left
    Windows.MoveToEx(ADestDC, L, B - C, nil);
    Windows.LineTo(ADestDC, L, B);
    Windows.LineTo(ADestDC, L + C, B);

    // Bottom-Right
    Windows.MoveToEx(ADestDC, R - C, B, nil);
    Windows.LineTo(ADestDC, R, B);
    Windows.LineTo(ADestDC, R, B - C);
  finally
    SelectObject(ADestDC, OldPen);
  end;
end;

procedure TStationRenderer.DrawCalloutPill(
  ADestDC: HDC;
  ACenterX, ATopY: Integer;
  const AText: ShortString;
  AR, AG, AB, AA: Byte;
  ABorderPen: HPEN;
  ATextColor: COLORREF
);
var
  OldFont: HGDIOBJ;
  Sz: TSize;
  PillW, PillH, PillX: Integer;
  Box: TRect;
begin
  if Length(AText) = 0 then
    Exit;

  OldFont := SelectObject(ADestDC, FFontLabel);
  Sz.cx := 0;
  Sz.cy := 0;
  Windows.GetTextExtentPoint32A(ADestDC, @AText[1], Length(AText), Sz);

  PillW := Sz.cx + 12;
  PillH := Sz.cy + 4;
  PillX := ACenterX - (PillW shr 1);

  FillAlphaRect(ADestDC, PillX, ATopY, PillW, PillH, AR, AG, AB, AA);
  Box := Classes.Rect(PillX, ATopY, PillX + PillW, ATopY + PillH);
  StrokeRectGDI(ADestDC, Box, ABorderPen);

  Windows.SetTextColor(ADestDC, ATextColor);
  Windows.TextOutA(ADestDC, PillX + 6, ATopY + 2, @AText[1], Length(AText));
  SelectObject(ADestDC, OldFont);
end;

procedure TStationRenderer.DrawMiniBar(
  ADestDC: HDC;
  AX, AY, AW, AH: Integer;
  AFrac: Single;
  AFillBrush: HBRUSH
);
var
  BgRect, FillRect: TRect;
  FillW: Integer;
begin
  if (AW < 6) or (AH < 3) then
    Exit;

  BgRect.Left   := AX;
  BgRect.Top    := AY;
  BgRect.Right  := AX + AW;
  BgRect.Bottom := AY + AH;
  Windows.FillRect(ADestDC, BgRect, FBrushBarBg);

  FillW := Round((AW - 2) * Clamp01(AFrac));
  if FillW > 0 then
  begin
    FillRect.Left   := AX + 1;
    FillRect.Top    := AY + 1;
    FillRect.Right  := AX + 1 + FillW;
    FillRect.Bottom := AY + AH - 1;
    Windows.FillRect(ADestDC, FillRect, AFillBrush);
  end;
end;

procedure TStationRenderer.DrawCenteredText(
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

  Windows.SetTextColor(ADestDC, MakeColorRef(8, 12, 18));
  Windows.TextOutA(ADestDC, DrawX + 1, AY + 1, @AText[1], Length(AText));

  Windows.SetTextColor(ADestDC, AColor);
  Windows.TextOutA(ADestDC, DrawX, AY, @AText[1], Length(AText));
  SelectObject(ADestDC, OldFont);
end;

function TStationRenderer.GetModuleScreenRect(const AMod: TModuleStateRec): TRect;
var
  SX, SY, HalfPx: Single;
begin
  FCamera.WorldToScreenXY(
    AMod.GridX * WORLD_TILE_SIZE,
    AMod.GridY * WORLD_TILE_SIZE,
    SX, SY
  );
  HalfPx := (WORLD_TILE_SIZE * MODULE_DRAW_RATIO * 0.5) * FCamera.Zoom;
  Result.Left   := Round(SX - HalfPx);
  Result.Top    := Round(SY - HalfPx);
  Result.Right  := Round(SX + HalfPx);
  Result.Bottom := Round(SY + HalfPx);
end;

function TStationRenderer.GetBulkheadScreenCenter(
  const ASnap: TSimSnapshot;
  AIndex: Integer;
  out ASX, ASY: Single
): Boolean;
var
  IdxA, IdxB: Integer;
  WX, WY: Single;
begin
  IdxA := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[AIndex].ModuleAUID);
  IdxB := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[AIndex].ModuleBUID);
  if (IdxA < 0) or (IdxB < 0) then
  begin
    ASX := 0.0;
    ASY := 0.0;
    Exit(False);
  end;

  WX := (ASnap.Modules[IdxA].GridX + ASnap.Modules[IdxB].GridX) * (WORLD_TILE_SIZE * 0.5);
  WY := (ASnap.Modules[IdxA].GridY + ASnap.Modules[IdxB].GridY) * (WORLD_TILE_SIZE * 0.5);
  FCamera.WorldToScreenXY(WX, WY, ASX, ASY);
  Result := True;
end;

procedure TStationRenderer.ComputeOverlayTint(
  const AMod: TModuleStateRec;
  out AR, AG, AB, AA: Byte
);
var
  T: Single;
begin
  AR := 0; AG := 0; AB := 0; AA := 0;

  case FOverlayMode of
    omThermal:
      begin
        T := Clamp01((AMod.TemperatureC - 5.0) / 40.0);
        if T < 0.40 then
        begin
          T := T / 0.40;
          AR := ClampByte(Round(20 + 20 * T));
          AG := ClampByte(Round(110 + 100 * T));
          AB := ClampByte(Round(235 - 65 * T));
        end
        else if T < 0.72 then
        begin
          T := (T - 0.40) / 0.32;
          AR := ClampByte(Round(40 + 215 * T));
          AG := ClampByte(Round(210 - 30 * T));
          AB := ClampByte(Round(170 - 140 * T));
        end
        else
        begin
          T := (T - 0.72) / 0.28;
          AR := 255;
          AG := ClampByte(Round(180 - 140 * T));
          AB := ClampByte(Round(30 - 10 * T));
        end;
        AA := 105;
      end;

    omPower:
      begin
        if not AMod.PowerEnabled then
        begin
          AR := 90; AG := 98; AB := 112; AA := 115;
        end
        else if AMod.CurrentPowerGenKw > AMod.CurrentPowerDrawKw then
        begin
          AR := 46; AG := 224; AB := 142; AA := 95;
        end
        else if AMod.CurrentPowerDrawKw > 4.0 then
        begin
          AR := 255; AG := 176; AB := 42; AA := 95;
        end
        else
        begin
          AR := 56; AG := 182; AB := 248; AA := 82;
        end;
      end;

    omPressure:
      begin
        if AMod.ModuleType = mtSolar then
        begin
          AR := 64; AG := 72; AB := 88; AA := 95;
        end
        else if AMod.HasLeak and AMod.LeakDetected then
        begin
          AR := 255; AG := 52; AB := 68; AA := 125;
        end
        else if AMod.PressureKpa < DEF_PRESSURE_HYPOXIA_KPA then
        begin
          AR := 248; AG := 68; AB := 68; AA := 120;
        end
        else if AMod.PressureKpa < DEF_PRESSURE_MIN_KPA then
        begin
          AR := 255; AG := 196; AB := 52; AA := 100;
        end
        else
        begin
          AR := 46; AG := 214; AB := 180; AA := 82;
        end;
      end;
  end;
end;

procedure TStationRenderer.FormatOverlayMetric(
  const AMod: TModuleStateRec;
  out AText: ShortString;
  out AColor: COLORREF
);
var
  NetKw: Double;
begin
  case FOverlayMode of
    omThermal:
      begin
        AppendFixed1(AText, AMod.TemperatureC, False, 'C');
        if AMod.TemperatureC > 36.0 then
          AColor := MakeColorRef(255, 110, 96)
        else if AMod.TemperatureC > 26.0 then
          AColor := MakeColorRef(255, 212, 92)
        else
          AColor := MakeColorRef(160, 232, 255);
      end;

    omPower:
      begin
        if not AMod.PowerEnabled then
        begin
          AText  := 'MATI';
          AColor := MakeColorRef(175, 185, 200);
        end
        else
        begin
          NetKw := AMod.CurrentPowerGenKw - AMod.CurrentPowerDrawKw;
          AppendFixed1(AText, NetKw, True, 'kW');
          if NetKw >= 0.0 then
            AColor := MakeColorRef(102, 240, 168)
          else
            AColor := MakeColorRef(255, 210, 96);
        end;
      end;

    omPressure:
      begin
        if AMod.ModuleType = mtSolar then
        begin
          AText  := 'VAKUM';
          AColor := MakeColorRef(160, 175, 195);
        end
        else
        begin
          AppendFixed1(AText, AMod.PressureKpa, False, 'kPa');
          if AMod.PressureKpa < DEF_PRESSURE_HYPOXIA_KPA then
            AColor := MakeColorRef(255, 96, 96)
          else if AMod.PressureKpa < DEF_PRESSURE_MIN_KPA then
            AColor := MakeColorRef(255, 210, 92)
          else
            AColor := MakeColorRef(115, 240, 215);
        end;
      end;
  else
    AppendIntStr(AText, Round(AMod.IntegrityPct), '%');
    if AMod.IntegrityPct < 50.0 then
      AColor := MakeColorRef(255, 96, 96)
    else if AMod.IntegrityPct < 80.0 then
      AColor := MakeColorRef(255, 210, 92)
    else
      AColor := MakeColorRef(186, 214, 238);
  end;
end;

procedure TStationRenderer.RenderPlacementGhost(ADestDC: HDC);
var
  SX, SY, HalfPx: Single;
  GhostRect: TRect;
begin
  if not FPlacementActive then
    Exit;

  FCamera.WorldToScreenXY(
    FPlacementGridX * WORLD_TILE_SIZE,
    FPlacementGridY * WORLD_TILE_SIZE,
    SX, SY
  );
  HalfPx := (WORLD_TILE_SIZE * MODULE_DRAW_RATIO * 0.5) * FCamera.Zoom;
  GhostRect.Left   := Round(SX - HalfPx);
  GhostRect.Top    := Round(SY - HalfPx);
  GhostRect.Right  := Round(SX + HalfPx);
  GhostRect.Bottom := Round(SY + HalfPx);

  FSprites.DrawModule(ADestDC, FPlacementModType, GhostRect, 145);

  if FPlacementValid then
  begin
    FillAlphaRect(
      ADestDC,
      GhostRect.Left, GhostRect.Top,
      GhostRect.Right - GhostRect.Left, GhostRect.Bottom - GhostRect.Top,
      54, 224, 140, 64
    );
    StrokeRectGDI(ADestDC, GhostRect, FPenBuildValid);
  end
  else
  begin
    FillAlphaRect(
      ADestDC,
      GhostRect.Left, GhostRect.Top,
      GhostRect.Right - GhostRect.Left, GhostRect.Bottom - GhostRect.Top,
      245, 64, 64, 80
    );
    StrokeRectGDI(ADestDC, GhostRect, FPenBuildInvalid);
  end;
end;

procedure TStationRenderer.RenderAppendages(ADestDC: HDC; const ASnap: TSimSnapshot);
var
  I: Integer;
  M: TModuleStateRec;
  ModRect: TRect;
  CenterX, CenterY, WingW, WingH, PlumeW, PlumeH, ModW: Integer;
  FoldScale, AngleScale, Flicker: Single;
  WingOpacity: Byte;
begin
  for I := 0 to ASnap.ModuleCount - 1 do
  begin
    M := ASnap.Modules[I];
    if not (M.ModuleType in [mtCore, mtSolar, mtATCS]) then
      Continue;

    ModRect := GetModuleScreenRect(M);
    ModW := ModRect.Right - ModRect.Left;
    if ModW < 8 then
      Continue;

    // Frustum check with vertical wing margin
    if (ModRect.Right + ModW < 0) or (ModRect.Left - ModW > FLayerCache.Width) or
       (ModRect.Bottom + ModW * 2 < 0) or (ModRect.Top - ModW * 2 > FLayerCache.Height) then
      Continue;

    CenterX := (ModRect.Left + ModRect.Right) shr 1;
    CenterY := (ModRect.Top + ModRect.Bottom) shr 1;

    // 1. Vertical Solar array wings (top & bottom of CORE / SOLAR)
    if M.ModuleType in [mtSolar, mtCore] then
    begin
      if M.IsFolded then
        FoldScale := 0.24
      else
        FoldScale := 1.0;

      if M.SolarAutoTrack then
        AngleScale := 1.0
      else
        AngleScale := Max(0.32, Abs(Cos(M.SolarAngleDeg * DEG_TO_RAD)));

      if M.ModuleType = mtSolar then
      begin
        WingW := Max(6, Round(ModW * 0.56 * AngleScale));
        WingH := Max(8, Round(ModW * 1.45 * FoldScale));
      end
      else
      begin
        WingW := Max(6, Round(ModW * 0.44 * AngleScale));
        WingH := Max(6, Round(ModW * 1.05 * FoldScale));
      end;

      if ASnap.OrbitPhase = opEclipse then
        WingOpacity := 180
      else
        WingOpacity := 255;

      // Top & Bottom solar wings
      TAssetSprites.BlitBitmap(
        ADestDC, FSprites.SolarWingSprite,
        CenterX - (WingW shr 1), ModRect.Top - WingH + 3, WingW, WingH, WingOpacity
      );
      TAssetSprites.BlitBitmap(
        ADestDC, FSprites.SolarWingSprite,
        CenterX - (WingW shr 1), ModRect.Bottom - 3, WingW, WingH, WingOpacity
      );
    end;

    // 2. Vertical ATCS heat-rejection radiator fins (top & bottom of ATCS)
    if M.ModuleType = mtATCS then
    begin
      if M.IsFolded then
        FoldScale := 0.25
      else
        FoldScale := 1.0;

      WingW := Max(6, Round(ModW * 0.36));
      WingH := Max(8, Round(ModW * 1.25 * FoldScale));

      TAssetSprites.BlitBitmap(
        ADestDC, FSprites.RadiatorWingSprite,
        CenterX - (WingW shr 1), ModRect.Top - WingH + 3, WingW, WingH, 245
      );
      TAssetSprites.BlitBitmap(
        ADestDC, FSprites.RadiatorWingSprite,
        CenterX - (WingW shr 1), ModRect.Bottom - 3, WingW, WingH, 245
      );
    end;

    // 3. Main orbital thruster burn plume on CORE when firing
    if (M.ModuleType = mtCore) and ASnap.IsThrusterFiring then
    begin
      Flicker := 0.85 + 0.15 * Sin(FAnimTimeSec * 42.0);
      PlumeW := Max(12, Round(ModW * 0.95 * Flicker));
      PlumeH := Max(8, Round(ModW * 0.42));

      TAssetSprites.BlitBitmap(
        ADestDC,
        FSprites.ThrusterPlumeSprite,
        ModRect.Left - PlumeW + 4,
        CenterY - (PlumeH shr 1),
        PlumeW,
        PlumeH,
        235
      );
    end;
  end;
end;

procedure TStationRenderer.RenderModules(ADestDC: HDC; const ASnap: TSimSnapshot);
var
  I, ModW, ModH, CenterX, BarW, IconSz: Integer;
  M: TModuleStateRec;
  ModRect, WorldBox: TRectF;
  ScrRect, SelBox: TRect;
  TintR, TintG, TintB, TintA, ModAlpha: Byte;
  PulseOn: Boolean;
  HalfTile: Single;
  LabelStr, MetricStr: ShortString;
  MetricCol: COLORREF;
  BarBrush: HBRUSH;
begin
  PulseOn := (Frac(FAnimTimeSec * 2.2) < 0.55);
  HalfTile := WORLD_TILE_SIZE * 0.5;

  Windows.SetBkMode(ADestDC, TRANSPARENT);

  for I := 0 to ASnap.ModuleCount - 1 do
  begin
    M := ASnap.Modules[I];

    WorldBox.Left   := M.GridX * WORLD_TILE_SIZE - HalfTile;
    WorldBox.Top    := M.GridY * WORLD_TILE_SIZE - HalfTile;
    WorldBox.Right  := M.GridX * WORLD_TILE_SIZE + HalfTile;
    WorldBox.Bottom := M.GridY * WORLD_TILE_SIZE + HalfTile;
    if not FCamera.IsWorldRectVisible(WorldBox) then
      Continue;

    ModRect := FCamera.WorldRectToScreenRect(
      RectF(
        M.GridX * WORLD_TILE_SIZE - (WORLD_TILE_SIZE * MODULE_DRAW_RATIO * 0.5),
        M.GridY * WORLD_TILE_SIZE - (WORLD_TILE_SIZE * MODULE_DRAW_RATIO * 0.5),
        M.GridX * WORLD_TILE_SIZE + (WORLD_TILE_SIZE * MODULE_DRAW_RATIO * 0.5),
        M.GridY * WORLD_TILE_SIZE + (WORLD_TILE_SIZE * MODULE_DRAW_RATIO * 0.5)
      )
    );

    ScrRect.Left   := Round(ModRect.Left);
    ScrRect.Top    := Round(ModRect.Top);
    ScrRect.Right  := Round(ModRect.Right);
    ScrRect.Bottom := Round(ModRect.Bottom);
    ModW := ScrRect.Right - ScrRect.Left;
    ModH := ScrRect.Bottom - ScrRect.Top;
    if (ModW < 4) or (ModH < 4) then
      Continue;

    if (not M.PowerEnabled) and (FOverlayMode = omSchematic) then
      ModAlpha := 175
    else
      ModAlpha := 255;

    // 1. Base CAD module sprite
    FSprites.DrawModule(ADestDC, M.ModuleType, ScrRect, ModAlpha);

    // 2. Data overlay heatmap tint (Thermal / Power / Pressure)
    if FOverlayMode <> omSchematic then
    begin
      ComputeOverlayTint(M, TintR, TintG, TintB, TintA);
      if TintA > 0 then
        FillAlphaRect(ADestDC, ScrRect.Left + 2, ScrRect.Top + 2, ModW - 4, ModH - 4, TintR, TintG, TintB, TintA);
    end;

    // 3. Alert, Hover, and Blueprint Corner Selection Brackets
    if M.HasCritical and PulseOn then
      StrokeRectGDI(ADestDC, ScrRect, FPenCritical)
    else if M.HasWarning and PulseOn then
      StrokeRectGDI(ADestDC, ScrRect, FPenWarning);

    if M.UID = FHoveredModuleUID then
      StrokeRectGDI(ADestDC, ScrRect, FPenHover);

    if M.UID = FSelectedModuleUID then
    begin
      SelBox := Classes.Rect(ScrRect.Left - 5, ScrRect.Top - 5, ScrRect.Right + 5, ScrRect.Bottom + 5);
      DrawCornerBrackets(ADestDC, SelBox, Max(10, ModW div 4), FPenSelect);
      if FCamera.Zoom >= LABEL_MIN_ZOOM then
        DrawCalloutPill(
          ADestDC,
          SelBox.Right + 32,
          SelBox.Top,
          BADGE_SELECTED,
          14, 180, 210, 235,
          FPenSelect,
          MakeColorRef(8, 22, 32)
        );
    end;

    // 4. Compact structural integrity bar along bottom edge when zoomed in
    if FCamera.Zoom >= DETAIL_BAR_MIN_ZOOM then
    begin
      BarW := Max(16, ModW - 14);
      if M.IntegrityPct < 45.0 then
        BarBrush := FBrushBarRed
      else if M.IntegrityPct < 80.0 then
        BarBrush := FBrushBarAmber
      else
        BarBrush := FBrushBarGreen;

      DrawMiniBar(
        ADestDC,
        ScrRect.Left + ((ModW - BarW) shr 1),
        ScrRect.Bottom - 7,
        BarW,
        4,
        Single(M.IntegrityPct * 0.01),
        BarBrush
      );
    end;

    // 5. Status badge icons
    IconSz := ClampByte(Round(18.0 * FCamera.Zoom));
    if IconSz >= 10 then
    begin
      if M.HasCritical then
        FSprites.DrawIcon(ADestDC, siCritical, ScrRect.Right - (IconSz shr 1) - 2, ScrRect.Top + (IconSz shr 1) + 2, IconSz)
      else if M.HasWarning then
        FSprites.DrawIcon(ADestDC, siWarning, ScrRect.Right - (IconSz shr 1) - 2, ScrRect.Top + (IconSz shr 1) + 2, IconSz);

      if not M.PowerEnabled then
        FSprites.DrawIcon(ADestDC, siPowerOff, ScrRect.Left + (IconSz shr 1) + 2, ScrRect.Top + (IconSz shr 1) + 2, IconSz)
      else if M.HasLeak and M.LeakDetected then
        FSprites.DrawIcon(ADestDC, siLeak, ScrRect.Left + (IconSz shr 1) + 2, ScrRect.Top + (IconSz shr 1) + 2, IconSz);
    end;

    // 6. Floating module code pill, alert callout & live overlay metric
    if FShowModuleLabels and (FCamera.Zoom >= LABEL_MIN_ZOOM) then
    begin
      CenterX := (ScrRect.Left + ScrRect.Right) shr 1;
      LabelStr := ShortString(ModuleTypeToCode(M.ModuleType));

      DrawCalloutPill(
        ADestDC,
        CenterX,
        ScrRect.Top - 20,
        LabelStr,
        14, 24, 38, 220,
        FPenBarBorder,
        MakeColorRef(218, 236, 252)
      );

      if M.HasCritical then
        DrawCalloutPill(
          ADestDC,
          CenterX,
          ScrRect.Top - 40,
          BADGE_CRIT,
          104, 20, 24, 235,
          FPenCritical,
          MakeColorRef(255, 226, 226)
        )
      else if M.HasWarning then
      begin
        if M.TemperatureC > DEF_CABIN_TEMP_MAX_C then
          DrawCalloutPill(
            ADestDC,
            CenterX,
            ScrRect.Top - 40,
            BADGE_TEMP_WARN,
            96, 46, 16, 235,
            FPenWarning,
            MakeColorRef(255, 224, 152)
          )
        else
          DrawCalloutPill(
            ADestDC,
            CenterX,
            ScrRect.Top - 40,
            BADGE_WARN,
            88, 56, 14, 230,
            FPenWarning,
            MakeColorRef(255, 228, 158)
          );
      end;

      if FCamera.Zoom >= DETAIL_BAR_MIN_ZOOM then
      begin
        FormatOverlayMetric(M, MetricStr, MetricCol);
        DrawCenteredText(
          ADestDC,
          CenterX,
          ScrRect.Bottom - 20,
          MetricStr,
          FFontMetric,
          MetricCol
        );
      end;
    end;
  end;
end;

procedure TStationRenderer.RenderBulkheads(ADestDC: HDC; const ASnap: TSimSnapshot);
var
  I, Sz, HalfSz: Integer;
  SX, SY: Single;
  BHRect: TRect;
begin
  Sz := Max(10, Round(20.0 * FCamera.Zoom));
  HalfSz := Sz shr 1;

  for I := 0 to ASnap.BulkheadCount - 1 do
  begin
    if not GetBulkheadScreenCenter(ASnap, I, SX, SY) then
      Continue;

    BHRect.Left   := Round(SX) - HalfSz;
    BHRect.Top    := Round(SY) - HalfSz;
    BHRect.Right  := BHRect.Left + Sz;
    BHRect.Bottom := BHRect.Top + Sz;

    if (BHRect.Right < 0) or (BHRect.Left > FLayerCache.Width) or
       (BHRect.Bottom < 0) or (BHRect.Top > FLayerCache.Height) then
      Continue;

    FSprites.DrawBulkhead(ADestDC, ASnap.Bulkheads[I].IsOpen, BHRect, 255);

    if ASnap.Bulkheads[I].BulkheadID = FSelectedBulkheadID then
      StrokeRectGDI(
        ADestDC,
        Classes.Rect(BHRect.Left - 2, BHRect.Top - 2, BHRect.Right + 2, BHRect.Bottom + 2),
        FPenSelect
      )
    else if ASnap.Bulkheads[I].BulkheadID = FHoveredBulkheadID then
      StrokeRectGDI(
        ADestDC,
        Classes.Rect(BHRect.Left - 1, BHRect.Top - 1, BHRect.Right + 1, BHRect.Bottom + 1),
        FPenHover
      );
  end;
end;

procedure TStationRenderer.RenderCrew(ADestDC: HDC; const ASnap: TSimSnapshot);
var
  I, PipSz, CX, CY, BarW: Integer;
  SX, SY: Single;
  C: TCrewStateRec;
  StamBrush: HBRUSH;
begin
  PipSz := Max(12, Round(20.0 * FCamera.Zoom));
  BarW  := Max(14, Round(22.0 * FCamera.Zoom));

  for I := 0 to ASnap.CrewCount - 1 do
  begin
    C := ASnap.Crew[I];
    FCamera.WorldToScreenXY(C.VisualX, C.VisualY, SX, SY);
    CX := Round(SX);
    CY := Round(SY);

    if (CX + PipSz < 0) or (CX - PipSz > FLayerCache.Width) or
       (CY + PipSz < 0) or (CY - PipSz > FLayerCache.Height) then
      Continue;

    FSprites.DrawCrew(ADestDC, C.TaskType, C.IsEVA, CX, CY, PipSz, 255);

    if FCamera.Zoom >= DETAIL_BAR_MIN_ZOOM then
    begin
      if C.StaminaPct < 30.0 then
        StamBrush := FBrushBarRed
      else if C.StaminaPct < 55.0 then
        StamBrush := FBrushBarAmber
      else
        StamBrush := FBrushBarCyan;

      DrawMiniBar(
        ADestDC,
        CX - (BarW shr 1),
        CY + (PipSz shr 1) + 1,
        BarW,
        3,
        Single(C.StaminaPct * 0.01),
        StamBrush
      );
    end;
  end;
end;

procedure TStationRenderer.RenderTelemetryNoise(ADestDC: HDC; AWidth, AHeight: Integer);
var
  I, YPos, XStart, XLen: Integer;
  OldPen: HGDIOBJ;
  R: Cardinal;
begin
  if (AWidth <= 0) or (AHeight <= 0) then
    Exit;

  FillAlphaRect(ADestDC, 0, 0, AWidth, AHeight, 180, 120, 40, 18);

  OldPen := SelectObject(ADestDC, FPenNoise);
  try
    for I := 0 to NOISE_BAND_COUNT - 1 do
    begin
      R := NextNoiseRand(FNoiseSeed);
      YPos := Integer(R mod Cardinal(AHeight));
      R := NextNoiseRand(FNoiseSeed);
      XStart := Integer(R mod Cardinal(Max(1, AWidth - 80)));
      XLen := 40 + Integer((R shr 12) and $FF);

      Windows.MoveToEx(ADestDC, XStart, YPos, nil);
      Windows.LineTo(ADestDC, Min(AWidth, XStart + XLen), YPos);
    end;
  finally
    SelectObject(ADestDC, OldPen);
  end;
end;

procedure TStationRenderer.RenderFrame(
  ATargetDC: HDC;
  AWidth, AHeight: Integer;
  const ASnap: TSimSnapshot
);
var
  BackDC: HDC;
begin
  if (ATargetDC = 0) or (AWidth <= 0) or (AHeight <= 0) then
    Exit;

  if not FSprites.IsInitialized then
    FSprites.Initialize;

  if not FLayerCache.PrepareFrame(AWidth, AHeight, ASnap, FCamera, FShowGrid, FAnimTimeSec) then
    Exit;

  BackDC := FLayerCache.BackBufferDC;

  RenderPlacementGhost(BackDC);
  RenderAppendages(BackDC, ASnap);
  RenderModules(BackDC, ASnap);
  RenderBulkheads(BackDC, ASnap);
  RenderCrew(BackDC, ASnap);

  if ASnap.TelemetryNoiseActive then
    RenderTelemetryNoise(BackDC, AWidth, AHeight);

  FLayerCache.Present(ATargetDC, 0, 0);
end;

procedure TStationRenderer.FocusOnStation(const ASnap: TSimSnapshot; AImmediate: Boolean);
var
  I: Integer;
  Bounds: TRectF;
  CX, CY, HalfT: Single;
begin
  if ASnap.ModuleCount <= 0 then
  begin
    FCamera.ResetView(AImmediate);
    Exit;
  end;

  HalfT := WORLD_TILE_SIZE * 0.75;
  CX := ASnap.Modules[0].GridX * WORLD_TILE_SIZE;
  CY := ASnap.Modules[0].GridY * WORLD_TILE_SIZE;
  Bounds := RectF(CX - HalfT, CY - HalfT, CX + HalfT, CY + HalfT);

  for I := 1 to ASnap.ModuleCount - 1 do
  begin
    CX := ASnap.Modules[I].GridX * WORLD_TILE_SIZE;
    CY := ASnap.Modules[I].GridY * WORLD_TILE_SIZE;
    if (CX - HalfT) < Bounds.Left   then Bounds.Left   := CX - HalfT;
    if (CY - HalfT) < Bounds.Top    then Bounds.Top    := CY - HalfT;
    if (CX + HalfT) > Bounds.Right  then Bounds.Right  := CX + HalfT;
    if (CY + HalfT) > Bounds.Bottom then Bounds.Bottom := CY + HalfT;
  end;

  FCamera.FocusOnRect(Bounds, 96.0, AImmediate);
end;

procedure TStationRenderer.FocusOnModule(
  const ASnap: TSimSnapshot;
  AModuleUID: Integer;
  AImmediate: Boolean
);
var
  Idx: Integer;
  Pos: TVec2f;
begin
  Idx := FindModuleIndexByUID(ASnap, AModuleUID);
  if Idx < 0 then
    Exit;

  Pos.X := ASnap.Modules[Idx].GridX * WORLD_TILE_SIZE;
  Pos.Y := ASnap.Modules[Idx].GridY * WORLD_TILE_SIZE;
  FCamera.FocusOn(Pos, Max(FCamera.Zoom, 1.15), AImmediate);
end;

function TStationRenderer.HitTestBulkhead(
  const ASnap: TSimSnapshot;
  AScreenX, AScreenY: Single
): Integer;
var
  I: Integer;
  SX, SY, Dx, Dy, RadSq: Single;
begin
  RadSq := Sqr(Max(10.0, BULKHEAD_HIT_RADIUS * FCamera.Zoom));

  for I := 0 to ASnap.BulkheadCount - 1 do
  begin
    if not GetBulkheadScreenCenter(ASnap, I, SX, SY) then
      Continue;

    Dx := AScreenX - SX;
    Dy := AScreenY - SY;
    if (Dx * Dx + Dy * Dy) <= RadSq then
      Exit(ASnap.Bulkheads[I].BulkheadID);
  end;

  Result := 0;
end;

function TStationRenderer.HitTestModule(
  const ASnap: TSimSnapshot;
  AScreenX, AScreenY: Single
): Integer;
var
  WX, WY, HalfMod, ModCX, ModCY: Single;
  I: Integer;
begin
  FCamera.ScreenToWorldXY(AScreenX, AScreenY, WX, WY);
  HalfMod := WORLD_TILE_SIZE * MODULE_DRAW_RATIO * 0.5;

  for I := ASnap.ModuleCount - 1 downto 0 do
  begin
    ModCX := ASnap.Modules[I].GridX * WORLD_TILE_SIZE;
    ModCY := ASnap.Modules[I].GridY * WORLD_TILE_SIZE;
    if (WX >= ModCX - HalfMod) and (WX <= ModCX + HalfMod) and
       (WY >= ModCY - HalfMod) and (WY <= ModCY + HalfMod) then
      Exit(ASnap.Modules[I].UID);
  end;

  Result := 0;
end;

function TStationRenderer.HitTestCrew(
  const ASnap: TSimSnapshot;
  AScreenX, AScreenY: Single
): Integer;
var
  I: Integer;
  SX, SY, Dx, Dy, RadSq: Single;
begin
  RadSq := Sqr(Max(10.0, CREW_HIT_RADIUS * FCamera.Zoom));

  for I := ASnap.CrewCount - 1 downto 0 do
  begin
    FCamera.WorldToScreenXY(ASnap.Crew[I].VisualX, ASnap.Crew[I].VisualY, SX, SY);
    Dx := AScreenX - SX;
    Dy := AScreenY - SY;
    if (Dx * Dx + Dy * Dy) <= RadSq then
      Exit(ASnap.Crew[I].CrewID);
  end;

  Result := 0;
end;

procedure TStationRenderer.ScreenToGridCell(
  AScreenX, AScreenY: Single;
  out AGridX, AGridY: Integer
);
var
  WX, WY: Single;
begin
  FCamera.ScreenToWorldXY(AScreenX, AScreenY, WX, WY);
  AGridX := Round(WX / WORLD_TILE_SIZE);
  AGridY := Round(WY / WORLD_TILE_SIZE);
end;

end.
