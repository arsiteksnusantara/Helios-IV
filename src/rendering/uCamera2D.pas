unit uCamera2D;

{$mode objfpc}{$H+}

interface

uses
  Math,
  uConstants,
  uTypes;

type
  { TCamera2D
    High-performance, zero-allocation 2D orthographic camera for the HELIOS-IV
    orbital schematic viewport. Uses precomputed half-viewport extents and
    inverse zoom for branchless inline coordinate transforms and fast frustum
    culling, with frame-rate independent exponential smoothing. }
  TCamera2D = class
  private
    FPos: TVec2f;
    FTargetPos: TVec2f;
    FZoom: Single;
    FTargetZoom: Single;
    FInvZoom: Single;

    FDefaultZoom: Single;
    FMinZoom: Single;
    FMaxZoom: Single;
    FZoomStep: Single;
    FPanSpeed: Single;
    FSmoothRate: Single;

    FViewportWidth: Single;
    FViewportHeight: Single;
    FHalfWidth: Single;
    FHalfHeight: Single;

    FIsDragging: Boolean;
    FLastMouseX: Single;
    FLastMouseY: Single;

    FWorldClampEnabled: Boolean;
    FWorldBounds: TRectF;

    FTransformVersion: Cardinal;

    function ClampZoom(AZoom: Single): Single; inline;
    procedure ClampWorldPos(var APos: TVec2f); inline;
    procedure CommitZoom(AZoom: Single); inline;
    procedure BumpVersion; inline;
  public
    constructor Create;

    // Applies zoom/pan limits from loaded app_settings.ini.
    procedure ApplySettings(const ASettings: TAppSettings);

    // Updates cached viewport dimensions and half-extents.
    procedure SetViewportSize(AWidth, AHeight: Single); inline;

    // Configures optional world-space panning limits.
    procedure SetWorldBounds(const ABounds: TRectF; AEnabled: Boolean = True);

    // Resets camera to origin at default zoom.
    procedure ResetView(AImmediate: Boolean = True);

    // Smoothly (or immediately) centers the viewport on a world coordinate.
    procedure FocusOn(
      const AWorldPos: TVec2f;
      ATargetZoom: Single = -1.0;
      AImmediate: Boolean = False
    );

    // Frames a world-space bounding rectangle inside the viewport with margin.
    procedure FocusOnRect(
      const AWorldRect: TRectF;
      APaddingPx: Single = 64.0;
      AImmediate: Boolean = False
    );

    // Direct mouse-drag panning helpers (middle/right drag).
    procedure BeginDrag(AScreenX, AScreenY: Single); inline;
    function UpdateDrag(AScreenX, AScreenY: Single): Boolean;
    procedure EndDrag; inline;

    // Incremental panning (keyboard WASD/arrows or wheel scroll).
    procedure PanByScreenDelta(ADx, ADy: Single); inline;
    procedure PanByWorldDelta(ADx, ADy: Single); inline;

    // Zooms smoothly toward a specific screen cursor position without drift.
    procedure ZoomAtScreenPoint(ADeltaSteps, AScreenX, AScreenY: Single);
    procedure SetZoom(AZoom: Single; AImmediate: Boolean = False);

    // Advances smooth camera interpolation. Returns True if transform changed.
    function Update(ADtSec: Single): Boolean;

    // -------------------------------------------------------------------------
    // Inline Coordinate Transforms & Frustum Culling (Hot Render Path)
    // -------------------------------------------------------------------------
    function WorldToScreen(const AWorldPos: TVec2f): TVec2f; inline;
    procedure WorldToScreenXY(AWorldX, AWorldY: Single; out AScreenX, AScreenY: Single); inline;
    function ScreenToWorld(const AScreenPos: TVec2f): TVec2f; inline;
    procedure ScreenToWorldXY(AScreenX, AScreenY: Single; out AWorldX, AWorldY: Single); inline;
    function WorldRectToScreenRect(const ARect: TRectF): TRectF; inline;
    function GetVisibleWorldRect: TRectF; inline;
    function IsWorldRectVisible(const ARect: TRectF): Boolean; inline;
    function WorldLengthToScreen(ALen: Single): Single; inline;
    function ScreenLengthToWorld(ALen: Single): Single; inline;

    // -------------------------------------------------------------------------
    // Properties
    // -------------------------------------------------------------------------
    property Pos: TVec2f read FPos;
    property TargetPos: TVec2f read FTargetPos;
    property Zoom: Single read FZoom;
    property TargetZoom: Single read FTargetZoom;
    property InvZoom: Single read FInvZoom;
    property MinZoom: Single read FMinZoom write FMinZoom;
    property MaxZoom: Single read FMaxZoom write FMaxZoom;
    property PanSpeed: Single read FPanSpeed write FPanSpeed;
    property SmoothRate: Single read FSmoothRate write FSmoothRate;
    property ViewportWidth: Single read FViewportWidth;
    property ViewportHeight: Single read FViewportHeight;
    property IsDragging: Boolean read FIsDragging;
    property TransformVersion: Cardinal read FTransformVersion;
  end;

