unit uAssetSprites;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  Classes,
  SysUtils,
  Math,
  Graphics,
  GraphType,
  uConstants,
  uTypes;

type
  TSpriteIconId = (
    siWarning,
    siCritical,
    siPowerOff,
    siLeak,
    siRepair,
    siRadiation,
    siResearch,
    siThruster
  );

  { TAssetSprites
    Zero-allocation runtime sprite cache for HELIOS-IV Win32 rendering.
    Bakes anti-aliased aerospace CAD schematic sprites into premultiplied
    32-bit BGRA Win32 DIBs once at startup (with optional PNG disk overrides),
    and blits them at 60 FPS using hardware-accelerated msimg32 AlphaBlend. }
  TAssetSprites = class
  private
    FInitialized: Boolean;
    FSpritesDir: string;

    FModuleSprites: array[TModuleType] of TBitmap;
    FCrewSprites: array[TCrewTaskType] of TBitmap;
    FCrewEVASprite: TBitmap;
    FIconSprites: array[TSpriteIconId] of TBitmap;

    FSolarWingSprite: TBitmap;
    FRadiatorWingSprite: TBitmap;
    FBulkheadOpenSprite: TBitmap;
    FBulkheadClosedSprite: TBitmap;
    FThrusterPlumeSprite: TBitmap;

    function CreateBlankDIB(AWidth, AHeight: Integer): TBitmap;
    function TryLoadOverridePNG(const AFileName: string; AWidth, AHeight: Integer): TBitmap;

    function BakeModuleSprite(AModType: TModuleType): TBitmap;
    function BakeSolarWingSprite: TBitmap;
    function BakeRadiatorWingSprite: TBitmap;
    function BakeBulkheadSprite(AIsOpen: Boolean): TBitmap;
    function BakeCrewSprite(ATask: TCrewTaskType; AIsEVA: Boolean): TBitmap;
    function BakeIconSprite(AIcon: TSpriteIconId): TBitmap;
    function BakeThrusterPlumeSprite: TBitmap;

    procedure FreeAllSprites;
  public
    constructor Create;
    destructor Destroy; override;

    // Bakes all procedural sprites (loading PNG overrides from ASpritesDir if present).
    procedure Initialize(const ASpritesDir: string = '');

    // Fast Win32 premultiplied alpha blit primitive (zero per-frame heap allocation).
    class function BlitBitmap(
      ADestDC: HDC;
      ABmp: TBitmap;
      ADestX, ADestY, ADestW, ADestH: Integer;
      AOpacity: Byte = 255
    ): Boolean; static; inline;

    // Convenience typed blitters for uStationRenderer hot loops.
    procedure DrawModule(
      ADestDC: HDC;
      AModType: TModuleType;
      const ADestRect: TRect;
      AOpacity: Byte = 255
    ); inline;
    procedure DrawBulkhead(
      ADestDC: HDC;
      AIsOpen: Boolean;
      const ADestRect: TRect;
      AOpacity: Byte = 255
    ); inline;
    procedure DrawCrew(
      ADestDC: HDC;
      ATask: TCrewTaskType;
      AIsEVA: Boolean;
      ACenterX, ACenterY, ASize: Integer;
      AOpacity: Byte = 255
    ); inline;
    procedure DrawIcon(
      ADestDC: HDC;
      AIcon: TSpriteIconId;
      ACenterX, ACenterY, ASize: Integer;
      AOpacity: Byte = 255
    ); inline;

    function GetModuleSprite(AModType: TModuleType): TBitmap; inline;
    function GetCrewSprite(ATask: TCrewTaskType; AIsEVA: Boolean): TBitmap; inline;
    function GetIconSprite(AIcon: TSpriteIconId): TBitmap; inline;

    property IsInitialized: Boolean read FInitialized;
    property SolarWingSprite: TBitmap read FSolarWingSprite;
    property RadiatorWingSprite: TBitmap read FRadiatorWingSprite;
    property BulkheadOpenSprite: TBitmap read FBulkheadOpenSprite;
    property BulkheadClosedSprite: TBitmap read FBulkheadClosedSprite;
    property ThrusterPlumeSprite: TBitmap read FThrusterPlumeSprite;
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
  SPRITE_MOD_SIZE   = 128;
  SPRITE_WING_W     = 128;
  SPRITE_WING_H     = 48;
  SPRITE_BH_SIZE    = 32;
  SPRITE_CREW_SIZE  = 32;
  SPRITE_ICON_SIZE  = 32;
  SPRITE_PLUME_W    = 64;
  SPRITE_PLUME_H    = 32;

type
  PBGRAPixel = ^TBGRAPixel;
  TBGRAPixel = packed record
    B, G, R, A: Byte;
  end;

  // Lightweight stack-allocated view over a 32-bit DIB buffer for fast baking
  TPixelSurface = record
    BasePtr: PByte;
    Width: Integer;
    Height: Integer;
    Stride: PtrInt;
    BottomUp: Boolean;
  end;

function RGBA(AR, AG, AB: Byte; AA: Byte = 255): TBGRAPixel; inline;
begin
  Result.R := AR;
  Result.G := AG;
  Result.B := AB;
  Result.A := AA;
end;

function InitSurface(ABmp: TBitmap): TPixelSurface; inline;
begin
  Result.BasePtr  := ABmp.RawImage.Data;
  Result.Width    := ABmp.Width;
  Result.Height   := ABmp.Height;
  Result.Stride   := ABmp.RawImage.Description.BytesPerLine;
  Result.BottomUp := (ABmp.RawImage.Description.LineOrder = riloBottomToTop);
end;

function GetPixelPtr(const ASurf: TPixelSurface; AX, AY: Integer): PBGRAPixel; inline;
var
  RowOffset: PtrInt;
begin
  if ASurf.BottomUp then
    RowOffset := PtrInt(ASurf.Height - 1 - AY) * ASurf.Stride
  else
    RowOffset := PtrInt(AY) * ASurf.Stride;
  Result := PBGRAPixel(ASurf.BasePtr + RowOffset + (PtrInt(AX) shl 2));
end;

