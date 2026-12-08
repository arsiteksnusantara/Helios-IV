unit uConfigLoader;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  IniFiles,
  fpjson,
  jsonparser,
  uConstants,
  uTypes;

type
  { TConfigLoader
    Centralized configuration manager for HELIOS-IV.
    Loads INI preferences and JSON balancing/catalog/event data using
    locale-invariant parsing (safe on non-US Win32 systems) with full
    built-in fallbacks if external config files are missing. }
  TConfigLoader = class
  private
    FBaseDir: string;
    FAppSettings: TAppSettings;
    FBalancing: TBalancingConfig;
    FModuleCatalog: TModuleCatalogArray;
    FEventConfig: TEventDirectorConfig;
    FInvariantFS: TFormatSettings;
    FLastError: string;

    procedure InitDefaultAppSettings;
    procedure InitDefaultBalancing;
    procedure InitDefaultModuleCatalog;
    procedure InitDefaultEventConfig;

    function ReadIniFloat(AIni: TIniFile; const ASection, AKey: string; ADefault: Double): Double;
    procedure WriteIniFloat(AIni: TIniFile; const ASection, AKey: string; AValue: Double);
    function LoadJsonFile(const AFilePath: string): TJSONData;

    function JsonObj(AParent: TJSONObject; const AKey: string): TJSONObject; inline;
    function JsonArr(AParent: TJSONObject; const AKey: string): TJSONArray; inline;
    function JsonFloat(AParent: TJSONObject; const AKey: string; ADefault: Double): Double; inline;
    function JsonInt(AParent: TJSONObject; const AKey: string; ADefault: Integer): Integer; inline;
    function JsonBool(AParent: TJSONObject; const AKey: string; ADefault: Boolean): Boolean; inline;
    function JsonStr(AParent: TJSONObject; const AKey, ADefault: string): string; inline;
  public
    constructor Create(const ABaseDir: string = '');

    // Loads app_settings.ini and all JSON configs in sequence.
    // Returns False if any file fails to load (defaults remain active for missing fields).
    function LoadAll: Boolean;

    function LoadAppSettings(const AFilePath: string = ''): Boolean;
    function SaveAppSettings(const AFilePath: string = ''): Boolean;
    function LoadBalancingConfig(const AFilePath: string = ''): Boolean;
    function LoadModuleCatalog(const AFilePath: string = ''): Boolean;
    function LoadEventsConfig(const AFilePath: string = ''): Boolean;

    // Resolves a relative path against executable base directory.
    function ResolvePath(const ARelPath: string): string;

    property BaseDir: string read FBaseDir;
    property LastError: string read FLastError;
    property AppSettings: TAppSettings read FAppSettings write FAppSettings;
    property Balancing: TBalancingConfig read FBalancing;
    property ModuleCatalog: TModuleCatalogArray read FModuleCatalog;
    property EventConfig: TEventDirectorConfig read FEventConfig;
  end;

implementation

{ TConfigLoader }

constructor TConfigLoader.Create(const ABaseDir: string);
begin
  inherited Create;

  if ABaseDir <> '' then
    FBaseDir := IncludeTrailingPathDelimiter(ABaseDir)
  else
    FBaseDir := ExtractFilePath(ParamStr(0));

  // Enforce dot decimal separator regardless of Windows regional locale
  FInvariantFS := DefaultFormatSettings;
  FInvariantFS.DecimalSeparator := '.';
  FInvariantFS.ThousandSeparator := ',';

  FLastError := '';
  InitDefaultAppSettings;
  InitDefaultBalancing;
  InitDefaultModuleCatalog;
  InitDefaultEventConfig;
end;

