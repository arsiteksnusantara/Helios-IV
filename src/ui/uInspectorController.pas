unit uInspectorController;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  Classes,
  SysUtils,
  Math,
  Graphics,
  Controls,
  StdCtrls,
  uConstants,
  uTypes,
  uSimSnapshot,
  uCommandQueue,
  uAudioManager,
  uDPIHelper,
  uDarkControls;

type
  TInspectorTargetKind = (
    itkNone,
    itkModule,
    itkBulkhead
  );

  TInspectorBoolEvent = procedure(AValue: Boolean) of object;
  TInspectorAutoPauseEvent = procedure(AMode: TAutoPauseMode) of object;

  { TInspectorController
    Zero-allocation 3-card right-dock controller for HELIOS-IV:
      Card 1: INSPECTOR (Contextual Module / Bulkhead / Station telemetry & actions)
      Card 2: OPERATIONS && MANEUVER CONTROL (Auto-shed, Target Orbit, Reboost, Cargo)
      Card 3: SIMULATION SETTINGS (Background Grid, Module Labels, Auto-Pause)
    Pre-allocates all dark HUD widgets once and relayouts only on target/DPI/size change. }
  TInspectorController = class
  private
    FHostPanel: TDarkPanel;
    FCommandQueue: TCommandQueue;
    FAudio: TAudioManager;

    FOnCommandEnqueued: TNotifyEvent;
    FOnToggleGrid: TInspectorBoolEvent;
    FOnToggleLabels: TInspectorBoolEvent;
    FOnChangeAutoPause: TInspectorAutoPauseEvent;

    // Selection & layout dirty-tracking state
    FTargetKind: TInspectorTargetKind;
    FTargetID: Integer;
    FLastLayoutKind: TInspectorTargetKind;
    FLastLayoutModType: TModuleType;
    FLastLayoutWidth: Integer;
    FLastLayoutHeight: Integer;
    FLastDPI: Integer;
    FUpdatingUI: Boolean;

    // Cached state for Ops & Settings cards
    FAutoShedPriority: TAutoShedPriority;
    FTargetOrbitKm: Double;
    FShowGrid: Boolean;
    FShowLabels: Boolean;
    FAutoPauseMode: TAutoPauseMode;

    // Cached adjacent bulkhead IDs for currently inspected module
    FAdjBulkheadIDs: array[0..7] of Integer;
    FAdjBulkheadCount: Integer;
    FAdjAnyOpen: Boolean;

    // 3 Stacked Blueprint Cards
    FCardInspector: TDarkPanel;
    FCardOps: TDarkPanel;
    FCardSettings: TDarkPanel;

    // --- Card 1: Inspector Controls ---
    FLblKey1, FLblVal1: TLabel;
    FLblKey2, FLblVal2: TLabel;
    FLblKey3, FLblVal3: TLabel;
    FLblKey4, FLblVal4: TLabel;
    FLblExtraInfo: TLabel;

    FTogPower: TDarkToggleSwitch;
    FLblBulkheadRow: TLabel;
    FBtnHatchOpen: TDarkButton;
    FBtnHatchClose: TDarkButton;
    FSldPumpThrottle: TDarkSlider;
    FTogFold: TDarkToggleSwitch;
    FBtnRepair: TDarkButton;
    FBtnShelterAll: TDarkButton;
    FBtnDebrisAvoid: TDarkButton;

    // --- Card 2: Operations & Maneuver Control ---
    FLblShedTitle: TLabel;
    FBtnShedPriority: TDarkButton;
    FSldTargetOrbit: TDarkSlider;
    FBtnReboost: TDarkButton;
    FBtnConfirmCargo: TDarkButton;

    // --- Card 3: Simulation Settings ---
    FTogGrid: TDarkToggleSwitch;
    FTogLabels: TDarkToggleSwitch;
    FLblAutoPauseTitle: TLabel;
    FBtnAutoPause: TDarkButton;

    function CreateCardLabel(
      AParent: TWinControl;
      AFontSizePt: Integer;
      ABold, AMono: Boolean;
      AColor: COLORREF;
      AAlign: TAlignment = taLeftJustify
    ): TLabel;
    procedure BuildControls;
    procedure HideInspectorControls;

    procedure SetLabelFast(ALabel: TLabel; const AText: string); inline;
    procedure SetLabelColorFast(ALabel: TLabel; AColor: COLORREF); inline;
    procedure PushCommand(const ACmd: TSimCommand; AClip: TAudioClipId); inline;

    function FindBulkheadIndexByID(const ASnap: TSimSnapshot; ABulkheadID: Integer): Integer;
    function ModuleSupportsFold(AModType: TModuleType): Boolean; inline;
    function ModuleIsPressurized(AModType: TModuleType): Boolean; inline;
    function ShedPriorityCaption(APrio: TAutoShedPriority): string;
    function AutoPauseCaption(AMode: TAutoPauseMode): string;

    procedure RelayoutCards(const ADPI: TDPIContext; AWidth, AHeight: Integer);
    procedure RelayoutInspectorCard(const ADPI: TDPIContext; AEffKind: TInspectorTargetKind; AModType: TModuleType);
    procedure RelayoutOpsCard(const ADPI: TDPIContext);
    procedure RelayoutSettingsCard(const ADPI: TDPIContext);

    procedure BindStationInspector(const ASnap: TSimSnapshot);
    procedure BindModuleInspector(const ASnap: TSimSnapshot; AModIdx: Integer);
    procedure BindBulkheadInspector(const ASnap: TSimSnapshot; ABHIdx: Integer);
    procedure BindOpsCard(const ASnap: TSimSnapshot);

    // Event handlers
    procedure HandleHostResize(Sender: TObject);
    procedure HandlePowerToggle(Sender: TObject);
    procedure HandleFoldToggle(Sender: TObject);
    procedure HandlePumpThrottleChange(Sender: TObject);
    procedure HandleHatchOpenClick(Sender: TObject);
    procedure HandleHatchCloseClick(Sender: TObject);
    procedure HandleRepairClick(Sender: TObject);
    procedure HandleShelterAllClick(Sender: TObject);
    procedure HandleDebrisAvoidClick(Sender: TObject);

    procedure HandleShedPriorityClick(Sender: TObject);
    procedure HandleTargetOrbitChange(Sender: TObject);
    procedure HandleReboostClick(Sender: TObject);
    procedure HandleConfirmCargoClick(Sender: TObject);

    procedure HandleGridToggle(Sender: TObject);
    procedure HandleLabelsToggle(Sender: TObject);
    procedure HandleAutoPauseClick(Sender: TObject);
  public
    constructor Create(
      AHostPanel: TDarkPanel;
      ACommandQueue: TCommandQueue;
      AAudio: TAudioManager = nil
    );
    destructor Destroy; override;

    procedure SelectNone;
    procedure SelectModule(AModuleUID: Integer);
    procedure SelectBulkhead(ABulkheadID: Integer);

    procedure SyncSimulationSettings(
      AShowGrid, AShowLabels: Boolean;
      AAutoPause: TAutoPauseMode
    );

    procedure UpdateFromSnapshot(const ASnap: TSimSnapshot);
    procedure InvalidateLayout; inline;

    property TargetKind: TInspectorTargetKind read FTargetKind;
    property TargetID: Integer read FTargetID;
    property OnCommandEnqueued: TNotifyEvent read FOnCommandEnqueued write FOnCommandEnqueued;
    property OnToggleGrid: TInspectorBoolEvent read FOnToggleGrid write FOnToggleGrid;
    property OnToggleLabels: TInspectorBoolEvent read FOnToggleLabels write FOnToggleLabels;
    property OnChangeAutoPause: TInspectorAutoPauseEvent read FOnChangeAutoPause write FOnChangeAutoPause;
  end;

