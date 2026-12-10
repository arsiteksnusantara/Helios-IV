unit uLayerCache;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  SysUtils,
  Math,
  Graphics,
  GraphType,
  uConstants,
  uTypes,
  uSimSnapshot,
  uCamera2D;

type
  { TLayerCache
    Multi-tier offscreen DIB cache for the HELIOS-IV 60 FPS Win32 renderer.
    Separates rendering into dirty-tracked opaque layers:
      1. Space Backdrop (gradient + deterministic starfield base + Earth limb)
      2. CAD Grid Layer (Backdrop + world-aligned coordinate grid & axes)
      3. Static Topology Layer (Grid + inter-module structural corridors)
      4. Active BackBuffer (seeded via single BitBlt + animated twinkling stars)
    Zero per-frame heap allocations and zero per-frame GDI object creation. }
  TLayerCache = class
  private
    type
      TStarRec = record
        NormX: Single;
        NormY: Single;
        Brightness: Byte;
        SizePx: Byte;
        Tint: Byte;         // 0 = white, 1 = cool cyan, 2 = warm amber
        TwinkleSpeed: Single;
        TwinklePhase: Single;
      end;

  private
    FWidth: Integer;
    FHeight: Integer;

    FBackdropBmp: TBitmap;
    FGridBmp: TBitmap;
    FStaticBmp: TBitmap;
    FBackBuffer: TBitmap;

    // Pre-allocated Win32 GDI pens (created once, zero per-frame churn)
    FPenGridMinor: HPEN;
    FPenGridMajor: HPEN;
    FPenGridAxis: HPEN;
    FPenConduitOuter: HPEN;
    FPenConduitInner: HPEN;
    FPenStarWhite: HPEN;
    FPenStarCyan: HPEN;
    FPenStarAmber: HPEN;

    // Deterministic procedural starfield table
    FStars: array[0..255] of TStarRec;

    // Dirty & version invalidation state
    FBackdropDirty: Boolean;
    FGridDirty: Boolean;
    FStaticDirty: Boolean;

    FLastOrbitPhase: TOrbitPhase;
    FLastShowGrid: Boolean;
    FLastCamVersion: Cardinal;
    FLastTopoVersion: Cardinal;

    // Diagnostic counters
    FBackdropRebuilds: Cardinal;
    FGridRebuilds: Cardinal;
    FStaticRebuilds: Cardinal;

    procedure GenerateStarfield;
    procedure CreateGDIResources;
    procedure DestroyGDIResources;
    procedure EnsureBitmapSize(var ABmp: TBitmap; AWidth, AHeight: Integer);
    procedure RebuildBackdrop(AOrbitPhase: TOrbitPhase);
    procedure RebuildGridLayer(ACamera: TCamera2D; AShowGrid: Boolean);
    procedure RebuildStaticLayer(const ASnap: TSimSnapshot; ACamera: TCamera2D);
    procedure RenderTwinklingStars(
      ADC: HDC;
      AOrbitPhase: TOrbitPhase;
      AAnimTimeSec: Single
    );
    function GetBackBufferDC: HDC; inline;
    function GetBackBufferCanvas: TCanvas; inline;
  public
    constructor Create;
    destructor Destroy; override;

    // Ensures all cached DIBs match viewport size (returns False if minimized/0px).
    function EnsureSize(AWidth, AHeight: Integer): Boolean;

    // Explicit invalidation triggers.
    procedure InvalidateAll; inline;
    procedure InvalidateGrid; inline;
    procedure InvalidateTopology; inline;

    // Updates only dirty layers, seeds BackBuffer with a single BitBlt,
    // and overlays animated twinkling stars for the current frame time.
    function PrepareFrame(
      AWidth, AHeight: Integer;
      const ASnap: TSimSnapshot;
      ACamera: TCamera2D;
      AShowGrid: Boolean;
      AAnimTimeSec: Single = 0.0
    ): Boolean;

    // Presents the finished BackBuffer to the target window/control DC via BitBlt.
    procedure Present(ATargetDC: HDC; ADestX: Integer = 0; ADestY: Integer = 0); inline;

    property Width: Integer read FWidth;
    property Height: Integer read FHeight;
    property BackBuffer: TBitmap read FBackBuffer;
    property BackBufferDC: HDC read GetBackBufferDC;
    property BackBufferCanvas: TCanvas read GetBackBufferCanvas;
    property BackdropRebuilds: Cardinal read FBackdropRebuilds;
    property GridRebuilds: Cardinal read FGridRebuilds;
    property StaticRebuilds: Cardinal read FStaticRebuilds;
  end;