implementation

const
  DEFAULT_SMOOTH_RATE = 14.0;
  POS_SNAP_EPSILON    = 0.05;
  ZOOM_SNAP_EPSILON   = 0.0005;

{ TCamera2D }

constructor TCamera2D.Create;
begin
  inherited Create;
  FDefaultZoom := CAM_DEFAULT_ZOOM;
  FMinZoom     := CAM_MIN_ZOOM;
  FMaxZoom     := CAM_MAX_ZOOM;
  FZoomStep    := CAM_ZOOM_STEP;
  FPanSpeed    := 1.0;
  FSmoothRate  := DEFAULT_SMOOTH_RATE;

  FViewportWidth  := 1280.0;
  FViewportHeight := 720.0;
  FHalfWidth      := 640.0;
  FHalfHeight     := 360.0;

  FIsDragging := False;
  FLastMouseX := 0.0;
  FLastMouseY := 0.0;

  FWorldClampEnabled := True;
  FWorldBounds := RectF(-4096.0, -4096.0, 4096.0, 4096.0);

  FTransformVersion := 1;
  ResetView(True);
end;

function TCamera2D.ClampZoom(AZoom: Single): Single;
begin
  if AZoom < FMinZoom then
    Result := FMinZoom
  else if AZoom > FMaxZoom then
    Result := FMaxZoom
  else
    Result := AZoom;
end;

procedure TCamera2D.ClampWorldPos(var APos: TVec2f);
begin
  if not FWorldClampEnabled then
    Exit;

  if APos.X < FWorldBounds.Left then
    APos.X := FWorldBounds.Left
  else if APos.X > FWorldBounds.Right then
    APos.X := FWorldBounds.Right;

  if APos.Y < FWorldBounds.Top then
    APos.Y := FWorldBounds.Top
  else if APos.Y > FWorldBounds.Bottom then
    APos.Y := FWorldBounds.Bottom;
end;

procedure TCamera2D.CommitZoom(AZoom: Single);
begin
  FZoom := ClampZoom(AZoom);
  if FZoom > 1e-5 then
    FInvZoom := 1.0 / FZoom
  else
    FInvZoom := 1.0;
end;

procedure TCamera2D.BumpVersion;
begin
  Inc(FTransformVersion);
  if FTransformVersion = 0 then
    FTransformVersion := 1;
end;

procedure TCamera2D.ApplySettings(const ASettings: TAppSettings);
begin
  if ASettings.MinZoom > 0.05 then
    FMinZoom := ASettings.MinZoom;
  if ASettings.MaxZoom > FMinZoom then
    FMaxZoom := ASettings.MaxZoom;
  if ASettings.DefaultZoom > 0.0 then
    FDefaultZoom := ClampZoom(ASettings.DefaultZoom);
  if ASettings.ZoomStep > 0.01 then
    FZoomStep := ASettings.ZoomStep;
  if ASettings.PanSpeed > 0.05 then
    FPanSpeed := ASettings.PanSpeed;

  FTargetZoom := ClampZoom(FTargetZoom);
  CommitZoom(FZoom);
  BumpVersion;
end;

procedure TCamera2D.SetViewportSize(AWidth, AHeight: Single);
begin
  if (AWidth <= 0.0) or (AHeight <= 0.0) then
    Exit;

  if (FViewportWidth <> AWidth) or (FViewportHeight <> AHeight) then
  begin
    FViewportWidth  := AWidth;
    FViewportHeight := AHeight;
    FHalfWidth      := AWidth * 0.5;
    FHalfHeight     := AHeight * 0.5;
    BumpVersion;
  end;
end;

procedure TCamera2D.SetWorldBounds(const ABounds: TRectF; AEnabled: Boolean);
begin
  FWorldBounds := ABounds;
  FWorldClampEnabled := AEnabled;
  ClampWorldPos(FPos);
  ClampWorldPos(FTargetPos);
  BumpVersion;
end;

procedure TCamera2D.ResetView(AImmediate: Boolean);
begin
  FTargetPos.X := 0.0;
  FTargetPos.Y := 0.0;
  FTargetZoom  := ClampZoom(FDefaultZoom);

  if AImmediate then
  begin
    FPos := FTargetPos;
    CommitZoom(FTargetZoom);
  end;
  BumpVersion;
end;