implementation

const
  REBOOST_DEFAULT_TARGET_KM = 420.0;

{ TInspectorController }

constructor TInspectorController.Create(
  AHostPanel: TDarkPanel;
  ACommandQueue: TCommandQueue;
  AAudio: TAudioManager
);
begin
  inherited Create;
  FHostPanel         := AHostPanel;
  FCommandQueue      := ACommandQueue;
  FAudio             := AAudio;
  FOnCommandEnqueued := nil;
  FOnToggleGrid      := nil;
  FOnToggleLabels    := nil;
  FOnChangeAutoPause := nil;

  FTargetKind        := itkNone;
  FTargetID          := 0;
  FLastLayoutKind    := itkBulkhead; // Force initial layout on first snapshot
  FLastLayoutModType := mtCore;
  FLastLayoutWidth   := -1;
  FLastLayoutHeight  := -1;
  FLastDPI           := -1;
  FUpdatingUI        := False;

  FAutoShedPriority  := aspNonEssential;
  FTargetOrbitKm     := REBOOST_DEFAULT_TARGET_KM;
  FShowGrid          := True;
  FShowLabels        := True;
  FAutoPauseMode     := apmCritical;

  FAdjBulkheadCount := 0;
  FAdjAnyOpen       := False;
  FillChar(FAdjBulkheadIDs, SizeOf(FAdjBulkheadIDs), 0);

  if FHostPanel <> nil then
  begin
    FHostPanel.ShowHeader      := False;
    FHostPanel.ShowAccentStrip := False;
    FHostPanel.PanelColor      := DARK_COL_BG_WINDOW;
    FHostPanel.BorderColor     := DARK_COL_BG_WINDOW;
    FHostPanel.OnResize        := @HandleHostResize;
    BuildControls;
  end;
end;

destructor TInspectorController.Destroy;
begin
  if FHostPanel <> nil then
    FHostPanel.OnResize := nil;
  inherited Destroy;
end;

function TInspectorController.CreateCardLabel(
  AParent: TWinControl;
  AFontSizePt: Integer;
  ABold, AMono: Boolean;
  AColor: COLORREF;
  AAlign: TAlignment
): TLabel;
begin
  Result := TLabel.Create(AParent);
  Result.Parent      := AParent;
  Result.AutoSize    := False;
  Result.Transparent := True;
  Result.WordWrap    := False;
  Result.Layout      := tlCenter;
  Result.Alignment   := AAlign;
  if AMono then
    Result.Font.Name := 'Consolas'
  else
    Result.Font.Name := 'Segoe UI';
  Result.Font.Size   := AFontSizePt;
  if ABold then
    Result.Font.Style := [fsBold]
  else
    Result.Font.Style := [];
  Result.Font.Color := TColor(AColor);
end;