implementation

const
  STAR_COUNT            = 256;
  GRID_MINOR_ZOOM_MIN   = 0.45;
  GRID_MAJOR_STRIDE     = 4; // Major CAD line every 4 tiles

type
  PBGRAPixel = ^TBGRAPixel;
  TBGRAPixel = packed record
    B, G, R, A: Byte;
  end;

function MakeColorRef(AR, AG, AB: Byte): COLORREF; inline;
begin
  Result := COLORREF(AR) or (COLORREF(AG) shl 8) or (COLORREF(AB) shl 16);
end;

function ClampByte(AVal: Integer): Byte; inline;
begin
  if AVal < 0 then
    Result := 0
  else if AVal > 255 then
    Result := 255
  else
    Result := Byte(AVal);
end;

function FastNextRand(var AState: Cardinal): Cardinal; inline;
begin
  // Deterministic Xorshift32 (independent of RTL Random used by physics)
  AState := AState xor (AState shl 13);
  AState := AState xor (AState shr 17);
  AState := AState xor (AState shl 5);
  Result := AState;
end;

{ TLayerCache }

constructor TLayerCache.Create;
begin
  inherited Create;
  FWidth  := 0;
  FHeight := 0;

  FBackdropBmp := TBitmap.Create;
  FGridBmp     := TBitmap.Create;
  FStaticBmp   := TBitmap.Create;
  FBackBuffer  := TBitmap.Create;

  FBackdropBmp.PixelFormat := pf32bit;
  FGridBmp.PixelFormat     := pf32bit;
  FStaticBmp.PixelFormat   := pf32bit;
  FBackBuffer.PixelFormat  := pf32bit;

  FPenGridMinor    := 0;
  FPenGridMajor    := 0;
  FPenGridAxis     := 0;
  FPenConduitOuter := 0;
  FPenConduitInner := 0;
  FPenStarWhite    := 0;
  FPenStarCyan     := 0;
  FPenStarAmber    := 0;

  FBackdropDirty   := True;
  FGridDirty       := True;
  FStaticDirty     := True;
  FLastOrbitPhase  := opSunlit;
  FLastShowGrid    := True;
  FLastCamVersion  := 0;
  FLastTopoVersion := 0;

  FBackdropRebuilds := 0;
  FGridRebuilds     := 0;
  FStaticRebuilds   := 0;

  GenerateStarfield;
  CreateGDIResources;
end;

destructor TLayerCache.Destroy;
begin
  DestroyGDIResources;
  FBackBuffer.Free;
  FStaticBmp.Free;
  FGridBmp.Free;
  FBackdropBmp.Free;
  inherited Destroy;
end;

procedure TLayerCache.GenerateStarfield;
var
  Seed, R1, R2, R3: Cardinal;
  I: Integer;
begin
  Seed := $48454C34; // 'HEL4' fixed seed for stable star layout
  for I := 0 to STAR_COUNT - 1 do
  begin
    R1 := FastNextRand(Seed);
    R2 := FastNextRand(Seed);
    R3 := FastNextRand(Seed);

    FStars[I].NormX := (R1 and $FFFF) / 65535.0;
    FStars[I].NormY := (R2 and $FFFF) / 65535.0;
    FStars[I].Brightness := Byte(55 + (R3 and $7F)); // 55..182

    if ((R3 shr 8) and $0F) = 0 then
      FStars[I].SizePx := 2
    else
      FStars[I].SizePx := 1;

    case ((R3 shr 12) and $07) of
      0, 1: FStars[I].Tint := 1; // Cool blue-white
      2:    FStars[I].Tint := 2; // Subtle warm star
    else
      FStars[I].Tint := 0;       // Neutral white
    end;

    FStars[I].TwinkleSpeed := 1.4 + (((R3 shr 16) and $FF) / 255.0) * 3.6; // 1.4..5.0 rad/s
    FStars[I].TwinklePhase := (((R2 shr 16) and $FFFF) / 65535.0) * (2.0 * Pi);
  end;