procedure ClearSurface(const ASurf: TPixelSurface);
begin
  if (ASurf.BasePtr <> nil) and (ASurf.Height > 0) and (ASurf.Stride > 0) then
    FillChar(ASurf.BasePtr^, SizeUInt(ASurf.Height) * SizeUInt(ASurf.Stride), 0);
end;

// Standard non-premultiplied Porter-Duff "over" blend into straight-alpha baking buffer
procedure BlendPixel(const ASurf: TPixelSurface; AX, AY: Integer; AC: TBGRAPixel; ACoverage: Single = 1.0); inline;
var
  Dst: PBGRAPixel;
  SrcA, InvA, OutA: Integer;
begin
  if (AX < 0) or (AY < 0) or (AX >= ASurf.Width) or (AY >= ASurf.Height) or (ACoverage <= 0.0) then
    Exit;

  if ACoverage >= 1.0 then
    SrcA := AC.A
  else
    SrcA := Round(AC.A * ACoverage);

  if SrcA <= 0 then
    Exit;

  Dst := GetPixelPtr(ASurf, AX, AY);
  if (SrcA >= 255) or (Dst^.A = 0) then
  begin
    Dst^.R := AC.R;
    Dst^.G := AC.G;
    Dst^.B := AC.B;
    Dst^.A := Byte(SrcA);
    Exit;
  end;

  InvA := 255 - SrcA;
  OutA := SrcA + ((Dst^.A * InvA) div 255);
  if OutA <= 0 then
    Exit;

  Dst^.R := Byte((AC.R * SrcA + ((Dst^.R * Dst^.A * InvA) div 255)) div OutA);
  Dst^.G := Byte((AC.G * SrcA + ((Dst^.G * Dst^.A * InvA) div 255)) div OutA);
  Dst^.B := Byte((AC.B * SrcA + ((Dst^.B * Dst^.A * InvA) div 255)) div OutA);
  Dst^.A := Byte(OutA);
end;

// Converts straight-alpha baking surface to premultiplied BGRA required by AlphaBlend
procedure PremultiplySurface(const ASurf: TPixelSurface);
var
  X, Y: Integer;
  P: PBGRAPixel;
  A: Cardinal;
begin
  for Y := 0 to ASurf.Height - 1 do
  begin
    P := GetPixelPtr(ASurf, 0, Y);
    for X := 0 to ASurf.Width - 1 do
    begin
      A := P^.A;
      if A = 0 then
      begin
        P^.R := 0;
        P^.G := 0;
        P^.B := 0;
      end
      else if A < 255 then
      begin
        P^.R := Byte((Cardinal(P^.R) * A + 127) div 255);
        P^.G := Byte((Cardinal(P^.G) * A + 127) div 255);
        P^.B := Byte((Cardinal(P^.B) * A + 127) div 255);
      end;
      Inc(P);
    end;
  end;
end;

procedure FillRect(const ASurf: TPixelSurface; AX1, AY1, AX2, AY2: Integer; AC: TBGRAPixel);
var
  X, Y, L, T, R, B: Integer;
begin
  L := Max(0, AX1);
  T := Max(0, AY1);
  R := Min(ASurf.Width - 1, AX2);
  B := Min(ASurf.Height - 1, AY2);
  for Y := T to B do
    for X := L to R do
      BlendPixel(ASurf, X, Y, AC);
end;

procedure StrokeRect(const ASurf: TPixelSurface; AX1, AY1, AX2, AY2, AThick: Integer; AC: TBGRAPixel);
begin
  if AThick <= 0 then
    Exit;
  FillRect(ASurf, AX1, AY1, AX2, AY1 + AThick - 1, AC);
  FillRect(ASurf, AX1, AY2 - AThick + 1, AX2, AY2, AC);
  FillRect(ASurf, AX1, AY1 + AThick, AX1 + AThick - 1, AY2 - AThick, AC);
  FillRect(ASurf, AX2 - AThick + 1, AY1 + AThick, AX2, AY2 - AThick, AC);
end;

procedure FillRoundRectAA(
  const ASurf: TPixelSurface;
  AX1, AY1, AX2, AY2, ARadius: Single;
  AFill, ABorder: TBGRAPixel;
  ABorderWidth: Single = 1.5
);
var
  X, Y, MinX, MinY, MaxX, MaxY: Integer;
  HalfW, HalfH, Cx, Cy, Qx, Qy, Dist, InnerEdge: Single;
  FillCov, BorderCov: Single;
begin
  Cx := (AX1 + AX2) * 0.5;
  Cy := (AY1 + AY2) * 0.5;
  HalfW := Max(0.0, (AX2 - AX1) * 0.5 - ARadius);
  HalfH := Max(0.0, (AY2 - AY1) * 0.5 - ARadius);

  MinX := Max(0, Floor(AX1 - 2));
  MinY := Max(0, Floor(AY1 - 2));
  MaxX := Min(ASurf.Width - 1, Ceil(AX2 + 2));
  MaxY := Min(ASurf.Height - 1, Ceil(AY2 + 2));

  for Y := MinY to MaxY do
  begin
    Qy := Abs(Y + 0.5 - Cy) - HalfH;
    for X := MinX to MaxX do
    begin
      Qx := Abs(X + 0.5 - Cx) - HalfW;
      Dist := Sqrt(Sqr(Max(Qx, 0.0)) + Sqr(Max(Qy, 0.0))) + Min(Max(Qx, Qy), 0.0) - ARadius;

      if Dist < 0.75 then
      begin
        FillCov := EnsureRange(0.5 - Dist, 0.0, 1.0);
        if AFill.A > 0 then
          BlendPixel(ASurf, X, Y, AFill, FillCov);

        if (ABorder.A > 0) and (ABorderWidth > 0.0) then
        begin
          InnerEdge := Dist + ABorderWidth;
          if InnerEdge > -0.75 then
          begin
            BorderCov := Min(FillCov, EnsureRange(InnerEdge + 0.5, 0.0, 1.0));
            BlendPixel(ASurf, X, Y, ABorder, BorderCov);
          end;
        end;
      end;
    end;
  end;
end;