procedure TInspectorController.BuildControls;
begin
  // =========================================================================
  // Card 1: INSPECTOR
  // =========================================================================
  FCardInspector := TDarkPanel.Create(FHostPanel);
  FCardInspector.Parent          := FHostPanel;
  FCardInspector.ShowHeader      := True;
  FCardInspector.ShowAccentStrip := True;
  FCardInspector.AccentColor     := DARK_COL_ACCENT_CYAN;
  FCardInspector.HeaderText      := 'INSPECTOR: STATION';

  FLblKey1 := CreateCardLabel(FCardInspector, 8, False, False, DARK_COL_TEXT_SECONDARY, taLeftJustify);
  FLblVal1 := CreateCardLabel(FCardInspector, 9, True,  True,  DARK_COL_ACCENT_GREEN,   taRightJustify);
  FLblKey2 := CreateCardLabel(FCardInspector, 8, False, False, DARK_COL_TEXT_SECONDARY, taLeftJustify);
  FLblVal2 := CreateCardLabel(FCardInspector, 9, True,  True,  DARK_COL_TEXT_PRIMARY,   taRightJustify);
  FLblKey3 := CreateCardLabel(FCardInspector, 8, False, False, DARK_COL_TEXT_SECONDARY, taLeftJustify);
  FLblVal3 := CreateCardLabel(FCardInspector, 9, True,  True,  DARK_COL_TEXT_PRIMARY,   taRightJustify);
  FLblKey4 := CreateCardLabel(FCardInspector, 8, False, False, DARK_COL_TEXT_SECONDARY, taLeftJustify);
  FLblVal4 := CreateCardLabel(FCardInspector, 9, True,  True,  DARK_COL_TEXT_PRIMARY,   taRightJustify);

  FLblExtraInfo := CreateCardLabel(FCardInspector, 8, False, True, DARK_COL_ACCENT_CYAN, taLeftJustify);

  FTogPower := TDarkToggleSwitch.Create(FCardInspector);
  FTogPower.Parent   := FCardInspector;
  FTogPower.Caption  := 'Main Power:';
  FTogPower.OnText   := 'ON';
  FTogPower.OffText  := 'OFF';
  FTogPower.OnColor  := DARK_COL_ACCENT_CYAN;
  FTogPower.OffColor := DARK_COL_ACCENT_RED;
  FTogPower.OnChange := @HandlePowerToggle;

  FLblBulkheadRow := CreateCardLabel(FCardInspector, 8, False, False, DARK_COL_TEXT_SECONDARY, taLeftJustify);
  FLblBulkheadRow.Caption := 'Bulkheads:';

  FBtnHatchOpen := TDarkButton.Create(FCardInspector);
  FBtnHatchOpen.Parent      := FCardInspector;
  FBtnHatchOpen.Caption     := 'OPEN';
  FBtnHatchOpen.ButtonStyle := dbsPrimary;
  FBtnHatchOpen.FontSizePt  := 8;
  FBtnHatchOpen.OnClick     := @HandleHatchOpenClick;

  FBtnHatchClose := TDarkButton.Create(FCardInspector);
  FBtnHatchClose.Parent      := FCardInspector;
  FBtnHatchClose.Caption     := 'SEAL';
  FBtnHatchClose.ButtonStyle := dbsDefault;
  FBtnHatchClose.FontSizePt  := 8;
  FBtnHatchClose.OnClick     := @HandleHatchCloseClick;

  FSldPumpThrottle := TDarkSlider.Create(FCardInspector);
  FSldPumpThrottle.Parent      := FCardInspector;
  FSldPumpThrottle.LabelText   := 'Local Cooling:';
  FSldPumpThrottle.UnitSuffix  := '%';
  // Synchronized with balancing_constants.json & uConstants (25%..100%)
  FSldPumpThrottle.MinValue    := DEF_PUMP_THROTTLE_MIN * 100.0;
  FSldPumpThrottle.MaxValue    := DEF_PUMP_THROTTLE_MAX * 100.0;
  FSldPumpThrottle.StepSize    := 5.0;
  FSldPumpThrottle.Decimals    := 0;
  FSldPumpThrottle.AccentColor := DARK_COL_ACCENT_CYAN;
  FSldPumpThrottle.OnChange    := @HandlePumpThrottleChange;

  FTogFold := TDarkToggleSwitch.Create(FCardInspector);
  FTogFold.Parent   := FCardInspector;
  FTogFold.Caption  := 'Fold Array/Radiator:';
  FTogFold.OnText   := 'FOLD';
  FTogFold.OffText  := 'OPEN';
  FTogFold.OnColor  := DARK_COL_ACCENT_AMBER;
  FTogFold.OffColor := DARK_COL_ACCENT_CYAN;
  FTogFold.OnChange := @HandleFoldToggle;

  FBtnRepair := TDarkButton.Create(FCardInspector);
  FBtnRepair.Parent        := FCardInspector;
  FBtnRepair.Caption       := 'ASSIGN REPAIR';
  FBtnRepair.ButtonStyle   := dbsDefault;
  FBtnRepair.ShowAccentBar := True;
  FBtnRepair.FontSizePt    := 8;
  FBtnRepair.OnClick       := @HandleRepairClick;

  FBtnShelterAll := TDarkButton.Create(FCardInspector);
  FBtnShelterAll.Parent        := FCardInspector;
  FBtnShelterAll.Caption       := 'SHELTER ALL CREW (CORE)';
  FBtnShelterAll.ButtonStyle   := dbsWarning;
  FBtnShelterAll.ShowAccentBar := True;
  FBtnShelterAll.FontSizePt    := 8;
  FBtnShelterAll.OnClick       := @HandleShelterAllClick;

  FBtnDebrisAvoid := TDarkButton.Create(FCardInspector);
  FBtnDebrisAvoid.Parent        := FCardInspector;
  FBtnDebrisAvoid.Caption       := 'DEBRIS AVOIDANCE MANEUVER';
  FBtnDebrisAvoid.ButtonStyle   := dbsDanger;
  FBtnDebrisAvoid.ShowAccentBar := True;
  FBtnDebrisAvoid.FontSizePt    := 8;
  FBtnDebrisAvoid.OnClick       := @HandleDebrisAvoidClick;

  // =========================================================================
  // Card 2: OPERATIONS && MANEUVER CONTROL (double ampersand avoids LCL mnemonic _)
  // =========================================================================
  FCardOps := TDarkPanel.Create(FHostPanel);
  FCardOps.Parent          := FHostPanel;
  FCardOps.ShowHeader      := True;
  FCardOps.ShowAccentStrip := True;
  FCardOps.AccentColor     := DARK_COL_ACCENT_BLUE;
  FCardOps.HeaderText      := 'OPERATIONS && MANEUVER CONTROL';

  FLblShedTitle := CreateCardLabel(FCardOps, 8, False, False, DARK_COL_TEXT_SECONDARY, taLeftJustify);
  FLblShedTitle.Caption := 'Load-Shed Priority:';

  FBtnShedPriority := TDarkButton.Create(FCardOps);
  FBtnShedPriority.Parent      := FCardOps;
  FBtnShedPriority.Caption     := ShedPriorityCaption(FAutoShedPriority);
  FBtnShedPriority.ButtonStyle := dbsDefault;
  FBtnShedPriority.FontSizePt  := 8;
  FBtnShedPriority.OnClick     := @HandleShedPriorityClick;

  FSldTargetOrbit := TDarkSlider.Create(FCardOps);
  FSldTargetOrbit.Parent      := FCardOps;
  FSldTargetOrbit.LabelText   := 'Target Orbit:';
  FSldTargetOrbit.UnitSuffix  := ' km';
  FSldTargetOrbit.MinValue    := 380.0;
  FSldTargetOrbit.MaxValue    := 450.0;
  FSldTargetOrbit.StepSize    := 2.0;
  FSldTargetOrbit.Decimals    := 1;
  FSldTargetOrbit.AccentColor := DARK_COL_ACCENT_CYAN;
  FSldTargetOrbit.SetValueSilent(FTargetOrbitKm);
  FSldTargetOrbit.OnChange    := @HandleTargetOrbitChange;

  FBtnReboost := TDarkButton.Create(FCardOps);
  FBtnReboost.Parent        := FCardOps;
  FBtnReboost.Caption       := 'EXECUTE REBOOST';
  FBtnReboost.ButtonStyle   := dbsPrimary;
  FBtnReboost.ShowAccentBar := True;
  FBtnReboost.FontSizePt    := 8;
  FBtnReboost.OnClick       := @HandleReboostClick;

  FBtnConfirmCargo := TDarkButton.Create(FCardOps);
  FBtnConfirmCargo.Parent        := FCardOps;
  FBtnConfirmCargo.Caption       := 'CONFIRM CARGO';
  FBtnConfirmCargo.ButtonStyle   := dbsDefault;
  FBtnConfirmCargo.ShowAccentBar := True;
  FBtnConfirmCargo.FontSizePt    := 8;
  FBtnConfirmCargo.OnClick       := @HandleConfirmCargoClick;

  // =========================================================================
  // Card 3: SIMULATION SETTINGS
  // =========================================================================
  FCardSettings := TDarkPanel.Create(FHostPanel);
  FCardSettings.Parent          := FHostPanel;
  FCardSettings.ShowHeader      := True;
  FCardSettings.ShowAccentStrip := True;
  FCardSettings.AccentColor     := DARK_COL_BORDER_HI;
  FCardSettings.HeaderText      := 'SIMULATION SETTINGS';

  FTogGrid := TDarkToggleSwitch.Create(FCardSettings);
  FTogGrid.Parent   := FCardSettings;
  FTogGrid.Caption  := 'Background Grid';
  FTogGrid.OnText   := 'ON';
  FTogGrid.OffText  := 'OFF';
  FTogGrid.OnColor  := DARK_COL_ACCENT_CYAN;
  FTogGrid.OffColor := DARK_COL_TEXT_MUTED;
  FTogGrid.SetCheckedSilent(FShowGrid);
  FTogGrid.OnChange := @HandleGridToggle;

  FTogLabels := TDarkToggleSwitch.Create(FCardSettings);
  FTogLabels.Parent   := FCardSettings;
  FTogLabels.Caption  := 'Module Labels';
  FTogLabels.OnText   := 'ON';
  FTogLabels.OffText  := 'OFF';
  FTogLabels.OnColor  := DARK_COL_ACCENT_CYAN;
  FTogLabels.OffColor := DARK_COL_TEXT_MUTED;
  FTogLabels.SetCheckedSilent(FShowLabels);
  FTogLabels.OnChange := @HandleLabelsToggle;

  FLblAutoPauseTitle := CreateCardLabel(FCardSettings, 8, False, False, DARK_COL_TEXT_SECONDARY, taLeftJustify);
  FLblAutoPauseTitle.Caption := 'Auto-Pause:';

  FBtnAutoPause := TDarkButton.Create(FCardSettings);
  FBtnAutoPause.Parent      := FCardSettings;
  FBtnAutoPause.Caption     := AutoPauseCaption(FAutoPauseMode);
  FBtnAutoPause.ButtonStyle := dbsDefault;
  FBtnAutoPause.FontSizePt  := 8;
  FBtnAutoPause.OnClick     := @HandleAutoPauseClick;