end;

procedure TLayerCache.CreateGDIResources;
begin
  FPenGridMinor    := CreatePen(PS_SOLID, 1, MakeColorRef(18, 30, 46));
  FPenGridMajor    := CreatePen(PS_SOLID, 1, MakeColorRef(28, 48, 72));
  FPenGridAxis     := CreatePen(PS_SOLID, 1, MakeColorRef(36, 86, 118));
  FPenConduitOuter := CreatePen(PS_SOLID, 10, MakeColorRef(24, 38, 56));
  FPenConduitInner := CreatePen(PS_SOLID, 4, MakeColorRef(56, 86, 118));
  FPenStarWhite    := CreatePen(PS_SOLID, 1, MakeColorRef(210, 224, 240));
  FPenStarCyan     := CreatePen(PS_SOLID, 1, MakeColorRef(145, 215, 255));
  FPenStarAmber    := CreatePen(PS_SOLID, 1, MakeColorRef(255, 215, 155));
end;

procedure TLayerCache.DestroyGDIResources;
begin
  if FPenGridMinor <> 0    then begin DeleteObject(FPenGridMinor);    FPenGridMinor := 0;    end;
  if FPenGridMajor <> 0    then begin DeleteObject(FPenGridMajor);    FPenGridMajor := 0;    end;
  if FPenGridAxis <> 0     then begin DeleteObject(FPenGridAxis);     FPenGridAxis := 0;     end;
  if FPenConduitOuter <> 0 then begin DeleteObject(FPenConduitOuter); FPenConduitOuter := 0; end;
  if FPenConduitInner <> 0 then begin DeleteObject(FPenConduitInner); FPenConduitInner := 0; end;
  if FPenStarWhite <> 0    then begin DeleteObject(FPenStarWhite);    FPenStarWhite := 0;    end;
  if FPenStarCyan <> 0     then begin DeleteObject(FPenStarCyan);     FPenStarCyan := 0;     end;
  if FPenStarAmber <> 0    then begin DeleteObject(FPenStarAmber);    FPenStarAmber := 0;    end;
end;

procedure TLayerCache.EnsureBitmapSize(var ABmp: TBitmap; AWidth, AHeight: Integer);
begin
  if (ABmp.Width <> AWidth) or (ABmp.Height <> AHeight) then
  begin
    ABmp.PixelFormat := pf32bit;
    ABmp.SetSize(AWidth, AHeight);
    if ABmp.Handle = 0 then;
  end;
end;

function TLayerCache.EnsureSize(AWidth, AHeight: Integer): Boolean;
begin
  if (AWidth <= 0) or (AHeight <= 0) then
    Exit(False);

  if (AWidth <> FWidth) or (AHeight <> FHeight) then
  begin
    FWidth  := AWidth;
    FHeight := AHeight;

    EnsureBitmapSize(FBackdropBmp, FWidth, FHeight);
    EnsureBitmapSize(FGridBmp, FWidth, FHeight);
    EnsureBitmapSize(FStaticBmp, FWidth, FHeight);
    EnsureBitmapSize(FBackBuffer, FWidth, FHeight);

    InvalidateAll;
  end;

  Result := True;
end;

procedure TLayerCache.InvalidateAll;
begin
  FBackdropDirty := True;
  FGridDirty     := True;
  FStaticDirty   := True;
end;

procedure TLayerCache.InvalidateGrid;
begin
  FGridDirty   := True;
  FStaticDirty := True;
end;

procedure TLayerCache.InvalidateTopology;
begin
  FStaticDirty := True;
end;

procedure TLayerCache.RebuildBackdrop(AOrbitPhase: TOrbitPhase);
var
  BasePtr: PByte;
  Stride: PtrInt;
  BottomUp: Boolean;
  X, Y, I, SX, SY, DX, DY: Integer;
  RowPtr, P: PBGRAPixel;
  RowOffset: PtrInt;
  T, HorizonCurve, LimbDist, Glow: Single;
  TopR, TopG, TopB, BotR, BotG, BotB: Single;
  CurR, CurG, CurB: Integer;
  AtmR, AtmG, AtmB: Single;
  StarR, StarG, StarB, StarBrt: Integer;
  InvH, InvW, NormX, CenterDX: Single;