procedure FillCircleAA(
  const ASurf: TPixelSurface;
  ACx, ACy, ARadius: Single;
  AFill, ABorder: TBGRAPixel;
  ABorderWidth: Single = 1.5
);
var
  X, Y, MinX, MinY, MaxX, MaxY: Integer;
  Dx, Dy, Dist, FillCov, BorderCov: Single;
begin
  MinX := Max(0, Floor(ACx - ARadius - 2));
  MinY := Max(0, Floor(ACy - ARadius - 2));
  MaxX := Min(ASurf.Width - 1, Ceil(ACx + ARadius + 2));
  MaxY := Min(ASurf.Height - 1, Ceil(ACy + ARadius + 2));

  for Y := MinY to MaxY do
  begin
    Dy := Y + 0.5 - ACy;
    for X := MinX to MaxX do
    begin
      Dx := X + 0.5 - ACx;
      Dist := Sqrt(Dx * Dx + Dy * Dy) - ARadius;
      if Dist < 0.75 then
      begin
        FillCov := EnsureRange(0.5 - Dist, 0.0, 1.0);
        if AFill.A > 0 then
          BlendPixel(ASurf, X, Y, AFill, FillCov);

        if (ABorder.A > 0) and (ABorderWidth > 0.0) then
        begin
          if (Dist + ABorderWidth) > -0.75 then
          begin
            BorderCov := Min(FillCov, EnsureRange(Dist + ABorderWidth + 0.5, 0.0, 1.0));
            BlendPixel(ASurf, X, Y, ABorder, BorderCov);
          end;
        end;
      end;
    end;
  end;
end;

procedure DrawLineAA(
  const ASurf: TPixelSurface;
  AX1, AY1, AX2, AY2, AWidth: Single;
  AC: TBGRAPixel
);
var
  X, Y, MinX, MinY, MaxX, MaxY: Integer;
  Dx, Dy, LenSq, T, ProjX, ProjY, Dist, HalfW, Cov: Single;
begin
  HalfW := Max(0.5, AWidth * 0.5);
  MinX := Max(0, Floor(Min(AX1, AX2) - HalfW - 2));
  MinY := Max(0, Floor(Min(AY1, AY2) - HalfW - 2));
  MaxX := Min(ASurf.Width - 1, Ceil(Max(AX1, AX2) + HalfW + 2));
  MaxY := Min(ASurf.Height - 1, Ceil(Max(AY1, AY2) + HalfW + 2));

  Dx := AX2 - AX1;
  Dy := AY2 - AY1;
  LenSq := Dx * Dx + Dy * Dy;

  for Y := MinY to MaxY do
    for X := MinX to MaxX do
    begin
      if LenSq < 1e-5 then
        T := 0.0
      else
        T := EnsureRange(((X + 0.5 - AX1) * Dx + (Y + 0.5 - AY1) * Dy) / LenSq, 0.0, 1.0);

      ProjX := AX1 + T * Dx;
      ProjY := AY1 + T * Dy;
      Dist := Sqrt(Sqr(X + 0.5 - ProjX) + Sqr(Y + 0.5 - ProjY)) - HalfW;
      if Dist < 0.75 then
      begin
        Cov := EnsureRange(0.5 - Dist, 0.0, 1.0);
        BlendPixel(ASurf, X, Y, AC, Cov);
      end;
    end;
end;

procedure DrawDockingCollars(const ASurf: TPixelSurface; ACollarFill, ACollarRim: TBGRAPixel);
begin
  // Standard 4-way orbital docking ports (N, S, E, W)
  FillRoundRectAA(ASurf, 46, 2, 82, 16, 3, ACollarFill, ACollarRim, 1.2);
  FillRoundRectAA(ASurf, 46, 112, 82, 126, 3, ACollarFill, ACollarRim, 1.2);
  FillRoundRectAA(ASurf, 2, 46, 16, 82, 3, ACollarFill, ACollarRim, 1.2);
  FillRoundRectAA(ASurf, 112, 46, 126, 82, 3, ACollarFill, ACollarRim, 1.2);
end;

{ TAssetSprites }

constructor TAssetSprites.Create;
begin
  inherited Create;
  FInitialized := False;
  FSpritesDir := '';
  FillChar(FModuleSprites, SizeOf(FModuleSprites), 0);
  FillChar(FCrewSprites, SizeOf(FCrewSprites), 0);
  FillChar(FIconSprites, SizeOf(FIconSprites), 0);
  FCrewEVASprite := nil;
  FSolarWingSprite := nil;
  FRadiatorWingSprite := nil;
  FBulkheadOpenSprite := nil;
  FBulkheadClosedSprite := nil;
  FThrusterPlumeSprite := nil;
end;

destructor TAssetSprites.Destroy;
begin
  FreeAllSprites;
  inherited Destroy;
end;

procedure TAssetSprites.FreeAllSprites;
var
  MT: TModuleType;
  CT: TCrewTaskType;
  IC: TSpriteIconId;
begin
  for MT := Low(TModuleType) to High(TModuleType) do
    FreeAndNil(FModuleSprites[MT]);

  for CT := Low(TCrewTaskType) to High(TCrewTaskType) do
    FreeAndNil(FCrewSprites[CT]);

  for IC := Low(TSpriteIconId) to High(TSpriteIconId) do
    FreeAndNil(FIconSprites[IC]);

  FreeAndNil(FCrewEVASprite);
  FreeAndNil(FSolarWingSprite);
  FreeAndNil(FRadiatorWingSprite);
  FreeAndNil(FBulkheadOpenSprite);
  FreeAndNil(FBulkheadClosedSprite);
  FreeAndNil(FThrusterPlumeSprite);
  FInitialized := False;
end;

function TAssetSprites.CreateBlankDIB(AWidth, AHeight: Integer): TBitmap;
begin
  Result := TBitmap.Create;
  Result.PixelFormat := pf32bit;
  Result.SetSize(AWidth, AHeight);
end;

function TAssetSprites.TryLoadOverridePNG(
  const AFileName: string;
  AWidth, AHeight: Integer
): TBitmap;
var
  FullPath: string;
  Png: TPortableNetworkGraphic;
  Surf: TPixelSurface;