end;

procedure TInspectorController.HideInspectorControls;
begin
  FTogPower.Visible        := False;
  FLblBulkheadRow.Visible  := False;
  FBtnHatchOpen.Visible    := False;
  FBtnHatchClose.Visible   := False;
  FSldPumpThrottle.Visible := False;
  FTogFold.Visible         := False;
  FBtnRepair.Visible       := False;
  FBtnShelterAll.Visible   := False;
  FBtnDebrisAvoid.Visible  := False;
  FLblExtraInfo.Visible    := False;
end;

procedure TInspectorController.SetLabelFast(ALabel: TLabel; const AText: string);
begin
  if (ALabel <> nil) and (ALabel.Caption <> AText) then
    ALabel.Caption := AText;
end;

procedure TInspectorController.SetLabelColorFast(ALabel: TLabel; AColor: COLORREF);
begin
  if (ALabel <> nil) and (ALabel.Font.Color <> TColor(AColor)) then
    ALabel.Font.Color := TColor(AColor);
end;

procedure TInspectorController.PushCommand(const ACmd: TSimCommand; AClip: TAudioClipId);
begin
  if FCommandQueue <> nil then
    FCommandQueue.Enqueue(ACmd);
  if FAudio <> nil then
    FAudio.PlaySFX(AClip);
  if Assigned(FOnCommandEnqueued) then
    FOnCommandEnqueued(Self);
end;

function TInspectorController.FindBulkheadIndexByID(
  const ASnap: TSimSnapshot;
  ABulkheadID: Integer
): Integer;
var
  I: Integer;
begin
  for I := 0 to ASnap.BulkheadCount - 1 do
    if ASnap.Bulkheads[I].BulkheadID = ABulkheadID then
      Exit(I);
  Result := -1;
end;

function TInspectorController.ModuleSupportsFold(AModType: TModuleType): Boolean;
begin
  Result := AModType in [mtCore, mtSolar, mtATCS];
end;

function TInspectorController.ModuleIsPressurized(AModType: TModuleType): Boolean;
begin
  Result := (AModType <> mtSolar);
end;

function TInspectorController.ShedPriorityCaption(APrio: TAutoShedPriority): string;
begin
  case APrio of
    aspNonEssential:  Result := 'NON-ESSENTIAL';
    aspResearchFirst: Result := 'RESEARCH FIRST';
    aspCryoAndLabs:   Result := 'CRYO && LABS';
    aspManualOnly:    Result := 'MANUAL ONLY';
  else
    Result := 'NON-ESSENTIAL';
  end;
end;

function TInspectorController.AutoPauseCaption(AMode: TAutoPauseMode): string;
begin
  case AMode of
    apmNever:    Result := 'OFF';
    apmWarning:  Result := 'WARN && CRIT';
    apmCritical: Result := 'CRITICAL ONLY';
  else
    Result := 'CRITICAL ONLY';
  end;
end;

procedure TInspectorController.InvalidateLayout;
begin
  FLastLayoutWidth  := -1;
  FLastLayoutHeight := -1;
  FLastDPI          := -1;
end;

procedure TInspectorController.SelectNone;
begin
  if (FTargetKind = itkNone) and (FTargetID = 0) then
    Exit;
  FTargetKind := itkNone;
  FTargetID   := 0;
end;

procedure TInspectorController.SelectModule(AModuleUID: Integer);
begin
  if AModuleUID <= 0 then
  begin
    SelectNone;
    Exit;
  end;
  FTargetKind := itkModule;
  FTargetID   := AModuleUID;
end;

procedure TInspectorController.SelectBulkhead(ABulkheadID: Integer);
begin
  if ABulkheadID <= 0 then
  begin
    SelectNone;
    Exit;
  end;
  FTargetKind := itkBulkhead;
  FTargetID   := ABulkheadID;
end;

procedure TInspectorController.SyncSimulationSettings(
  AShowGrid, AShowLabels: Boolean;
  AAutoPause: TAutoPauseMode
);
begin
  FShowGrid      := AShowGrid;
  FShowLabels    := AShowLabels;
  FAutoPauseMode := AAutoPause;

  FUpdatingUI := True;
  try
    if FTogGrid <> nil then
      FTogGrid.SetCheckedSilent(FShowGrid);
    if FTogLabels <> nil then
      FTogLabels.SetCheckedSilent(FShowLabels);
    if FBtnAutoPause <> nil then
      FBtnAutoPause.Caption := AutoPauseCaption(FAutoPauseMode);
  finally
    FUpdatingUI := False;
  end;
end;

procedure TInspectorController.RelayoutCards(const ADPI: TDPIContext; AWidth, AHeight: Integer);
var
  Pad, Gap, CardW, SetH, OpsH, InspH, Y: Integer;
begin
  Pad   := ADPI.Px(4);
  Gap   := ADPI.Px(5);
  CardW := Max(120, AWidth - (Pad * 2));

  // Balanced vertical split so all 3 cards (including Simulation Settings) fit completely
  SetH  := ADPI.Px(112);
  OpsH  := ADPI.Px(160);
  InspH := Max(ADPI.Px(180), AHeight - SetH - OpsH - (Gap * 2) - (Pad * 2));

  Y := Pad;
  FCardInspector.SetBounds(Pad, Y, CardW, InspH);
  Inc(Y, InspH + Gap);

  FCardOps.SetBounds(Pad, Y, CardW, OpsH);
  Inc(Y, OpsH + Gap);

  FCardSettings.SetBounds(Pad, Y, CardW, Max(ADPI.Px(96), AHeight - Y - Pad));
end;

procedure TInspectorController.RelayoutInspectorCard(
  const ADPI: TDPIContext;
  AEffKind: TInspectorTargetKind;
  AModType: TModuleType
);
var
  W, Pad, InnerW, HalfW, Y, RowH, Gap, TogH, SldH, BtnH: Integer;