begin
  FBackdropBmp.BeginUpdate(False);
  try
    BasePtr  := FBackdropBmp.RawImage.Data;
    Stride   := FBackdropBmp.RawImage.Description.BytesPerLine;
    BottomUp := (FBackdropBmp.RawImage.Description.LineOrder = riloBottomToTop);

    if (BasePtr = nil) or (FWidth <= 0) or (FHeight <= 0) then
      Exit;

    // Distinct orbital atmosphere palette for Sunlit vs Eclipse passes
    if AOrbitPhase = opSunlit then
    begin
      TopR := 7.0;  TopG := 13.0; TopB := 24.0;
      BotR := 12.0; BotG := 24.0; BotB := 42.0;
      AtmR := 26.0; AtmG := 112.0; AtmB := 188.0;
    end
    else
    begin
      TopR := 4.0;  TopG := 7.0;  TopB := 14.0;
      BotR := 8.0;  BotG := 13.0; BotB := 24.0;
      AtmR := 12.0; AtmG := 36.0; AtmB := 72.0;
    end;

    InvH := 1.0 / Max(1, FHeight - 1);
    InvW := 1.0 / Max(1, FWidth - 1);

    // 1. Direct scanline fill: deep space gradient + curved Earth atmospheric limb
    for Y := 0 to FHeight - 1 do
    begin
      if BottomUp then
        RowOffset := PtrInt(FHeight - 1 - Y) * Stride
      else
        RowOffset := PtrInt(Y) * Stride;
      RowPtr := PBGRAPixel(BasePtr + RowOffset);

      T := Y * InvH;
      CurR := Round(TopR + (BotR - TopR) * T);
      CurG := Round(TopG + (BotG - TopG) * T);
      CurB := Round(TopB + (BotB - TopB) * T);

      if T < 0.72 then
      begin
        P := RowPtr;
        for X := 0 to FWidth - 1 do
        begin
          P^.R := Byte(CurR);
          P^.G := Byte(CurG);
          P^.B := Byte(CurB);
          P^.A := 255;
          Inc(P);
        end;
      end
      else
      begin
        P := RowPtr;
        for X := 0 to FWidth - 1 do
        begin
          NormX := X * InvW;
          CenterDX := NormX - 0.5;
          HorizonCurve := 0.90 + (CenterDX * CenterDX * 0.28);
          LimbDist := HorizonCurve - T;

          if LimbDist > 0.14 then
          begin
            P^.R := Byte(CurR);
            P^.G := Byte(CurG);
            P^.B := Byte(CurB);
            P^.A := 255;
          end
          else if LimbDist >= 0.0 then
          begin
            Glow := Sqr(1.0 - (LimbDist / 0.14)) * 0.55;
            P^.R := ClampByte(CurR + Round(AtmR * Glow));
            P^.G := ClampByte(CurG + Round(AtmG * Glow));
            P^.B := ClampByte(CurB + Round(AtmB * Glow));
            P^.A := 255;
          end
          else
          begin
            Glow := Max(0.0, 0.55 + LimbDist * 5.0);
            P^.R := ClampByte(Round(CurR * 0.55 + AtmR * Glow * 0.45));
            P^.G := ClampByte(Round(CurG * 0.55 + AtmG * Glow * 0.50));
            P^.B := ClampByte(Round(CurB * 0.65 + AtmB * Glow * 0.65));
            P^.A := 255;
          end;
          Inc(P);
        end;
      end;
    end;

    // 2. Plot base starfield above the Earth horizon
    for I := 0 to STAR_COUNT - 1 do
    begin
      SX := Round(FStars[I].NormX * (FWidth - 2));
      SY := Round(FStars[I].NormY * (FHeight * 0.88));
      if (SX < 0) or (SY < 0) or (SX >= FWidth - 1) or (SY >= FHeight - 1) then
        Continue;

      StarBrt := FStars[I].Brightness div 2;
      if AOrbitPhase = opSunlit then
        StarBrt := (StarBrt * 3) shr 2;

      case FStars[I].Tint of
        1: begin StarR := (StarBrt * 4) div 5; StarG := (StarBrt * 9) div 10; StarB := StarBrt; end;
        2: begin StarR := StarBrt; StarG := (StarBrt * 9) div 10; StarB := (StarBrt * 3) div 4; end;
      else
        StarR := StarBrt; StarG := StarBrt; StarB := StarBrt;
      end;

      for DY := 0 to FStars[I].SizePx - 1 do
      begin
        if BottomUp then
          RowOffset := PtrInt(FHeight - 1 - (SY + DY)) * Stride
        else
          RowOffset := PtrInt(SY + DY) * Stride;
        P := PBGRAPixel(BasePtr + RowOffset + (PtrInt(SX) shl 2));
        for DX := 0 to FStars[I].SizePx - 1 do
        begin
          P^.R := ClampByte(P^.R + StarR);
          P^.G := ClampByte(P^.G + StarG);
          P^.B := ClampByte(P^.B + StarB);
          Inc(P);
        end;
      end;
    end;
  finally
    FBackdropBmp.EndUpdate(False);
  end;

  FLastOrbitPhase := AOrbitPhase;
  FBackdropDirty  := False;
  FGridDirty      := True;
  Inc(FBackdropRebuilds);