function TConfigLoader.ResolvePath(const ARelPath: string): string;
begin
  if ARelPath = '' then
    Exit(FBaseDir);
  if (Length(ARelPath) >= 2) and ((ARelPath[2] = ':') or (ARelPath[1] = '\')) then
    Result := ARelPath
  else
    Result := ExpandFileName(FBaseDir + ARelPath);
end;

procedure TConfigLoader.InitDefaultAppSettings;
begin
  FillChar(FAppSettings, SizeOf(FAppSettings), 0);
  // [Display]
  FAppSettings.WindowWidth := 1600;
  FAppSettings.WindowHeight := 900;
  FAppSettings.Maximized := False;
  FAppSettings.VSync := True;
  FAppSettings.TargetFPS := DEFAULT_TARGET_FPS;
  FAppSettings.UIRefreshIntervalMs := DEFAULT_UI_REFRESH_MS;
  FAppSettings.MaxLogEntries := MAX_LOG_ENTRIES;
  // [Simulation]
  FAppSettings.ShowGrid := True;
  FAppSettings.ShowModuleLabels := True;
  FAppSettings.AutoPauseMode := apmCritical;
  FAppSettings.DefaultOverlayMode := omSchematic;
  FAppSettings.DefaultTimeScale := TIME_SCALE_1X;
  FAppSettings.TelemetryHistoryMinutes := 90;
  // [Camera]
  FAppSettings.DefaultZoom := CAM_DEFAULT_ZOOM;
  FAppSettings.MinZoom := CAM_MIN_ZOOM;
  FAppSettings.MaxZoom := CAM_MAX_ZOOM;
  FAppSettings.ZoomStep := CAM_ZOOM_STEP;
  FAppSettings.PanSpeed := 1.0;
  // [Audio]
  FAppSettings.AudioEnabled := True;
  FAppSettings.MasterVolume := 0.85;
  FAppSettings.AmbientVolume := 0.45;
  FAppSettings.SFXVolume := 0.90;
  FAppSettings.EnableAlarmDucking := True;
  FAppSettings.AlarmCooldownMs := AUDIO_ALARM_COOLDOWN_MS;
  // [Persistence]
  FAppSettings.AutoSaveEnabled := True;
  FAppSettings.AutoSaveIntervalSimHours := 6;
  FAppSettings.DatabasePath := DIR_DATA + FILE_DATABASE;
  FAppSettings.SchemaPath := DIR_DATA + FILE_SCHEMA_SQL;
  // [Paths]
  FAppSettings.ConfigDir := DIR_CONFIG;
  FAppSettings.AudioDir := DIR_AUDIO;
  FAppSettings.FontsDir := DIR_FONTS;
end;

procedure TConfigLoader.InitDefaultBalancing;
begin
  FillChar(FBalancing, SizeOf(FBalancing), 0);
  // Mission
  FBalancing.ContractDurationDays := DEF_CONTRACT_DAYS;
  FBalancing.MinSafetyIndexWin := DEF_MIN_SAFETY_WIN_PCT;
  FBalancing.TargetExperimentsWin := DEF_TARGET_EXPERIMENTS;
  FBalancing.CriticalDeorbitAltitudeKm := DEF_DEORBIT_ALT_KM;
  FBalancing.InitialCrewCount := 2;
  FBalancing.MaxCrewCount := MAX_CREW_MEMBERS;
  FBalancing.MaxPerformanceScore := 1000;
  FBalancing.InitialPerformanceScore := 900;
  // Orbital & GNC
  FBalancing.OrbitDurationMin := 90.0;
  FBalancing.SunlitDurationMin := 55.0;
  FBalancing.EclipseDurationMin := 35.0;
  FBalancing.NominalAltitudeKm := DEF_NOMINAL_ALT_KM;
  FBalancing.SafeMinAltitudeKm := DEF_SAFE_MIN_ALT_KM;
  FBalancing.CriticalAltitudeKm := DEF_CRITICAL_ALT_KM;
  FBalancing.NominalVelocityKms := DEF_NOMINAL_VEL_KMS;
  FBalancing.DecayRate420Km := 63.0;
  FBalancing.DecayRate380Km := 125.0;
  FBalancing.DecayRate320Km := 340.0;
  FBalancing.ReboostHydrazinePerTonKm := 0.25;
  FBalancing.DebrisAvoidHydrazinePerTon := 0.40;
  FBalancing.DebrisAvoidAltBonusMinKm := 0.5;
  FBalancing.DebrisAvoidAltBonusMaxKm := 1.2;
  // Power EPS
  FBalancing.BatteryChargeEfficiency := 0.90;
  FBalancing.BatteryDegradationSocThreshold := DEF_BATTERY_LOW_SOC_PCT;
  FBalancing.BatteryOverheatThresholdC := DEF_BATTERY_OVERHEAT_C;
  FBalancing.SolarFoldedPowerMultiplier := 0.15;
  FBalancing.SolarEfficiencyWarningThreshold := 80.0;
  // Thermal ATCS
  FBalancing.ElectricToHeatRatio := 1.00;
  FBalancing.CabinAirHeatCapacity := 0.04;
  FBalancing.CabinTempNominalMinC := DEF_CABIN_TEMP_MIN_C;
  FBalancing.CabinTempNominalMaxC := DEF_CABIN_TEMP_MAX_C;
  FBalancing.CabinTempInitialC := DEF_CABIN_TEMP_INIT_C;
  FBalancing.CoolantTempMaxC := DEF_COOLANT_MAX_C;
  FBalancing.PumpThrottleMin := 0.25;
  FBalancing.PumpThrottleMax := 1.00;
  // Life Support ECLSS
  FBalancing.PressureNominalMinKpa := DEF_PRESSURE_MIN_KPA;
  FBalancing.PressureNominalMaxKpa := DEF_PRESSURE_MAX_KPA;
  FBalancing.PressureInitialKpa := DEF_PRESSURE_INIT_KPA;
  FBalancing.O2PartialNominalMinKpa := 19.0;
  FBalancing.O2PartialNominalMaxKpa := 23.0;
  FBalancing.O2PartialInitialKpa := DEF_O2_PARTIAL_INIT_KPA;
  FBalancing.CO2WarningPpm := DEF_CO2_WARN_PPM;
  FBalancing.CO2PenaltyPpm := DEF_CO2_PENALTY_PPM;
  FBalancing.CO2FatalPpm := DEF_CO2_FATAL_PPM;
  FBalancing.CO2InitialPpm := DEF_CO2_INIT_PPM;
  FBalancing.WaterElectrolysisLPerKgO2 := 1.125;
  FBalancing.HabCO2ScrubRateKgDay := 6.5;
  FBalancing.HabWaterRecycleEfficiency := 0.85;
  FBalancing.CryoStandbyO2BoiloffKgDay := 2.5;
  FBalancing.HypoxiaWarningPressureKpa := DEF_PRESSURE_HYPOXIA_KPA;
  FBalancing.HypoxiaStaminaDrainPctHr := 20.0;
  FBalancing.SuitRequiredPressureKpa := DEF_PRESSURE_SUIT_KPA;
  FBalancing.SuitWorkSpeedPenalty := 0.35;
  FBalancing.FatalDecompressionPressureKpa := DEF_PRESSURE_FATAL_KPA;
  FBalancing.FatalDecompressionGraceSec := 600.0;
  // Crew
  FBalancing.O2ConsumeRestKgDay := 0.84;
  FBalancing.O2ConsumeWorkKgDay := 1.25;
  FBalancing.CO2ProduceRestKgDay := 1.00;
  FBalancing.CO2ProduceWorkKgDay := 1.50;
  FBalancing.WaterConsumeRestLDay := 3.50;
  FBalancing.WaterConsumeWorkLDay := 4.20;
  FBalancing.MetabolicHeatRestKwt := 0.12;
  FBalancing.MetabolicHeatWorkKwt := 0.25;
  FBalancing.StaminaRecoveryHabPctHr := 25.0;
  FBalancing.StaminaDrainIdlePctHr := 2.0;
  FBalancing.StaminaDrainInternalWorkPctHr := 12.0;
  FBalancing.StaminaDrainEVAWorkPctHr := 25.0;
  FBalancing.StaminaFatigueThreshold := 40.0;
  FBalancing.FatigueWorkSpeedMultiplier := 0.50;
  FBalancing.RepairRateInternalPctHr := 8.0;
  FBalancing.RepairRateEVAPctHr := 5.0;
  FBalancing.RepairSparePartsKgPerPct := 0.25;
  // Daily Degradation
  FBalancing.SolarDegradNormalPct := 0.4;
  FBalancing.SolarDegradStormUnfoldedPct := 3.0;
  FBalancing.SolarDegradStormFoldedPct := 1.5;
  FBalancing.ATCSECLSSDegradFullLoadPct := 1.2;
  FBalancing.HullSealsDegradPct := 0.2;
  // Cargo Logistics
  FBalancing.CargoResupplyIntervalDays := 7;
  FBalancing.CargoStandardCapacityKg := 1200.0;
  FBalancing.CargoEmergencyCapacityKg := 750.0;
  FBalancing.CargoEmergencyDelayDays := 1;
  FBalancing.CargoEmergencyScorePenalty := 40;
  FBalancing.DefaultCargoManifest.O2Kg := 120.0;
  FBalancing.DefaultCargoManifest.WaterL := 300.0;
  FBalancing.DefaultCargoManifest.HydrazineKg := 500.0;
  FBalancing.DefaultCargoManifest.SparePartsKg := 280.0;
end;

procedure TConfigLoader.InitDefaultModuleCatalog;
var
  MT: TModuleType;
begin
  FillChar(FModuleCatalog, SizeOf(FModuleCatalog), 0);
  for MT := Low(TModuleType) to High(TModuleType) do
  begin
    FModuleCatalog[MT].ModuleType := MT;
    FModuleCatalog[MT].Code := ModuleTypeToCode(MT);
    FModuleCatalog[MT].Pressurized := (MT <> mtSolar);
  end;

  // Minimal starter defaults in case modules_catalog.json is missing
  with FModuleCatalog[mtCore] do
  begin
    DisplayName := 'Command Core Module';
    IsStarter := True; DryMassTon := 20.0; CabinVolumeM3 := 80.0;
    PowerStandbyKw := 1.8; PowerActiveKw := 3.5; SolarGenMaxKw := 18.0;
    BatteryCapacityKwh := 14.0; HeatStandbyKwt := 1.8; HeatActiveKwt := 3.5;
    RadiatorSunlitKwt := 7.0; RadiatorEclipseKwt := 9.0;
    DragAreaNormalM2 := 28.0; DragAreaFoldedM2 := 14.0;
    CapO2Kg := 40.0; CapWaterL := 150.0; CapHydrazineKg := 400.0;
    CapSparePartsKg := 100.0; MaxCrewSlots := 2;
    HasRadiationShelter := True; HasMainThrusters := True; CanFold := True;
  end;
  with FModuleCatalog[mtNode] do
  begin
    DisplayName := 'Docking & Hub Node';
    IsStarter := True; DryMassTon := 12.0; CabinVolumeM3 := 45.0;
    PowerStandbyKw := 0.5; PowerActiveKw := 1.5; BatteryCapacityKwh := 4.0;
    HeatStandbyKwt := 0.5; HeatActiveKwt := 1.5;
    RadiatorSunlitKwt := 1.0; RadiatorEclipseKwt := 1.2;
    DragAreaNormalM2 := 10.0; DragAreaFoldedM2 := 10.0;
    CapO2Kg := 15.0; CapWaterL := 50.0; CapHydrazineKg := 100.0;
    CapSparePartsKg := 80.0; MaxCrewSlots := 2;
    HasEVAAirlock := True; ModuleDockingPorts := 4; CargoDockingPorts := 1;
  end;
  with FModuleCatalog[mtHab] do
  begin
    DisplayName := 'Habitation & ECLSS Module';
    IsStarter := True; DryMassTon := 16.0; CabinVolumeM3 := 75.0;
    PowerStandbyKw := 1.5; PowerActiveKw := 3.5; BatteryCapacityKwh := 4.0;
    HeatStandbyKwt := 1.5; HeatActiveKwt := 3.5;
    RadiatorSunlitKwt := 1.5; RadiatorEclipseKwt := 1.8;
    DragAreaNormalM2 := 12.0; DragAreaFoldedM2 := 12.0;
    CapO2Kg := 45.0; CapWaterL := 250.0; CapSparePartsKg := 60.0;
    MaxCrewSlots := 4;
  end;
end;

procedure TConfigLoader.InitDefaultEventConfig;
var
  SC: TOrbitScenarioType;
  ET: TEventType;
begin
  FillChar(FEventConfig, SizeOf(FEventConfig), 0);
  FEventConfig.GracePeriodDays := 3;
  FEventConfig.MaxConcurrentEvents := 2;
  FEventConfig.GlobalCooldownHours := 18.0;
  FEventConfig.EvaluationIntervalHours := 6.0;
  FEventConfig.WeeklyEscalationRelPct := 15.0;
  FEventConfig.DroughtThresholdDays := 5;
  FEventConfig.DroughtBonusPctPerDay := 2.0;

  FEventConfig.BaseDailyProb[etSolarStorm] := 0.06;
  FEventConfig.BaseDailyProb[etMicrometeoroid] := 0.05;
  FEventConfig.BaseDailyProb[etMicroLeak] := 0.06;
  FEventConfig.BaseDailyProb[etSpaceDebris] := 0.05;
  FEventConfig.BaseDailyProb[etCargoDelay] := 0.18;

  FEventConfig.CooldownDays[etSolarStorm] := 5.0;
  FEventConfig.CooldownDays[etMicrometeoroid] := 3.0;
  FEventConfig.CooldownDays[etMicroLeak] := 3.0;
  FEventConfig.CooldownDays[etSpaceDebris] := 4.0;
  FEventConfig.CooldownDays[etCargoDelay] := 7.0;

  for SC := Low(TOrbitScenarioType) to High(TOrbitScenarioType) do
  begin
    FEventConfig.Scenarios[SC].ScenarioType := SC;
    FEventConfig.Scenarios[SC].Code := ScenarioTypeToCode(SC);
    FEventConfig.Scenarios[SC].InitialAltitudeKm := DEF_NOMINAL_ALT_KM;
    FEventConfig.Scenarios[SC].GlobalCooldownHours := 18.0;
    FEventConfig.Scenarios[SC].MaxConcurrentEvents := 2;
    for ET := Low(TEventType) to High(TEventType) do
      FEventConfig.Scenarios[SC].EventMultipliers[ET] := 1.0;
  end;
end;

function TConfigLoader.ReadIniFloat(AIni: TIniFile; const ASection, AKey: string; ADefault: Double): Double;
var
  RawVal: string;
begin
  RawVal := Trim(AIni.ReadString(ASection, AKey, ''));
  if (RawVal = '') or (not TryStrToFloat(RawVal, Result, FInvariantFS)) then
    Result := ADefault;
end;

procedure TConfigLoader.WriteIniFloat(AIni: TIniFile; const ASection, AKey: string; AValue: Double);
begin
  AIni.WriteString(ASection, AKey, FloatToStrF(AValue, ffFixed, 8, 2, FInvariantFS));
end;

function TConfigLoader.LoadJsonFile(const AFilePath: string): TJSONData;
var
  FS: TFileStream;
begin
  Result := nil;
  if not FileExists(AFilePath) then
  begin
    FLastError := 'Config file not found: ' + AFilePath;
    Exit;
  end;

  FS := TFileStream.Create(AFilePath, fmOpenRead or fmShareDenyWrite);
  try
    try
      Result := GetJSON(FS);
    except
      on E: Exception do
      begin
        FLastError := 'JSON parse error (' + ExtractFileName(AFilePath) + '): ' + E.Message;
        Result := nil;
      end;
    end;
  finally
    FS.Free;
  end;
end;

function TConfigLoader.JsonObj(AParent: TJSONObject; const AKey: string): TJSONObject;
var
  Node: TJSONData;
begin
  Result := nil;
  if AParent = nil then Exit;
  Node := AParent.Find(AKey);
  if (Node <> nil) and (Node.JSONType = jtObject) then
    Result := TJSONObject(Node);
end;

function TConfigLoader.JsonArr(AParent: TJSONObject; const AKey: string): TJSONArray;
var
  Node: TJSONData;
begin
  Result := nil;
  if AParent = nil then Exit;
  Node := AParent.Find(AKey);
  if (Node <> nil) and (Node.JSONType = jtArray) then
    Result := TJSONArray(Node);
end;

function TConfigLoader.JsonFloat(AParent: TJSONObject; const AKey: string; ADefault: Double): Double;
var
  Node: TJSONData;
begin
  Result := ADefault;
  if AParent = nil then Exit;
  Node := AParent.Find(AKey);
  if (Node <> nil) and (Node.JSONType = jtNumber) then
    Result := Node.AsFloat;
end;

function TConfigLoader.JsonInt(AParent: TJSONObject; const AKey: string; ADefault: Integer): Integer;
var
  Node: TJSONData;
begin
  Result := ADefault;
  if AParent = nil then Exit;
  Node := AParent.Find(AKey);
  if (Node <> nil) and (Node.JSONType = jtNumber) then
    Result := Node.AsInteger;
end;

function TConfigLoader.JsonBool(AParent: TJSONObject; const AKey: string; ADefault: Boolean): Boolean;
var
  Node: TJSONData;
begin
  Result := ADefault;
  if AParent = nil then Exit;
  Node := AParent.Find(AKey);
  if (Node <> nil) and (Node.JSONType = jtBoolean) then
    Result := Node.AsBoolean;
end;

function TConfigLoader.JsonStr(AParent: TJSONObject; const AKey, ADefault: string): string;
var
  Node: TJSONData;
begin
  Result := ADefault;
  if AParent = nil then Exit;
  Node := AParent.Find(AKey);
  if (Node <> nil) and (Node.JSONType = jtString) then
    Result := Node.AsString;
end;

function TConfigLoader.LoadAll: Boolean;
var
  OkSettings, OkBalance, OkModules, OkEvents: Boolean;
begin
  FLastError := '';
  OkSettings := LoadAppSettings;
  OkBalance  := LoadBalancingConfig;
  OkModules  := LoadModuleCatalog;
  OkEvents   := LoadEventsConfig;
  Result := OkSettings and OkBalance and OkModules and OkEvents;
end;

function TConfigLoader.LoadAppSettings(const AFilePath: string): Boolean;
var
  Path: string;
  Ini: TIniFile;
  IntVal: Integer;
begin
  InitDefaultAppSettings;
  if AFilePath <> '' then
    Path := AFilePath
  else
    Path := ResolvePath(DIR_CONFIG + FILE_APP_SETTINGS);

  if not FileExists(Path) then
  begin
    FLastError := 'Settings INI not found: ' + Path;
    Exit(False);
  end;

  Ini := TIniFile.Create(Path);
  try
    // [Display]
    FAppSettings.WindowWidth         := Ini.ReadInteger('Display', 'WindowWidth', FAppSettings.WindowWidth);
    FAppSettings.WindowHeight        := Ini.ReadInteger('Display', 'WindowHeight', FAppSettings.WindowHeight);
    FAppSettings.Maximized           := Ini.ReadBool('Display', 'Maximized', FAppSettings.Maximized);
    FAppSettings.VSync               := Ini.ReadBool('Display', 'VSync', FAppSettings.VSync);
    FAppSettings.TargetFPS           := Ini.ReadInteger('Display', 'TargetFPS', FAppSettings.TargetFPS);
    FAppSettings.UIRefreshIntervalMs := Ini.ReadInteger('Display', 'UIRefreshIntervalMs', FAppSettings.UIRefreshIntervalMs);
    FAppSettings.MaxLogEntries       := Ini.ReadInteger('Display', 'MaxLogEntries', FAppSettings.MaxLogEntries);

    // [Simulation]
    FAppSettings.ShowGrid         := Ini.ReadBool('Simulation', 'ShowGrid', FAppSettings.ShowGrid);
    FAppSettings.ShowModuleLabels := Ini.ReadBool('Simulation', 'ShowModuleLabels', FAppSettings.ShowModuleLabels);
    IntVal := Ini.ReadInteger('Simulation', 'AutoPauseMode', Ord(FAppSettings.AutoPauseMode));
    if (IntVal >= Ord(Low(TAutoPauseMode))) and (IntVal <= Ord(High(TAutoPauseMode))) then
      FAppSettings.AutoPauseMode := TAutoPauseMode(IntVal);
    IntVal := Ini.ReadInteger('Simulation', 'DefaultOverlayMode', Ord(FAppSettings.DefaultOverlayMode));
    if (IntVal >= Ord(Low(TOverlayMode))) and (IntVal <= Ord(High(TOverlayMode))) then
      FAppSettings.DefaultOverlayMode := TOverlayMode(IntVal);
    FAppSettings.DefaultTimeScale        := Ini.ReadInteger('Simulation', 'DefaultTimeScale', FAppSettings.DefaultTimeScale);
    FAppSettings.TelemetryHistoryMinutes := Ini.ReadInteger('Simulation', 'TelemetryHistoryMinutes', FAppSettings.TelemetryHistoryMinutes);

    // [Camera]
    FAppSettings.DefaultZoom := Single(ReadIniFloat(Ini, 'Camera', 'DefaultZoom', FAppSettings.DefaultZoom));
    FAppSettings.MinZoom     := Single(ReadIniFloat(Ini, 'Camera', 'MinZoom', FAppSettings.MinZoom));
    FAppSettings.MaxZoom     := Single(ReadIniFloat(Ini, 'Camera', 'MaxZoom', FAppSettings.MaxZoom));
    FAppSettings.ZoomStep    := Single(ReadIniFloat(Ini, 'Camera', 'ZoomStep', FAppSettings.ZoomStep));
    FAppSettings.PanSpeed    := Single(ReadIniFloat(Ini, 'Camera', 'PanSpeed', FAppSettings.PanSpeed));

    // [Audio]
    FAppSettings.AudioEnabled       := Ini.ReadBool('Audio', 'AudioEnabled', FAppSettings.AudioEnabled);
    FAppSettings.MasterVolume       := Single(ReadIniFloat(Ini, 'Audio', 'MasterVolume', FAppSettings.MasterVolume));
    FAppSettings.AmbientVolume      := Single(ReadIniFloat(Ini, 'Audio', 'AmbientVolume', FAppSettings.AmbientVolume));
    FAppSettings.SFXVolume          := Single(ReadIniFloat(Ini, 'Audio', 'SFXVolume', FAppSettings.SFXVolume));
    FAppSettings.EnableAlarmDucking := Ini.ReadBool('Audio', 'EnableAlarmDucking', FAppSettings.EnableAlarmDucking);
    FAppSettings.AlarmCooldownMs    := Ini.ReadInteger('Audio', 'AlarmCooldownMs', FAppSettings.AlarmCooldownMs);

    // [Persistence]
    FAppSettings.AutoSaveEnabled          := Ini.ReadBool('Persistence', 'AutoSaveEnabled', FAppSettings.AutoSaveEnabled);
    FAppSettings.AutoSaveIntervalSimHours := Ini.ReadInteger('Persistence', 'AutoSaveIntervalSimHours', FAppSettings.AutoSaveIntervalSimHours);
    FAppSettings.DatabasePath             := Ini.ReadString('Persistence', 'DatabasePath', FAppSettings.DatabasePath);
    FAppSettings.SchemaPath               := Ini.ReadString('Persistence', 'SchemaPath', FAppSettings.SchemaPath);

    // [Paths]
    FAppSettings.ConfigDir := IncludeTrailingPathDelimiter(Ini.ReadString('Paths', 'ConfigDir', FAppSettings.ConfigDir));
    FAppSettings.AudioDir  := IncludeTrailingPathDelimiter(Ini.ReadString('Paths', 'AudioDir', FAppSettings.AudioDir));
    FAppSettings.FontsDir  := IncludeTrailingPathDelimiter(Ini.ReadString('Paths', 'FontsDir', FAppSettings.FontsDir));

    Result := True;
  finally
    Ini.Free;
  end;
end;

function TConfigLoader.SaveAppSettings(const AFilePath: string): Boolean;
var
  Path: string;
  Ini: TIniFile;
begin
  Result := False;
  if AFilePath <> '' then
    Path := AFilePath
  else
    Path := ResolvePath(FAppSettings.ConfigDir + FILE_APP_SETTINGS);

  ForceDirectories(ExtractFileDir(Path));
  Ini := TIniFile.Create(Path);
  try
    try
      // [Display]
      Ini.WriteInteger('Display', 'WindowWidth', FAppSettings.WindowWidth);
      Ini.WriteInteger('Display', 'WindowHeight', FAppSettings.WindowHeight);
      Ini.WriteBool('Display', 'Maximized', FAppSettings.Maximized);
      Ini.WriteBool('Display', 'VSync', FAppSettings.VSync);
      Ini.WriteInteger('Display', 'TargetFPS', FAppSettings.TargetFPS);
      Ini.WriteInteger('Display', 'UIRefreshIntervalMs', FAppSettings.UIRefreshIntervalMs);
      Ini.WriteInteger('Display', 'MaxLogEntries', FAppSettings.MaxLogEntries);

      // [Simulation]
      Ini.WriteBool('Simulation', 'ShowGrid', FAppSettings.ShowGrid);
      Ini.WriteBool('Simulation', 'ShowModuleLabels', FAppSettings.ShowModuleLabels);
      Ini.WriteInteger('Simulation', 'AutoPauseMode', Ord(FAppSettings.AutoPauseMode));
      Ini.WriteInteger('Simulation', 'DefaultOverlayMode', Ord(FAppSettings.DefaultOverlayMode));
      Ini.WriteInteger('Simulation', 'DefaultTimeScale', FAppSettings.DefaultTimeScale);
      Ini.WriteInteger('Simulation', 'TelemetryHistoryMinutes', FAppSettings.TelemetryHistoryMinutes);

      // [Camera]
      WriteIniFloat(Ini, 'Camera', 'DefaultZoom', FAppSettings.DefaultZoom);
      WriteIniFloat(Ini, 'Camera', 'MinZoom', FAppSettings.MinZoom);
      WriteIniFloat(Ini, 'Camera', 'MaxZoom', FAppSettings.MaxZoom);
      WriteIniFloat(Ini, 'Camera', 'ZoomStep', FAppSettings.ZoomStep);
      WriteIniFloat(Ini, 'Camera', 'PanSpeed', FAppSettings.PanSpeed);

      // [Audio]
      Ini.WriteBool('Audio', 'AudioEnabled', FAppSettings.AudioEnabled);
      WriteIniFloat(Ini, 'Audio', 'MasterVolume', FAppSettings.MasterVolume);
      WriteIniFloat(Ini, 'Audio', 'AmbientVolume', FAppSettings.AmbientVolume);
      WriteIniFloat(Ini, 'Audio', 'SFXVolume', FAppSettings.SFXVolume);
      Ini.WriteBool('Audio', 'EnableAlarmDucking', FAppSettings.EnableAlarmDucking);
      Ini.WriteInteger('Audio', 'AlarmCooldownMs', FAppSettings.AlarmCooldownMs);

      // [Persistence]
      Ini.WriteBool('Persistence', 'AutoSaveEnabled', FAppSettings.AutoSaveEnabled);
      Ini.WriteInteger('Persistence', 'AutoSaveIntervalSimHours', FAppSettings.AutoSaveIntervalSimHours);
      Ini.WriteString('Persistence', 'DatabasePath', FAppSettings.DatabasePath);
      Ini.WriteString('Persistence', 'SchemaPath', FAppSettings.SchemaPath);

      // [Paths]
      Ini.WriteString('Paths', 'ConfigDir', FAppSettings.ConfigDir);
      Ini.WriteString('Paths', 'AudioDir', FAppSettings.AudioDir);
      Ini.WriteString('Paths', 'FontsDir', FAppSettings.FontsDir);

      Ini.UpdateFile;
      Result := True;
    except
      on E: Exception do
        FLastError := 'Failed to save app settings: ' + E.Message;
    end;
  finally
    Ini.Free;
  end;
end;

function TConfigLoader.LoadBalancingConfig(const AFilePath: string): Boolean;
var
  Path: string;
  Raw: TJSONData;
  Root, Sec, Sub: TJSONObject;
begin
  InitDefaultBalancing;
  if AFilePath <> '' then
    Path := AFilePath
  else
    Path := ResolvePath(FAppSettings.ConfigDir + FILE_BALANCING_JSON);

  Raw := LoadJsonFile(Path);
  if (Raw = nil) or (Raw.JSONType <> jtObject) then
  begin
    Raw.Free;
    Exit(False);
  end;

  try
    Root := TJSONObject(Raw);

    Sec := JsonObj(Root, 'mission');
    if Sec <> nil then
    begin
      FBalancing.ContractDurationDays      := JsonInt(Sec, 'contract_duration_days', FBalancing.ContractDurationDays);
      FBalancing.MinSafetyIndexWin         := JsonFloat(Sec, 'min_safety_index_win', FBalancing.MinSafetyIndexWin);
      FBalancing.TargetExperimentsWin      := JsonInt(Sec, 'target_experiments_win', FBalancing.TargetExperimentsWin);
      FBalancing.CriticalDeorbitAltitudeKm := JsonFloat(Sec, 'critical_deorbit_altitude_km', FBalancing.CriticalDeorbitAltitudeKm);
      FBalancing.InitialCrewCount          := JsonInt(Sec, 'initial_crew_count', FBalancing.InitialCrewCount);
      FBalancing.MaxCrewCount              := JsonInt(Sec, 'max_crew_count', FBalancing.MaxCrewCount);
      FBalancing.MaxPerformanceScore       := JsonInt(Sec, 'max_performance_score', FBalancing.MaxPerformanceScore);
      FBalancing.InitialPerformanceScore   := JsonInt(Sec, 'initial_performance_score', FBalancing.InitialPerformanceScore);
    end;

    Sec := JsonObj(Root, 'orbital_gnc');
    if Sec <> nil then
    begin
      FBalancing.OrbitDurationMin           := JsonFloat(Sec, 'orbit_duration_min', FBalancing.OrbitDurationMin);
      FBalancing.SunlitDurationMin          := JsonFloat(Sec, 'sunlit_duration_min', FBalancing.SunlitDurationMin);
      FBalancing.EclipseDurationMin         := JsonFloat(Sec, 'eclipse_duration_min', FBalancing.EclipseDurationMin);
      FBalancing.NominalAltitudeKm          := JsonFloat(Sec, 'nominal_altitude_km', FBalancing.NominalAltitudeKm);
      FBalancing.SafeMinAltitudeKm          := JsonFloat(Sec, 'safe_min_altitude_km', FBalancing.SafeMinAltitudeKm);
      FBalancing.CriticalAltitudeKm         := JsonFloat(Sec, 'critical_altitude_km', FBalancing.CriticalAltitudeKm);
      FBalancing.NominalVelocityKms         := JsonFloat(Sec, 'nominal_velocity_kms', FBalancing.NominalVelocityKms);
      FBalancing.DecayRate420Km             := JsonFloat(Sec, 'decay_rate_420km_m_day_per_ratio', FBalancing.DecayRate420Km);
      FBalancing.DecayRate380Km             := JsonFloat(Sec, 'decay_rate_380km_m_day_per_ratio', FBalancing.DecayRate380Km);
      FBalancing.DecayRate320Km             := JsonFloat(Sec, 'decay_rate_320km_m_day_per_ratio', FBalancing.DecayRate320Km);
      FBalancing.ReboostHydrazinePerTonKm   := JsonFloat(Sec, 'reboost_hydrazine_kg_per_ton_km', FBalancing.ReboostHydrazinePerTonKm);
      FBalancing.DebrisAvoidHydrazinePerTon := JsonFloat(Sec, 'debris_avoidance_hydrazine_kg_per_ton', FBalancing.DebrisAvoidHydrazinePerTon);
      FBalancing.DebrisAvoidAltBonusMinKm   := JsonFloat(Sec, 'debris_avoidance_alt_bonus_min_km', FBalancing.DebrisAvoidAltBonusMinKm);
      FBalancing.DebrisAvoidAltBonusMaxKm   := JsonFloat(Sec, 'debris_avoidance_alt_bonus_max_km', FBalancing.DebrisAvoidAltBonusMaxKm);
    end;

    Sec := JsonObj(Root, 'power_eps');
    if Sec <> nil then
    begin
      FBalancing.BatteryChargeEfficiency         := JsonFloat(Sec, 'battery_charge_efficiency', FBalancing.BatteryChargeEfficiency);
      FBalancing.BatteryDegradationSocThreshold  := JsonFloat(Sec, 'battery_degradation_soc_threshold', FBalancing.BatteryDegradationSocThreshold);
      FBalancing.BatteryOverheatThresholdC       := JsonFloat(Sec, 'battery_overheat_threshold_c', FBalancing.BatteryOverheatThresholdC);
      FBalancing.SolarFoldedPowerMultiplier      := JsonFloat(Sec, 'solar_folded_power_multiplier', FBalancing.SolarFoldedPowerMultiplier);
      FBalancing.SolarEfficiencyWarningThreshold := JsonFloat(Sec, 'solar_efficiency_warning_threshold', FBalancing.SolarEfficiencyWarningThreshold);
    end;

    Sec := JsonObj(Root, 'thermal_atcs');
    if Sec <> nil then
    begin
      FBalancing.ElectricToHeatRatio  := JsonFloat(Sec, 'electric_to_heat_ratio', FBalancing.ElectricToHeatRatio);
      FBalancing.CabinAirHeatCapacity := JsonFloat(Sec, 'cabin_air_heat_capacity_kwh_per_c_100m3', FBalancing.CabinAirHeatCapacity);
      FBalancing.CabinTempNominalMinC := JsonFloat(Sec, 'cabin_temp_nominal_min_c', FBalancing.CabinTempNominalMinC);
      FBalancing.CabinTempNominalMaxC := JsonFloat(Sec, 'cabin_temp_nominal_max_c', FBalancing.CabinTempNominalMaxC);
      FBalancing.CabinTempInitialC    := JsonFloat(Sec, 'cabin_temp_initial_c', FBalancing.CabinTempInitialC);
      FBalancing.CoolantTempMaxC      := JsonFloat(Sec, 'coolant_temp_max_c', FBalancing.CoolantTempMaxC);
      FBalancing.PumpThrottleMin      := JsonFloat(Sec, 'pump_throttle_min', FBalancing.PumpThrottleMin);
      FBalancing.PumpThrottleMax      := JsonFloat(Sec, 'pump_throttle_max', FBalancing.PumpThrottleMax);
    end;

    Sec := JsonObj(Root, 'life_support_eclss');
    if Sec <> nil then
    begin
      FBalancing.PressureNominalMinKpa         := JsonFloat(Sec, 'pressure_nominal_min_kpa', FBalancing.PressureNominalMinKpa);
      FBalancing.PressureNominalMaxKpa         := JsonFloat(Sec, 'pressure_nominal_max_kpa', FBalancing.PressureNominalMaxKpa);
      FBalancing.PressureInitialKpa            := JsonFloat(Sec, 'pressure_initial_kpa', FBalancing.PressureInitialKpa);
      FBalancing.O2PartialNominalMinKpa        := JsonFloat(Sec, 'o2_partial_nominal_min_kpa', FBalancing.O2PartialNominalMinKpa);
      FBalancing.O2PartialNominalMaxKpa        := JsonFloat(Sec, 'o2_partial_nominal_max_kpa', FBalancing.O2PartialNominalMaxKpa);
      FBalancing.O2PartialInitialKpa           := JsonFloat(Sec, 'o2_partial_initial_kpa', FBalancing.O2PartialInitialKpa);
      FBalancing.CO2WarningPpm                 := JsonFloat(Sec, 'co2_warning_ppm', FBalancing.CO2WarningPpm);
      FBalancing.CO2PenaltyPpm                 := JsonFloat(Sec, 'co2_penalty_ppm', FBalancing.CO2PenaltyPpm);
      FBalancing.CO2FatalPpm                   := JsonFloat(Sec, 'co2_fatal_ppm', FBalancing.CO2FatalPpm);
      FBalancing.CO2InitialPpm                 := JsonFloat(Sec, 'co2_initial_ppm', FBalancing.CO2InitialPpm);
      FBalancing.WaterElectrolysisLPerKgO2     := JsonFloat(Sec, 'water_electrolysis_l_per_kg_o2', FBalancing.WaterElectrolysisLPerKgO2);
      FBalancing.HabCO2ScrubRateKgDay          := JsonFloat(Sec, 'hab_co2_scrub_rate_kg_day', FBalancing.HabCO2ScrubRateKgDay);
      FBalancing.HabWaterRecycleEfficiency     := JsonFloat(Sec, 'hab_water_recycle_efficiency', FBalancing.HabWaterRecycleEfficiency);
      FBalancing.CryoStandbyO2BoiloffKgDay     := JsonFloat(Sec, 'cryo_standby_o2_boiloff_kg_day', FBalancing.CryoStandbyO2BoiloffKgDay);
      FBalancing.HypoxiaWarningPressureKpa     := JsonFloat(Sec, 'hypoxia_warning_pressure_kpa', FBalancing.HypoxiaWarningPressureKpa);
      FBalancing.HypoxiaStaminaDrainPctHr      := JsonFloat(Sec, 'hypoxia_stamina_drain_pct_hr', FBalancing.HypoxiaStaminaDrainPctHr);
      FBalancing.SuitRequiredPressureKpa       := JsonFloat(Sec, 'suit_required_pressure_kpa', FBalancing.SuitRequiredPressureKpa);
      FBalancing.SuitWorkSpeedPenalty          := JsonFloat(Sec, 'suit_work_speed_penalty', FBalancing.SuitWorkSpeedPenalty);
      FBalancing.FatalDecompressionPressureKpa := JsonFloat(Sec, 'fatal_decompression_pressure_kpa', FBalancing.FatalDecompressionPressureKpa);
      FBalancing.FatalDecompressionGraceSec    := JsonFloat(Sec, 'fatal_decompression_grace_sec', FBalancing.FatalDecompressionGraceSec);
    end;

    Sec := JsonObj(Root, 'crew');
    if Sec <> nil then
    begin
      FBalancing.O2ConsumeRestKgDay            := JsonFloat(Sec, 'o2_consume_rest_kg_day', FBalancing.O2ConsumeRestKgDay);
      FBalancing.O2ConsumeWorkKgDay            := JsonFloat(Sec, 'o2_consume_work_kg_day', FBalancing.O2ConsumeWorkKgDay);
      FBalancing.CO2ProduceRestKgDay           := JsonFloat(Sec, 'co2_produce_rest_kg_day', FBalancing.CO2ProduceRestKgDay);
      FBalancing.CO2ProduceWorkKgDay           := JsonFloat(Sec, 'co2_produce_work_kg_day', FBalancing.CO2ProduceWorkKgDay);
      FBalancing.WaterConsumeRestLDay          := JsonFloat(Sec, 'water_consume_rest_l_day', FBalancing.WaterConsumeRestLDay);
      FBalancing.WaterConsumeWorkLDay          := JsonFloat(Sec, 'water_consume_work_l_day', FBalancing.WaterConsumeWorkLDay);
      FBalancing.MetabolicHeatRestKwt          := JsonFloat(Sec, 'metabolic_heat_rest_kwt', FBalancing.MetabolicHeatRestKwt);
      FBalancing.MetabolicHeatWorkKwt          := JsonFloat(Sec, 'metabolic_heat_work_kwt', FBalancing.MetabolicHeatWorkKwt);
      FBalancing.StaminaRecoveryHabPctHr       := JsonFloat(Sec, 'stamina_recovery_hab_pct_hr', FBalancing.StaminaRecoveryHabPctHr);
      FBalancing.StaminaDrainIdlePctHr         := JsonFloat(Sec, 'stamina_drain_idle_pct_hr', FBalancing.StaminaDrainIdlePctHr);
      FBalancing.StaminaDrainInternalWorkPctHr := JsonFloat(Sec, 'stamina_drain_internal_work_pct_hr', FBalancing.StaminaDrainInternalWorkPctHr);
      FBalancing.StaminaDrainEVAWorkPctHr      := JsonFloat(Sec, 'stamina_drain_eva_work_pct_hr', FBalancing.StaminaDrainEVAWorkPctHr);
      FBalancing.StaminaFatigueThreshold       := JsonFloat(Sec, 'stamina_fatigue_threshold', FBalancing.StaminaFatigueThreshold);
      FBalancing.FatigueWorkSpeedMultiplier    := JsonFloat(Sec, 'fatigue_work_speed_multiplier', FBalancing.FatigueWorkSpeedMultiplier);
      FBalancing.RepairRateInternalPctHr       := JsonFloat(Sec, 'repair_rate_internal_pct_hr', FBalancing.RepairRateInternalPctHr);
      FBalancing.RepairRateEVAPctHr            := JsonFloat(Sec, 'repair_rate_eva_pct_hr', FBalancing.RepairRateEVAPctHr);
      FBalancing.RepairSparePartsKgPerPct      := JsonFloat(Sec, 'repair_spare_parts_kg_per_pct', FBalancing.RepairSparePartsKgPerPct);
    end;

    Sec := JsonObj(Root, 'degradation_daily');
    if Sec <> nil then
    begin
      FBalancing.SolarDegradNormalPct        := JsonFloat(Sec, 'solar_cell_normal_pct', FBalancing.SolarDegradNormalPct);
      FBalancing.SolarDegradStormUnfoldedPct := JsonFloat(Sec, 'solar_cell_storm_unfolded_pct', FBalancing.SolarDegradStormUnfoldedPct);
      FBalancing.SolarDegradStormFoldedPct   := JsonFloat(Sec, 'solar_cell_storm_folded_pct', FBalancing.SolarDegradStormFoldedPct);
      FBalancing.ATCSECLSSDegradFullLoadPct  := JsonFloat(Sec, 'atcs_eclss_full_load_pct', FBalancing.ATCSECLSSDegradFullLoadPct);
      FBalancing.HullSealsDegradPct          := JsonFloat(Sec, 'hull_and_seals_pct', FBalancing.HullSealsDegradPct);
    end;

    Sec := JsonObj(Root, 'cargo_logistics');
    if Sec <> nil then
    begin
      FBalancing.CargoResupplyIntervalDays  := JsonInt(Sec, 'resupply_interval_days', FBalancing.CargoResupplyIntervalDays);
      FBalancing.CargoStandardCapacityKg    := JsonFloat(Sec, 'standard_capacity_kg', FBalancing.CargoStandardCapacityKg);
      FBalancing.CargoEmergencyCapacityKg   := JsonFloat(Sec, 'emergency_capacity_kg', FBalancing.CargoEmergencyCapacityKg);
      FBalancing.CargoEmergencyDelayDays    := JsonInt(Sec, 'emergency_delay_days', FBalancing.CargoEmergencyDelayDays);
      FBalancing.CargoEmergencyScorePenalty := JsonInt(Sec, 'emergency_score_penalty', FBalancing.CargoEmergencyScorePenalty);

      Sub := JsonObj(Sec, 'default_manifest');
      if Sub <> nil then
      begin
        FBalancing.DefaultCargoManifest.O2Kg         := JsonFloat(Sub, 'o2_kg', FBalancing.DefaultCargoManifest.O2Kg);
        FBalancing.DefaultCargoManifest.WaterL       := JsonFloat(Sub, 'water_l', FBalancing.DefaultCargoManifest.WaterL);
        FBalancing.DefaultCargoManifest.HydrazineKg  := JsonFloat(Sub, 'hydrazine_kg', FBalancing.DefaultCargoManifest.HydrazineKg);
        FBalancing.DefaultCargoManifest.SparePartsKg := JsonFloat(Sub, 'spare_parts_kg', FBalancing.DefaultCargoManifest.SparePartsKg);
      end;
    end;

    Result := True;
  finally
    Raw.Free;
  end;
end;

function TConfigLoader.LoadModuleCatalog(const AFilePath: string): Boolean;
var
  Path, ModCode: string;
  Raw: TJSONData;
  Root, ModObj, CapObj, SpecObj: TJSONObject;
  ModArr: TJSONArray;
  I: Integer;
  MT: TModuleType;
begin
  InitDefaultModuleCatalog;
  if AFilePath <> '' then
    Path := AFilePath
  else
    Path := ResolvePath(FAppSettings.ConfigDir + FILE_MODULES_JSON);

  Raw := LoadJsonFile(Path);
  if (Raw = nil) or (Raw.JSONType <> jtObject) then
  begin
    Raw.Free;
    Exit(False);
  end;

  try
    Root := TJSONObject(Raw);
    ModArr := JsonArr(Root, 'modules');
    if ModArr = nil then
      Exit(False);

    for I := 0 to ModArr.Count - 1 do
    begin
      if ModArr.Items[I].JSONType <> jtObject then
        Continue;

      ModObj := TJSONObject(ModArr.Items[I]);
      ModCode := JsonStr(ModObj, 'id', '');
      if ModCode = '' then
        Continue;

      MT := CodeToModuleType(ModCode);
      with FModuleCatalog[MT] do
      begin
        ModuleType          := MT;
        Code                := ModCode;
        DisplayName         := JsonStr(ModObj, 'name', DisplayName);
        Category            := JsonStr(ModObj, 'category', Category);
        IsStarter           := JsonBool(ModObj, 'is_starter', IsStarter);
        Pressurized         := JsonBool(ModObj, 'pressurized', Pressurized);
        EVARepairOnly       := JsonBool(ModObj, 'eva_repair_only', EVARepairOnly);
        DryMassTon          := JsonFloat(ModObj, 'dry_mass_ton', DryMassTon);
        CabinVolumeM3       := JsonFloat(ModObj, 'cabin_volume_m3', CabinVolumeM3);
        PowerStandbyKw      := JsonFloat(ModObj, 'power_standby_kw', PowerStandbyKw);
        PowerActiveKw       := JsonFloat(ModObj, 'power_active_kw', PowerActiveKw);
        SolarGenMaxKw       := JsonFloat(ModObj, 'solar_gen_max_kw', SolarGenMaxKw);
        BatteryCapacityKwh  := JsonFloat(ModObj, 'battery_capacity_kwh', BatteryCapacityKwh);
        HeatStandbyKwt      := JsonFloat(ModObj, 'heat_standby_kwt', HeatStandbyKwt);
        HeatActiveKwt       := JsonFloat(ModObj, 'heat_active_kwt', HeatActiveKwt);
        RadiatorSunlitKwt   := JsonFloat(ModObj, 'radiator_sunlit_kwt', RadiatorSunlitKwt);
        RadiatorEclipseKwt  := JsonFloat(ModObj, 'radiator_eclipse_kwt', RadiatorEclipseKwt);
        DragAreaNormalM2    := JsonFloat(ModObj, 'drag_area_normal_m2', DragAreaNormalM2);
        DragAreaFoldedM2    := JsonFloat(ModObj, 'drag_area_folded_m2', DragAreaFoldedM2);

        CapObj := JsonObj(ModObj, 'capacities');
        if CapObj <> nil then
        begin
          CapO2Kg         := JsonFloat(CapObj, 'o2_kg', CapO2Kg);
          CapWaterL       := JsonFloat(CapObj, 'water_l', CapWaterL);
          CapHydrazineKg  := JsonFloat(CapObj, 'hydrazine_kg', CapHydrazineKg);
          CapSparePartsKg := JsonFloat(CapObj, 'spare_parts_kg', CapSparePartsKg);
          MaxCrewSlots    := JsonInt(CapObj, 'max_crew_slots', MaxCrewSlots);
        end;

        SpecObj := JsonObj(ModObj, 'special_properties');
        if SpecObj <> nil then
        begin
          HasRadiationShelter := JsonBool(SpecObj, 'has_radiation_shelter', HasRadiationShelter);
          HasMainThrusters    := JsonBool(SpecObj, 'has_main_thrusters', HasMainThrusters);
          HasEVAAirlock       := JsonBool(SpecObj, 'has_eva_airlock', HasEVAAirlock);
          CanFold             := JsonBool(SpecObj, 'can_fold', CanFold);
          AdjustablePumpSpeed := JsonBool(SpecObj, 'adjustable_pump_speed', AdjustablePumpSpeed);
          ModuleDockingPorts  := JsonInt(SpecObj, 'module_docking_ports', ModuleDockingPorts);
          CargoDockingPorts   := JsonInt(SpecObj, 'cargo_docking_ports', CargoDockingPorts);
        end;
      end;
    end;

    Result := True;
  finally
    Raw.Free;
  end;
end;

function TConfigLoader.LoadEventsConfig(const AFilePath: string): Boolean;
var
  Path, ItemId: string;
  Raw: TJSONData;
  Root, DirObj, EvtObj, ScenObj, MultObj: TJSONObject;
  Arr: TJSONArray;
  I: Integer;
  ET: TEventType;
  SC: TOrbitScenarioType;
begin
  InitDefaultEventConfig;
  if AFilePath <> '' then
    Path := AFilePath
  else
    Path := ResolvePath(FAppSettings.ConfigDir + FILE_EVENTS_JSON);

  Raw := LoadJsonFile(Path);
  if (Raw = nil) or (Raw.JSONType <> jtObject) then
  begin
    Raw.Free;
    Exit(False);
  end;

  try
    Root := TJSONObject(Raw);

    // Director global rules
    DirObj := JsonObj(Root, 'director');
    if DirObj <> nil then
    begin
      FEventConfig.GracePeriodDays         := JsonInt(DirObj, 'grace_period_days', FEventConfig.GracePeriodDays);
      FEventConfig.MaxConcurrentEvents     := JsonInt(DirObj, 'max_concurrent_events', FEventConfig.MaxConcurrentEvents);
      FEventConfig.GlobalCooldownHours     := JsonFloat(DirObj, 'global_cooldown_hours', FEventConfig.GlobalCooldownHours);
      FEventConfig.EvaluationIntervalHours := JsonFloat(DirObj, 'evaluation_interval_hours', FEventConfig.EvaluationIntervalHours);
      FEventConfig.WeeklyEscalationRelPct  := JsonFloat(DirObj, 'weekly_escalation_rel_pct', FEventConfig.WeeklyEscalationRelPct);
      FEventConfig.DroughtThresholdDays    := JsonInt(DirObj, 'drought_protection_days_threshold', FEventConfig.DroughtThresholdDays);
      FEventConfig.DroughtBonusPctPerDay   := JsonFloat(DirObj, 'drought_protection_bonus_pct_per_day', FEventConfig.DroughtBonusPctPerDay);
    end;

    // Event base probabilities & cooldowns
    Arr := JsonArr(Root, 'events');
    if Arr <> nil then
    begin
      for I := 0 to Arr.Count - 1 do
      begin
        if Arr.Items[I].JSONType <> jtObject then Continue;
        EvtObj := TJSONObject(Arr.Items[I]);
        ItemId := JsonStr(EvtObj, 'id', '');
        if ItemId = '' then Continue;

        ET := CodeToEventType(ItemId);
        if ET = etCargoDelay then
          FEventConfig.BaseDailyProb[ET] := JsonFloat(EvtObj, 'schedule_trigger_probability', FEventConfig.BaseDailyProb[ET])
        else
          FEventConfig.BaseDailyProb[ET] := JsonFloat(EvtObj, 'base_daily_probability', FEventConfig.BaseDailyProb[ET]);

        FEventConfig.CooldownDays[ET] := JsonFloat(EvtObj, 'cooldown_days', FEventConfig.CooldownDays[ET]);
      end;
    end;

    // Orbit scenario probability modifiers
    Arr := JsonArr(Root, 'orbit_scenarios');
    if Arr <> nil then
    begin
      for I := 0 to Arr.Count - 1 do
      begin
        if Arr.Items[I].JSONType <> jtObject then Continue;
        ScenObj := TJSONObject(Arr.Items[I]);
        ItemId := JsonStr(ScenObj, 'id', '');
        if ItemId = '' then Continue;

        SC := CodeToScenarioType(ItemId);
        with FEventConfig.Scenarios[SC] do
        begin
          ScenarioType        := SC;
          Code                := ItemId;
          DisplayName         := JsonStr(ScenObj, 'name', DisplayName);
          InitialAltitudeKm   := JsonFloat(ScenObj, 'initial_altitude_km', InitialAltitudeKm);
          GlobalCooldownHours := JsonFloat(ScenObj, 'global_cooldown_hours', GlobalCooldownHours);
          MaxConcurrentEvents := JsonInt(ScenObj, 'max_concurrent_events', MaxConcurrentEvents);

          MultObj := JsonObj(ScenObj, 'multipliers');
          if MultObj <> nil then
            for ET := Low(TEventType) to High(TEventType) do
              EventMultipliers[ET] := JsonFloat(MultObj, EventTypeToCode(ET), 1.0);
        end;
      end;
    end;

    Result := True;
  finally
    Raw.Free;
  end;
end;

end.