begin
  HideInspectorControls;

  W      := FCardInspector.ClientWidth;
  Pad    := ADPI.Px(10);
  InnerW := Max(80, W - (Pad * 2));
  HalfW  := InnerW shr 1;
  RowH   := ADPI.Px(17);
  Gap    := ADPI.Px(4);
  TogH   := ADPI.Px(20);
  SldH   := ADPI.Px(28);
  BtnH   := ADPI.Px(24);
  Y      := FCardInspector.GetScaledHeaderHeight + ADPI.Px(5);

  // 4-Row Key-Value Telemetry Table
  FLblKey1.SetBounds(Pad, Y, HalfW, RowH);
  FLblVal1.SetBounds(Pad + HalfW, Y, InnerW - HalfW, RowH);
  Inc(Y, RowH + ADPI.Px(1));

  FLblKey2.SetBounds(Pad, Y, HalfW, RowH);
  FLblVal2.SetBounds(Pad + HalfW, Y, InnerW - HalfW, RowH);
  Inc(Y, RowH + ADPI.Px(1));

  FLblKey3.SetBounds(Pad, Y, HalfW, RowH);
  FLblVal3.SetBounds(Pad + HalfW, Y, InnerW - HalfW, RowH);
  Inc(Y, RowH + ADPI.Px(1));

  FLblKey4.SetBounds(Pad, Y, HalfW, RowH);
  FLblVal4.SetBounds(Pad + HalfW, Y, InnerW - HalfW, RowH);
  Inc(Y, RowH + Gap);

  case AEffKind of
    itkModule:
      begin
        FTogPower.SetBounds(Pad, Y, InnerW, TogH);
        FTogPower.Visible := True;
        Inc(Y, TogH + Gap);

        if ModuleIsPressurized(AModType) then
        begin
          FLblBulkheadRow.SetBounds(Pad, Y, InnerW - ADPI.Px(116), TogH);
          FLblBulkheadRow.Visible := True;
          FBtnHatchOpen.SetBounds(W - Pad - ADPI.Px(112), Y, ADPI.Px(54), TogH);
          FBtnHatchOpen.Visible := True;
          FBtnHatchClose.SetBounds(W - Pad - ADPI.Px(54), Y, ADPI.Px(54), TogH);
          FBtnHatchClose.Visible := True;
          Inc(Y, TogH + Gap);
        end;

        if (AModType = mtATCS) or ModuleIsPressurized(AModType) then
        begin
          FSldPumpThrottle.SetBounds(Pad, Y, InnerW, SldH);
          FSldPumpThrottle.Visible := True;
          Inc(Y, SldH + Gap);
        end;

        if ModuleSupportsFold(AModType) then
        begin
          FTogFold.SetBounds(Pad, Y, InnerW, TogH);
          FTogFold.Visible := True;
          Inc(Y, TogH + Gap);
        end;

        FBtnRepair.SetBounds(Pad, Y, InnerW, BtnH);
        FBtnRepair.Visible := True;
      end;

    itkBulkhead:
      begin
        FLblBulkheadRow.SetBounds(Pad, Y, InnerW - ADPI.Px(116), TogH);
        FLblBulkheadRow.Visible := True;
        FBtnHatchOpen.SetBounds(W - Pad - ADPI.Px(112), Y, ADPI.Px(54), TogH);
        FBtnHatchOpen.Visible := True;
        FBtnHatchClose.SetBounds(W - Pad - ADPI.Px(54), Y, ADPI.Px(54), TogH);
        FBtnHatchClose.Visible := True;
      end;
  else
    // Station Overview
    FLblExtraInfo.SetBounds(Pad, Y, InnerW, RowH);
    FLblExtraInfo.Visible := True;
    Inc(Y, RowH + Gap);

    FBtnShelterAll.SetBounds(Pad, Y, InnerW, BtnH);
    FBtnShelterAll.Visible := True;
    Inc(Y, BtnH + Gap);

    FBtnDebrisAvoid.SetBounds(Pad, Y, InnerW, BtnH);
    FBtnDebrisAvoid.Visible := True;
  end;
end;

procedure TInspectorController.RelayoutOpsCard(const ADPI: TDPIContext);
var
  W, Pad, InnerW, Y, RowH, Gap, BtnH, SldH: Integer;
begin
  W      := FCardOps.ClientWidth;
  Pad    := ADPI.Px(10);
  InnerW := Max(80, W - (Pad * 2));
  RowH   := ADPI.Px(21);
  SldH   := ADPI.Px(30);
  BtnH   := ADPI.Px(24);
  Gap    := ADPI.Px(5);
  Y      := FCardOps.GetScaledHeaderHeight + ADPI.Px(5);

  FLblShedTitle.SetBounds(Pad, Y, InnerW - ADPI.Px(114), RowH);
  FBtnShedPriority.SetBounds(W - Pad - ADPI.Px(110), Y, ADPI.Px(110), RowH);
  Inc(Y, RowH + Gap);

  FSldTargetOrbit.SetBounds(Pad, Y, InnerW, SldH);
  Inc(Y, SldH + Gap);

  FBtnReboost.SetBounds(Pad, Y, InnerW, BtnH);
  Inc(Y, BtnH + Gap);

  FBtnConfirmCargo.SetBounds(Pad, Y, InnerW, BtnH);
end;

procedure TInspectorController.RelayoutSettingsCard(const ADPI: TDPIContext);
var
  W, Pad, InnerW, Y, RowH, Gap: Integer;
begin
  W      := FCardSettings.ClientWidth;
  Pad    := ADPI.Px(10);
  InnerW := Max(80, W - (Pad * 2));
  RowH   := ADPI.Px(21);
  Gap    := ADPI.Px(4);
  Y      := FCardSettings.GetScaledHeaderHeight + ADPI.Px(5);

  FTogGrid.SetBounds(Pad, Y, InnerW, RowH);
  Inc(Y, RowH + Gap);

  FTogLabels.SetBounds(Pad, Y, InnerW, RowH);
  Inc(Y, RowH + Gap);

  FLblAutoPauseTitle.SetBounds(Pad, Y, InnerW - ADPI.Px(124), RowH);
  FBtnAutoPause.SetBounds(W - Pad - ADPI.Px(120), Y, ADPI.Px(120), RowH);
end;

procedure TInspectorController.BindStationInspector(const ASnap: TSimSnapshot);
var
  HasDebris: Boolean;
  I: Integer;
begin
  FCardInspector.HeaderText := 'INSPECTOR: HELIOS-IV STATION';

  SetLabelFast(FLblKey1, 'Safety Index');
  SetLabelFast(FLblVal1, Format('%.1f%%', [ASnap.SafetyIndexPct]));
  if ASnap.SafetyIndexPct < 75.0 then
    SetLabelColorFast(FLblVal1, DARK_COL_ACCENT_RED)
  else if ASnap.SafetyIndexPct < 88.0 then
    SetLabelColorFast(FLblVal1, DARK_COL_ACCENT_AMBER)
  else
    SetLabelColorFast(FLblVal1, DARK_COL_ACCENT_GREEN);

  SetLabelFast(FLblKey2, 'Peak Temp');
  SetLabelFast(FLblVal2, Format('%.1f °C', [ASnap.MaxModuleTempC]));
  if ASnap.MaxModuleTempC >= 38.0 then
    SetLabelColorFast(FLblVal2, DARK_COL_ACCENT_RED)
  else if ASnap.MaxModuleTempC > DEF_CABIN_TEMP_MAX_C then
    SetLabelColorFast(FLblVal2, DARK_COL_ACCENT_AMBER)
  else
    SetLabelColorFast(FLblVal2, DARK_COL_TEXT_PRIMARY);

  SetLabelFast(FLblKey3, 'Cabin Pressure');
  SetLabelFast(FLblVal3, Format('%.1f kPa', [ASnap.AvgPressureKpa]));
  SetLabelColorFast(FLblVal3, DARK_COL_TEXT_PRIMARY);

  SetLabelFast(FLblKey4, 'Power Load');
  SetLabelFast(FLblVal4, Format('%.1f / %.1f kW', [ASnap.TotalPowerLoadKw, ASnap.TotalPowerGenKw]));
  SetLabelColorFast(FLblVal4, DARK_COL_TEXT_PRIMARY);

  SetLabelFast(
    FLblExtraInfo,
    Format('O2:%.0fkg H2O:%.0fL FUEL:%.0fkg SP:%.0fkg',
      [ASnap.TotalO2StoredKg, ASnap.TotalWaterStoredL,
       ASnap.TotalHydrazineStoredKg, ASnap.TotalSparePartsStoredKg])
  );

  HasDebris := False;
  for I := 0 to ASnap.ActiveEventCount - 1 do
    if ASnap.ActiveEvents[I].IsActive and (ASnap.ActiveEvents[I].EventType = etSpaceDebris) then
    begin
      HasDebris := True;
      Break;
    end;

  FBtnDebrisAvoid.Enabled := HasDebris and (ASnap.TotalHydrazineStoredKg >= 5.0);
  FBtnShelterAll.Enabled  := (ASnap.CrewCount > 0);