end;

procedure TLayerCache.RenderTwinklingStars(
  ADC: HDC;
  AOrbitPhase: TOrbitPhase;
  AAnimTimeSec: Single
);
var
  I, SX, SY: Integer;
  Wave, PhaseScale: Single;
  PenToUse, OldPen: HPEN;
begin
  if (ADC = 0) or (FWidth <= 2) or (FHeight <= 2) then
    Exit;

  if AOrbitPhase = opSunlit then
    PhaseScale := 0.55
  else
    PhaseScale := 1.0;

  OldPen := 0;
  for I := 0 to STAR_COUNT - 1 do
  begin
    // Smooth sine wave modulation (0.0 .. 1.0)
    Wave := (0.5 + 0.5 * Sin(AAnimTimeSec * FStars[I].TwinkleSpeed + FStars[I].TwinklePhase)) * PhaseScale;
    if Wave < 0.35 then
      Continue;

    SX := Round(FStars[I].NormX * (FWidth - 2));
    SY := Round(FStars[I].NormY * (FHeight * 0.88));
    if (SX < 0) or (SY < 0) or (SX >= FWidth - 1) or (SY >= FHeight - 1) then
      Continue;

    case FStars[I].Tint of
      1: PenToUse := FPenStarCyan;
      2: PenToUse := FPenStarAmber;
    else
      PenToUse := FPenStarWhite;
    end;

    if OldPen = 0 then
      OldPen := Windows.SelectObject(ADC, PenToUse)
    else
      Windows.SelectObject(ADC, PenToUse);

    if (Wave >= 0.72) and (FStars[I].SizePx >= 2) then
    begin
      Windows.MoveToEx(ADC, SX - 1, SY, nil);
      Windows.LineTo(ADC, SX + 2, SY);
      Windows.MoveToEx(ADC, SX, SY - 1, nil);
      Windows.LineTo(ADC, SX, SY + 2);
    end
    else
    begin
      Windows.MoveToEx(ADC, SX, SY, nil);
      Windows.LineTo(ADC, SX + 1, SY);
    end;
  end;

  if OldPen <> 0 then
    Windows.SelectObject(ADC, OldPen);
end;

procedure TLayerCache.RebuildGridLayer(ACamera: TCamera2D; AShowGrid: Boolean);
var
  DC: HDC;
  OldPen: HPEN;
  VisRect: TRectF;
  StartGX, EndGX, StartGY, EndGY, GX, GY: Integer;
  ScreenX, ScreenY, OriginX, OriginY: Single;
  SX, SY: Integer;
  DrawMinor: Boolean;