begin
  Result := nil;
  if FSpritesDir = '' then
    Exit;

  FullPath := FSpritesDir + AFileName;
  if not FileExists(FullPath) then
    Exit;

  Png := TPortableNetworkGraphic.Create;
  try
    try
      Png.LoadFromFile(FullPath);
      Result := CreateBlankDIB(AWidth, AHeight);
      Result.Canvas.StretchDraw(Rect(0, 0, AWidth, AHeight), Png);
      Result.BeginUpdate(False);
      try
        Surf := InitSurface(Result);
        PremultiplySurface(Surf);
      finally
        Result.EndUpdate(False);
      end;
      if Result.Handle = 0 then
        FreeAndNil(Result);
    except
      FreeAndNil(Result);
    end;
  finally
    Png.Free;
  end;
end;

function TAssetSprites.BakeModuleSprite(AModType: TModuleType): TBitmap;
var
  OverrideName: string;
  Surf: TPixelSurface;
  HullDark, HullMid, HullLight, RimCol, AccentCol, DetailCol: TBGRAPixel;
  I: Integer;
begin
  OverrideName := 'mod_' + LowerCase(ModuleTypeToCode(AModType)) + '.png';
  Result := TryLoadOverridePNG(OverrideName, SPRITE_MOD_SIZE, SPRITE_MOD_SIZE);
  if Result <> nil then
    Exit;

  Result := CreateBlankDIB(SPRITE_MOD_SIZE, SPRITE_MOD_SIZE);
  Result.BeginUpdate(False);
  try
    Surf := InitSurface(Result);
    ClearSurface(Surf);

    HullDark  := RGBA(24, 34, 48, 255);
    HullMid   := RGBA(38, 52, 72, 255);
    HullLight := RGBA(58, 76, 102, 255);
    RimCol    := RGBA(116, 148, 184, 255);
    DetailCol := RGBA(18, 26, 38, 220);

    case AModType of
      mtCore:
        begin
          AccentCol := RGBA(0, 210, 240, 255);
          DrawDockingCollars(Surf, HullDark, RimCol);
          FillRoundRectAA(Surf, 14, 14, 114, 114, 16, HullMid, RimCol, 2.2);
          FillRoundRectAA(Surf, 24, 24, 104, 104, 10, HullDark, HullLight, 1.5);
          // Central radiation shelter core ring
          FillCircleAA(Surf, 64, 64, 26, RGBA(30, 48, 68, 255), AccentCol, 2.2);
          FillCircleAA(Surf, 64, 64, 12, RGBA(18, 32, 48, 255), RGBA(110, 235, 255, 255), 1.5);
          // Structural diagonal braces & thruster nozzles
          DrawLineAA(Surf, 28, 28, 45, 45, 2.0, HullLight);
          DrawLineAA(Surf, 100, 28, 83, 45, 2.0, HullLight);
          DrawLineAA(Surf, 28, 100, 45, 83, 2.0, HullLight);
          DrawLineAA(Surf, 100, 100, 83, 83, 2.0, HullLight);
          FillRoundRectAA(Surf, 22, 58, 32, 70, 2, AccentCol, RimCol, 1.0);
          FillRoundRectAA(Surf, 96, 58, 106, 70, 2, AccentCol, RimCol, 1.0);
        end;

      mtNode:
        begin
          AccentCol := RGBA(96, 196, 255, 255);
          DrawDockingCollars(Surf, HullMid, RimCol);
          // Cross-shaped pressurized docking junction
          FillRoundRectAA(Surf, 22, 22, 106, 106, 22, HullMid, RimCol, 2.0);
          FillCircleAA(Surf, 64, 64, 28, HullDark, HullLight, 1.8);
          // EVA airlock hatch ring
          FillCircleAA(Surf, 64, 64, 15, RGBA(44, 62, 84, 255), AccentCol, 2.0);
          DrawLineAA(Surf, 54, 64, 74, 64, 1.8, RimCol);
          DrawLineAA(Surf, 64, 54, 64, 74, 1.8, RimCol);
        end;

      mtHab:
        begin
          AccentCol := RGBA(255, 196, 86, 255);
          DrawDockingCollars(Surf, HullDark, RimCol);
          FillRoundRectAA(Surf, 12, 20, 116, 108, 14, HullMid, RimCol, 2.0);
          // Pressurized cabin ribs
          FillRect(Surf, 38, 22, 41, 106, DetailCol);
          FillRect(Surf, 87, 22, 90, 106, DetailCol);
          // Warm illuminated habitation viewports
          FillRoundRectAA(Surf, 22, 34, 34, 52, 3, AccentCol, HullDark, 1.2);
          FillRoundRectAA(Surf, 22, 76, 34, 94, 3, AccentCol, HullDark, 1.2);
          FillRoundRectAA(Surf, 94, 34, 106, 52, 3, AccentCol, HullDark, 1.2);
          FillRoundRectAA(Surf, 94, 76, 106, 94, 3, AccentCol, HullDark, 1.2);
          // Central ECLSS air handler bay
          FillRoundRectAA(Surf, 46, 36, 82, 92, 6, HullDark, RGBA(90, 180, 210, 255), 1.6);
          for I := 0 to 4 do
            FillRect(Surf, 52, 44 + I * 9, 76, 47 + I * 9, RGBA(76, 130, 165, 220));
        end;

      mtSolar:
        begin
          AccentCol := RGBA(240, 180, 50, 255);
          // Unpressurized metallic truss framework
          StrokeRect(Surf, 44, 12, 84, 116, 3, RimCol);
          StrokeRect(Surf, 12, 44, 116, 84, 3, RimCol);
          // Diagonal lattice bars
          DrawLineAA(Surf, 46, 14, 82, 46, 2.0, HullLight);
          DrawLineAA(Surf, 82, 14, 46, 46, 2.0, HullLight);
          DrawLineAA(Surf, 46, 82, 82, 114, 2.0, HullLight);
          DrawLineAA(Surf, 82, 82, 46, 114, 2.0, HullLight);
          // Central rotary alpha-gimbal & battery capacitor block
          FillRoundRectAA(Surf, 38, 38, 90, 90, 8, HullDark, AccentCol, 2.2);
          FillCircleAA(Surf, 64, 64, 16, RGBA(64, 84, 110, 255), AccentCol, 2.0);
          FillCircleAA(Surf, 64, 64, 6, AccentCol, HullDark, 1.0);
        end;

      mtATCS:
        begin
          AccentCol := RGBA(255, 128, 56, 255);
          DrawDockingCollars(Surf, HullDark, RimCol);
          FillRoundRectAA(Surf, 16, 18, 112, 110, 10, HullMid, RimCol, 2.0);
          // Twin thermal pump cylinders
          FillRoundRectAA(Surf, 24, 28, 58, 100, 8, HullDark, AccentCol, 1.8);
          FillRoundRectAA(Surf, 70, 28, 104, 100, 8, HullDark, AccentCol, 1.8);
          // Coolant manifold louvers
          for I := 0 to 5 do
          begin
            FillRect(Surf, 30, 38 + I * 10, 52, 42 + I * 10, RGBA(230, 116, 52, 220));
            FillRect(Surf, 76, 38 + I * 10, 98, 42 + I * 10, RGBA(230, 116, 52, 220));
          end;
          FillCircleAA(Surf, 64, 64, 10, HullLight, AccentCol, 2.0);
        end;

      mtSciLab:
        begin
          AccentCol := RGBA(70, 165, 255, 255);
          DrawDockingCollars(Surf, HullDark, RimCol);
          FillRoundRectAA(Surf, 14, 16, 114, 112, 12, HullMid, RimCol, 2.0);
          // Precision lab bench bays
          FillRoundRectAA(Surf, 22, 24, 106, 50, 5, HullDark, AccentCol, 1.5);
          FillRoundRectAA(Surf, 22, 78, 106, 104, 5, HullDark, AccentCol, 1.5);
          // Central optical/microgravity containment ring
          FillCircleAA(Surf, 64, 64, 16, RGBA(20, 48, 86, 255), RGBA(120, 210, 255, 255), 2.2);
          FillCircleAA(Surf, 64, 64, 6, RGBA(170, 235, 255, 255), AccentCol, 1.0);
          // Status rack LEDs
          for I := 0 to 3 do
          begin
            FillRect(Surf, 30 + I * 18, 34, 40 + I * 18, 40, AccentCol);
            FillRect(Surf, 30 + I * 18, 88, 40 + I * 18, 94, AccentCol);
          end;
        end;

      mtBioLab:
        begin
          AccentCol := RGBA(52, 214, 132, 255);
          DrawDockingCollars(Surf, HullDark, RimCol);
          FillRoundRectAA(Surf, 14, 16, 114, 112, 14, HullMid, RimCol, 2.0);
          // Hydroponic growth chambers (emerald bio-lit strips)
          FillRoundRectAA(Surf, 24, 26, 56, 102, 8, RGBA(18, 54, 40, 255), AccentCol, 1.8);
          FillRoundRectAA(Surf, 72, 26, 104, 102, 8, RGBA(18, 54, 40, 255), AccentCol, 1.8);
          for I := 0 to 3 do
          begin
            FillRoundRectAA(Surf, 30, 34 + I * 16, 50, 44 + I * 16, 3, AccentCol, DetailCol, 1.0);
            FillRoundRectAA(Surf, 78, 34 + I * 16, 98, 44 + I * 16, 3, AccentCol, DetailCol, 1.0);
          end;
          // Central water circulation spine
          FillRect(Surf, 61, 24, 67, 104, RGBA(60, 175, 235, 230));
        end;

      mtCryo:
        begin
          AccentCol := RGBA(128, 224, 255, 255);
          DrawDockingCollars(Surf, HullDark, RimCol);
          FillRoundRectAA(Surf, 16, 16, 112, 112, 10, HullDark, RimCol, 2.0);
          // 4 pressurized cryogenic spheres (O2, H2O, Hydrazine, Spares)
          FillCircleAA(Surf, 44, 44, 18, RGBA(44, 78, 108, 255), AccentCol, 2.0);
          FillCircleAA(Surf, 84, 44, 18, RGBA(44, 78, 108, 255), AccentCol, 2.0);
          FillCircleAA(Surf, 44, 84, 18, RGBA(66, 76, 94, 255), RGBA(240, 175, 76, 255), 2.0);
          FillCircleAA(Surf, 84, 84, 18, RGBA(54, 70, 92, 255), RimCol, 2.0);
          // Central cryogenic valve junction
          FillCircleAA(Surf, 64, 64, 9, HullLight, AccentCol, 1.6);
        end;
    end;

    PremultiplySurface(Surf);
  finally
    Result.EndUpdate(False);
  end;
  if Result.Handle = 0 then;