end;

procedure TInspectorController.BindModuleInspector(const ASnap: TSimSnapshot; AModIdx: Integer);
var
  M: TModuleStateRec;
  I: Integer;
  NeedsRep, IsEVA: Boolean;
begin
  M := ASnap.Modules[AModIdx];
  FCardInspector.HeaderText := 'INSPECTOR: ' + ModuleTypeToCode(M.ModuleType);

  SetLabelFast(FLblKey1, 'Integrity');
  SetLabelFast(FLblVal1, Format('%.0f%%', [M.IntegrityPct]));
  if M.IntegrityPct < 50.0 then
    SetLabelColorFast(FLblVal1, DARK_COL_ACCENT_RED)
  else if M.IntegrityPct < 80.0 then
    SetLabelColorFast(FLblVal1, DARK_COL_ACCENT_AMBER)
  else
    SetLabelColorFast(FLblVal1, DARK_COL_ACCENT_GREEN);

  SetLabelFast(FLblKey2, 'Temperature');
  SetLabelFast(FLblVal2, Format('%.1f °C', [M.TemperatureC]));
  if M.TemperatureC >= 38.0 then
    SetLabelColorFast(FLblVal2, DARK_COL_ACCENT_RED)
  else if M.TemperatureC > DEF_CABIN_TEMP_MAX_C then
    SetLabelColorFast(FLblVal2, DARK_COL_ACCENT_AMBER)
  else
    SetLabelColorFast(FLblVal2, DARK_COL_TEXT_PRIMARY);

  SetLabelFast(FLblKey3, 'Pressure');
  if ModuleIsPressurized(M.ModuleType) then
  begin
    SetLabelFast(FLblVal3, Format('%.1f kPa', [M.PressureKpa]));
    if M.PressureKpa < DEF_PRESSURE_HYPOXIA_KPA then
      SetLabelColorFast(FLblVal3, DARK_COL_ACCENT_RED)
    else if M.PressureKpa < DEF_PRESSURE_MIN_KPA then
      SetLabelColorFast(FLblVal3, DARK_COL_ACCENT_AMBER)
    else
      SetLabelColorFast(FLblVal3, DARK_COL_TEXT_PRIMARY);
  end
  else
  begin
    SetLabelFast(FLblVal3, 'VACUUM');
    SetLabelColorFast(FLblVal3, DARK_COL_TEXT_MUTED);
  end;

  SetLabelFast(FLblKey4, 'Power Load');
  SetLabelFast(FLblVal4, Format('%.1f kW', [M.CurrentPowerDrawKw]));
  SetLabelColorFast(FLblVal4, DARK_COL_TEXT_PRIMARY);

  // Cache adjacent bulkheads for OPEN / SEAL buttons
  FAdjBulkheadCount := 0;
  FAdjAnyOpen       := False;
  for I := 0 to ASnap.BulkheadCount - 1 do
  begin
    if (ASnap.Bulkheads[I].ModuleAUID = M.UID) or (ASnap.Bulkheads[I].ModuleBUID = M.UID) then
    begin
      if FAdjBulkheadCount <= High(FAdjBulkheadIDs) then
      begin
        FAdjBulkheadIDs[FAdjBulkheadCount] := ASnap.Bulkheads[I].BulkheadID;
        Inc(FAdjBulkheadCount);
      end;
      if ASnap.Bulkheads[I].IsOpen then
        FAdjAnyOpen := True;
    end;
  end;

  FUpdatingUI := True;
  try
    FTogPower.SetCheckedSilent(M.PowerEnabled);

    if FTogFold.Visible then
      FTogFold.SetCheckedSilent(M.IsFolded);

    if FSldPumpThrottle.Visible then
    begin
      FSldPumpThrottle.Enabled := M.PowerEnabled;
      FSldPumpThrottle.SetValueSilent(
        EnsureRange(Round(M.PumpThrottle * 100.0), Round(FSldPumpThrottle.MinValue), Round(FSldPumpThrottle.MaxValue))
      );
    end;
  finally
    FUpdatingUI := False;
  end;

  if FBtnHatchOpen.Visible then
  begin
    FBtnHatchOpen.Enabled  := (FAdjBulkheadCount > 0);
    FBtnHatchClose.Enabled := (FAdjBulkheadCount > 0);
    FBtnHatchOpen.Active   := FAdjAnyOpen;
    FBtnHatchClose.Active  := (not FAdjAnyOpen) and (FAdjBulkheadCount > 0);
  end;

  NeedsRep := (M.IntegrityPct < 99.5) or (M.EfficiencyPct < 99.5) or (M.HasLeak and M.LeakDetected);
  // Synchronized with uWorldManager.DoAssignCrewRepair: unpressurized modules require EVA
  IsEVA    := not ModuleIsPressurized(M.ModuleType);

  FBtnRepair.Enabled := NeedsRep and (ASnap.CrewCount > 0) and (not (IsEVA and ASnap.TelemetryNoiseActive));
  if IsEVA and ASnap.TelemetryNoiseActive then
    FBtnRepair.Caption := 'EVA LOCKED (SOLAR STORM)'
  else
    FBtnRepair.Caption := 'ASSIGN REPAIR';
end;

procedure TInspectorController.BindBulkheadInspector(const ASnap: TSimSnapshot; ABHIdx: Integer);
var
  BH: TBulkheadStateRec;
  IdxA, IdxB: Integer;
  CodeA, CodeB: string;
  PresA, PresB: Double;
  BothPressurized: Boolean;