begin
  DC := FGridBmp.Canvas.Handle;

  // Seed grid layer with cached space backdrop via single GPU-accelerated BitBlt
  Windows.BitBlt(DC, 0, 0, FWidth, FHeight, FBackdropBmp.Canvas.Handle, 0, 0, SRCCOPY);

  if AShowGrid and (ACamera <> nil) then
  begin
    VisRect := ACamera.GetVisibleWorldRect;
    StartGX := Floor(VisRect.Left   / WORLD_TILE_SIZE) - 1;
    EndGX   := Ceil(VisRect.Right   / WORLD_TILE_SIZE) + 1;
    StartGY := Floor(VisRect.Top    / WORLD_TILE_SIZE) - 1;
    EndGY   := Ceil(VisRect.Bottom  / WORLD_TILE_SIZE) + 1;

    DrawMinor := (ACamera.Zoom >= GRID_MINOR_ZOOM_MIN);

    if DrawMinor then
    begin
      OldPen := Windows.SelectObject(DC, FPenGridMinor);
      try
        for GX := StartGX to EndGX do
        begin
          if (GX mod GRID_MAJOR_STRIDE) = 0 then
            Continue;
          ACamera.WorldToScreenXY(GX * WORLD_TILE_SIZE, 0.0, ScreenX, ScreenY);
          SX := Round(ScreenX);
          if (SX >= 0) and (SX < FWidth) then
          begin
            Windows.MoveToEx(DC, SX, 0, nil);
            Windows.LineTo(DC, SX, FHeight);
          end;
        end;

        for GY := StartGY to EndGY do
        begin
          if (GY mod GRID_MAJOR_STRIDE) = 0 then
            Continue;
          ACamera.WorldToScreenXY(0.0, GY * WORLD_TILE_SIZE, ScreenX, ScreenY);
          SY := Round(ScreenY);
          if (SY >= 0) and (SY < FHeight) then
          begin
            Windows.MoveToEx(DC, 0, SY, nil);
            Windows.LineTo(DC, FWidth, SY);
          end;
        end;
      finally
        Windows.SelectObject(DC, OldPen);
      end;
    end;

    OldPen := Windows.SelectObject(DC, FPenGridMajor);
    try
      for GX := StartGX to EndGX do
      begin
        if (GX = 0) or ((GX mod GRID_MAJOR_STRIDE) <> 0) then
          Continue;
        ACamera.WorldToScreenXY(GX * WORLD_TILE_SIZE, 0.0, ScreenX, ScreenY);
        SX := Round(ScreenX);
        if (SX >= 0) and (SX < FWidth) then
        begin
          Windows.MoveToEx(DC, SX, 0, nil);
          Windows.LineTo(DC, SX, FHeight);
        end;
      end;

      for GY := StartGY to EndGY do
      begin
        if (GY = 0) or ((GY mod GRID_MAJOR_STRIDE) <> 0) then
          Continue;
        ACamera.WorldToScreenXY(0.0, GY * WORLD_TILE_SIZE, ScreenX, ScreenY);
        SY := Round(ScreenY);
        if (SY >= 0) and (SY < FHeight) then
        begin
          Windows.MoveToEx(DC, 0, SY, nil);
          Windows.LineTo(DC, FWidth, SY);
        end;
      end;
    finally
      Windows.SelectObject(DC, OldPen);
    end;

    ACamera.WorldToScreenXY(0.0, 0.0, OriginX, OriginY);
    OldPen := Windows.SelectObject(DC, FPenGridAxis);
    try
      SX := Round(OriginX);
      if (SX >= 0) and (SX < FWidth) then
      begin
        Windows.MoveToEx(DC, SX, 0, nil);
        Windows.LineTo(DC, SX, FHeight);
      end;

      SY := Round(OriginY);
      if (SY >= 0) and (SY < FHeight) then
      begin
        Windows.MoveToEx(DC, 0, SY, nil);
        Windows.LineTo(DC, FWidth, SY);
      end;
    finally
      Windows.SelectObject(DC, OldPen);
    end;
  end;

  FLastShowGrid := AShowGrid;
  if ACamera <> nil then
    FLastCamVersion := ACamera.TransformVersion;
  FGridDirty   := False;
  FStaticDirty := True;
  Inc(FGridRebuilds);
end;

procedure TLayerCache.RebuildStaticLayer(const ASnap: TSimSnapshot; ACamera: TCamera2D);
var
  DC: HDC;
  OldPen: HPEN;
  I, IdxA, IdxB: Integer;
  AX, AY, BX, BY: Single;
  SX1, SY1, SX2, SY2: Integer;