end;

function TAssetSprites.BakeSolarWingSprite: TBitmap;
var
  Surf: TPixelSurface;
  I: Integer;
  CellFill, CellLine, FrameCol: TBGRAPixel;
begin
  Result := TryLoadOverridePNG('wing_solar.png', SPRITE_WING_W, SPRITE_WING_H);
  if Result <> nil then
    Exit;

  Result := CreateBlankDIB(SPRITE_WING_W, SPRITE_WING_H);
  Result.BeginUpdate(False);
  try
    Surf := InitSurface(Result);
    ClearSurface(Surf);

    CellFill := RGBA(22, 58, 128, 245);
    CellLine := RGBA(68, 138, 235, 220);
    FrameCol := RGBA(190, 165, 92, 255);

    FillRoundRectAA(Surf, 2, 3, SPRITE_WING_W - 3, SPRITE_WING_H - 4, 3, CellFill, FrameCol, 2.0);
    // Horizontal copper bus bar
    FillRect(Surf, 4, (SPRITE_WING_H div 2) - 1, SPRITE_WING_W - 5, (SPRITE_WING_H div 2) + 1, FrameCol);

    // Photovoltaic cell subdivisions
    for I := 1 to 7 do
      FillRect(Surf, I * 16, 5, I * 16 + 1, SPRITE_WING_H - 6, CellLine);
    FillRect(Surf, 4, 13, SPRITE_WING_W - 5, 14, CellLine);
    FillRect(Surf, 4, SPRITE_WING_H - 15, SPRITE_WING_W - 5, SPRITE_WING_H - 14, CellLine);

    PremultiplySurface(Surf);
  finally
    Result.EndUpdate(False);
  end;
  if Result.Handle = 0 then;