procedure TCamera2D.FocusOn(
  const AWorldPos: TVec2f;
  ATargetZoom: Single;
  AImmediate: Boolean
);
begin
  FTargetPos := AWorldPos;
  ClampWorldPos(FTargetPos);

  if ATargetZoom > 0.0 then
    FTargetZoom := ClampZoom(ATargetZoom);

  if AImmediate then
  begin
    FPos := FTargetPos;
    CommitZoom(FTargetZoom);
  end;
  BumpVersion;
end;

procedure TCamera2D.FocusOnRect(
  const AWorldRect: TRectF;
  APaddingPx: Single;
  AImmediate: Boolean
);
var
  RectW, RectH, AvailW, AvailH, FitZoom: Single;
  Center: TVec2f;
begin
  Center.X := (AWorldRect.Left + AWorldRect.Right) * 0.5;
  Center.Y := (AWorldRect.Top + AWorldRect.Bottom) * 0.5;

  RectW  := Max(1.0, AWorldRect.Right - AWorldRect.Left);
  RectH  := Max(1.0, AWorldRect.Bottom - AWorldRect.Top);
  AvailW := Max(32.0, FViewportWidth - (APaddingPx * 2.0));
  AvailH := Max(32.0, FViewportHeight - (APaddingPx * 2.0));

  FitZoom := Min(AvailW / RectW, AvailH / RectH);
  FocusOn(Center, FitZoom, AImmediate);
end;

procedure TCamera2D.BeginDrag(AScreenX, AScreenY: Single);
begin
  FIsDragging := True;
  FLastMouseX := AScreenX;
  FLastMouseY := AScreenY;
  // Sync target to current pos so drag feels crisp with zero rubber-banding
  FTargetPos := FPos;
end;

function TCamera2D.UpdateDrag(AScreenX, AScreenY: Single): Boolean;
var
  Dx, Dy: Single;
begin
  if not FIsDragging then
    Exit(False);

  Dx := AScreenX - FLastMouseX;
  Dy := AScreenY - FLastMouseY;
  FLastMouseX := AScreenX;
  FLastMouseY := AScreenY;

  if (Dx = 0.0) and (Dy = 0.0) then
    Exit(False);

  FPos.X := FPos.X - (Dx * FInvZoom * FPanSpeed);
  FPos.Y := FPos.Y - (Dy * FInvZoom * FPanSpeed);
  ClampWorldPos(FPos);
  FTargetPos := FPos;
  BumpVersion;
  Result := True;
end;

procedure TCamera2D.EndDrag;
begin
  FIsDragging := False;
end;

procedure TCamera2D.PanByScreenDelta(ADx, ADy: Single);
begin
  if (ADx = 0.0) and (ADy = 0.0) then
    Exit;

  FTargetPos.X := FTargetPos.X + (ADx * FInvZoom * FPanSpeed);
  FTargetPos.Y := FTargetPos.Y + (ADy * FInvZoom * FPanSpeed);
  ClampWorldPos(FTargetPos);
  BumpVersion;
end;

procedure TCamera2D.PanByWorldDelta(ADx, ADy: Single);
begin
  if (ADx = 0.0) and (ADy = 0.0) then
    Exit;

  FTargetPos.X := FTargetPos.X + ADx;
  FTargetPos.Y := FTargetPos.Y + ADy;
  ClampWorldPos(FTargetPos);
  BumpVersion;
end;

procedure TCamera2D.ZoomAtScreenPoint(ADeltaSteps, AScreenX, AScreenY: Single);
var
  Factor, NewTargetZoom, InvNewZoom: Single;
  AnchorWorldX, AnchorWorldY: Single;
begin
  if ADeltaSteps = 0.0 then
    Exit;

  // Capture world point under cursor at current target zoom before scaling
  AnchorWorldX := FTargetPos.X + ((AScreenX - FHalfWidth) / FTargetZoom);
  AnchorWorldY := FTargetPos.Y + ((AScreenY - FHalfHeight) / FTargetZoom);

  Factor := Power(1.0 + FZoomStep, ADeltaSteps);
  NewTargetZoom := ClampZoom(FTargetZoom * Factor);
  if Abs(NewTargetZoom - FTargetZoom) < 1e-6 then
    Exit;

  FTargetZoom := NewTargetZoom;
  InvNewZoom  := 1.0 / FTargetZoom;

  // Shift target center so the anchor world point stays locked under the cursor
  FTargetPos.X := AnchorWorldX - ((AScreenX - FHalfWidth) * InvNewZoom);
  FTargetPos.Y := AnchorWorldY - ((AScreenY - FHalfHeight) * InvNewZoom);
  ClampWorldPos(FTargetPos);
  BumpVersion;
end;