begin
  DC := FStaticBmp.Canvas.Handle;

  // Seed static layer from cached Grid layer
  Windows.BitBlt(DC, 0, 0, FWidth, FHeight, FGridBmp.Canvas.Handle, 0, 0, SRCCOPY);

  if (ACamera <> nil) and (ASnap.BulkheadCount > 0) then
  begin
    OldPen := Windows.SelectObject(DC, FPenConduitOuter);
    try
      for I := 0 to ASnap.BulkheadCount - 1 do
      begin
        IdxA := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[I].ModuleAUID);
        IdxB := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[I].ModuleBUID);
        if (IdxA < 0) or (IdxB < 0) then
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

        SX1 := Round(AX); SY1 := Round(AY);
        SX2 := Round(BX); SY2 := Round(BY);

        if (Max(SX1, SX2) < -16) or (Min(SX1, SX2) > FWidth + 16) or
           (Max(SY1, SY2) < -16) or (Min(SY1, SY2) > FHeight + 16) then
          Continue;

        Windows.MoveToEx(DC, SX1, SY1, nil);
        Windows.LineTo(DC, SX2, SY2);
      end;
    finally
      Windows.SelectObject(DC, OldPen);
    end;

    OldPen := Windows.SelectObject(DC, FPenConduitInner);
    try
      for I := 0 to ASnap.BulkheadCount - 1 do
      begin
        IdxA := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[I].ModuleAUID);
        IdxB := FindModuleIndexByUID(ASnap, ASnap.Bulkheads[I].ModuleBUID);
        if (IdxA < 0) or (IdxB < 0) then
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

        SX1 := Round(AX); SY1 := Round(AY);
        SX2 := Round(BX); SY2 := Round(BY);

        if (Max(SX1, SX2) < -16) or (Min(SX1, SX2) > FWidth + 16) or
           (Max(SY1, SY2) < -16) or (Min(SY1, SY2) > FHeight + 16) then
          Continue;

        Windows.MoveToEx(DC, SX1, SY1, nil);
        Windows.LineTo(DC, SX2, SY2);
      end;
    finally
      Windows.SelectObject(DC, OldPen);
    end;
  end;

  FLastTopoVersion := ASnap.TopologyVersion;
  FStaticDirty     := False;
  Inc(FStaticRebuilds);
end;

function TLayerCache.PrepareFrame(
  AWidth, AHeight: Integer;
  const ASnap: TSimSnapshot;
  ACamera: TCamera2D;
  AShowGrid: Boolean;
  AAnimTimeSec: Single
): Boolean;
begin
  if not EnsureSize(AWidth, AHeight) then
    Exit(False);

  if ACamera <> nil then
    ACamera.SetViewportSize(FWidth, FHeight);

  if FBackdropDirty or (ASnap.OrbitPhase <> FLastOrbitPhase) then
    RebuildBackdrop(ASnap.OrbitPhase);

  if FGridDirty or (AShowGrid <> FLastShowGrid) or
     ((ACamera <> nil) and (ACamera.TransformVersion <> FLastCamVersion)) then
    RebuildGridLayer(ACamera, AShowGrid);

  if FStaticDirty or (ASnap.TopologyVersion <> FLastTopoVersion) then
    RebuildStaticLayer(ASnap, ACamera);

  // Seed final active BackBuffer in one O(1) Win32 BitBlt
  Windows.BitBlt(
    FBackBuffer.Canvas.Handle,
    0, 0, FWidth, FHeight,
    FStaticBmp.Canvas.Handle,
    0, 0,
    SRCCOPY
  );

  // Overlay animated star twinkle into BackBuffer (keeps Backdrop/Grid/Static cached)
  RenderTwinklingStars(FBackBuffer.Canvas.Handle, ASnap.OrbitPhase, AAnimTimeSec);

  Result := True;
end;

procedure TLayerCache.Present(ATargetDC: HDC; ADestX, ADestY: Integer);
begin
  if (ATargetDC = 0) or (FWidth <= 0) or (FHeight <= 0) then
    Exit;

  Windows.BitBlt(
    ATargetDC,
    ADestX, ADestY, FWidth, FHeight,
    FBackBuffer.Canvas.Handle,
    0, 0,
    SRCCOPY
  );
end;

function TLayerCache.GetBackBufferDC: HDC;
begin
  Result := FBackBuffer.Canvas.Handle;
end;

function TLayerCache.GetBackBufferCanvas: TCanvas;
begin
  Result := FBackBuffer.Canvas;
end;

end.