begin
  BH   := ASnap.Bulkheads[ABHIdx];
  IdxA := FindModuleIndexByUID(ASnap, BH.ModuleAUID);
  IdxB := FindModuleIndexByUID(ASnap, BH.ModuleBUID);

  if IdxA >= 0 then
  begin
    CodeA := ModuleTypeToCode(ASnap.Modules[IdxA].ModuleType);
    PresA := ASnap.Modules[IdxA].PressureKpa;
  end
  else
  begin
    CodeA := 'MOD-A';
    PresA := 0.0;
  end;

  if IdxB >= 0 then
  begin
    CodeB := ModuleTypeToCode(ASnap.Modules[IdxB].ModuleType);
    PresB := ASnap.Modules[IdxB].PressureKpa;
  end
  else
  begin
    CodeB := 'MOD-B';
    PresB := 0.0;
  end;

  BothPressurized := (IdxA >= 0) and (IdxB >= 0) and
                     ModuleIsPressurized(ASnap.Modules[IdxA].ModuleType) and
                     ModuleIsPressurized(ASnap.Modules[IdxB].ModuleType);

  FCardInspector.HeaderText := Format('INSPECTOR: BULKHEAD #%d', [BH.BulkheadID]);

  SetLabelFast(FLblKey1, 'Seal Integrity');
  SetLabelFast(FLblVal1, Format('%.0f%%', [BH.SealIntegrityPct]));
  SetLabelColorFast(FLblVal1, DARK_COL_ACCENT_GREEN);

  SetLabelFast(FLblKey2, CodeA + ' Pressure');
  SetLabelFast(FLblVal2, Format('%.1f kPa', [PresA]));
  SetLabelColorFast(FLblVal2, DARK_COL_TEXT_PRIMARY);

  SetLabelFast(FLblKey3, CodeB + ' Pressure');
  SetLabelFast(FLblVal3, Format('%.1f kPa', [PresB]));
  SetLabelColorFast(FLblVal3, DARK_COL_TEXT_PRIMARY);

  SetLabelFast(FLblKey4, 'Pressure Delta');
  SetLabelFast(FLblVal4, Format('%.1f kPa', [Abs(PresA - PresB)]));
  SetLabelColorFast(FLblVal4, DARK_COL_TEXT_PRIMARY);

  // Enforce vacuum safety interlock in UI
  FBtnHatchOpen.Enabled  := BothPressurized;
  FBtnHatchClose.Enabled := True;
  FBtnHatchOpen.Active   := BH.IsOpen;
  FBtnHatchClose.Active  := not BH.IsOpen;
end;

procedure TInspectorController.BindOpsCard(const ASnap: TSimSnapshot);
begin
  FAutoShedPriority        := ASnap.AutoShedPriority;
  FBtnShedPriority.Caption := ShedPriorityCaption(FAutoShedPriority);

  FBtnReboost.Enabled := (ASnap.AltitudeKm < (FTargetOrbitKm - 0.5)) and
                         (ASnap.TotalHydrazineStoredKg >= 2.0) and
                         (not ASnap.IsThrusterFiring);

  if ASnap.CargoDelayPending then
  begin
    FBtnConfirmCargo.Enabled     := False;
    FBtnConfirmCargo.Caption     := 'CARGO DELAYED';
    FBtnConfirmCargo.ButtonStyle := dbsWarning;
  end
  else
  begin
    FBtnConfirmCargo.Caption := 'CONFIRM CARGO';
    FBtnConfirmCargo.Enabled := (ASnap.SimElapsedSec >= ASnap.NextCargoArrivalSec);
    if FBtnConfirmCargo.Enabled then
      FBtnConfirmCargo.ButtonStyle := dbsSuccess
    else
      FBtnConfirmCargo.ButtonStyle := dbsDefault;
  end;
end;

procedure TInspectorController.UpdateFromSnapshot(const ASnap: TSimSnapshot);
var
  DPI: TDPIContext;
  ModIdx, BHIdx, HostW, HostH: Integer;
  EffKind: TInspectorTargetKind;
  ModType: TModuleType;
  NeedLayout: Boolean;
begin
  if FHostPanel = nil then
    Exit;

  HostW := FHostPanel.ClientWidth;
  HostH := FHostPanel.ClientHeight;
  if (HostW <= 0) or (HostH <= 0) then
    Exit;

  DPI.InitForControl(FHostPanel);

  EffKind := FTargetKind;
  ModIdx  := -1;
  BHIdx   := -1;
  ModType := mtCore;

  if EffKind = itkModule then
  begin
    ModIdx := FindModuleIndexByUID(ASnap, FTargetID);
    if ModIdx < 0 then
    begin
      EffKind     := itkNone;
      FTargetKind := itkNone;
      FTargetID   := 0;
    end
    else
      ModType := ASnap.Modules[ModIdx].ModuleType;
  end
  else if EffKind = itkBulkhead then
  begin
    BHIdx := FindBulkheadIndexByID(ASnap, FTargetID);
    if BHIdx < 0 then
    begin
      EffKind     := itkNone;
      FTargetKind := itkNone;
      FTargetID   := 0;
    end;
  end;

  NeedLayout := (EffKind <> FLastLayoutKind) or
                (HostW <> FLastLayoutWidth) or
                (HostH <> FLastLayoutHeight) or
                (DPI.DPI <> FLastDPI) or
                ((EffKind = itkModule) and (ModType <> FLastLayoutModType));

  if NeedLayout then
  begin
    RelayoutCards(DPI, HostW, HostH);
    RelayoutInspectorCard(DPI, EffKind, ModType);
    RelayoutOpsCard(DPI);
    RelayoutSettingsCard(DPI);

    FLastLayoutKind    := EffKind;
    FLastLayoutModType := ModType;
    FLastLayoutWidth   := HostW;
    FLastLayoutHeight  := HostH;
    FLastDPI           := DPI.DPI;
  end;

  case EffKind of
    itkModule:   BindModuleInspector(ASnap, ModIdx);
    itkBulkhead: BindBulkheadInspector(ASnap, BHIdx);
  else
    BindStationInspector(ASnap);
  end;

  BindOpsCard(ASnap);
end;

procedure TInspectorController.HandleHostResize(Sender: TObject);
begin
  InvalidateLayout;
end;

procedure TInspectorController.HandlePowerToggle(Sender: TObject);
var
  Cmd: TSimCommand;
begin
  if FUpdatingUI or (FTargetKind <> itkModule) or (FTargetID <= 0) then
    Exit;

  FillChar(Cmd, SizeOf(Cmd), 0);
  Cmd.CmdType   := cmdToggleModulePower;
  Cmd.TargetUID := FTargetID;
  Cmd.BoolParam := FTogPower.Checked;
  PushCommand(Cmd, acUIToggle);
end;

procedure TInspectorController.HandleFoldToggle(Sender: TObject);
var
  Cmd: TSimCommand;
begin
  if FUpdatingUI or (FTargetKind <> itkModule) or (FTargetID <= 0) then
    Exit;

  FillChar(Cmd, SizeOf(Cmd), 0);
  Cmd.CmdType   := cmdToggleFoldModule;
  Cmd.TargetUID := FTargetID;
  Cmd.BoolParam := FTogFold.Checked;
  PushCommand(Cmd, acUIToggle);
end;

procedure TInspectorController.HandlePumpThrottleChange(Sender: TObject);
var
  Cmd: TSimCommand;