end;

function TAssetSprites.BakeRadiatorWingSprite: TBitmap;
var
  Surf: TPixelSurface;
  I: Integer;
  PanelFill, LouverCol, FrameCol: TBGRAPixel;
begin
  Result := TryLoadOverridePNG('wing_radiator.png', SPRITE_WING_W, SPRITE_WING_H);
  if Result <> nil then
    Exit;

  Result := CreateBlankDIB(SPRITE_WING_W, SPRITE_WING_H);
  Result.BeginUpdate(False);
  try
    Surf := InitSurface(Result);
    ClearSurface(Surf);

    PanelFill := RGBA(186, 198, 214, 245);
    LouverCol := RGBA(112, 130, 152, 220);
    FrameCol  := RGBA(230, 126, 62, 255);

    FillRoundRectAA(Surf, 2, 5, SPRITE_WING_W - 3, SPRITE_WING_H - 6, 3, PanelFill, FrameCol, 1.8);
    // Thermal rejection fin ribs
    for I := 1 to 11 do
      FillRect(Surf, I * 10 + 4, 7, I * 10 + 5, SPRITE_WING_H - 8, LouverCol);
    // Central ammonia coolant feed pipe
    FillRect(Surf, 4, (SPRITE_WING_H div 2) - 2, SPRITE_WING_W - 5, (SPRITE_WING_H div 2) + 2, FrameCol);

    PremultiplySurface(Surf);
  finally
    Result.EndUpdate(False);
  end;
  if Result.Handle = 0 then;
end;

function TAssetSprites.BakeBulkheadSprite(AIsOpen: Boolean): TBitmap;
var
  Surf: TPixelSurface;
  BgCol, RimCol, AccentCol: TBGRAPixel;
begin
  Result := CreateBlankDIB(SPRITE_BH_SIZE, SPRITE_BH_SIZE);
  Result.BeginUpdate(False);
  try
    Surf := InitSurface(Result);
    ClearSurface(Surf);

    if AIsOpen then
    begin
      BgCol     := RGBA(24, 52, 68, 235);
      RimCol    := RGBA(72, 210, 175, 255);
      AccentCol := RGBA(120, 245, 215, 255);
      FillRoundRectAA(Surf, 4, 4, 28, 28, 5, BgCol, RimCol, 2.0);
      // Open air corridor pass-through chevrons
      DrawLineAA(Surf, 10, 16, 22, 16, 2.2, AccentCol);
      FillCircleAA(Surf, 16, 16, 3.5, AccentCol, BgCol, 0.8);
    end
    else
    begin
      BgCol     := RGBA(68, 22, 28, 245);
      RimCol    := RGBA(245, 86, 86, 255);
      AccentCol := RGBA(255, 196, 84, 255);
      FillRoundRectAA(Surf, 3, 3, 29, 29, 5, BgCol, RimCol, 2.4);
      // Sealed blast bulkhead crossbars
      DrawLineAA(Surf, 9, 9, 23, 23, 2.6, AccentCol);
      DrawLineAA(Surf, 23, 9, 9, 23, 2.6, AccentCol);
    end;

    PremultiplySurface(Surf);
  finally
    Result.EndUpdate(False);
  end;
  if Result.Handle = 0 then;
end;

function TAssetSprites.BakeCrewSprite(ATask: TCrewTaskType; AIsEVA: Boolean): TBitmap;
var
  Surf: TPixelSurface;
  RingCol, SuitCol, VisorCol: TBGRAPixel;
begin
  Result := CreateBlankDIB(SPRITE_CREW_SIZE, SPRITE_CREW_SIZE);
  Result.BeginUpdate(False);
  try
    Surf := InitSurface(Result);
    ClearSurface(Surf);

    if AIsEVA then
    begin
      RingCol  := RGBA(255, 168, 46, 255);
      SuitCol  := RGBA(238, 244, 252, 255);
      VisorCol := RGBA(240, 180, 42, 255); // Gold EVA sun visor
    end
    else
    begin
      SuitCol  := RGBA(36, 54, 76, 255);
      VisorCol := RGBA(140, 228, 255, 255);
      case ATask of
        ctIdle:           RingCol := RGBA(140, 175, 210, 255);
        ctRest:           RingCol := RGBA(86, 214, 148, 255);
        ctRepairInternal: RingCol := RGBA(255, 196, 68, 255);
        ctRepairEVA:      RingCol := RGBA(255, 142, 54, 255);
        ctResearch:       RingCol := RGBA(90, 176, 255, 255);
        ctShelter:        RingCol := RGBA(248, 102, 102, 255);
      else
        RingCol := RGBA(160, 180, 200, 255);
      end;
    end;

    // Soft dark halo for visibility against schematic modules
    FillCircleAA(Surf, 16, 16, 14.0, RGBA(8, 14, 22, 185), RGBA(0, 0, 0, 0), 0.0);
    // Main crew pip + task status ring
    FillCircleAA(Surf, 16, 16, 11.2, SuitCol, RingCol, 2.4);
    // Astronaut helmet visor highlight
    FillRoundRectAA(Surf, 10.5, 11.0, 21.5, 18.5, 3.2, VisorCol, RGBA(18, 28, 40, 210), 1.0);

    PremultiplySurface(Surf);
  finally
    Result.EndUpdate(False);
  end;
  if Result.Handle = 0 then;
end;

function TAssetSprites.BakeIconSprite(AIcon: TSpriteIconId): TBitmap;
var
  Surf: TPixelSurface;
  BgCol, RimCol, GlyphCol: TBGRAPixel;
