program HeliosIV;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Windows,
  MMSystem,
  SysUtils,
  Interfaces, // LCL widgetset interface (must precede Forms)
  Forms,
  // Core types, constants, and thread synchronization primitives
  uConstants,
  uTypes,
  uCommandQueue,
  uSimSnapshot,
  // Configuration and SQLite persistence layer
  uConfigLoader,
  uDatabaseManager,
  uSaveLoadService,
  // Audio engine bindings and manager
  bass,
  uAudioManager,
  // Simulation entities, subsystems, and worker thread
  uModuleEntity,
  uCrewEntity,
  uStationModel,
  uSysPowerEPS,
  uSysThermalATCS,
  uSysLifeSupportECLSS,
  uSysOrbitalGNC,
  uEventDirector,
  uWorldManager,
  uSimThread,
  // 2D/OpenGL rendering pipeline
  uCamera2D,
  uAssetSprites,
  uLayerCache,
  uStationRenderer,
  uOverlayRenderer,
  uTelemetryChartRenderer,
  // High-DPI utilities, custom dark controls, and main UI
  uDPIHelper,
  uDarkControls,
  uInspectorController,
  uLogConsoleController,
  uMainForm, UnitAbout;

{$R *.res}

const
  APP_MUTEX_NAME = 'Local\HELIOS_IV_ORBITAL_CONTROL_SINGLE_INSTANCE';

var
  InstanceMutex: THandle = 0;

begin
  // Prevent multiple instances from locking the SQLite database concurrently
  InstanceMutex := CreateMutex(nil, True, PChar(APP_MUTEX_NAME));
  if (InstanceMutex <> 0) and (GetLastError = ERROR_ALREADY_EXISTS) then
  begin
    MessageBox(
      0,
      'HELIOS-IV Orbital Station Operations Control is already running.',
      'HELIOS-IV - Instance Active',
      MB_OK or MB_ICONINFORMATION
    );
    CloseHandle(InstanceMutex);
    Exit;
  end;

  // Raise Win32 scheduler timer resolution to 1 ms for smooth frame pacing
  timeBeginPeriod(1);
  try
    RequireDerivedFormResource := True;
  Application.Title:='HELIOS-IV: Orbital Station Operations Control';
  Application.Scaled:=True;
    Application.Initialize;
    Application.CreateForm(TMainForm, MainForm);
    Application.CreateForm( TFormAbout, FormAbout) ;
    Application.Run;
  finally
    timeEndPeriod(1);
    if InstanceMutex <> 0 then
    begin
      ReleaseMutex(InstanceMutex);
      CloseHandle(InstanceMutex);
    end;
  end;
end.