begin
  if FUpdatingUI or (FTargetKind <> itkModule) or (FTargetID <= 0) then
    Exit;

  FillChar(Cmd, SizeOf(Cmd), 0);
  Cmd.CmdType    := cmdSetCoolantPump;
  Cmd.TargetUID  := FTargetID;
  Cmd.FloatParam := EnsureRange(FSldPumpThrottle.Value * 0.01, DEF_PUMP_THROTTLE_MIN, DEF_PUMP_THROTTLE_MAX);
  PushCommand(Cmd, acUIClick);
end;

procedure TInspectorController.HandleHatchOpenClick(Sender: TObject);
var
  I: Integer;
  Cmd: TSimCommand;
begin
  if FTargetKind = itkBulkhead then
  begin
    FillChar(Cmd, SizeOf(Cmd), 0);
    Cmd.CmdType   := cmdSetBulkheadState;
    Cmd.TargetUID := FTargetID;
    Cmd.BoolParam := True;
    PushCommand(Cmd, acAirlockSeal);
    Exit;
  end;

  if (FTargetKind = itkModule) and (FAdjBulkheadCount > 0) then
  begin
    for I := 0 to FAdjBulkheadCount - 1 do
    begin
      FillChar(Cmd, SizeOf(Cmd), 0);
      Cmd.CmdType   := cmdSetBulkheadState;
      Cmd.TargetUID := FAdjBulkheadIDs[I];
      Cmd.BoolParam := True;
      if FCommandQueue <> nil then
        FCommandQueue.Enqueue(Cmd);
    end;
    if FAudio <> nil then
      FAudio.PlaySFX(acAirlockSeal);
    if Assigned(FOnCommandEnqueued) then
      FOnCommandEnqueued(Self);
  end;
end;

procedure TInspectorController.HandleHatchCloseClick(Sender: TObject);
var
  I: Integer;
  Cmd: TSimCommand;
begin
  if FTargetKind = itkBulkhead then
  begin
    FillChar(Cmd, SizeOf(Cmd), 0);
    Cmd.CmdType   := cmdSetBulkheadState;
    Cmd.TargetUID := FTargetID;
    Cmd.BoolParam := False;
    PushCommand(Cmd, acAirlockSeal);
    Exit;
  end;

  if (FTargetKind = itkModule) and (FAdjBulkheadCount > 0) then
  begin
    for I := 0 to FAdjBulkheadCount - 1 do
    begin
      FillChar(Cmd, SizeOf(Cmd), 0);
      Cmd.CmdType   := cmdSetBulkheadState;
      Cmd.TargetUID := FAdjBulkheadIDs[I];
      Cmd.BoolParam := False;
      if FCommandQueue <> nil then
        FCommandQueue.Enqueue(Cmd);
    end;
    if FAudio <> nil then
      FAudio.PlaySFX(acAirlockSeal);
    if Assigned(FOnCommandEnqueued) then
      FOnCommandEnqueued(Self);
  end;
end;

procedure TInspectorController.HandleRepairClick(Sender: TObject);
var
  Cmd: TSimCommand;
begin
  if (FTargetKind <> itkModule) or (FTargetID <= 0) then
    Exit;

  FillChar(Cmd, SizeOf(Cmd), 0);
  Cmd.CmdType   := cmdAssignCrewRepair;
  Cmd.TargetUID := 0; // Auto-select best available crew member
  Cmd.IntParam1 := FTargetID;
  PushCommand(Cmd, acUIClick);
end;

procedure TInspectorController.HandleShelterAllClick(Sender: TObject);
var
  Cmd: TSimCommand;
begin
  FillChar(Cmd, SizeOf(Cmd), 0);
  Cmd.CmdType := cmdShelterAllCrew;
  PushCommand(Cmd, acUIClick);
end;

procedure TInspectorController.HandleDebrisAvoidClick(Sender: TObject);
var
  Cmd: TSimCommand;
begin
  FillChar(Cmd, SizeOf(Cmd), 0);
  Cmd.CmdType := cmdExecuteDebrisAvoidance;
  PushCommand(Cmd, acUIClick);
end;

procedure TInspectorController.HandleShedPriorityClick(Sender: TObject);
var
  NextOrd: Integer;
  Cmd: TSimCommand;
begin
  NextOrd := Ord(FAutoShedPriority) + 1;
  if NextOrd > Ord(High(TAutoShedPriority)) then
    NextOrd := Ord(Low(TAutoShedPriority));
  FAutoShedPriority        := TAutoShedPriority(NextOrd);
  FBtnShedPriority.Caption := ShedPriorityCaption(FAutoShedPriority);

  FillChar(Cmd, SizeOf(Cmd), 0);
  Cmd.CmdType   := cmdSetAutoShedPriority;
  Cmd.IntParam1 := NextOrd;
  PushCommand(Cmd, acUIToggle);
end;

procedure TInspectorController.HandleTargetOrbitChange(Sender: TObject);
begin
  FTargetOrbitKm := EnsureRange(
    FSldTargetOrbit.Value,
    FSldTargetOrbit.MinValue,
    FSldTargetOrbit.MaxValue
  );
end;

procedure TInspectorController.HandleReboostClick(Sender: TObject);
var
  Cmd: TSimCommand;
begin
  FillChar(Cmd, SizeOf(Cmd), 0);
  Cmd.CmdType    := cmdExecuteReboost;
  Cmd.FloatParam := FTargetOrbitKm;
  PushCommand(Cmd, acUIClick);
end;

procedure TInspectorController.HandleConfirmCargoClick(Sender: TObject);
var
  Cmd: TSimCommand;
begin
  FillChar(Cmd, SizeOf(Cmd), 0);
  Cmd.CmdType := cmdConfirmCargoResupply;
  PushCommand(Cmd, acUIClick);
end;

procedure TInspectorController.HandleGridToggle(Sender: TObject);
begin
  if FUpdatingUI then
    Exit;
  FShowGrid := FTogGrid.Checked;
  if FAudio <> nil then
    FAudio.PlaySFX(acUIToggle);
  if Assigned(FOnToggleGrid) then
    FOnToggleGrid(FShowGrid);
end;

procedure TInspectorController.HandleLabelsToggle(Sender: TObject);
begin
  if FUpdatingUI then
    Exit;
  FShowLabels := FTogLabels.Checked;
  if FAudio <> nil then
    FAudio.PlaySFX(acUIToggle);
  if Assigned(FOnToggleLabels) then
    FOnToggleLabels(FShowLabels);
end;

procedure TInspectorController.HandleAutoPauseClick(Sender: TObject);
var
  NextOrd: Integer;
begin
  NextOrd := Ord(FAutoPauseMode) + 1;
  if NextOrd > Ord(High(TAutoPauseMode)) then
    NextOrd := Ord(Low(TAutoPauseMode));
  FAutoPauseMode        := TAutoPauseMode(NextOrd);
  FBtnAutoPause.Caption := AutoPauseCaption(FAutoPauseMode);
  if FAudio <> nil then
    FAudio.PlaySFX(acUIToggle);
  if Assigned(FOnChangeAutoPause) then
    FOnChangeAutoPause(FAutoPauseMode);
end;

end.