begin
  Result := CreateBlankDIB(SPRITE_ICON_SIZE, SPRITE_ICON_SIZE);
  Result.BeginUpdate(False);
  try
    Surf := InitSurface(Result);
    ClearSurface(Surf);

    case AIcon of
      siWarning:
        begin
          BgCol    := RGBA(72, 50, 10, 235);
          RimCol   := RGBA(255, 198, 48, 255);
          GlyphCol := RGBA(255, 228, 120, 255);
          FillCircleAA(Surf, 16, 16, 13.5, BgCol, RimCol, 2.2);
          DrawLineAA(Surf, 16, 8.5, 16, 18.0, 2.8, GlyphCol);
          FillCircleAA(Surf, 16, 22.8, 1.8, GlyphCol, RGBA(0, 0, 0, 0), 0.0);
        end;

      siCritical:
        begin
          BgCol    := RGBA(88, 14, 18, 245);
          RimCol   := RGBA(255, 68, 68, 255);
          GlyphCol := RGBA(255, 235, 235, 255);
          FillCircleAA(Surf, 16, 16, 13.5, BgCol, RimCol, 2.4);
          DrawLineAA(Surf, 10.5, 10.5, 21.5, 21.5, 2.8, GlyphCol);
          DrawLineAA(Surf, 21.5, 10.5, 10.5, 21.5, 2.8, GlyphCol);
        end;

      siPowerOff:
        begin
          BgCol    := RGBA(38, 42, 52, 235);
          RimCol   := RGBA(168, 178, 194, 255);
          GlyphCol := RGBA(255, 102, 86, 255);
          FillCircleAA(Surf, 16, 16, 13.5, BgCol, RimCol, 2.0);
          // Lightning bolt crossed out
          DrawLineAA(Surf, 18, 7.5, 12.5, 16.0, 2.4, RGBA(245, 210, 74, 255));
          DrawLineAA(Surf, 12.5, 16.0, 19.5, 16.0, 2.2, RGBA(245, 210, 74, 255));
          DrawLineAA(Surf, 19.5, 16.0, 14.0, 24.5, 2.4, RGBA(245, 210, 74, 255));
          DrawLineAA(Surf, 8.5, 8.5, 23.5, 23.5, 2.4, GlyphCol);
        end;

      siLeak:
        begin
          BgCol    := RGBA(16, 48, 76, 235);
          RimCol   := RGBA(82, 210, 255, 255);
          GlyphCol := RGBA(180, 242, 255, 255);
          FillCircleAA(Surf, 16, 16, 13.5, BgCol, RimCol, 2.2);
          // Escaping gas jets
          DrawLineAA(Surf, 10, 16, 22, 10, 2.2, GlyphCol);
          DrawLineAA(Surf, 10, 16, 23, 16, 2.2, GlyphCol);
          DrawLineAA(Surf, 10, 16, 22, 22, 2.2, GlyphCol);
          FillCircleAA(Surf, 10, 16, 2.5, RimCol, RGBA(0, 0, 0, 0), 0.0);
        end;

      siRepair:
        begin
          BgCol    := RGBA(28, 48, 36, 235);
          RimCol   := RGBA(86, 224, 146, 255);
          GlyphCol := RGBA(215, 252, 228, 255);
          FillCircleAA(Surf, 16, 16, 13.5, BgCol, RimCol, 2.0);
          // Crossed wrench/spanner bar
          DrawLineAA(Surf, 10.5, 21.5, 21.5, 10.5, 3.0, GlyphCol);
          FillCircleAA(Surf, 21.0, 11.0, 3.2, GlyphCol, BgCol, 1.0);
          FillCircleAA(Surf, 11.0, 21.0, 2.6, GlyphCol, BgCol, 0.8);
        end;

      siRadiation:
        begin
          BgCol    := RGBA(78, 52, 8, 240);
          RimCol   := RGBA(255, 216, 48, 255);
          GlyphCol := RGBA(255, 216, 48, 255);
          FillCircleAA(Surf, 16, 16, 13.5, BgCol, RimCol, 2.2);
          FillCircleAA(Surf, 16, 16, 2.8, GlyphCol, RGBA(0, 0, 0, 0), 0.0);
          FillCircleAA(Surf, 16, 9.5, 3.0, GlyphCol, RGBA(0, 0, 0, 0), 0.0);
          FillCircleAA(Surf, 10.5, 19.5, 3.0, GlyphCol, RGBA(0, 0, 0, 0), 0.0);
          FillCircleAA(Surf, 21.5, 19.5, 3.0, GlyphCol, RGBA(0, 0, 0, 0), 0.0);
        end;

      siResearch:
        begin
          BgCol    := RGBA(16, 40, 74, 235);
          RimCol   := RGBA(90, 180, 255, 255);
          GlyphCol := RGBA(185, 230, 255, 255);
          FillCircleAA(Surf, 16, 16, 13.5, BgCol, RimCol, 2.0);
          // Orbital atom/flask emblem
          FillCircleAA(Surf, 16, 16, 4.0, GlyphCol, RGBA(0, 0, 0, 0), 0.0);
          FillCircleAA(Surf, 16, 16, 8.8, RGBA(0, 0, 0, 0), RimCol, 1.6);
        end;

      siThruster:
        begin
          BgCol    := RGBA(64, 28, 14, 235);
          RimCol   := RGBA(255, 146, 62, 255);
          GlyphCol := RGBA(255, 224, 150, 255);
          FillCircleAA(Surf, 16, 16, 13.5, BgCol, RimCol, 2.2);
          DrawLineAA(Surf, 16, 8.5, 16, 23.0, 2.6, GlyphCol);
          DrawLineAA(Surf, 11, 14, 16, 8.5, 2.4, GlyphCol);
          DrawLineAA(Surf, 21, 14, 16, 8.5, 2.4, GlyphCol);
        end;
    end;

    PremultiplySurface(Surf);
  finally
    Result.EndUpdate(False);
  end;
  if Result.Handle = 0 then;
end;

function TAssetSprites.BakeThrusterPlumeSprite: TBitmap;
var
  Surf: TPixelSurface;
  X, Y: Integer;
  U, V, ConeHalf, Radial, Intensity: Single;
  C: TBGRAPixel;
