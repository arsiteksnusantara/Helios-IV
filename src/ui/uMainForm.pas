unit uMainForm;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  Messages,
  Classes,
  SysUtils,
  Math,
  Graphics,
  Controls,
  Forms,
  Dialogs,
  ExtCtrls,
  StdCtrls,
  LCLType, Menus,
  uConstants,
  uTypes,
  uSimSnapshot,
  uCommandQueue,
  uConfigLoader,
  uDatabaseManager,
  uSaveLoadService,
  uAudioManager,
  uWorldManager,
  uSimThread,
  uStationRenderer,
  uOverlayRenderer,
  uTelemetryChartRenderer,
  uDPIHelper,
  uDarkControls,
  uInspectorController,
  UnitAbout,
  uLogConsoleController;

type
  TModalDrawerKind = (
    mdkNone,
    mdkBuild,
    mdkResearch,
    mdkCargo,
    mdkMissionOps,
    mdkOutcome
  );

  { TMainForm
    Primary 60 FPS command deck for HELIOS-IV.
    Orchestrates decoupled rendering (TStationRenderer, TOverlayRenderer,
    TTelemetryChartRenderer), lock-free snapshot ingestion, zero-allocation
    HUD updates, Per-Monitor DPI scaling, and contextual mission drawers. }
  TMainForm = class(TForm)
    MainMenu1: TMainMenu;
    MenuItem1: TMenuItem;
    MenuItem2: TMenuItem;
    MenuItem3: TMenuItem;
    mnAbout: TMenuItem;
    mnHelp: TMenuItem;
    mnTerminate: TMenuItem;
    pbTelemetryChart: TPaintBox;
    pbViewport: TPaintBox;
    pnlBottomDock: TPanel;
    pnlChartHost: TPanel;
    pnlLogHost: TPanel;
    pnlTopBar: TPanel;
    pnlRightDock: TPanel;
    Separator1: TMenuItem;
    splRight: TSplitter;
    pnlViewportHost: TPanel;
    tmrRender: TTimer;
    tmrHudSync: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure mnAboutClick( Sender: TObject) ;
    procedure mnTerminateClick( Sender: TObject) ;
    procedure pbViewportPaint(Sender: TObject);
    procedure pbViewportMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure pbViewportMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure pbViewportMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure pbViewportMouseWheel(Sender: TObject; Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint; var Handled: Boolean);
    procedure pbViewportDblClick(Sender: TObject);
    procedure pbTelemetryChartPaint(Sender: TObject);
    procedure pbTelemetryChartMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure pbTelemetryChartMouseLeave(Sender: TObject);
    procedure tmrRenderTimer(Sender: TObject);
    procedure tmrHudSyncTimer(Sender: TObject);
  private
    // Core simulation & persistence services
    FConfigLoader: TConfigLoader;
    FDbManager: TDatabaseManager;
    FSaveService: TSaveLoadService;
    FAudio: TAudioManager;
    FCommandQueue: TCommandQueue;
    FSnapshotBuffer: TSnapshotBuffer;
    FWorldManager: TWorldManager;
    FSimThread: TSimulationThread;

    // Pre-allocated latest simulation snapshot (zero per-frame heap allocation)
    FSnap: TSimSnapshot;
    FLastSnapVersion: Cardinal;

    // Rendering engines
    FStationRenderer: TStationRenderer;
    FOverlayRenderer: TOverlayRenderer;
    FChartRenderer: TTelemetryChartRenderer;
    FChartMode: TTelemetryChartMode;
    FChartHoverX: Integer;
    FLastChartTelemetryVer: Cardinal;

    // Dock controllers
    FInspectorCtrl: TInspectorController;
    FLogCtrl: TLogConsoleController;

    // Top HUD bar controls (Blueprint 1-row aerospace layout)
    FTopPanel: TDarkPanel;
    FLblBrand: TLabel;
    FLblSubBrand: TLabel;
    FLblClock: TLabel;
    FLblPhaseTitle: TLabel;
    FLblPhaseVal: TLabel;

    FLblKpiPowerTitle: TLabel;
    FLblKpiPower: TLabel;
    FLblKpiBattTitle: TLabel;
    FLblKpiBatt: TLabel;
    FBarKpiBatt: TDarkProgressBar;
    FLblKpiCabinTitle: TLabel;
    FLblKpiPress: TLabel;
    FLblKpiOrbitTitle: TLabel;
    FLblKpiAlt: TLabel;
    FLblKpiScoreTitle: TLabel;
    FLblKpiScore: TLabel;

    FBtnTimePause: TDarkButton;
    FBtnTime1x: TDarkButton;
    FBtnTime5x: TDarkButton;
    FBtnTime20x: TDarkButton;
    FBtnTime60x: TDarkButton;

    FBtnActionBuild: TDarkButton;
    FBtnActionLabs: TDarkButton;
    FBtnActionCargo: TDarkButton;
    FBtnActionOps: TDarkButton;
    FBtnAlertJump: TDarkButton;

    // Floating viewport top-left overlay bar (ALT/VEL + View Mode)
    FViewportHudBar: TDarkPanel;
    FLblViewportInfo: TLabel;
    FLblOverlayTitle: TLabel;
    FBtnOvSchem: TDarkButton;
    FBtnOvTherm: TDarkButton;
    FBtnOvPower: TDarkButton;
    FBtnOvPress: TDarkButton;

    // Chart mode selector buttons inside pnlChartHost
    FChartHeaderPanel: TDarkPanel;
    FBtnChartAll: TDarkButton;
    FBtnChartPwr: TDarkButton;
    FBtnChartTmp: TDarkButton;
    FBtnChartO2: TDarkButton;

    // Contextual floating drawer for Build / Research / Cargo / Mission Ops / Outcome
    FModalDrawer: TDarkPanel;
    FModalKind: TModalDrawerKind;
    FLblModalDesc: TLabel;
    FBtnModalClose: TDarkButton;
    FModalRowBtns: array[0..7] of TDarkButton;
    FModalRowBars: array[0..4] of TDarkProgressBar;

    // Build placement & input state
    FBuildModeActive: Boolean;
    FBuildModuleType: TModuleType;
    FBuildGridX: Integer;
    FBuildGridY: Integer;
    FBuildCellValid: Boolean;
    FViewportPanDragged: Boolean;
    FRightMouseDownX: Integer;
    FRightMouseDownY: Integer;

    // Timing & dirty-state tracking
    FQpcFreq: Int64;
    FLastRenderQpc: Int64;
    FAnimTimeSec: Single;
    FLastTopLayoutW: Integer;
    FLastTopDPI: Integer;
    FLastMissionState: TMissionState;
    FCurrentAutoPauseMode: TAutoPauseMode;
    FAudioMuted: Boolean;

    procedure WMEraseBkgnd(var Msg: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMDpiChanged(var Msg: TMessage); message WM_DPICHANGED;

    procedure InvalidateViewport; inline;
    procedure InvalidateChart; inline;

    procedure InitializeServices;
    procedure ShutdownServices;
    procedure ConfigureBottomDockLayout;
    procedure BuildTopHudControls;
    procedure BuildViewportOverlayControls;
    procedure BuildChartHeaderControls;
    procedure BuildModalDrawerControls;

    function CreateTopButton(
      AParent: TWinControl;
      const ACaption: string;
      AStyle: TDarkButtonStyle;
      ATag: PtrInt;
      AOnClick: TNotifyEvent;
      AMono: Boolean = True
    ): TDarkButton;
    function CreateHudLabel(
      AParent: TWinControl;
      AFontSizePt: Integer;
      ABold, AMono: Boolean;
      AColor: COLORREF
    ): TLabel;

    procedure RelayoutTopHud;
    procedure RelayoutViewportOverlay;
    procedure RelayoutChartHeader;
    procedure RelayoutModalDrawer;
    procedure SyncTopHudFromSnapshot;
    procedure SyncModalDrawerFromSnapshot;

    procedure SetLabelFast(ALabel: TLabel; const AText: string); inline;
    procedure SetLabelColorFast(ALabel: TLabel; AColor: COLORREF); inline;
    procedure AppendConsoleNotice(ASeverity: TAlertSeverity; const AText: string);
    procedure EnqueueCommand(const ACmd: TSimCommand; AClip: TAudioClipId = acUIClick);

    function CountModulesOfTypeInSnapshot(AModType: TModuleType): Integer;
    function CanPlaceModuleInSnapshot(AGridX, AGridY: Integer): Boolean;
    procedure EnterBuildMode(AModType: TModuleType);
    procedure ExitBuildMode;

    procedure OpenModalDrawer(AKind: TModalDrawerKind);
    procedure CloseModalDrawer;

    procedure ExecuteQuickSave(ASlotID: Integer; const ASlotName: string);
    procedure ExecuteQuickLoad(ASlotID: Integer);

    // UI event handlers
    procedure HandleTimeScaleClick(Sender: TObject);
    procedure HandleOverlayModeClick(Sender: TObject);
    procedure HandleChartModeClick(Sender: TObject);
    procedure HandleTopActionClick(Sender: TObject);
    procedure HandleAlertJumpClick(Sender: TObject);
    procedure HandleModalCloseClick(Sender: TObject);
    procedure HandleModalRowActionClick(Sender: TObject);
    procedure HandleInspectorCommand(Sender: TObject);
    procedure HandleInspectorToggleGrid(AValue: Boolean);
    procedure HandleInspectorToggleLabels(AValue: Boolean);
    procedure HandleInspectorChangeAutoPause(AMode: TAutoPauseMode);
    procedure HandleLogJumpModule(AModuleUID: Integer);
  public
    procedure SetSimulationTimeScale(AScale: Integer);
    procedure SetOverlayMode(AMode: TOverlayMode);
    procedure SetTelemetryChartMode(AMode: TTelemetryChartMode);
  end;

var
  MainForm: TMainForm;

implementation

{$R *.lfm}

function MakeColorRef(AR, AG, AB: Byte): COLORREF; inline;
begin
  Result := COLORREF(AR) or (COLORREF(AG) shl 8) or (COLORREF(AB) shl 16);
end;

function Pad2Int(AVal: Integer): string; inline;
begin
  if AVal < 0 then
    AVal := 0;
  if AVal < 10 then
    Result := '0' + IntToStr(AVal)
  else
    Result := IntToStr(AVal);
end;

function FormatSignedKw(AVal: Double): string; inline;
var
  AbsStr: string;
begin
  AbsStr := FormatFloat('0.0', Abs(AVal));
  if AVal > 0.04 then
    Result := '+' + AbsStr + ' kW'
  else if AVal < -0.04 then
    Result := '-' + AbsStr + ' kW'
  else
    Result := '0.0 kW';
end;

{ TMainForm }

procedure TMainForm.WMEraseBkgnd(var Msg: TWMEraseBkgnd);
begin
  Msg.Result := 1;
end;

procedure TMainForm.WMDpiChanged(var Msg: TMessage);
begin
  ApplyDPIChangedToForm(Self, Msg.WParam, Msg.LParam);
  FLastTopLayoutW := -1;
  FLastTopDPI     := -1;
  RelayoutTopHud;
  RelayoutViewportOverlay;
  RelayoutChartHeader;
  if FInspectorCtrl <> nil then
    FInspectorCtrl.InvalidateLayout;
  if FLogCtrl <> nil then
    FLogCtrl.InvalidateLayout;
  if FChartRenderer <> nil then
    FChartRenderer.Invalidate;
  if FModalKind <> mdkNone then
    RelayoutModalDrawer;
  Msg.Result := 0;
end;

procedure TMainForm.InvalidateViewport;
begin
  if pnlViewportHost.HandleAllocated then
    Windows.InvalidateRect(pnlViewportHost.Handle, nil, False)
  else
    pbViewport.Invalidate;
end;

procedure TMainForm.InvalidateChart;
begin
  if pnlChartHost.HandleAllocated then
    Windows.InvalidateRect(pnlChartHost.Handle, nil, False)
  else
    pbTelemetryChart.Invalidate;
end;

procedure TMainForm.ConfigureBottomDockLayout;
var
  DPI: TDPIContext;
begin
  DPI.InitForControl(Self);
  // Blueprint layout: Telemetry Trend Chart (left) | Event Log (right)
  pnlChartHost.Align := alLeft;
  pnlChartHost.Width := Max(DPI.Px(400), (ClientWidth * 39) div 100);
  pnlLogHost.Align   := alClient;
end;

procedure TMainForm.FormCreate(Sender: TObject);
var
  InspectorPanel, LogPanel: TDarkPanel;
begin
  ControlStyle := ControlStyle + [csOpaque];
  pnlViewportHost.ControlStyle   := pnlViewportHost.ControlStyle + [csOpaque];
  pnlViewportHost.DoubleBuffered := True;
  pnlChartHost.ControlStyle      := pnlChartHost.ControlStyle + [csOpaque];
  pnlChartHost.DoubleBuffered    := True;

  ApplyDarkThemeToForm(Self);
  Caption := 'HELIOS-IV // Orbital Station Operations Control';

  if not QueryPerformanceFrequency(FQpcFreq) then
    FQpcFreq := 1000;
  QueryPerformanceCounter(FLastRenderQpc);

  FAnimTimeSec           := 0.0;
  FLastTopLayoutW        := -1;
  FLastTopDPI            := -1;
  FLastMissionState      := msRunning;
  FCurrentAutoPauseMode  := apmCritical;
  FAudioMuted            := False;
  FChartMode             := tcmCombined;
  FChartHoverX           := -1;
  FLastChartTelemetryVer := 0;
  FLastSnapVersion       := 0;

  FBuildModeActive    := False;
  FBuildModuleType    := mtSolar;
  FBuildGridX         := 0;
  FBuildGridY         := 0;
  FBuildCellValid     := False;
  FViewportPanDragged := False;
  FRightMouseDownX    := 0;
  FRightMouseDownY    := 0;
  FModalKind          := mdkNone;

  InitEmptySnapshot(FSnap);

  InitializeServices;
  ConfigureBottomDockLayout;
  BuildTopHudControls;
  BuildViewportOverlayControls;
  BuildChartHeaderControls;
  BuildModalDrawerControls;

  // Bind dock controllers
  InspectorPanel := TDarkPanel.Create(pnlRightDock);
  InspectorPanel.Parent := pnlRightDock;
  InspectorPanel.Align  := alClient;
  FInspectorCtrl := TInspectorController.Create(
    InspectorPanel,
    FCommandQueue,
    FAudio
  );
  FInspectorCtrl.OnCommandEnqueued  := @HandleInspectorCommand;
  FInspectorCtrl.OnToggleGrid       := @HandleInspectorToggleGrid;
  FInspectorCtrl.OnToggleLabels     := @HandleInspectorToggleLabels;
  FInspectorCtrl.OnChangeAutoPause  := @HandleInspectorChangeAutoPause;
  FInspectorCtrl.SyncSimulationSettings(
    FStationRenderer.ShowGrid,
    FStationRenderer.ShowModuleLabels,
    FCurrentAutoPauseMode
  );

  LogPanel := TDarkPanel.Create(pnlLogHost);
  LogPanel.Parent := pnlLogHost;
  LogPanel.Align  := alClient;
  FLogCtrl := TLogConsoleController.Create(
    LogPanel,
    FSimThread,
    FAudio
  );
  FLogCtrl.OnJumpToModule := @HandleLogJumpModule;
  LogPanel.HeaderText := 'EVENT LOG && SYSTEM CONSOLE';

  // Initial snapshot sync & framing
  FSnapshotBuffer.ReadForce(FSnap);
  FLastSnapVersion := FSnap.Version;
  FStationRenderer.FocusOnStation(FSnap, True);
  SyncTopHudFromSnapshot;
  FInspectorCtrl.UpdateFromSnapshot(FSnap);
  FLogCtrl.SyncAllFromSimThread;
end;

procedure TMainForm.FormDestroy(Sender: TObject);
begin
  tmrRender.Enabled  := False;
  tmrHudSync.Enabled := False;
  ShutdownServices;
end;

procedure TMainForm.FormShow(Sender: TObject);
begin
  EnableDarkTitleBar(Handle);
  RelayoutTopHud;
  RelayoutViewportOverlay;
  RelayoutChartHeader;
  FStationRenderer.FocusOnStation(FSnap, True);

  if FSimThread <> nil then
    FSimThread.StartSimulation;

  tmrRender.Enabled  := True;
  tmrHudSync.Enabled := True;
end;

procedure TMainForm.FormResize(Sender: TObject);
begin
  RelayoutTopHud;
  RelayoutViewportOverlay;
  RelayoutChartHeader;
  if FModalKind <> mdkNone then
    RelayoutModalDrawer;
end;

procedure TMainForm.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  tmrRender.Enabled  := False;
  tmrHudSync.Enabled := False;
  if FSimThread <> nil then
    FSimThread.StopAndWait;
  CanClose := True;
end;

procedure TMainForm.InitializeServices;
var
  BaseDir, SpritesDir, DbPath, SchemaPath: string;
begin
  BaseDir := ExtractFilePath(ParamStr(0));

  FConfigLoader := TConfigLoader.Create(BaseDir);
  FConfigLoader.LoadAll;

  FCurrentAutoPauseMode := FConfigLoader.AppSettings.AutoPauseMode;

  DbPath     := FConfigLoader.ResolvePath(FConfigLoader.AppSettings.DatabasePath);
  SchemaPath := FConfigLoader.ResolvePath(FConfigLoader.AppSettings.SchemaPath);
  SpritesDir := FConfigLoader.ResolvePath(DIR_ASSET + 'sprites');

  FDbManager := TDatabaseManager.Create;
  if FDbManager.Open(DbPath) then
    FDbManager.EnsureSchemaInitialized(SchemaPath);

  FSaveService := TSaveLoadService.Create(FDbManager);

  FAudio := TAudioManager.Create;
  FAudio.Initialize(FConfigLoader.ResolvePath(FConfigLoader.AppSettings.AudioDir));

  FCommandQueue   := TCommandQueue.Create;
  FSnapshotBuffer := TSnapshotBuffer.Create;

  FWorldManager := TWorldManager.Create(FConfigLoader);
  FWorldManager.StartNewMission(osNominal);

  FStationRenderer := TStationRenderer.Create;
  FStationRenderer.Initialize(SpritesDir);
  FStationRenderer.ApplySettings(FConfigLoader.AppSettings);

  FOverlayRenderer := TOverlayRenderer.Create;
  FChartRenderer   := TTelemetryChartRenderer.Create;

  FSimThread := TSimulationThread.Create(
    FWorldManager,
    FCommandQueue,
    FSnapshotBuffer,
    FAudio,
    False
  );
  FSimThread.SetAutoPauseMode(FCurrentAutoPauseMode);
  FSimThread.SetAutoSaveConfig(
    FConfigLoader.AppSettings.AutoSaveEnabled,
    FConfigLoader.AppSettings.AutoSaveIntervalSimHours
  );
end;

procedure TMainForm.ShutdownServices;
begin
  if FSimThread <> nil then
  begin
    FSimThread.StopAndWait;
    FreeAndNil(FSimThread);
  end;

  FreeAndNil(FLogCtrl);
  FreeAndNil(FInspectorCtrl);
  FreeAndNil(FChartRenderer);
  FreeAndNil(FOverlayRenderer);
  FreeAndNil(FStationRenderer);
  FreeAndNil(FWorldManager);
  FreeAndNil(FSnapshotBuffer);
  FreeAndNil(FCommandQueue);
  FreeAndNil(FAudio);
  FreeAndNil(FSaveService);
  FreeAndNil(FDbManager);
  FreeAndNil(FConfigLoader);
end;

function TMainForm.CreateTopButton(
  AParent: TWinControl;
  const ACaption: string;
  AStyle: TDarkButtonStyle;
  ATag: PtrInt;
  AOnClick: TNotifyEvent;
  AMono: Boolean
): TDarkButton;
begin
  Result := TDarkButton.Create(AParent);
  Result.Parent      := AParent;
  Result.Caption     := ACaption;
  Result.ButtonStyle := AStyle;
  Result.FontSizePt  := 8;
  Result.MonoFont    := AMono;
  Result.Tag         := ATag;
  Result.OnClick     := AOnClick;
end;

function TMainForm.CreateHudLabel(
  AParent: TWinControl;
  AFontSizePt: Integer;
  ABold, AMono: Boolean;
  AColor: COLORREF
): TLabel;
begin
  Result := TLabel.Create(AParent);
  Result.Parent      := AParent;
  Result.AutoSize    := False;
  Result.Transparent := True;
  Result.WordWrap    := False;
  Result.Layout      := tlCenter;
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

procedure TMainForm.BuildTopHudControls;
begin
  FTopPanel := TDarkPanel.Create(pnlTopBar);
  FTopPanel.Parent          := pnlTopBar;
  FTopPanel.Align           := alClient;
  FTopPanel.ShowHeader      := False;
  FTopPanel.ShowAccentStrip := True;
  FTopPanel.AccentColor     := DARK_COL_ACCENT_CYAN;
  FTopPanel.PanelColor      := DARK_COL_BG_HEADER;

  FLblBrand := CreateHudLabel(FTopPanel, 13, True, False, DARK_COL_ACCENT_CYAN);
  FLblBrand.Caption := 'HELIOS-IV';

  FLblSubBrand := CreateHudLabel(FTopPanel, 7, False, False, DARK_COL_TEXT_SECONDARY);
  FLblSubBrand.Caption := 'ORBITAL STATION OPERATIONS CONTROL';

  FLblClock := CreateHudLabel(FTopPanel, 10, True, True, DARK_COL_ACCENT_GREEN);
  FLblClock.Caption := 'DAY 01 | 00:00';

  FLblPhaseTitle := CreateHudLabel(FTopPanel, 7, False, False, DARK_COL_TEXT_SECONDARY);
  FLblPhaseTitle.Caption := 'SUNLIT PHASE';
  FLblPhaseVal := CreateHudLabel(FTopPanel, 9, True, True, DARK_COL_TEXT_PRIMARY);
  FLblPhaseVal.Caption := '55m';

  // Time scale controls
  FBtnTimePause := CreateTopButton(FTopPanel, '||',  dbsWarning, TIME_SCALE_PAUSE, @HandleTimeScaleClick);
  FBtnTime1x    := CreateTopButton(FTopPanel, '1x',  dbsPrimary, TIME_SCALE_1X,    @HandleTimeScaleClick);
  FBtnTime5x    := CreateTopButton(FTopPanel, '5x',  dbsDefault, TIME_SCALE_5X,    @HandleTimeScaleClick);
  FBtnTime20x   := CreateTopButton(FTopPanel, '20x', dbsDefault, TIME_SCALE_20X,   @HandleTimeScaleClick);
  FBtnTime60x   := CreateTopButton(FTopPanel, '60x', dbsDefault, TIME_SCALE_60X,   @HandleTimeScaleClick);

  // KPI Blocks (Title above Value)
  FLblKpiPowerTitle := CreateHudLabel(FTopPanel, 7, False, False, DARK_COL_TEXT_SECONDARY);
  FLblKpiPowerTitle.Caption := 'NET POWER';
  FLblKpiPower := CreateHudLabel(FTopPanel, 9, True, True, DARK_COL_ACCENT_GREEN);

  FLblKpiBattTitle := CreateHudLabel(FTopPanel, 7, False, False, DARK_COL_TEXT_SECONDARY);
  FLblKpiBattTitle.Caption := 'BATTERY';
  FLblKpiBatt := CreateHudLabel(FTopPanel, 9, True, True, DARK_COL_TEXT_PRIMARY);
  FBarKpiBatt := TDarkProgressBar.Create(FTopPanel);
  FBarKpiBatt.Parent            := FTopPanel;
  FBarKpiBatt.MinValue          := 0.0;
  FBarKpiBatt.MaxValue          := 100.0;
  FBarKpiBatt.AutoSeverityColor := False;
  FBarKpiBatt.BarColor          := DARK_COL_ACCENT_CYAN;
  FBarKpiBatt.LabelText         := '';

  FLblKpiCabinTitle := CreateHudLabel(FTopPanel, 7, False, False, DARK_COL_TEXT_SECONDARY);
  FLblKpiCabinTitle.Caption := 'CABIN';
  FLblKpiPress := CreateHudLabel(FTopPanel, 9, True, True, DARK_COL_TEXT_PRIMARY);

  FLblKpiOrbitTitle := CreateHudLabel(FTopPanel, 7, False, False, DARK_COL_TEXT_SECONDARY);
  FLblKpiOrbitTitle.Caption := 'ORBIT';
  FLblKpiAlt := CreateHudLabel(FTopPanel, 9, True, True, DARK_COL_ACCENT_CYAN);

  FLblKpiScoreTitle := CreateHudLabel(FTopPanel, 7, False, False, DARK_COL_TEXT_SECONDARY);
  FLblKpiScoreTitle.Caption := 'SCORE';
  FLblKpiScore := CreateHudLabel(FTopPanel, 9, True, True, DARK_COL_TEXT_PRIMARY);

  // Command deck modal drawers & alert focus shortcut
  FBtnActionBuild := CreateTopButton(FTopPanel, 'BUILD',    dbsSuccess, Ord(mdkBuild),      @HandleTopActionClick, False);
  FBtnActionLabs  := CreateTopButton(FTopPanel, 'RESEARCH', dbsPrimary, Ord(mdkResearch),   @HandleTopActionClick, False);
  FBtnActionCargo := CreateTopButton(FTopPanel, 'CARGO',    dbsDefault, Ord(mdkCargo),      @HandleTopActionClick, False);
  FBtnActionOps   := CreateTopButton(FTopPanel, 'OPS',      dbsDefault, Ord(mdkMissionOps), @HandleTopActionClick, False);

  FBtnAlertJump := CreateTopButton(FTopPanel, 'NOMINAL', dbsDefault, 0, @HandleAlertJumpClick, False);
end;

procedure TMainForm.BuildViewportOverlayControls;
begin
  FViewportHudBar := TDarkPanel.Create(pnlViewportHost);
  FViewportHudBar.Parent          := pnlViewportHost;
  FViewportHudBar.ShowHeader      := False;
  FViewportHudBar.ShowAccentStrip := False;
  FViewportHudBar.PanelColor      := DARK_COL_BG_HEADER;
  FViewportHudBar.BorderColor     := DARK_COL_BORDER;

  FLblViewportInfo := CreateHudLabel(FViewportHudBar, 8, True, True, DARK_COL_TEXT_SECONDARY);
  FLblViewportInfo.Caption := 'ALT: 420.0 KM | VEL: 7.66 KM/S | HELIOS-IV STATION';

  FLblOverlayTitle := CreateHudLabel(FViewportHudBar, 8, False, False, DARK_COL_TEXT_PRIMARY);
  FLblOverlayTitle.Caption := 'View Mode:';

  FBtnOvSchem := CreateTopButton(FViewportHudBar, 'Schematic', dbsPrimary, Ord(omSchematic), @HandleOverlayModeClick, False);
  FBtnOvTherm := CreateTopButton(FViewportHudBar, 'Thermal',   dbsDefault, Ord(omThermal),   @HandleOverlayModeClick, False);
  FBtnOvPower := CreateTopButton(FViewportHudBar, 'Power',     dbsDefault, Ord(omPower),     @HandleOverlayModeClick, False);
  FBtnOvPress := CreateTopButton(FViewportHudBar, 'Pressure',  dbsDefault, Ord(omPressure),  @HandleOverlayModeClick, False);
end;

procedure TMainForm.BuildChartHeaderControls;
begin
  FChartHeaderPanel := TDarkPanel.Create(pnlChartHost);
  FChartHeaderPanel.Parent          := pnlChartHost;
  FChartHeaderPanel.Align           := alTop;
  FChartHeaderPanel.Height          := 24;
  FChartHeaderPanel.ShowHeader      := True;
  FChartHeaderPanel.ShowAccentStrip := True;
  FChartHeaderPanel.AccentColor     := DARK_COL_ACCENT_CYAN;
  FChartHeaderPanel.HeaderText      := 'TELEMETRY TREND GRAPH';

  FBtnChartAll := CreateTopButton(FChartHeaderPanel, 'ALL',   dbsPrimary, Ord(tcmCombined), @HandleChartModeClick, False);
  FBtnChartPwr := CreateTopButton(FChartHeaderPanel, 'POWER', dbsDefault, Ord(tcmPower),    @HandleChartModeClick, False);
  FBtnChartTmp := CreateTopButton(FChartHeaderPanel, 'TEMP',  dbsDefault, Ord(tcmThermal),  @HandleChartModeClick, False);
  FBtnChartO2  := CreateTopButton(FChartHeaderPanel, 'O2',    dbsDefault, Ord(tcmOxygen),   @HandleChartModeClick, False);

  FBtnChartAll.Active := True;
end;

procedure TMainForm.BuildModalDrawerControls;
var
  I: Integer;
begin
  FModalDrawer := TDarkPanel.Create(pnlViewportHost);
  FModalDrawer.Parent          := pnlViewportHost;
  FModalDrawer.ShowHeader      := True;
  FModalDrawer.ShowAccentStrip := True;
  FModalDrawer.AccentColor     := DARK_COL_ACCENT_CYAN;
  FModalDrawer.PanelColor      := DARK_COL_BG_PANEL;
  FModalDrawer.BorderColor     := DARK_COL_BORDER_FOCUS;
  FModalDrawer.Visible         := False;

  FBtnModalClose := CreateTopButton(FModalDrawer, 'X', dbsDanger, 0, @HandleModalCloseClick);

  FLblModalDesc := CreateHudLabel(FModalDrawer, 9, False, False, DARK_COL_TEXT_SECONDARY);
  FLblModalDesc.WordWrap := True;
  FLblModalDesc.Layout   := tlTop;

  for I := 0 to High(FModalRowBtns) do
  begin
    FModalRowBtns[I] := CreateTopButton(FModalDrawer, '', dbsDefault, I, @HandleModalRowActionClick, False);
    FModalRowBtns[I].ShowAccentBar := True;
    FModalRowBtns[I].Visible       := False;
  end;

  for I := 0 to High(FModalRowBars) do
  begin
    FModalRowBars[I] := TDarkProgressBar.Create(FModalDrawer);
    FModalRowBars[I].Parent            := FModalDrawer;
    FModalRowBars[I].MinValue          := 0.0;
    FModalRowBars[I].MaxValue          := 100.0;
    FModalRowBars[I].AutoSeverityColor := False;
    FModalRowBars[I].BarColor          := DARK_COL_ACCENT_CYAN;
    FModalRowBars[I].Visible           := False;
  end;
end;

procedure TMainForm.RelayoutTopHud;
var
  DPI: TDPIContext;
  W, H, X, RightX, TopY, MidY, BtnH, Gap: Integer;
begin
  if FTopPanel = nil then
    Exit;

  DPI.InitForControl(Self);
  pnlTopBar.Height := DPI.Px(54);

  W := FTopPanel.ClientWidth;
  H := FTopPanel.ClientHeight;
  if (W <= 0) or (H <= 0) then
    Exit;

  if (W = FLastTopLayoutW) and (DPI.DPI = FLastTopDPI) then
    Exit;

  FLastTopLayoutW := W;
  FLastTopDPI     := DPI.DPI;

  Gap  := DPI.Px(3);
  TopY := DPI.Px(6);
  MidY := DPI.Px(22);
  BtnH := DPI.Px(26);

  // 1. Brand + Subtitle (Left)
  X := DPI.Px(10);
  FLblBrand.SetBounds(X, DPI.Px(5), DPI.Px(160), DPI.Px(22));
  FLblSubBrand.SetBounds(X, DPI.Px(29), DPI.Px(188), DPI.Px(16));
  Inc(X, DPI.Px(192));

  // 2. Mission Clock + Orbit Phase
  FLblClock.SetBounds(X, DPI.Px(14), DPI.Px(118), DPI.Px(24));
  Inc(X, DPI.Px(122));

  FLblPhaseTitle.SetBounds(X, TopY, DPI.Px(82), DPI.Px(14));
  FLblPhaseVal.SetBounds(X, MidY, DPI.Px(82), DPI.Px(20));
  Inc(X, DPI.Px(86));

  // 3. Time Warp Cluster
  FBtnTimePause.SetBounds(X, DPI.Px(13), DPI.Px(28), BtnH); Inc(X, DPI.Px(31));
  FBtnTime1x.SetBounds(X, DPI.Px(13), DPI.Px(30), BtnH);    Inc(X, DPI.Px(33));
  FBtnTime5x.SetBounds(X, DPI.Px(13), DPI.Px(30), BtnH);    Inc(X, DPI.Px(33));
  FBtnTime20x.SetBounds(X, DPI.Px(13), DPI.Px(34), BtnH);   Inc(X, DPI.Px(37));
  FBtnTime60x.SetBounds(X, DPI.Px(13), DPI.Px(34), BtnH);   Inc(X, DPI.Px(40));

  // 4. KPI Telemetry Readouts (Net Power, Battery, Cabin, Orbit, Score)
  FLblKpiPowerTitle.SetBounds(X, TopY, DPI.Px(78), DPI.Px(14));
  FLblKpiPower.SetBounds(X, MidY, DPI.Px(78), DPI.Px(20));
  Inc(X, DPI.Px(82));

  FLblKpiBattTitle.SetBounds(X, TopY, DPI.Px(62), DPI.Px(14));
  FLblKpiBatt.SetBounds(X, MidY - DPI.Px(2), DPI.Px(62), DPI.Px(16));
  FBarKpiBatt.SetBounds(X, MidY + DPI.Px(16), DPI.Px(58), DPI.Px(6));
  Inc(X, DPI.Px(68));

  FLblKpiCabinTitle.SetBounds(X, TopY, DPI.Px(126), DPI.Px(14));
  FLblKpiPress.SetBounds(X, MidY, DPI.Px(126), DPI.Px(20));
  Inc(X, DPI.Px(130));

  FLblKpiOrbitTitle.SetBounds(X, TopY, DPI.Px(68), DPI.Px(14));
  FLblKpiAlt.SetBounds(X, MidY, DPI.Px(68), DPI.Px(20));
  Inc(X, DPI.Px(72));

  FLblKpiScoreTitle.SetBounds(X, TopY, DPI.Px(72), DPI.Px(14));
  FLblKpiScore.SetBounds(X, MidY, DPI.Px(72), DPI.Px(20));

  // 5. Right-aligned Action Buttons & Alert Status Button
  RightX := W - DPI.Px(8);

  Dec(RightX, DPI.Px(96));
  FBtnAlertJump.SetBounds(RightX, DPI.Px(13), DPI.Px(96), BtnH);

  Dec(RightX, DPI.Px(6) + DPI.Px(42));
  FBtnActionOps.SetBounds(RightX, DPI.Px(13), DPI.Px(42), BtnH);

  Dec(RightX, Gap + DPI.Px(56));
  FBtnActionCargo.SetBounds(RightX, DPI.Px(13), DPI.Px(56), BtnH);

  Dec(RightX, Gap + DPI.Px(68));
  FBtnActionLabs.SetBounds(RightX, DPI.Px(13), DPI.Px(68), BtnH);

  Dec(RightX, Gap + DPI.Px(56));
  FBtnActionBuild.SetBounds(RightX, DPI.Px(13), DPI.Px(56), BtnH);
end;

procedure TMainForm.RelayoutViewportOverlay;
var
  DPI: TDPIContext;
  BarW, BarH, X, Y, BtnH, Gap: Integer;
begin
  if FViewportHudBar = nil then
    Exit;

  DPI.InitForControl(Self);
  BarW := DPI.Px(396);
  BarH := DPI.Px(52);
  FViewportHudBar.SetBounds(DPI.Px(10), DPI.Px(10), BarW, BarH);

  FLblViewportInfo.SetBounds(DPI.Px(10), DPI.Px(4), BarW - DPI.Px(20), DPI.Px(18));

  Y    := DPI.Px(25);
  BtnH := DPI.Px(21);
  Gap  := DPI.Px(4);
  X    := DPI.Px(10);

  FLblOverlayTitle.SetBounds(X, Y, DPI.Px(72), BtnH);
  Inc(X, DPI.Px(76));

  FBtnOvSchem.SetBounds(X, Y, DPI.Px(74), BtnH); Inc(X, DPI.Px(74) + Gap);
  FBtnOvTherm.SetBounds(X, Y, DPI.Px(64), BtnH); Inc(X, DPI.Px(64) + Gap);
  FBtnOvPower.SetBounds(X, Y, DPI.Px(60), BtnH); Inc(X, DPI.Px(60) + Gap);
  FBtnOvPress.SetBounds(X, Y, DPI.Px(68), BtnH);
end;

procedure TMainForm.RelayoutChartHeader;
var
  DPI: TDPIContext;
  W, HdrH, BtnH, BtnY, BtnW, Gap, RX: Integer;
begin
  if FChartHeaderPanel = nil then
    Exit;

  DPI.InitForControl(Self);
  FChartHeaderPanel.Height := DPI.Px(24);
  W    := FChartHeaderPanel.ClientWidth;
  HdrH := FChartHeaderPanel.ClientHeight;
  if (W <= 0) or (HdrH <= 0) then
    Exit;

  BtnH := Max(16, HdrH - DPI.Px(4));
  BtnY := Max(2, (HdrH - BtnH) shr 1);
  BtnW := DPI.Px(48);
  Gap  := DPI.Px(3);
  RX   := W - DPI.Px(6);

  Dec(RX, DPI.Px(34));
  FBtnChartO2.SetBounds(RX, BtnY, DPI.Px(34), BtnH);
  Dec(RX, Gap + BtnW);
  FBtnChartTmp.SetBounds(RX, BtnY, BtnW, BtnH);
  Dec(RX, Gap + DPI.Px(54));
  FBtnChartPwr.SetBounds(RX, BtnY, DPI.Px(54), BtnH);
  Dec(RX, Gap + DPI.Px(44));
  FBtnChartAll.SetBounds(RX, BtnY, DPI.Px(44), BtnH);
end;

procedure TMainForm.RelayoutModalDrawer;
var
  DPI: TDPIContext;
  VW, VH, DW, DH, DX, DY, HdrH, Pad, InnerW, Y, I, RowH, Gap: Integer;
begin
  if (FModalDrawer = nil) or (FModalKind = mdkNone) then
    Exit;

  DPI.InitForControl(Self);
  VW := pnlViewportHost.ClientWidth;
  VH := pnlViewportHost.ClientHeight;

  DW := Min(Max(260, VW - DPI.Px(32)), DPI.Px(480));
  DH := Min(Max(220, VH - DPI.Px(32)), DPI.Px(410));
  DX := (VW - DW) shr 1;
  DY := (VH - DH) shr 1;

  FModalDrawer.SetBounds(DX, DY, DW, DH);
  HdrH := FModalDrawer.GetScaledHeaderHeight;
  Pad  := DPI.Px(10);
  Gap  := DPI.Px(6);
  InnerW := DW - (Pad * 2);

  FBtnModalClose.SetBounds(DW - DPI.Px(28), DPI.Px(3), DPI.Px(24), Max(16, HdrH - DPI.Px(6)));

  Y := HdrH + DPI.Px(8);
  FLblModalDesc.SetBounds(Pad, Y, InnerW, DPI.Px(34));
  Inc(Y, DPI.Px(36));

  for I := 0 to High(FModalRowBtns) do
    FModalRowBtns[I].Visible := False;
  for I := 0 to High(FModalRowBars) do
    FModalRowBars[I].Visible := False;

  case FModalKind of
    mdkBuild:
      begin
        RowH := DPI.Px(28);
        for I := 0 to Ord(High(TModuleType)) do
        begin
          FModalRowBtns[I].SetBounds(Pad, Y, InnerW, RowH);
          FModalRowBtns[I].Visible := True;
          Inc(Y, RowH + DPI.Px(4));
        end;
      end;

    mdkResearch:
      begin
        RowH := DPI.Px(26);
        for I := 0 to Min(FSnap.ResearchCount - 1, High(FModalRowBars)) do
        begin
          FModalRowBars[I].SetBounds(Pad, Y, InnerW - DPI.Px(86), RowH);
          FModalRowBars[I].Visible := True;
          FModalRowBtns[I].SetBounds(Pad + InnerW - DPI.Px(80), Y, DPI.Px(80), RowH);
          FModalRowBtns[I].Visible := True;
          Inc(Y, RowH + Gap);
        end;
      end;

    mdkCargo:
      begin
        RowH := DPI.Px(32);
        for I := 0 to 2 do
        begin
          FModalRowBtns[I].SetBounds(Pad, Y, InnerW, RowH);
          FModalRowBtns[I].Visible := True;
          Inc(Y, RowH + Gap);
        end;
      end;

    mdkMissionOps:
      begin
        RowH := DPI.Px(28);
        for I := 0 to 6 do
        begin
          FModalRowBtns[I].SetBounds(Pad, Y, InnerW, RowH);
          FModalRowBtns[I].Visible := True;
          Inc(Y, RowH + DPI.Px(4));
        end;
      end;

    mdkOutcome:
      begin
        RowH := DPI.Px(32);
        for I := 0 to 2 do
        begin
          FModalRowBtns[I].SetBounds(Pad, Y, InnerW, RowH);
          FModalRowBtns[I].Visible := True;
          Inc(Y, RowH + Gap);
        end;
      end;
  end;
end;

procedure TMainForm.SetLabelFast(ALabel: TLabel; const AText: string);
begin
  if (ALabel <> nil) and (ALabel.Caption <> AText) then
    ALabel.Caption := AText;
end;

procedure TMainForm.SetLabelColorFast(ALabel: TLabel; AColor: COLORREF);
begin
  if (ALabel <> nil) and (ALabel.Font.Color <> TColor(AColor)) then
    ALabel.Font.Color := TColor(AColor);
end;

procedure TMainForm.AppendConsoleNotice(ASeverity: TAlertSeverity; const AText: string);
var
  Notice: TLogEntryRec;
begin
  if FLogCtrl = nil then
    Exit;
  FillChar(Notice, SizeOf(Notice), 0);
  Notice.SimTimeLabel := ShortString('[' + Pad2Int(FSnap.SimHour) + ':' + Pad2Int(FSnap.SimMinute) + ':00]');
  Notice.Severity     := ASeverity;
  Notice.MessageText  := ShortString(Copy(AText, 1, 160));
  FLogCtrl.AppendEntry(Notice);
end;

procedure TMainForm.EnqueueCommand(const ACmd: TSimCommand; AClip: TAudioClipId);
begin
  if FCommandQueue <> nil then
    FCommandQueue.Enqueue(ACmd);
  if FSimThread <> nil then
    FSimThread.WakeUp;
  if FAudio <> nil then
    FAudio.PlaySFX(AClip);
end;

procedure TMainForm.SyncTopHudFromSnapshot;
var
  Mode: TOverlayMode;
  RemMin: Integer;
begin
  SetLabelFast(
    FLblClock,
    'DAY ' + Pad2Int(FSnap.SimDay) + ' | ' + Pad2Int(FSnap.SimHour) + ':' + Pad2Int(FSnap.SimMinute)
  );

  RemMin := Max(0, Round(FSnap.PhaseRemainingSec / 60.0));
  if FSnap.OrbitPhase = opSunlit then
  begin
    SetLabelFast(FLblPhaseTitle, 'SUNLIT PHASE');
    SetLabelColorFast(FLblPhaseTitle, DARK_COL_ACCENT_AMBER);
  end
  else
  begin
    SetLabelFast(FLblPhaseTitle, 'ECLIPSE PHASE');
    SetLabelColorFast(FLblPhaseTitle, DARK_COL_ACCENT_BLUE);
  end;
  SetLabelFast(FLblPhaseVal, IntToStr(RemMin) + 'm');

  SetLabelFast(FLblKpiPower, FormatSignedKw(FSnap.NetPowerKw));
  if FSnap.NetPowerKw < -0.04 then
    SetLabelColorFast(FLblKpiPower, DARK_COL_ACCENT_AMBER)
  else
    SetLabelColorFast(FLblKpiPower, DARK_COL_ACCENT_GREEN);

  SetLabelFast(FLblKpiBatt, Format('%.0f%%', [FSnap.BatterySocPct]));
  FBarKpiBatt.SetState(FSnap.BatterySocPct, '');
  if FSnap.BatterySocPct < 20.0 then
  begin
    SetLabelColorFast(FLblKpiBatt, DARK_COL_ACCENT_RED);
    FBarKpiBatt.BarColor := DARK_COL_ACCENT_RED;
  end
  else if FSnap.BatterySocPct < 45.0 then
  begin
    SetLabelColorFast(FLblKpiBatt, DARK_COL_ACCENT_AMBER);
    FBarKpiBatt.BarColor := DARK_COL_ACCENT_AMBER;
  end
  else
  begin
    SetLabelColorFast(FLblKpiBatt, DARK_COL_TEXT_PRIMARY);
    FBarKpiBatt.BarColor := DARK_COL_ACCENT_CYAN;
  end;

  SetLabelFast(
    FLblKpiPress,
    Format('%.0f kPa | %.0f ppm', [FSnap.AvgPressureKpa, FSnap.AvgCO2Ppm])
  );
  if FSnap.AvgPressureKpa < DEF_PRESSURE_HYPOXIA_KPA then
    SetLabelColorFast(FLblKpiPress, DARK_COL_ACCENT_RED)
  else if FSnap.AvgPressureKpa < DEF_PRESSURE_MIN_KPA then
    SetLabelColorFast(FLblKpiPress, DARK_COL_ACCENT_AMBER)
  else
    SetLabelColorFast(FLblKpiPress, DARK_COL_TEXT_PRIMARY);

  SetLabelFast(FLblKpiAlt, Format('%.1f km', [FSnap.AltitudeKm]));
  if FSnap.AltitudeKm <= DEF_CRITICAL_ALT_KM then
    SetLabelColorFast(FLblKpiAlt, DARK_COL_ACCENT_RED)
  else if FSnap.AltitudeKm < DEF_SAFE_MIN_ALT_KM then
    SetLabelColorFast(FLblKpiAlt, DARK_COL_ACCENT_AMBER)
  else
    SetLabelColorFast(FLblKpiAlt, DARK_COL_TEXT_PRIMARY);

  SetLabelFast(FLblKpiScore, Format('%d/1000', [FSnap.MissionScore]));

  // Viewport top-left telemetry strip
  SetLabelFast(
    FLblViewportInfo,
    Format('ALT: %.1f KM | VEL: %.2f KM/S | HELIOS-IV STATION', [FSnap.AltitudeKm, FSnap.VelocityKms])
  );

  // Sync active time-warp pill states
  FBtnTimePause.Active := FSnap.IsPaused or (FSnap.TimeScale <= TIME_SCALE_PAUSE);
  FBtnTime1x.Active    := (not FSnap.IsPaused) and (FSnap.TimeScale = TIME_SCALE_1X);
  FBtnTime5x.Active    := (not FSnap.IsPaused) and (FSnap.TimeScale = TIME_SCALE_5X);
  FBtnTime20x.Active   := (not FSnap.IsPaused) and (FSnap.TimeScale = TIME_SCALE_20X);
  FBtnTime60x.Active   := (not FSnap.IsPaused) and (FSnap.TimeScale = TIME_SCALE_60X);

  // Sync overlay toggle states
  Mode := FStationRenderer.OverlayMode;
  FBtnOvSchem.Active := (Mode = omSchematic);
  FBtnOvTherm.Active := (Mode = omThermal);
  FBtnOvPower.Active := (Mode = omPower);
  FBtnOvPress.Active := (Mode = omPressure);

  FBtnActionBuild.Active := FBuildModeActive;
  if FSnap.CargoDelayPending then
    FBtnActionCargo.ButtonStyle := dbsWarning
  else
    FBtnActionCargo.ButtonStyle := dbsDefault;

  // Alert status button (top right)
  if FSnap.HasAnyCritical then
  begin
    FBtnAlertJump.Caption     := '! CRITICAL';
    FBtnAlertJump.ButtonStyle := dbsDanger;
    FBtnAlertJump.Active      := True;
  end
  else if FSnap.HasAnyWarning then
  begin
    FBtnAlertJump.Caption     := '! WARNING';
    FBtnAlertJump.ButtonStyle := dbsWarning;
    FBtnAlertJump.Active      := True;
  end
  else
  begin
    FBtnAlertJump.Caption     := 'NOMINAL';
    FBtnAlertJump.ButtonStyle := dbsSuccess;
    FBtnAlertJump.Active      := False;
  end;
end;

procedure TMainForm.SyncModalDrawerFromSnapshot;
var
  I, RemHours, InstalledCnt, MaxCnt: Integer;
  MT: TModuleType;
  P: TResearchProjectRec;
  StatusTxt, ScenName: string;
  BuildCostKg: Double;
begin
  if (FModalDrawer = nil) or (FModalKind = mdkNone) then
    Exit;

  case FModalKind of
    mdkBuild:
      begin
        FModalDrawer.HeaderText  := 'INSTALL ORBITAL MODULE';
        FModalDrawer.AccentColor := DARK_COL_ACCENT_GREEN;
        SetLabelFast(
          FLblModalDesc,
          Format('Select a module, then click an adjacent grid slot (%d/%d installed | Spares: %.0f kg).',
            [FSnap.ModuleCount, MAX_STATION_MODULES, FSnap.TotalSparePartsStoredKg])
        );

        for I := 0 to Ord(High(TModuleType)) do
        begin
          MT           := TModuleType(I);
          InstalledCnt := CountModulesOfTypeInSnapshot(MT);
          MaxCnt       := Max(1, FConfigLoader.ModuleCatalog[MT].MaxCount);
          BuildCostKg  := FConfigLoader.ModuleCatalog[MT].BuildSparePartsKg;

          FModalRowBtns[I].Caption := Format('%s [%d/%d] - %.1ft | %.1fkW | %.0fkg SP',
            [ModuleTypeToCode(MT), InstalledCnt, MaxCnt,
             FConfigLoader.ModuleCatalog[MT].DryMassTon,
             FConfigLoader.ModuleCatalog[MT].PowerActiveKw,
             BuildCostKg]);
          FModalRowBtns[I].Enabled := (MT <> mtCore) and
                                      (FSnap.ModuleCount < MAX_STATION_MODULES) and
                                      (InstalledCnt < MaxCnt) and
                                      (FSnap.TotalSparePartsStoredKg >= BuildCostKg);
          FModalRowBtns[I].Active  := FBuildModeActive and (FBuildModuleType = MT);
        end;
      end;

    mdkResearch:
      begin
        FModalDrawer.HeaderText  := 'ORBITAL RESEARCH EXPERIMENTS';
        FModalDrawer.AccentColor := DARK_COL_ACCENT_CYAN;
        SetLabelFast(
          FLblModalDesc,
          Format('Complete %d/5 experiments within 30 days. Requires active SCILAB/BIOLAB module & crew.',
            [FSnap.CompletedExperiments])
        );

        for I := 0 to Min(FSnap.ResearchCount - 1, High(FModalRowBars)) do
        begin
          P := FSnap.Research[I];
          FModalRowBars[I].LabelText := Format('%s (%s): %s',
            [string(P.ProjectCode), ModuleTypeToCode(P.RequiredModuleType), string(P.Title)]);
          FModalRowBars[I].SetState(P.ProgressPct, Format('%.0f%%', [P.ProgressPct]));

          if P.IsCompleted then
          begin
            FModalRowBars[I].BarColor    := DARK_COL_ACCENT_GREEN;
            FModalRowBtns[I].Caption     := 'COMPLETE';
            FModalRowBtns[I].ButtonStyle := dbsSuccess;
            FModalRowBtns[I].Enabled     := False;
          end
          else if P.IsActive then
          begin
            FModalRowBars[I].BarColor    := DARK_COL_ACCENT_CYAN;
            FModalRowBtns[I].Caption     := 'ACTIVE';
            FModalRowBtns[I].ButtonStyle := dbsPrimary;
            FModalRowBtns[I].Enabled     := True;
          end
          else
          begin
            FModalRowBars[I].BarColor    := DARK_COL_ACCENT_BLUE;
            FModalRowBtns[I].Caption     := 'START';
            FModalRowBtns[I].ButtonStyle := dbsDefault;
            FModalRowBtns[I].Enabled     := True;
          end;
        end;
      end;

    mdkCargo:
      begin
        FModalDrawer.HeaderText  := 'CARGO RESUPPLY LOGISTICS';
        if FSnap.CargoDelayPending then
          FModalDrawer.AccentColor := DARK_COL_ACCENT_AMBER
        else
          FModalDrawer.AccentColor := DARK_COL_ACCENT_CYAN;

        RemHours := Max(0, Round((FSnap.NextCargoArrivalSec - FSnap.SimElapsedSec) / SECONDS_PER_HOUR));
        if FSnap.CargoDelayPending then
          StatusTxt := 'WEATHER DELAY ACTIVE: Choose standard reschedule (+2..4 days) or emergency launch.'
        else
          StatusTxt := Format('Automated cargo resupply arrives in %d sim hours (120kg O2, 300L H2O, 500kg Fuel, 280kg Spare Parts).',
            [RemHours]);
        SetLabelFast(FLblModalDesc, StatusTxt);

        FModalRowBtns[0].Caption     := 'RESCHEDULE STANDARD CARGO (+2..4 DAYS, 1200 KG)';
        FModalRowBtns[0].ButtonStyle := dbsPrimary;
        FModalRowBtns[0].Enabled     := FSnap.CargoDelayPending;

        FModalRowBtns[1].Caption     := 'EMERGENCY LAUNCH (+1 DAY, 750 KG, -40 SCORE)';
        FModalRowBtns[1].ButtonStyle := dbsWarning;
        FModalRowBtns[1].Enabled     := FSnap.CargoDelayPending;

        FModalRowBtns[2].Caption     := 'CONFIRM CARGO TRANSFER NOW';
        FModalRowBtns[2].ButtonStyle := dbsSuccess;
        FModalRowBtns[2].Enabled     := (not FSnap.CargoDelayPending) and
                                        (FSnap.SimElapsedSec >= FSnap.NextCargoArrivalSec);
      end;

    mdkMissionOps:
      begin
        FModalDrawer.HeaderText  := 'MISSION OPERATIONS && SAVE SLOTS';
        FModalDrawer.AccentColor := DARK_COL_ACCENT_BLUE;
        SetLabelFast(FLblModalDesc, 'Start a new orbital scenario, manage SQLite save slots, or toggle audio.');

        for I := 0 to 3 do
        begin
          ScenName := string(FConfigLoader.EventConfig.Scenarios[TOrbitScenarioType(I)].DisplayName);
          if ScenName = '' then
            ScenName := ScenarioTypeToCode(TOrbitScenarioType(I));
          FModalRowBtns[I].Caption := 'NEW MISSION: ' + UpperCase(ScenName);
          FModalRowBtns[I].Enabled := True;
        end;
        FModalRowBtns[0].ButtonStyle := dbsPrimary;
        FModalRowBtns[1].ButtonStyle := dbsWarning;
        FModalRowBtns[2].ButtonStyle := dbsWarning;
        FModalRowBtns[3].ButtonStyle := dbsDanger;

        FModalRowBtns[4].Caption     := 'QUICK SAVE TO SLOT 1 (F5)';
        FModalRowBtns[4].ButtonStyle := dbsSuccess;
        FModalRowBtns[4].Enabled     := True;

        FModalRowBtns[5].Caption     := 'QUICK LOAD FROM SLOT 1 (F9)';
        FModalRowBtns[5].ButtonStyle := dbsDefault;
        FModalRowBtns[5].Enabled     := True;

        if FAudioMuted then
          FModalRowBtns[6].Caption := 'SYSTEM AUDIO: MUTED (CLICK TO UNMUTE)'
        else
          FModalRowBtns[6].Caption := 'SYSTEM AUDIO: ACTIVE (CLICK TO MUTE)';
        FModalRowBtns[6].ButtonStyle := dbsDefault;
        FModalRowBtns[6].Enabled     := True;
      end;

    mdkOutcome:
      begin
        case FSnap.MissionState of
          msVictory:
            begin
              FModalDrawer.HeaderText  := '30-DAY CONTRACT COMPLETED';
              FModalDrawer.AccentColor := DARK_COL_ACCENT_GREEN;
              SetLabelFast(
                FLblModalDesc,
                Format('Mission accomplished! %d/5 experiments completed with %.1f%% Safety Index and %d Score.',
                  [FSnap.CompletedExperiments, FSnap.SafetyIndexPct, FSnap.MissionScore])
              );
            end;
          msGameOverDecompression:
            begin
              FModalDrawer.HeaderText  := 'MISSION FAILED - DECOMPRESSION';
              FModalDrawer.AccentColor := DARK_COL_ACCENT_RED;
              SetLabelFast(FLblModalDesc, 'Cabin pressure / life support loss exceeded crew safety limits.');
            end;
          msGameOverBlackout:
            begin
              FModalDrawer.HeaderText  := 'MISSION FAILED - TOTAL BLACKOUT';
              FModalDrawer.AccentColor := DARK_COL_ACCENT_RED;
              SetLabelFast(FLblModalDesc, 'Prolonged total station power loss exceeded emergency survival limits.');
            end;
          msGameOverLifeSupport:
            begin
              FModalDrawer.HeaderText  := 'MISSION FAILED - HABITABILITY LOSS';
              FModalDrawer.AccentColor := DARK_COL_ACCENT_RED;
              SetLabelFast(FLblModalDesc, 'Fatal cabin thermal exposure rendered HELIOS-IV uninhabitable.');
            end;
        else
          FModalDrawer.HeaderText  := 'MISSION FAILED - ORBITAL DECAY';
          FModalDrawer.AccentColor := DARK_COL_ACCENT_RED;
          SetLabelFast(FLblModalDesc, 'HELIOS-IV fell below critical deorbit altitude or failed to meet 30-day contract targets.');
        end;

        FModalRowBtns[0].Caption     := 'CONTINUE IN ENDLESS OPERATIONS MODE';
        FModalRowBtns[0].ButtonStyle := dbsSuccess;
        FModalRowBtns[0].Enabled     := (FSnap.MissionState = msVictory);

        FModalRowBtns[1].Caption     := 'START NEW NOMINAL MISSION';
        FModalRowBtns[1].ButtonStyle := dbsPrimary;
        FModalRowBtns[1].Enabled     := True;

        FModalRowBtns[2].Caption     := 'LOAD LAST SAVE (SLOT 1)';
        FModalRowBtns[2].ButtonStyle := dbsDefault;
        FModalRowBtns[2].Enabled     := True;
      end;
  end;
end;

function TMainForm.CountModulesOfTypeInSnapshot(AModType: TModuleType): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FSnap.ModuleCount - 1 do
    if FSnap.Modules[I].ModuleType = AModType then
      Inc(Result);
end;

function TMainForm.CanPlaceModuleInSnapshot(AGridX, AGridY: Integer): Boolean;
var
  I, MaxCnt: Integer;
  HasNeighbor: Boolean;
begin
  if FSnap.ModuleCount >= MAX_STATION_MODULES then
    Exit(False);
  if (Abs(AGridX) > LIMIT_GRID_COORD_ABS) or (Abs(AGridY) > LIMIT_GRID_COORD_ABS) then
    Exit(False);

  MaxCnt := Max(1, FConfigLoader.ModuleCatalog[FBuildModuleType].MaxCount);
  if CountModulesOfTypeInSnapshot(FBuildModuleType) >= MaxCnt then
    Exit(False);

  if FSnap.ModuleCount = 0 then
    Exit(True);

  HasNeighbor := False;
  for I := 0 to FSnap.ModuleCount - 1 do
  begin
    if (FSnap.Modules[I].GridX = AGridX) and (FSnap.Modules[I].GridY = AGridY) then
      Exit(False);
    if (Abs(FSnap.Modules[I].GridX - AGridX) + Abs(FSnap.Modules[I].GridY - AGridY)) = 1 then
      HasNeighbor := True;
  end;
  Result := HasNeighbor;
end;

procedure TMainForm.EnterBuildMode(AModType: TModuleType);
begin
  if AModType = mtCore then
    Exit;
  FBuildModeActive := True;
  FBuildModuleType := AModType;
  FBuildCellValid  := CanPlaceModuleInSnapshot(FBuildGridX, FBuildGridY);
  FStationRenderer.SetPlacementPreview(
    True,
    FBuildModuleType,
    FBuildGridX,
    FBuildGridY,
    FBuildCellValid
  );
  SyncTopHudFromSnapshot;
end;

procedure TMainForm.ExitBuildMode;
begin
  if not FBuildModeActive then
    Exit;
  FBuildModeActive := False;
  FStationRenderer.SetPlacementPreview(False, FBuildModuleType, 0, 0, False);
  SyncTopHudFromSnapshot;
end;

procedure TMainForm.OpenModalDrawer(AKind: TModalDrawerKind);
begin
  if FModalKind = AKind then
  begin
    CloseModalDrawer;
    Exit;
  end;

  FModalKind := AKind;
  RelayoutModalDrawer;
  SyncModalDrawerFromSnapshot;
  FModalDrawer.Visible := True;
  FModalDrawer.BringToFront;
end;

procedure TMainForm.CloseModalDrawer;
begin
  FModalKind := mdkNone;
  if FModalDrawer <> nil then
    FModalDrawer.Visible := False;
end;

procedure TMainForm.ExecuteQuickSave(ASlotID: Integer; const ASlotName: string);
var
  SaveState: TSaveGameState;
begin
  if (FSimThread = nil) or (FSaveService = nil) then
    Exit;

  FSimThread.CaptureSaveGame(ASlotID, ASlotName, SaveState);
  if FSaveService.SaveGame(ASlotID, ASlotName, SaveState) then
    AppendConsoleNotice(asSystem, Format('SYSTEM: Mission saved to Slot %d (%s).', [ASlotID, ASlotName]))
  else
    AppendConsoleNotice(asWarning, 'WARNING: Save failed — ' + FSaveService.LastError);
end;

procedure TMainForm.ExecuteQuickLoad(ASlotID: Integer);
var
  SaveState: TSaveGameState;
begin
  if (FSimThread = nil) or (FSaveService = nil) then
    Exit;

  if FSaveService.LoadGame(ASlotID, SaveState) then
  begin
    FSimThread.LoadSaveGame(SaveState);
    FSnapshotBuffer.ReadForce(FSnap);
    FLastSnapVersion  := FSnap.Version;
    FLastMissionState := FSnap.MissionState;
    FStationRenderer.InvalidateCache;
    FStationRenderer.FocusOnStation(FSnap, True);
    FChartRenderer.Invalidate;
    FInspectorCtrl.SelectNone;
    FInspectorCtrl.UpdateFromSnapshot(FSnap);
    FLogCtrl.SyncAllFromSimThread;
    SyncTopHudFromSnapshot;
    CloseModalDrawer;
  end
  else
    AppendConsoleNotice(asWarning, 'WARNING: Load failed — ' + FSaveService.LastError);
end;

procedure TMainForm.SetSimulationTimeScale(AScale: Integer);
var
  Cmd: TSimCommand;
begin
  FillChar(Cmd, SizeOf(Cmd), 0);
  Cmd.CmdType   := cmdSetTimeScale;
  Cmd.IntParam1 := AScale;
  EnqueueCommand(Cmd, acUIToggle);
end;

procedure TMainForm.SetOverlayMode(AMode: TOverlayMode);
begin
  if FStationRenderer.OverlayMode = AMode then
    Exit;
  FStationRenderer.OverlayMode := AMode;
  if FAudio <> nil then
    FAudio.PlaySFX(acUIToggle);
  SyncTopHudFromSnapshot;
  InvalidateViewport;
end;

procedure TMainForm.SetTelemetryChartMode(AMode: TTelemetryChartMode);
begin
  if FChartMode = AMode then
    Exit;
  FChartMode := AMode;
  FBtnChartAll.Active := (AMode = tcmCombined);
  FBtnChartPwr.Active := (AMode = tcmPower);
  FBtnChartTmp.Active := (AMode = tcmThermal);
  FBtnChartO2.Active  := (AMode = tcmOxygen);
  FChartRenderer.Invalidate;
  if FAudio <> nil then
    FAudio.PlaySFX(acUIToggle);
  InvalidateChart;
end;

procedure TMainForm.HandleTimeScaleClick(Sender: TObject);
begin
  if Sender is TDarkButton then
    SetSimulationTimeScale(Integer(TDarkButton(Sender).Tag));
end;

procedure TMainForm.HandleOverlayModeClick(Sender: TObject);
begin
  if Sender is TDarkButton then
    SetOverlayMode(TOverlayMode(TDarkButton(Sender).Tag));
end;

procedure TMainForm.HandleChartModeClick(Sender: TObject);
begin
  if Sender is TDarkButton then
    SetTelemetryChartMode(TTelemetryChartMode(TDarkButton(Sender).Tag));
end;

procedure TMainForm.HandleTopActionClick(Sender: TObject);
begin
  if not (Sender is TDarkButton) then
    Exit;
  if FAudio <> nil then
    FAudio.PlaySFX(acUIClick);
  OpenModalDrawer(TModalDrawerKind(TDarkButton(Sender).Tag));
end;

procedure TMainForm.HandleAlertJumpClick(Sender: TObject);
begin
  if FSnap.AlertModuleUID > 0 then
    HandleLogJumpModule(FSnap.AlertModuleUID);
end;

procedure TMainForm.HandleModalCloseClick(Sender: TObject);
begin
  if FAudio <> nil then
    FAudio.PlaySFX(acUIClick);
  CloseModalDrawer;
end;

procedure TMainForm.HandleModalRowActionClick(Sender: TObject);
var
  Idx: Integer;
  Cmd: TSimCommand;
begin
  if not (Sender is TDarkButton) then
    Exit;

  Idx := Integer(TDarkButton(Sender).Tag);
  case FModalKind of
    mdkBuild:
      begin
        if (Idx > Ord(mtCore)) and (Idx <= Ord(High(TModuleType))) then
        begin
          EnterBuildMode(TModuleType(Idx));
          CloseModalDrawer;
        end;
      end;

    mdkResearch:
      begin
        if (Idx >= 0) and (Idx < FSnap.ResearchCount) then
        begin
          FillChar(Cmd, SizeOf(Cmd), 0);
          Cmd.CmdType   := cmdStartResearchProject;
          Cmd.TargetUID := FSnap.Research[Idx].ProjectID;
          EnqueueCommand(Cmd, acUIClick);
        end;
      end;

    mdkCargo:
      begin
        FillChar(Cmd, SizeOf(Cmd), 0);
        if Idx = 0 then
        begin
          Cmd.CmdType   := cmdResolveCargoDelay;
          Cmd.BoolParam := False;
          EnqueueCommand(Cmd, acUIClick);
        end
        else if Idx = 1 then
        begin
          Cmd.CmdType   := cmdResolveCargoDelay;
          Cmd.BoolParam := True;
          EnqueueCommand(Cmd, acUIClick);
        end
        else if Idx = 2 then
        begin
          Cmd.CmdType := cmdConfirmCargoResupply;
          EnqueueCommand(Cmd, acUIClick);
        end;
      end;

    mdkMissionOps:
      begin
        case Idx of
          0, 1, 2, 3:
            begin
              if FSimThread <> nil then
                FSimThread.StartNewMission(TOrbitScenarioType(Idx));
              FSnapshotBuffer.ReadForce(FSnap);
              FLastSnapVersion  := FSnap.Version;
              FLastMissionState := FSnap.MissionState;
              FStationRenderer.InvalidateCache;
              FStationRenderer.FocusOnStation(FSnap, True);
              FChartRenderer.Invalidate;
              FInspectorCtrl.SelectNone;
              FLogCtrl.SyncAllFromSimThread;
              CloseModalDrawer;
            end;
          4:
            begin
              ExecuteQuickSave(1, 'Quick Save');
              CloseModalDrawer;
            end;
          5:
            ExecuteQuickLoad(1);
          6:
            begin
              FAudioMuted := not FAudioMuted;
              if FAudio <> nil then
                FAudio.SetMuted(FAudioMuted);
              SyncModalDrawerFromSnapshot;
            end;
        end;
      end;

    mdkOutcome:
      begin
        case Idx of
          0:
            begin
              FillChar(Cmd, SizeOf(Cmd), 0);
              Cmd.CmdType := cmdEnableEndlessMode;
              EnqueueCommand(Cmd, acUIClick);
              CloseModalDrawer;
            end;
          1:
            begin
              if FSimThread <> nil then
                FSimThread.StartNewMission(osNominal);
              FSnapshotBuffer.ReadForce(FSnap);
              FLastSnapVersion  := FSnap.Version;
              FLastMissionState := FSnap.MissionState;
              FStationRenderer.InvalidateCache;
              FStationRenderer.FocusOnStation(FSnap, True);
              FChartRenderer.Invalidate;
              FInspectorCtrl.SelectNone;
              FLogCtrl.SyncAllFromSimThread;
              CloseModalDrawer;
            end;
          2:
            ExecuteQuickLoad(1);
        end;
      end;
  end;
end;

procedure TMainForm.HandleInspectorCommand(Sender: TObject);
begin
  if FSimThread <> nil then
    FSimThread.WakeUp;
end;

procedure TMainForm.HandleInspectorToggleGrid(AValue: Boolean);
begin
  FStationRenderer.ShowGrid := AValue;
  FStationRenderer.InvalidateCache;
  InvalidateViewport;
end;

procedure TMainForm.HandleInspectorToggleLabels(AValue: Boolean);
begin
  FStationRenderer.ShowModuleLabels := AValue;
  InvalidateViewport;
end;

procedure TMainForm.HandleInspectorChangeAutoPause(AMode: TAutoPauseMode);
begin
  FCurrentAutoPauseMode := AMode;
  if FSimThread <> nil then
    FSimThread.SetAutoPauseMode(AMode);
end;

procedure TMainForm.HandleLogJumpModule(AModuleUID: Integer);
begin
  if AModuleUID <= 0 then
    Exit;

  FStationRenderer.SelectedBulkheadID := 0;
  FStationRenderer.SelectedModuleUID  := AModuleUID;
  FStationRenderer.FocusOnModule(FSnap, AModuleUID, False);
  FInspectorCtrl.SelectModule(AModuleUID);
  FInspectorCtrl.UpdateFromSnapshot(FSnap);
  InvalidateViewport;
end;

procedure TMainForm.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
const
  PAN_STEP_PX = 48.0;
begin
  // Do not hijack arrow/space keys when user is adjusting an interactive slider/switch
  if (ActiveControl is TDarkSlider) or (ActiveControl is TDarkToggleSwitch) then
  begin
    if Key <> VK_ESCAPE then
      Exit;
  end;

  case Key of
    VK_SPACE:
      begin
        if FSnap.IsPaused or (FSnap.TimeScale <= TIME_SCALE_PAUSE) then
          SetSimulationTimeScale(TIME_SCALE_1X)
        else
          SetSimulationTimeScale(TIME_SCALE_PAUSE);
        Key := 0;
      end;

    Ord('1'): begin SetSimulationTimeScale(TIME_SCALE_1X);  Key := 0; end;
    Ord('2'): begin SetSimulationTimeScale(TIME_SCALE_5X);  Key := 0; end;
    Ord('3'): begin SetSimulationTimeScale(TIME_SCALE_20X); Key := 0; end;
    Ord('4'): begin SetSimulationTimeScale(TIME_SCALE_60X); Key := 0; end;

    VK_F1: begin SetOverlayMode(omSchematic); Key := 0; end;
    VK_F2: begin SetOverlayMode(omThermal);   Key := 0; end;
    VK_F3: begin SetOverlayMode(omPower);     Key := 0; end;
    VK_F4: begin SetOverlayMode(omPressure);  Key := 0; end;

    VK_F5:
      begin
        ExecuteQuickSave(1, 'Quick Save F5');
        Key := 0;
      end;

    VK_F9:
      begin
        ExecuteQuickLoad(1);
        Key := 0;
      end;

    Ord('F'):
      begin
        FStationRenderer.FocusOnStation(FSnap, False);
        Key := 0;
      end;

    Ord('G'):
      begin
        FStationRenderer.ShowGrid := not FStationRenderer.ShowGrid;
        FStationRenderer.InvalidateCache;
        FInspectorCtrl.SyncSimulationSettings(
          FStationRenderer.ShowGrid,
          FStationRenderer.ShowModuleLabels,
          FCurrentAutoPauseMode
        );
        Key := 0;
      end;

    Ord('L'):
      begin
        FStationRenderer.ShowModuleLabels := not FStationRenderer.ShowModuleLabels;
        FInspectorCtrl.SyncSimulationSettings(
          FStationRenderer.ShowGrid,
          FStationRenderer.ShowModuleLabels,
          FCurrentAutoPauseMode
        );
        Key := 0;
      end;

    Ord('B'):
      begin
        OpenModalDrawer(mdkBuild);
        Key := 0;
      end;

    Ord('R'):
      begin
        OpenModalDrawer(mdkResearch);
        Key := 0;
      end;

    Ord('H'):
      begin
        HandleTopActionClick(FBtnActionCargo);
        Key := 0;
      end;

    VK_ESCAPE:
      begin
        if FModalKind <> mdkNone then
          CloseModalDrawer
        else if FBuildModeActive then
          ExitBuildMode
        else
        begin
          FStationRenderer.SelectedModuleUID  := 0;
          FStationRenderer.SelectedBulkheadID := 0;
          FInspectorCtrl.SelectNone;
          FInspectorCtrl.UpdateFromSnapshot(FSnap);
        end;
        Key := 0;
      end;

    Ord('W'), VK_UP:
      begin
        FStationRenderer.Camera.PanByScreenDelta(0.0, -PAN_STEP_PX);
        Key := 0;
      end;

    Ord('S'), VK_DOWN:
      begin
        FStationRenderer.Camera.PanByScreenDelta(0.0, PAN_STEP_PX);
        Key := 0;
      end;

    Ord('A'), VK_LEFT:
      begin
        FStationRenderer.Camera.PanByScreenDelta(-PAN_STEP_PX, 0.0);
        Key := 0;
      end;

    Ord('D'), VK_RIGHT:
      begin
        FStationRenderer.Camera.PanByScreenDelta(PAN_STEP_PX, 0.0);
        Key := 0;
      end;
  end;
end;

procedure TMainForm.mnAboutClick( Sender: TObject) ;
begin
  FormAbout.ShowModal;
end;

procedure TMainForm.mnTerminateClick( Sender: TObject) ;
begin
  FormDestroy(sender);
  Application.Terminate;
end;

procedure TMainForm.pbViewportPaint(Sender: TObject);
begin
  if (FStationRenderer = nil) or (pbViewport.Width <= 0) or (pbViewport.Height <= 0) then
    Exit;

  FStationRenderer.RenderFrame(
    pbViewport.Canvas.Handle,
    pbViewport.Width,
    pbViewport.Height,
    FSnap
  );

  if FOverlayRenderer <> nil then
    FOverlayRenderer.RenderOverlays(
      pbViewport.Canvas.Handle,
      pbViewport.Width,
      pbViewport.Height,
      FSnap,
      FStationRenderer.Camera,
      FStationRenderer.OverlayMode,
      FAnimTimeSec
    );
end;

procedure TMainForm.pbViewportMouseDown(
  Sender: TObject;
  Button: TMouseButton;
  Shift: TShiftState;
  X, Y: Integer
);
var
  HitBH, HitMod: Integer;
  Cmd: TSimCommand;
begin
  if (Button = mbMiddle) or (Button = mbRight) then
  begin
    FRightMouseDownX    := X;
    FRightMouseDownY    := Y;
    FViewportPanDragged := False;
    FStationRenderer.Camera.BeginDrag(X, Y);
    Exit;
  end;

  if Button <> mbLeft then
    Exit;

  // Build placement click
  if FBuildModeActive then
  begin
    FStationRenderer.ScreenToGridCell(X, Y, FBuildGridX, FBuildGridY);
    FBuildCellValid := CanPlaceModuleInSnapshot(FBuildGridX, FBuildGridY);
    if FBuildCellValid then
    begin
      FillChar(Cmd, SizeOf(Cmd), 0);
      Cmd.CmdType    := cmdInstallModule;
      Cmd.IntParam1  := FBuildGridX;
      Cmd.FloatParam := FBuildGridY;
      Cmd.IntParam2  := Ord(FBuildModuleType);
      EnqueueCommand(Cmd, acAirlockSeal);

      if not (ssShift in Shift) then
        ExitBuildMode;
    end
    else if FAudio <> nil then
      FAudio.PlaySFX(acAlarmWarning);
    Exit;
  end;

  // Priority hit-testing: Bulkhead hatches first, then Modules
  HitBH := FStationRenderer.HitTestBulkhead(FSnap, X, Y);
  if HitBH > 0 then
  begin
    FStationRenderer.SelectedBulkheadID := HitBH;
    FStationRenderer.SelectedModuleUID  := 0;
    FInspectorCtrl.SelectBulkhead(HitBH);
    FInspectorCtrl.UpdateFromSnapshot(FSnap);
    if FAudio <> nil then
      FAudio.PlaySFX(acUIClick);
    InvalidateViewport;
    Exit;
  end;

  HitMod := FStationRenderer.HitTestModule(FSnap, X, Y);
  if HitMod > 0 then
  begin
    FStationRenderer.SelectedModuleUID  := HitMod;
    FStationRenderer.SelectedBulkheadID := 0;
    FInspectorCtrl.SelectModule(HitMod);
    FInspectorCtrl.UpdateFromSnapshot(FSnap);
    if FAudio <> nil then
      FAudio.PlaySFX(acUIClick);
    InvalidateViewport;
    Exit;
  end;

  // Empty space click: clear selection to Station Overview
  FStationRenderer.SelectedModuleUID  := 0;
  FStationRenderer.SelectedBulkheadID := 0;
  FInspectorCtrl.SelectNone;
  FInspectorCtrl.UpdateFromSnapshot(FSnap);
  InvalidateViewport;
end;

procedure TMainForm.pbViewportMouseMove(
  Sender: TObject;
  Shift: TShiftState;
  X, Y: Integer
);
var
  GX, GY, HitBH, HitMod: Integer;
  Valid: Boolean;
begin
  if FStationRenderer.Camera.IsDragging then
  begin
    if (Abs(X - FRightMouseDownX) > 4) or (Abs(Y - FRightMouseDownY) > 4) then
      FViewportPanDragged := True;
    FStationRenderer.Camera.UpdateDrag(X, Y);
    InvalidateViewport;
    Exit;
  end;

  if FBuildModeActive then
  begin
    FStationRenderer.ScreenToGridCell(X, Y, GX, GY);
    Valid := CanPlaceModuleInSnapshot(GX, GY);
    if (GX <> FBuildGridX) or (GY <> FBuildGridY) or (Valid <> FBuildCellValid) then
    begin
      FBuildGridX     := GX;
      FBuildGridY     := GY;
      FBuildCellValid := Valid;
      FStationRenderer.SetPlacementPreview(True, FBuildModuleType, GX, GY, Valid);
      InvalidateViewport;
    end;
    pbViewport.Cursor := crCross;
    Exit;
  end;

  HitBH := FStationRenderer.HitTestBulkhead(FSnap, X, Y);
  if HitBH > 0 then
    HitMod := 0
  else
    HitMod := FStationRenderer.HitTestModule(FSnap, X, Y);

  if (HitBH <> FStationRenderer.HoveredBulkheadID) or
     (HitMod <> FStationRenderer.HoveredModuleUID) then
  begin
    FStationRenderer.HoveredBulkheadID := HitBH;
    FStationRenderer.HoveredModuleUID  := HitMod;
    if (HitBH > 0) or (HitMod > 0) then
      pbViewport.Cursor := crHandPoint
    else
      pbViewport.Cursor := crDefault;
    InvalidateViewport;
  end;
end;

procedure TMainForm.pbViewportMouseUp(
  Sender: TObject;
  Button: TMouseButton;
  Shift: TShiftState;
  X, Y: Integer
);
begin
  if (Button = mbMiddle) or (Button = mbRight) then
  begin
    FStationRenderer.Camera.EndDrag;
    // Right-click without dragging cancels build mode cleanly
    if (Button = mbRight) and (not FViewportPanDragged) and FBuildModeActive then
      ExitBuildMode;
  end;
end;

procedure TMainForm.pbViewportMouseWheel(
  Sender: TObject;
  Shift: TShiftState;
  WheelDelta: Integer;
  MousePos: TPoint;
  var Handled: Boolean
);
begin
  if WheelDelta <> 0 then
  begin
    FStationRenderer.Camera.ZoomAtScreenPoint(WheelDelta / 120.0, MousePos.X, MousePos.Y);
    Handled := True;
    InvalidateViewport;
  end;
end;

procedure TMainForm.pbViewportDblClick(Sender: TObject);
var
  P: TPoint;
  HitBH, HitMod, I: Integer;
  Cmd: TSimCommand;
begin
  P := pbViewport.ScreenToClient(Mouse.CursorPos);

  // Double-clicking a bulkhead toggles open/sealed immediately
  HitBH := FStationRenderer.HitTestBulkhead(FSnap, P.X, P.Y);
  if HitBH > 0 then
  begin
    for I := 0 to FSnap.BulkheadCount - 1 do
      if FSnap.Bulkheads[I].BulkheadID = HitBH then
      begin
        FillChar(Cmd, SizeOf(Cmd), 0);
        Cmd.CmdType   := cmdSetBulkheadState;
        Cmd.TargetUID := HitBH;
        Cmd.BoolParam := not FSnap.Bulkheads[I].IsOpen;
        EnqueueCommand(Cmd, acAirlockSeal);
        Exit;
      end;
  end;

  // Double-clicking a module centers camera on it; empty space frames entire station
  HitMod := FStationRenderer.HitTestModule(FSnap, P.X, P.Y);
  if HitMod > 0 then
    FStationRenderer.FocusOnModule(FSnap, HitMod, False)
  else
    FStationRenderer.FocusOnStation(FSnap, False);
end;

procedure TMainForm.pbTelemetryChartPaint(Sender: TObject);
begin
  if (FChartRenderer = nil) or (pbTelemetryChart.Width <= 0) or (pbTelemetryChart.Height <= 0) then
    Exit;

  FChartRenderer.RenderChart(
    pbTelemetryChart.Canvas.Handle,
    pbTelemetryChart.Width,
    pbTelemetryChart.Height,
    FSnap,
    FChartMode,
    FChartHoverX
  );
end;

procedure TMainForm.pbTelemetryChartMouseMove(
  Sender: TObject;
  Shift: TShiftState;
  X, Y: Integer
);
begin
  if FChartHoverX <> X then
  begin
    FChartHoverX := X;
    InvalidateChart;
  end;
end;

procedure TMainForm.pbTelemetryChartMouseLeave(Sender: TObject);
begin
  if FChartHoverX <> -1 then
  begin
    FChartHoverX := -1;
    InvalidateChart;
  end;
end;

procedure TMainForm.tmrRenderTimer(Sender: TObject);
var
  NowQpc: Int64;
  DtSec: Single;
begin
  QueryPerformanceCounter(NowQpc);
  if FQpcFreq > 0 then
    DtSec := Single(Double(NowQpc - FLastRenderQpc) / Double(FQpcFreq))
  else
    DtSec := 0.016;
  FLastRenderQpc := NowQpc;

  if DtSec < 0.0 then
    DtSec := 0.0
  else if DtSec > 0.1 then
    DtSec := 0.1;

  FAnimTimeSec := FAnimTimeSec + DtSec;
  if FAnimTimeSec > 3600.0 then
    FAnimTimeSec := FAnimTimeSec - 3600.0;

  if FSnapshotBuffer <> nil then
    FSnapshotBuffer.ReadIfChanged(FSnap, FLastSnapVersion);

  if FStationRenderer <> nil then
    FStationRenderer.UpdateAnimation(DtSec);

  InvalidateViewport;
end;

procedure TMainForm.tmrHudSyncTimer(Sender: TObject);
begin
  SyncTopHudFromSnapshot;

  if FInspectorCtrl <> nil then
    FInspectorCtrl.UpdateFromSnapshot(FSnap);

  if FLogCtrl <> nil then
    FLogCtrl.PollFromSimThread;

  if FSnap.TelemetryVersion <> FLastChartTelemetryVer then
  begin
    FLastChartTelemetryVer := FSnap.TelemetryVersion;
    InvalidateChart;
  end;

  if FModalKind <> mdkNone then
    SyncModalDrawerFromSnapshot;

  // Trigger Victory / Game Over drawer once upon any terminal state transition
  if FSnap.MissionState <> FLastMissionState then
  begin
    FLastMissionState := FSnap.MissionState;
    if FSnap.MissionState in [
      msVictory,
      msGameOverDecompression,
      msGameOverLifeSupport,
      msGameOverBlackout,
      msGameOverDeorbit
    ] then
      OpenModalDrawer(mdkOutcome);
  end;

  // Execute scheduled background autosave if requested by simulation thread
  if (FSimThread <> nil) and FSimThread.ConsumeAutoSaveRequest then
    ExecuteQuickSave(AUTOSAVE_SLOT_ID, 'Autosave');
end;

end.