procedure TCamera2D.SetZoom(AZoom: Single; AImmediate: Boolean);
begin
  FTargetZoom := ClampZoom(AZoom);
  if AImmediate then
    CommitZoom(FTargetZoom);
  BumpVersion;
end;

function TCamera2D.Update(ADtSec: Single): Boolean;
var
  Alpha, Dx, Dy, Dz: Single;
  Moved: Boolean;
begin
  if ADtSec <= 0.0 then
    Exit(False);

  Dx := FTargetPos.X - FPos.X;
  Dy := FTargetPos.Y - FPos.Y;
  Dz := FTargetZoom - FZoom;

  if (Abs(Dx) < POS_SNAP_EPSILON) and
     (Abs(Dy) < POS_SNAP_EPSILON) and
     (Abs(Dz) < ZOOM_SNAP_EPSILON) then
  begin
    Moved := (Dx <> 0.0) or (Dy <> 0.0) or (Dz <> 0.0);
    if Moved then
    begin
      FPos := FTargetPos;
      CommitZoom(FTargetZoom);
      BumpVersion;
    end;
    Exit(Moved);
  end;

  // Frame-rate independent exponential smoothing
  Alpha := 1.0 - Exp(-FSmoothRate * ADtSec);
  if Alpha > 1.0 then
    Alpha := 1.0;

  FPos.X := FPos.X + (Dx * Alpha);
  FPos.Y := FPos.Y + (Dy * Alpha);
  ClampWorldPos(FPos);
  CommitZoom(FZoom + (Dz * Alpha));
  BumpVersion;
  Result := True;
end;

function TCamera2D.WorldToScreen(const AWorldPos: TVec2f): TVec2f;
begin
  Result.X := (AWorldPos.X - FPos.X) * FZoom + FHalfWidth;
  Result.Y := (AWorldPos.Y - FPos.Y) * FZoom + FHalfHeight;
end;

procedure TCamera2D.WorldToScreenXY(
  AWorldX, AWorldY: Single;
  out AScreenX, AScreenY: Single
);
begin
  AScreenX := (AWorldX - FPos.X) * FZoom + FHalfWidth;
  AScreenY := (AWorldY - FPos.Y) * FZoom + FHalfHeight;
end;

function TCamera2D.ScreenToWorld(const AScreenPos: TVec2f): TVec2f;
begin
  Result.X := (AScreenPos.X - FHalfWidth) * FInvZoom + FPos.X;
  Result.Y := (AScreenPos.Y - FHalfHeight) * FInvZoom + FPos.Y;
end;

procedure TCamera2D.ScreenToWorldXY(
  AScreenX, AScreenY: Single;
  out AWorldX, AWorldY: Single
);
begin
  AWorldX := (AScreenX - FHalfWidth) * FInvZoom + FPos.X;
  AWorldY := (AScreenY - FHalfHeight) * FInvZoom + FPos.Y;
end;

function TCamera2D.WorldRectToScreenRect(const ARect: TRectF): TRectF;
begin
  Result.Left   := (ARect.Left   - FPos.X) * FZoom + FHalfWidth;
  Result.Top    := (ARect.Top    - FPos.Y) * FZoom + FHalfHeight;
  Result.Right  := (ARect.Right  - FPos.X) * FZoom + FHalfWidth;
  Result.Bottom := (ARect.Bottom - FPos.Y) * FZoom + FHalfHeight;
end;

function TCamera2D.GetVisibleWorldRect: TRectF;
var
  HalfWorldW, HalfWorldH: Single;
begin
  HalfWorldW := FHalfWidth  * FInvZoom;
  HalfWorldH := FHalfHeight * FInvZoom;
  Result.Left   := FPos.X - HalfWorldW;
  Result.Top    := FPos.Y - HalfWorldH;
  Result.Right  := FPos.X + HalfWorldW;
  Result.Bottom := FPos.Y + HalfWorldH;
end;

function TCamera2D.IsWorldRectVisible(const ARect: TRectF): Boolean;
var
  HalfWorldW, HalfWorldH: Single;
begin
  HalfWorldW := FHalfWidth  * FInvZoom;
  HalfWorldH := FHalfHeight * FInvZoom;
  Result := (ARect.Right  >= (FPos.X - HalfWorldW)) and
            (ARect.Left   <= (FPos.X + HalfWorldW)) and
            (ARect.Bottom >= (FPos.Y - HalfWorldH)) and
            (ARect.Top    <= (FPos.Y + HalfWorldH));
end;

function TCamera2D.WorldLengthToScreen(ALen: Single): Single;
begin
  Result := ALen * FZoom;
end;

function TCamera2D.ScreenLengthToWorld(ALen: Single): Single;
begin
  Result := ALen * FInvZoom;
end;

end.