begin
  Result := CreateBlankDIB(SPRITE_PLUME_W, SPRITE_PLUME_H);
  Result.BeginUpdate(False);
  try
    Surf := InitSurface(Result);
    ClearSurface(Surf);

    for Y := 0 to SPRITE_PLUME_H - 1 do
    begin
      V := Abs((Y + 0.5) - (SPRITE_PLUME_H * 0.5)) / (SPRITE_PLUME_H * 0.5);
      for X := 0 to SPRITE_PLUME_W - 1 do
      begin
        // Nozzle at X = 0, plume expands and fades toward X = W - 1
        U := (X + 0.5) / SPRITE_PLUME_W;
        ConeHalf := 0.25 + 0.75 * U;
        if V <= ConeHalf then
        begin
          Radial := 1.0 - (V / ConeHalf);
          Intensity := Power(1.0 - U, 1.35) * Power(Radial, 1.4);
          if Intensity > 0.01 then
          begin
            C.R := Byte(Round(120 + 135 * Intensity));
            C.G := Byte(Round(195 + 60 * Intensity));
            C.B := 255;
            C.A := Byte(Min(255, Round(Intensity * 255.0)));
            BlendPixel(Surf, X, Y, C);
          end;
        end;
      end;
    end;

    PremultiplySurface(Surf);
  finally
    Result.EndUpdate(False);
  end;
  if Result.Handle = 0 then;
end;

procedure TAssetSprites.Initialize(const ASpritesDir: string);
var
  MT: TModuleType;
  CT: TCrewTaskType;
  IC: TSpriteIconId;
begin
  FreeAllSprites;

  if ASpritesDir <> '' then
    FSpritesDir := IncludeTrailingPathDelimiter(ASpritesDir)
  else
    FSpritesDir := '';

  for MT := Low(TModuleType) to High(TModuleType) do
    FModuleSprites[MT] := BakeModuleSprite(MT);

  for CT := Low(TCrewTaskType) to High(TCrewTaskType) do
    FCrewSprites[CT] := BakeCrewSprite(CT, False);
  FCrewEVASprite := BakeCrewSprite(ctRepairEVA, True);

  for IC := Low(TSpriteIconId) to High(TSpriteIconId) do
    FIconSprites[IC] := BakeIconSprite(IC);

  FSolarWingSprite      := BakeSolarWingSprite;
  FRadiatorWingSprite   := BakeRadiatorWingSprite;
  FBulkheadOpenSprite   := BakeBulkheadSprite(True);
  FBulkheadClosedSprite := BakeBulkheadSprite(False);
  FThrusterPlumeSprite  := BakeThrusterPlumeSprite;

  FInitialized := True;
end;

class function TAssetSprites.BlitBitmap(
  ADestDC: HDC;
  ABmp: TBitmap;
  ADestX, ADestY, ADestW, ADestH: Integer;
  AOpacity: Byte
): Boolean;
var
  BF: TBlendFunction;
begin
  if (ADestDC = 0) or (ABmp = nil) or (ADestW <= 0) or (ADestH <= 0) or (AOpacity = 0) then
    Exit(False);

  BF.BlendOp             := AC_SRC_OVER;
  BF.BlendFlags          := 0;
  BF.SourceConstantAlpha := AOpacity;
  BF.AlphaFormat         := AC_SRC_ALPHA;

  Result := Win32AlphaBlend(
    ADestDC,
    ADestX, ADestY, ADestW, ADestH,
    ABmp.Canvas.Handle,
    0, 0, ABmp.Width, ABmp.Height,
    BF
  );
end;

procedure TAssetSprites.DrawModule(
  ADestDC: HDC;
  AModType: TModuleType;
  const ADestRect: TRect;
  AOpacity: Byte
);
begin
  BlitBitmap(
    ADestDC,
    FModuleSprites[AModType],
    ADestRect.Left,
    ADestRect.Top,
    ADestRect.Right - ADestRect.Left,
    ADestRect.Bottom - ADestRect.Top,
    AOpacity
  );
end;

procedure TAssetSprites.DrawBulkhead(
  ADestDC: HDC;
  AIsOpen: Boolean;
  const ADestRect: TRect;
  AOpacity: Byte
);
var
  Src: TBitmap;
begin
  if AIsOpen then
    Src := FBulkheadOpenSprite
  else
    Src := FBulkheadClosedSprite;

  BlitBitmap(
    ADestDC,
    Src,
    ADestRect.Left,
    ADestRect.Top,
    ADestRect.Right - ADestRect.Left,
    ADestRect.Bottom - ADestRect.Top,
    AOpacity
  );
end;

procedure TAssetSprites.DrawCrew(
  ADestDC: HDC;
  ATask: TCrewTaskType;
  AIsEVA: Boolean;
  ACenterX, ACenterY, ASize: Integer;
  AOpacity: Byte
);
var
  HalfSize: Integer;
begin
  HalfSize := ASize shr 1;
  BlitBitmap(
    ADestDC,
    GetCrewSprite(ATask, AIsEVA),
    ACenterX - HalfSize,
    ACenterY - HalfSize,
    ASize,
    ASize,
    AOpacity
  );
end;

procedure TAssetSprites.DrawIcon(
  ADestDC: HDC;
  AIcon: TSpriteIconId;
  ACenterX, ACenterY, ASize: Integer;
  AOpacity: Byte
);
var
  HalfSize: Integer;
begin
  HalfSize := ASize shr 1;
  BlitBitmap(
    ADestDC,
    FIconSprites[AIcon],
    ACenterX - HalfSize,
    ACenterY - HalfSize,
    ASize,
    ASize,
    AOpacity
  );
end;

function TAssetSprites.GetModuleSprite(AModType: TModuleType): TBitmap;
begin
  Result := FModuleSprites[AModType];
end;

function TAssetSprites.GetCrewSprite(ATask: TCrewTaskType; AIsEVA: Boolean): TBitmap;
begin
  if AIsEVA then
    Result := FCrewEVASprite
  else
    Result := FCrewSprites[ATask];
end;

function TAssetSprites.GetIconSprite(AIcon: TSpriteIconId): TBitmap;
begin
  Result := FIconSprites[AIcon];
end;

end.
