unit uConfigLoader;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  Math,
  IniFiles,
  fpjson,
  jsonparser,
  uConstants,
  uTypes;

type
  { TConfigLoader
    Centralized configuration manager for HELIOS-IV.
    Loads INI preferences and JSON balancing/catalog/event data using
    locale-invariant parsing, salted SHA-256 integrity verification,
    and strict anti-tamper hard clamping with complete built-in fallbacks. }
  TConfigLoader = class
  private
    FBaseDir: string;
    FAppSettings: TAppSettings;
    FBalancing: TBalancingConfig;
    FModuleCatalog: TModuleCatalogArray;
    FEventConfig: TEventDirectorConfig;
    FIntegrityState: TIntegrityState;
    FInvariantFS: TFormatSettings;
    FLastError: string;

    procedure InitDefaultAppSettings;
    procedure InitDefaultBalancing;
    procedure InitDefaultModuleCatalog;
    procedure InitDefaultEventConfig;

    procedure SanitizeAppSettings;
    procedure SanitizeBalancing;
    procedure SanitizeModuleCatalog;
    procedure SanitizeEventConfig;

    function ReadIniFloat(AIni: TIniFile; const ASection, AKey: string; ADefault: Double): Double;
    procedure WriteIniFloat(AIni: TIniFile; const ASection, AKey: string; AValue: Double);
    function LoadJsonFile(const AFilePath: string): TJSONData;
    function VerifyJsonIntegrity(ARoot: TJSONObject; const AExpectedConfigId: string): Boolean;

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

    // Computes canonical salted SHA-256 hex digest for a JSON config object.
    class function ComputeConfigIntegrityHash(ARoot: TJSONObject): string;

    property BaseDir: string read FBaseDir;
    property LastError: string read FLastError;
    property IntegrityState: TIntegrityState read FIntegrityState;
    property AppSettings: TAppSettings read FAppSettings write FAppSettings;
    property Balancing: TBalancingConfig read FBalancing;
    property ModuleCatalog: TModuleCatalogArray read FModuleCatalog;
    property EventConfig: TEventDirectorConfig read FEventConfig;
  end;

implementation

const
  MAX_CONFIG_FILE_BYTES = 1024 * 1024; // 1 MB safety cap against malformed/DoS files

  SHA256_K: array[0..63] of LongWord = (
    $428A2F98, $71374491, $B5C0FBCF, $E9B5DBA5, $3956C25B, $59F111F1, $923F82A4, $AB1C5ED5,
    $D807AA98, $12835B01, $243185BE, $550C7DC3, $72BE5D74, $80DEB1FE, $9BDC06A7, $C19BF174,
    $E49B69C1, $EFBE4786, $0FC19DC6, $240CA1CC, $2DE92C6F, $4A7484AA, $5CB0A9DC, $76F988DA,
    $983E5152, $A831C66D, $B00327C8, $BF597FC7, $C6E00BF3, $D5A79147, $06CA6351, $14292967,
    $27B70A85, $2E1B2138, $4D2C6DFC, $53380D13, $650A7354, $766A0ABB, $81C2C92E, $92722C85,
    $A2BFE8A1, $A81A664B, $C24B8B70, $C76C51A3, $D192E819, $D6990624, $F40E3585, $106AA070,
    $19A4C116, $1E376C08, $2748774C, $34B0BCB5, $391C0CB3, $4ED8AA4A, $5B9CCA4F, $682E6FF3,
    $748F82EE, $78A5636F, $84C87814, $8CC70208, $90BEFFFA, $A4506CEB, $BEF9A3F7, $C67178F2
  );

function Ror32(AX: LongWord; AN: Byte): LongWord; inline;
begin
  Result := (AX shr AN) or (AX shl (32 - AN));
end;

function ComputeSHA256Hex(const AData: RawByteString): string;
var
  H: array[0..7] of LongWord;
  W: array[0..63] of LongWord;
  Buf: TBytes;
  OrigLen, PaddedLen, BitLen: QWord;
  I, Offset: SizeInt;
  A, B, C, D, E, F, G, HVal: LongWord;
  S0, S1, Ch, Maj, T1, T2: LongWord;
begin
  H[0] := $6A09E667; H[1] := $BB67AE85; H[2] := $3C6EF372; H[3] := $A54FF53A;
  H[4] := $510E527F; H[5] := $9B05688C; H[6] := $1F83D9AB; H[7] := $5BE0CD19;

  OrigLen := QWord(Length(AData));
  PaddedLen := ((OrigLen + 9 + 63) div 64) * 64;
  SetLength(Buf, PaddedLen);
  FillChar(Buf[0], PaddedLen, 0);
  if OrigLen > 0 then
    Move(AData[1], Buf[0], OrigLen);
  Buf[OrigLen] := $80;

  BitLen := OrigLen * 8;
  for I := 0 to 7 do
    Buf[PaddedLen - 1 - I] := Byte((BitLen shr (I * 8)) and $FF);

  Offset := 0;
  while Offset < SizeInt(PaddedLen) do
  begin
    for I := 0 to 15 do
      W[I] := (LongWord(Buf[Offset + I * 4]) shl 24) or
              (LongWord(Buf[Offset + I * 4 + 1]) shl 16) or
              (LongWord(Buf[Offset + I * 4 + 2]) shl 8) or
              LongWord(Buf[Offset + I * 4 + 3]);

    for I := 16 to 63 do
    begin
      S0 := Ror32(W[I - 15], 7) xor Ror32(W[I - 15], 18) xor (W[I - 15] shr 3);
      S1 := Ror32(W[I - 2], 17) xor Ror32(W[I - 2], 19) xor (W[I - 2] shr 10);
      W[I] := W[I - 16] + S0 + W[I - 7] + S1;
    end;

    A := H[0]; B := H[1]; C := H[2]; D := H[3];
    E := H[4]; F := H[5]; G := H[6]; HVal := H[7];

    for I := 0 to 63 do
    begin
      S1 := Ror32(E, 6) xor Ror32(E, 11) xor Ror32(E, 25);
      Ch := (E and F) xor ((not E) and G);
      T1 := HVal + S1 + Ch + SHA256_K[I] + W[I];
      S0 := Ror32(A, 2) xor Ror32(A, 13) xor Ror32(A, 22);
      Maj := (A and B) xor (A and C) xor (B and C);
      T2 := S0 + Maj;

      HVal := G; G := F; F := E; E := D + T1;
      D := C; C := B; B := A; A := T1 + T2;
    end;

    Inc(H[0], A); Inc(H[1], B); Inc(H[2], C); Inc(H[3], D);
    Inc(H[4], E); Inc(H[5], F); Inc(H[6], G); Inc(H[7], HVal);
    Inc(Offset, 64);
  end;

  Result := LowerCase(
    IntToHex(H[0], 8) + IntToHex(H[1], 8) + IntToHex(H[2], 8) + IntToHex(H[3], 8) +
    IntToHex(H[4], 8) + IntToHex(H[5], 8) + IntToHex(H[6], 8) + IntToHex(H[7], 8)
  );
end;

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
  FIntegrityState := isOfficial;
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

class function TConfigLoader.ComputeConfigIntegrityHash(ARoot: TJSONObject): string;
var
  CloneObj: TJSONObject;
  Canonical: RawByteString;
begin
  if ARoot = nil then
    Exit('');

  CloneObj := TJSONObject(ARoot.Clone);
  try
    // Exclude _meta block so the hash covers only functional config payload
    CloneObj.Delete('_meta');
    Canonical := RawByteString(INTEGRITY_SALT_TOKEN + '|' + CloneObj.AsJSON);
    Result := ComputeSHA256Hex(Canonical);
  finally
    CloneObj.Free;
  end;
end;

function TConfigLoader.VerifyJsonIntegrity(
  ARoot: TJSONObject;
  const AExpectedConfigId: string
): Boolean;
var
  MetaObj: TJSONObject;
  CfgId, StoredHash, CalcHash: string;
  SchemaVer: Integer;
begin
  Result := False;
  MetaObj := JsonObj(ARoot, '_meta');
  if MetaObj = nil then
  begin
    FIntegrityState := isModdedConfig;
    Exit(False);
  end;

  CfgId := JsonStr(MetaObj, 'config_id', '');
  SchemaVer := JsonInt(MetaObj, 'schema_version', 0);
  StoredHash := LowerCase(Trim(JsonStr(MetaObj, 'integrity_hash', '')));

  if (CfgId <> AExpectedConfigId) or (SchemaVer < CONFIG_SCHEMA_VERSION) or (StoredHash = '') then
  begin
    FIntegrityState := isModdedConfig;
    Exit(False);
  end;

  // Allow unsealed placeholder only during development builds; seal at release
  if StoredHash = 'compute_at_release_build' then
    Exit(True);

  CalcHash := ComputeConfigIntegrityHash(ARoot);
  if StoredHash <> CalcHash then
  begin
    FIntegrityState := isModdedConfig;
    Exit(False);
  end;

  Result := True;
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
  FBalancing.MaxPerformanceScore := DEF_MAX_SCORE;
  FBalancing.InitialPerformanceScore := DEF_INIT_SCORE;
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
  FBalancing.BatteryChargeEfficiency := DEF_BATT_CHARGE_EFF;
  FBalancing.BatteryDegradationSocThreshold := DEF_BATTERY_LOW_SOC_PCT;
  FBalancing.BatteryOverheatThresholdC := DEF_BATTERY_OVERHEAT_C;
  FBalancing.BatteryOverheatDeratingMultiplier := DEF_BATTERY_OVERHEAT_DERATE;
  FBalancing.SolarFoldedPowerMultiplier := DEF_SOLAR_FOLDED_MULT;
  FBalancing.SolarEfficiencyWarningThreshold := 80.0;
  FBalancing.BlackoutFatalGraceSec := DEF_BLACKOUT_FATAL_GRACE_SEC;
  // Thermal ATCS
  FBalancing.ElectricToHeatRatio := 1.00;
  FBalancing.CabinAirHeatCapacity := DEF_HEAT_CAPACITY_100M3;
  FBalancing.CabinTempNominalMinC := DEF_CABIN_TEMP_MIN_C;
  FBalancing.CabinTempNominalMaxC := DEF_CABIN_TEMP_MAX_C;
  FBalancing.CabinTempInitialC := DEF_CABIN_TEMP_INIT_C;
  FBalancing.CabinTempFatalMinC := DEF_CABIN_TEMP_FATAL_MIN_C;
  FBalancing.CabinTempFatalMaxC := DEF_CABIN_TEMP_FATAL_MAX_C;
  FBalancing.CabinTempFatalGraceSec := DEF_CABIN_TEMP_FATAL_GRACE_SEC;
  FBalancing.CoolantTempMaxC := DEF_COOLANT_MAX_C;
  FBalancing.PumpThrottleMin := DEF_PUMP_THROTTLE_MIN;
  FBalancing.PumpThrottleMax := DEF_PUMP_THROTTLE_MAX;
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
  FBalancing.CO2FatalGraceSec := DEF_CO2_FATAL_GRACE_SEC;
  FBalancing.CO2InitialPpm := DEF_CO2_INIT_PPM;
  FBalancing.WaterElectrolysisLPerKgO2 := 1.125;
  FBalancing.HabCO2ScrubRateKgDay := DEF_HAB_CO2_SCRUB_KG_DAY;
  FBalancing.HabWaterRecycleEfficiency := 0.85;
  FBalancing.CryoStandbyO2BoiloffKgDay := 2.5;
  FBalancing.HypoxiaWarningPressureKpa := DEF_PRESSURE_HYPOXIA_KPA;
  FBalancing.HypoxiaStaminaDrainPctHr := 20.0;
  FBalancing.SuitRequiredPressureKpa := DEF_PRESSURE_SUIT_KPA;
  FBalancing.SuitWorkSpeedPenalty := 0.35;
  FBalancing.FatalDecompressionPressureKpa := DEF_PRESSURE_FATAL_KPA;
  FBalancing.FatalDecompressionGraceSec := DEF_DECOMP_FATAL_GRACE_SEC;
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
  FBalancing.StaminaDrainInternalWorkPctHr := DEF_INT_STAMINA_DRAIN_PCT_HR;
  FBalancing.StaminaDrainEVAWorkPctHr := DEF_EVA_STAMINA_DRAIN_PCT_HR;
  FBalancing.StaminaFatigueThreshold := 40.0;
  FBalancing.FatigueWorkSpeedMultiplier := 0.50;
  FBalancing.RepairRateInternalPctHr := DEF_INT_REPAIR_RATE_PCT_HR;
  FBalancing.RepairRateEVAPctHr := DEF_EVA_REPAIR_RATE_PCT_HR;
  FBalancing.RepairSparePartsKgPerPct := 0.25;
  // Research
  FBalancing.SciLabUnmannedPctDay := 10.0;
  FBalancing.SciLabMannedPctDay := 25.0;
  FBalancing.BioLabUnmannedPctDay := 8.0;
  FBalancing.BioLabMannedPctDay := 22.0;
  FBalancing.DebrisBurnPauseHours := 2.0;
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
  FBalancing.CargoRescheduleMinDays := 2;
  FBalancing.CargoRescheduleMaxDays := 4;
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
    FModuleCatalog[MT].MaxCount := 2;
    FModuleCatalog[MT].FoldedPowerMultiplier := DEF_SOLAR_FOLDED_MULT;
    FModuleCatalog[MT].FoldedRadiatorMultiplier := DEF_RADIATOR_FOLDED_MULT;
  end;

  with FModuleCatalog[mtCore] do
  begin
    DisplayName := 'Command Core Module'; Category := 'Command & Propulsion';
    IsStarter := True; MaxCount := 1; BuildSparePartsKg := 0.0;
    DryMassTon := 20.0; CabinVolumeM3 := 80.0;
    PowerStandbyKw := 1.8; PowerActiveKw := 3.5; SolarGenMaxKw := 18.0;
    BatteryCapacityKwh := 14.0; HeatStandbyKwt := 1.8; HeatActiveKwt := 3.5;
    RadiatorSunlitKwt := 7.0; RadiatorEclipseKwt := 9.0;
    DragAreaNormalM2 := 28.0; DragAreaFoldedM2 := 14.0;
    CapO2Kg := 40.0; CapWaterL := 150.0; CapHydrazineKg := 400.0;
    CapSparePartsKg := 100.0; MaxCrewSlots := 2; EmergencyShelterSlots := 6;
    HasRadiationShelter := True; HasMainThrusters := True; CanFold := True;
    ExternalRadiatorEVAOnly := True;
  end;
  with FModuleCatalog[mtNode] do
  begin
    DisplayName := 'Docking & Hub Node'; Category := 'Structural & Logistics';
    IsStarter := True; MaxCount := 2; BuildSparePartsKg := 35.0;
    DryMassTon := 12.0; CabinVolumeM3 := 45.0;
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
    DisplayName := 'Habitation & ECLSS Module'; Category := 'Life Support';
    IsStarter := True; MaxCount := 2; BuildSparePartsKg := 45.0;
    DryMassTon := 16.0; CabinVolumeM3 := 75.0;
    PowerStandbyKw := 1.5; PowerActiveKw := 3.5; BatteryCapacityKwh := 4.0;
    HeatStandbyKwt := 1.5; HeatActiveKwt := 3.5;
    RadiatorSunlitKwt := 1.5; RadiatorEclipseKwt := 1.8;
    DragAreaNormalM2 := 12.0; DragAreaFoldedM2 := 12.0;
    CapO2Kg := 45.0; CapWaterL := 250.0; CapSparePartsKg := 60.0;
    MaxCrewSlots := 4;
  end;
  with FModuleCatalog[mtSolar] do
  begin
    DisplayName := 'Solar Truss & EPS Array'; Category := 'Power Generation';
    IsStarter := False; MaxCount := 2; BuildSparePartsKg := 50.0;
    Pressurized := False; EVARepairOnly := True;
    DryMassTon := 14.5; CabinVolumeM3 := 0.0;
    PowerStandbyKw := 0.3; PowerActiveKw := 0.8; SolarGenMaxKw := 36.0;
    BatteryCapacityKwh := 40.0; HeatStandbyKwt := 0.5; HeatActiveKwt := 1.2;
    RadiatorSunlitKwt := 2.0; RadiatorEclipseKwt := 2.5;
    DragAreaNormalM2 := 65.0; DragAreaFoldedM2 := 18.0;
    CanFold := True;
  end;
  with FModuleCatalog[mtATCS] do
  begin
    DisplayName := 'Thermal Radiator Truss'; Category := 'Thermal Control';
    IsStarter := False; MaxCount := 2; BuildSparePartsKg := 45.0;
    DryMassTon := 11.0; CabinVolumeM3 := 15.0;
    PowerStandbyKw := 0.5; PowerActiveKw := 2.2; BatteryCapacityKwh := 2.0;
    HeatStandbyKwt := 0.5; HeatActiveKwt := 2.2;
    RadiatorSunlitKwt := 28.0; RadiatorEclipseKwt := 36.0;
    DragAreaNormalM2 := 35.0; DragAreaFoldedM2 := 12.0;
    CapSparePartsKg := 40.0; MaxCrewSlots := 1;
    CanFold := True; AdjustablePumpSpeed := True; ExternalRadiatorEVAOnly := True;
  end;
  with FModuleCatalog[mtSciLab] do
  begin
    DisplayName := 'Primary Science Laboratory'; Category := 'Research';
    IsStarter := False; MaxCount := 1; BuildSparePartsKg := 60.0;
    DryMassTon := 15.0; CabinVolumeM3 := 70.0;
    PowerStandbyKw := 2.5; PowerActiveKw := 9.5; BatteryCapacityKwh := 4.0;
    HeatStandbyKwt := 2.5; HeatActiveKwt := 9.5;
    RadiatorSunlitKwt := 1.5; RadiatorEclipseKwt := 1.8;
    DragAreaNormalM2 := 14.0; DragAreaFoldedM2 := 14.0;
    CapO2Kg := 10.0; CapWaterL := 40.0; CapSparePartsKg := 50.0;
    MaxCrewSlots := 2;
    ResearchRateUnmannedPctDay := 10.0; ResearchRateCrewedPctDay := 25.0;
  end;
  with FModuleCatalog[mtBioLab] do
  begin
    DisplayName := 'Biology & Hydroponics Lab'; Category := 'Research & Bio-Regeneration';
    IsStarter := False; MaxCount := 1; BuildSparePartsKg := 55.0;
    DryMassTon := 13.5; CabinVolumeM3 := 65.0;
    PowerStandbyKw := 2.0; PowerActiveKw := 6.5; BatteryCapacityKwh := 4.0;
    HeatStandbyKwt := 2.0; HeatActiveKwt := 6.5;
    RadiatorSunlitKwt := 1.5; RadiatorEclipseKwt := 1.8;
    DragAreaNormalM2 := 13.0; DragAreaFoldedM2 := 13.0;
    CapO2Kg := 15.0; CapWaterL := 120.0; CapSparePartsKg := 40.0;
    MaxCrewSlots := 2;
    ResearchRateUnmannedPctDay := 8.0; ResearchRateCrewedPctDay := 22.0;
    ActiveWaterConsumeLDay := 1.5; ActiveO2ProduceKgDay := 0.45; ActiveCO2ScrubKgDay := 0.55;
  end;
  with FModuleCatalog[mtCryo] do
  begin
    DisplayName := 'Cryogenic Storage Module'; Category := 'Logistics & Storage';
    IsStarter := False; MaxCount := 2; BuildSparePartsKg := 40.0;
    DryMassTon := 10.5; CabinVolumeM3 := 50.0;
    PowerStandbyKw := 0.5; PowerActiveKw := 3.0; BatteryCapacityKwh := 6.0;
    HeatStandbyKwt := 0.5; HeatActiveKwt := 3.0;
    RadiatorSunlitKwt := 2.0; RadiatorEclipseKwt := 2.4;
    DragAreaNormalM2 := 11.0; DragAreaFoldedM2 := 11.0;
    CapO2Kg := 180.0; CapWaterL := 800.0; CapHydrazineKg := 1500.0;
    CapSparePartsKg := 600.0; MaxCrewSlots := 1;
    StandbyO2BoiloffKgDay := 2.5;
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
  FEventConfig.MaxEscalationMultiplier := DEF_MAX_ESCALATION_MULT;
  FEventConfig.DroughtThresholdDays := 5;
  FEventConfig.DroughtBonusPctPerDay := 2.0;
  FEventConfig.DroughtMaxBonusPct := DEF_MAX_DROUGHT_BONUS_PCT;
  FEventConfig.BlockEVAImpactDuringSolarStorm := True;
  FEventConfig.SevereLeakKpaHr := 14.0;
  FEventConfig.SevereLeakO2LossKgHr := 2.8;
  FEventConfig.SevereLeakRepairHours := 4.5;
  FEventConfig.SevereLeakSparePartsKg := 10.0;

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
    FEventConfig.Scenarios[SC].GracePeriodDays := 3;
    FEventConfig.Scenarios[SC].GlobalCooldownHours := 18.0;
    FEventConfig.Scenarios[SC].MaxConcurrentEvents := 2;
    for ET := Low(TEventType) to High(TEventType) do
      FEventConfig.Scenarios[SC].EventMultipliers[ET] := 1.0;
  end;
end;

procedure TConfigLoader.SanitizeAppSettings;
begin
  FAppSettings.WindowWidth         := EnsureRange(FAppSettings.WindowWidth, 1024, 7680);
  FAppSettings.WindowHeight        := EnsureRange(FAppSettings.WindowHeight, 640, 4320);
  FAppSettings.TargetFPS           := EnsureRange(FAppSettings.TargetFPS, 20, 144);
  FAppSettings.UIRefreshIntervalMs := EnsureRange(FAppSettings.UIRefreshIntervalMs, 100, 1000);
  FAppSettings.MaxLogEntries       := EnsureRange(FAppSettings.MaxLogEntries, 50, MAX_LOG_ENTRIES);
  FAppSettings.TelemetryHistoryMinutes := EnsureRange(FAppSettings.TelemetryHistoryMinutes, 30, 180);

  case FAppSettings.DefaultTimeScale of
    TIME_SCALE_PAUSE, TIME_SCALE_1X, TIME_SCALE_5X, TIME_SCALE_20X, TIME_SCALE_60X: ;
  else
    FAppSettings.DefaultTimeScale := TIME_SCALE_1X;
  end;

  FAppSettings.MinZoom     := EnsureRange(FAppSettings.MinZoom, 0.25, 1.0);
  FAppSettings.MaxZoom     := EnsureRange(FAppSettings.MaxZoom, 1.5, 4.0);
  FAppSettings.DefaultZoom := EnsureRange(FAppSettings.DefaultZoom, FAppSettings.MinZoom, FAppSettings.MaxZoom);
  FAppSettings.ZoomStep    := EnsureRange(FAppSettings.ZoomStep, 0.05, 0.50);
  FAppSettings.PanSpeed    := EnsureRange(FAppSettings.PanSpeed, 0.25, 3.0);

  FAppSettings.MasterVolume    := EnsureRange(FAppSettings.MasterVolume, 0.0, 1.0);
  FAppSettings.AmbientVolume   := EnsureRange(FAppSettings.AmbientVolume, 0.0, 1.0);
  FAppSettings.SFXVolume       := EnsureRange(FAppSettings.SFXVolume, 0.0, 1.0);
  FAppSettings.AlarmCooldownMs := EnsureRange(FAppSettings.AlarmCooldownMs, 100, 5000);
  FAppSettings.AutoSaveIntervalSimHours := EnsureRange(FAppSettings.AutoSaveIntervalSimHours, 1, 72);
end;

procedure TConfigLoader.SanitizeBalancing;
begin
  // Mission
  FBalancing.ContractDurationDays      := EnsureRange(FBalancing.ContractDurationDays, LIMIT_CONTRACT_MIN_DAYS, LIMIT_CONTRACT_MAX_DAYS);
  FBalancing.MinSafetyIndexWin         := EnsureRange(FBalancing.MinSafetyIndexWin, LIMIT_MIN_SAFETY_WIN_PCT, LIMIT_MAX_SAFETY_WIN_PCT);
  FBalancing.TargetExperimentsWin      := EnsureRange(FBalancing.TargetExperimentsWin, LIMIT_MIN_TARGET_EXPERIMENTS, MAX_RESEARCH_PROJECTS);
  FBalancing.CriticalDeorbitAltitudeKm := EnsureRange(FBalancing.CriticalDeorbitAltitudeKm, 180.0, 320.0);
  FBalancing.InitialCrewCount          := EnsureRange(FBalancing.InitialCrewCount, 1, MAX_CREW_MEMBERS);
  FBalancing.MaxCrewCount              := EnsureRange(FBalancing.MaxCrewCount, FBalancing.InitialCrewCount, MAX_CREW_MEMBERS);
  FBalancing.MaxPerformanceScore       := EnsureRange(FBalancing.MaxPerformanceScore, 100, LIMIT_MAX_SCORE);
  FBalancing.InitialPerformanceScore   := EnsureRange(FBalancing.InitialPerformanceScore, 0, FBalancing.MaxPerformanceScore);

  // Orbital & GNC
  FBalancing.SunlitDurationMin         := EnsureRange(FBalancing.SunlitDurationMin, 20.0, 90.0);
  FBalancing.EclipseDurationMin        := EnsureRange(FBalancing.EclipseDurationMin, 10.0, 60.0);
  FBalancing.OrbitDurationMin          := FBalancing.SunlitDurationMin + FBalancing.EclipseDurationMin;
  FBalancing.NominalAltitudeKm         := EnsureRange(FBalancing.NominalAltitudeKm, 320.0, LIMIT_MAX_ALT_KM);
  FBalancing.SafeMinAltitudeKm         := EnsureRange(FBalancing.SafeMinAltitudeKm, 280.0, FBalancing.NominalAltitudeKm);
  FBalancing.CriticalAltitudeKm        := EnsureRange(FBalancing.CriticalAltitudeKm, FBalancing.CriticalDeorbitAltitudeKm + 20.0, FBalancing.SafeMinAltitudeKm);
  FBalancing.NominalVelocityKms        := EnsureRange(FBalancing.NominalVelocityKms, 6.5, 8.5);
  FBalancing.DecayRate420Km            := EnsureRange(FBalancing.DecayRate420Km, 10.0, 300.0);
  FBalancing.DecayRate380Km            := EnsureRange(FBalancing.DecayRate380Km, FBalancing.DecayRate420Km, 600.0);
  FBalancing.DecayRate320Km            := EnsureRange(FBalancing.DecayRate320Km, FBalancing.DecayRate380Km, 1500.0);
  FBalancing.ReboostHydrazinePerTonKm  := EnsureRange(FBalancing.ReboostHydrazinePerTonKm, 0.05, 2.0);
  FBalancing.DebrisAvoidHydrazinePerTon := EnsureRange(FBalancing.DebrisAvoidHydrazinePerTon, 0.10, 2.0);
  FBalancing.DebrisAvoidAltBonusMinKm  := EnsureRange(FBalancing.DebrisAvoidAltBonusMinKm, 0.0, LIMIT_MAX_AVOID_ALT_BONUS_KM);
  FBalancing.DebrisAvoidAltBonusMaxKm  := EnsureRange(FBalancing.DebrisAvoidAltBonusMaxKm, FBalancing.DebrisAvoidAltBonusMinKm, LIMIT_MAX_AVOID_ALT_BONUS_KM);

  // Power EPS
  FBalancing.BatteryChargeEfficiency           := EnsureRange(FBalancing.BatteryChargeEfficiency, 0.50, 0.99);
  FBalancing.BatteryDegradationSocThreshold    := EnsureRange(FBalancing.BatteryDegradationSocThreshold, 10.0, 50.0);
  FBalancing.BatteryOverheatThresholdC         := EnsureRange(FBalancing.BatteryOverheatThresholdC, 35.0, 65.0);
  FBalancing.BatteryOverheatDeratingMultiplier := EnsureRange(FBalancing.BatteryOverheatDeratingMultiplier, 0.25, 0.95);
  FBalancing.SolarFoldedPowerMultiplier        := EnsureRange(FBalancing.SolarFoldedPowerMultiplier, 0.05, 0.50);
  FBalancing.SolarEfficiencyWarningThreshold   := EnsureRange(FBalancing.SolarEfficiencyWarningThreshold, 50.0, 95.0);
  FBalancing.BlackoutFatalGraceSec             := EnsureRange(FBalancing.BlackoutFatalGraceSec, 300.0, 7200.0);

  // Thermal ATCS
  FBalancing.ElectricToHeatRatio    := EnsureRange(FBalancing.ElectricToHeatRatio, LIMIT_MIN_ELEC_TO_HEAT, LIMIT_MAX_ELEC_TO_HEAT);
  FBalancing.CabinAirHeatCapacity   := EnsureRange(FBalancing.CabinAirHeatCapacity, LIMIT_MIN_HEAT_CAP_100M3, LIMIT_MAX_HEAT_CAP_100M3);
  FBalancing.CabinTempNominalMinC   := EnsureRange(FBalancing.CabinTempNominalMinC, 10.0, 22.0);
  FBalancing.CabinTempNominalMaxC   := EnsureRange(FBalancing.CabinTempNominalMaxC, FBalancing.CabinTempNominalMinC + 2.0, 32.0);
  FBalancing.CabinTempInitialC      := EnsureRange(FBalancing.CabinTempInitialC, FBalancing.CabinTempNominalMinC, FBalancing.CabinTempNominalMaxC);
  FBalancing.CabinTempFatalMinC     := EnsureRange(FBalancing.CabinTempFatalMinC, -15.0, 10.0);
  FBalancing.CabinTempFatalMaxC     := EnsureRange(FBalancing.CabinTempFatalMaxC, 42.0, 75.0);
  FBalancing.CabinTempFatalGraceSec := EnsureRange(FBalancing.CabinTempFatalGraceSec, 180.0, 3600.0);
  FBalancing.CoolantTempMaxC        := EnsureRange(FBalancing.CoolantTempMaxC, 45.0, 95.0);
  FBalancing.PumpThrottleMin        := EnsureRange(FBalancing.PumpThrottleMin, 0.15, 0.50);
  FBalancing.PumpThrottleMax        := EnsureRange(FBalancing.PumpThrottleMax, FBalancing.PumpThrottleMin, 1.00);

  // Life Support ECLSS
  FBalancing.PressureNominalMinKpa         := EnsureRange(FBalancing.PressureNominalMinKpa, 90.0, 101.0);
  FBalancing.PressureNominalMaxKpa         := EnsureRange(FBalancing.PressureNominalMaxKpa, FBalancing.PressureNominalMinKpa + 2.0, 110.0);
  FBalancing.PressureInitialKpa            := EnsureRange(FBalancing.PressureInitialKpa, FBalancing.PressureNominalMinKpa, FBalancing.PressureNominalMaxKpa);
  FBalancing.O2PartialNominalMinKpa        := EnsureRange(FBalancing.O2PartialNominalMinKpa, 16.0, 21.0);
  FBalancing.O2PartialNominalMaxKpa        := EnsureRange(FBalancing.O2PartialNominalMaxKpa, FBalancing.O2PartialNominalMinKpa + 1.0, 26.0);
  FBalancing.O2PartialInitialKpa           := EnsureRange(FBalancing.O2PartialInitialKpa, FBalancing.O2PartialNominalMinKpa, FBalancing.O2PartialNominalMaxKpa);
  FBalancing.CO2WarningPpm                 := EnsureRange(FBalancing.CO2WarningPpm, 800.0, 2000.0);
  FBalancing.CO2PenaltyPpm                 := EnsureRange(FBalancing.CO2PenaltyPpm, FBalancing.CO2WarningPpm + 500.0, 4500.0);
  FBalancing.CO2FatalPpm                   := EnsureRange(FBalancing.CO2FatalPpm, FBalancing.CO2PenaltyPpm + 500.0, 8000.0);
  FBalancing.CO2FatalGraceSec              := EnsureRange(FBalancing.CO2FatalGraceSec, 180.0, 3600.0);
  FBalancing.CO2InitialPpm                 := EnsureRange(FBalancing.CO2InitialPpm, 350.0, FBalancing.CO2WarningPpm);
  FBalancing.WaterElectrolysisLPerKgO2     := EnsureRange(FBalancing.WaterElectrolysisLPerKgO2, 0.8, 2.0);
  FBalancing.HabCO2ScrubRateKgDay          := EnsureRange(FBalancing.HabCO2ScrubRateKgDay, 3.0, 15.0);
  FBalancing.HabWaterRecycleEfficiency     := EnsureRange(FBalancing.HabWaterRecycleEfficiency, 0.50, 0.95);
  FBalancing.CryoStandbyO2BoiloffKgDay     := EnsureRange(FBalancing.CryoStandbyO2BoiloffKgDay, 0.5, 10.0);
  FBalancing.HypoxiaWarningPressureKpa     := EnsureRange(FBalancing.HypoxiaWarningPressureKpa, 55.0, 85.0);
  FBalancing.HypoxiaStaminaDrainPctHr      := EnsureRange(FBalancing.HypoxiaStaminaDrainPctHr, 5.0, 50.0);
  FBalancing.SuitRequiredPressureKpa       := EnsureRange(FBalancing.SuitRequiredPressureKpa, 45.0, FBalancing.HypoxiaWarningPressureKpa);
  FBalancing.SuitWorkSpeedPenalty          := EnsureRange(FBalancing.SuitWorkSpeedPenalty, 0.10, 0.70);
  FBalancing.FatalDecompressionPressureKpa := EnsureRange(FBalancing.FatalDecompressionPressureKpa, 20.0, FBalancing.SuitRequiredPressureKpa - 5.0);
  FBalancing.FatalDecompressionGraceSec    := EnsureRange(FBalancing.FatalDecompressionGraceSec, 120.0, 1800.0);

  // Crew
  FBalancing.O2ConsumeRestKgDay            := EnsureRange(FBalancing.O2ConsumeRestKgDay, 0.50, 2.0);
  FBalancing.O2ConsumeWorkKgDay            := EnsureRange(FBalancing.O2ConsumeWorkKgDay, FBalancing.O2ConsumeRestKgDay, 3.0);
  FBalancing.CO2ProduceRestKgDay           := EnsureRange(FBalancing.CO2ProduceRestKgDay, 0.60, 2.5);
  FBalancing.CO2ProduceWorkKgDay           := EnsureRange(FBalancing.CO2ProduceWorkKgDay, FBalancing.CO2ProduceRestKgDay, 3.5);
  FBalancing.WaterConsumeRestLDay          := EnsureRange(FBalancing.WaterConsumeRestLDay, 2.0, 8.0);
  FBalancing.WaterConsumeWorkLDay          := EnsureRange(FBalancing.WaterConsumeWorkLDay, FBalancing.WaterConsumeRestLDay, 10.0);
  FBalancing.MetabolicHeatRestKwt          := EnsureRange(FBalancing.MetabolicHeatRestKwt, 0.05, 0.50);
  FBalancing.MetabolicHeatWorkKwt          := EnsureRange(FBalancing.MetabolicHeatWorkKwt, FBalancing.MetabolicHeatRestKwt, 0.80);
  FBalancing.StaminaRecoveryHabPctHr       := EnsureRange(FBalancing.StaminaRecoveryHabPctHr, 5.0, 50.0);
  FBalancing.StaminaDrainIdlePctHr         := EnsureRange(FBalancing.StaminaDrainIdlePctHr, 0.5, 10.0);
  FBalancing.StaminaDrainInternalWorkPctHr := EnsureRange(FBalancing.StaminaDrainInternalWorkPctHr, 4.0, 30.0);
  FBalancing.StaminaDrainEVAWorkPctHr      := EnsureRange(FBalancing.StaminaDrainEVAWorkPctHr, 8.0, 40.0);
  FBalancing.StaminaFatigueThreshold       := EnsureRange(FBalancing.StaminaFatigueThreshold, 20.0, 60.0);
  FBalancing.FatigueWorkSpeedMultiplier    := EnsureRange(FBalancing.FatigueWorkSpeedMultiplier, 0.25, 0.85);
  FBalancing.RepairRateInternalPctHr       := EnsureRange(FBalancing.RepairRateInternalPctHr, 2.0, 20.0);
  FBalancing.RepairRateEVAPctHr            := EnsureRange(FBalancing.RepairRateEVAPctHr, 2.0, 15.0);
  FBalancing.RepairSparePartsKgPerPct      := EnsureRange(FBalancing.RepairSparePartsKgPerPct, 0.10, 1.0);

  // Research
  FBalancing.SciLabUnmannedPctDay := EnsureRange(FBalancing.SciLabUnmannedPctDay, 2.0, 30.0);
  FBalancing.SciLabMannedPctDay   := EnsureRange(FBalancing.SciLabMannedPctDay, FBalancing.SciLabUnmannedPctDay, 50.0);
  FBalancing.BioLabUnmannedPctDay := EnsureRange(FBalancing.BioLabUnmannedPctDay, 2.0, 30.0);
  FBalancing.BioLabMannedPctDay   := EnsureRange(FBalancing.BioLabMannedPctDay, FBalancing.BioLabUnmannedPctDay, 50.0);
  FBalancing.DebrisBurnPauseHours := EnsureRange(FBalancing.DebrisBurnPauseHours, 0.5, 12.0);

  // Daily Degradation
  FBalancing.SolarDegradNormalPct        := EnsureRange(FBalancing.SolarDegradNormalPct, 0.1, 2.0);
  FBalancing.SolarDegradStormUnfoldedPct := EnsureRange(FBalancing.SolarDegradStormUnfoldedPct, FBalancing.SolarDegradNormalPct, 10.0);
  FBalancing.SolarDegradStormFoldedPct   := EnsureRange(FBalancing.SolarDegradStormFoldedPct, FBalancing.SolarDegradNormalPct, FBalancing.SolarDegradStormUnfoldedPct);
  FBalancing.ATCSECLSSDegradFullLoadPct  := EnsureRange(FBalancing.ATCSECLSSDegradFullLoadPct, 0.2, 5.0);
  FBalancing.HullSealsDegradPct          := EnsureRange(FBalancing.HullSealsDegradPct, 0.05, 2.0);

  // Cargo Logistics
  FBalancing.CargoResupplyIntervalDays  := EnsureRange(FBalancing.CargoResupplyIntervalDays, 3, 21);
  FBalancing.CargoStandardCapacityKg    := EnsureRange(FBalancing.CargoStandardCapacityKg, 400.0, 2400.0);
  FBalancing.CargoEmergencyCapacityKg   := EnsureRange(FBalancing.CargoEmergencyCapacityKg, 250.0, FBalancing.CargoStandardCapacityKg);
  FBalancing.CargoEmergencyDelayDays    := EnsureRange(FBalancing.CargoEmergencyDelayDays, 1, 5);
  FBalancing.CargoRescheduleMinDays     := EnsureRange(FBalancing.CargoRescheduleMinDays, 1, 7);
  FBalancing.CargoRescheduleMaxDays     := EnsureRange(FBalancing.CargoRescheduleMaxDays, FBalancing.CargoRescheduleMinDays, 10);
  FBalancing.CargoEmergencyScorePenalty := EnsureRange(FBalancing.CargoEmergencyScorePenalty, 0, 200);
  FBalancing.DefaultCargoManifest.O2Kg         := EnsureRange(FBalancing.DefaultCargoManifest.O2Kg, 0.0, 600.0);
  FBalancing.DefaultCargoManifest.WaterL       := EnsureRange(FBalancing.DefaultCargoManifest.WaterL, 0.0, 1000.0);
  FBalancing.DefaultCargoManifest.HydrazineKg  := EnsureRange(FBalancing.DefaultCargoManifest.HydrazineKg, 0.0, 1200.0);
  FBalancing.DefaultCargoManifest.SparePartsKg := EnsureRange(FBalancing.DefaultCargoManifest.SparePartsKg, 0.0, 800.0);
end;

procedure TConfigLoader.SanitizeModuleCatalog;
var
  MT: TModuleType;
begin
  for MT := Low(TModuleType) to High(TModuleType) do
  begin
    with FModuleCatalog[MT] do
    begin
      ModuleType := MT;
      Code := ModuleTypeToCode(MT);
      // Enforce official starter roster (prevent spawning all 8 modules on Day 1)
      IsStarter := MT in [mtCore, mtNode, mtHab];
      if MT = mtCore then
        MaxCount := 1
      else
        MaxCount := EnsureRange(MaxCount, 1, 4);

      BuildSparePartsKg := EnsureRange(BuildSparePartsKg, 0.0, 200.0);
      DryMassTon        := EnsureRange(DryMassTon, LIMIT_MIN_DRY_MASS_TON, LIMIT_MAX_DRY_MASS_TON);
      if Pressurized then
        CabinVolumeM3 := EnsureRange(CabinVolumeM3, LIMIT_MIN_CABIN_VOL_M3, LIMIT_MAX_CABIN_VOL_M3)
      else
        CabinVolumeM3 := 0.0;

      PowerStandbyKw     := EnsureRange(PowerStandbyKw, 0.1, 20.0);
      PowerActiveKw      := EnsureRange(PowerActiveKw, PowerStandbyKw, 40.0);
      SolarGenMaxKw      := EnsureRange(SolarGenMaxKw, 0.0, 80.0);
      BatteryCapacityKwh := EnsureRange(BatteryCapacityKwh, 0.0, 80.0);
      HeatStandbyKwt     := EnsureRange(HeatStandbyKwt, PowerStandbyKw * 0.8, 30.0);
      HeatActiveKwt      := EnsureRange(HeatActiveKwt, PowerActiveKw * 0.8, 50.0);
      RadiatorSunlitKwt  := EnsureRange(RadiatorSunlitKwt, 0.0, 60.0);
      RadiatorEclipseKwt := EnsureRange(RadiatorEclipseKwt, RadiatorSunlitKwt, 80.0);

      DragAreaNormalM2 := EnsureRange(DragAreaNormalM2, LIMIT_MIN_DRAG_AREA_M2, 120.0);
      DragAreaFoldedM2 := EnsureRange(DragAreaFoldedM2, DragAreaNormalM2 * 0.20, DragAreaNormalM2);

      CapO2Kg         := EnsureRange(CapO2Kg, 0.0, 250.0);
      CapWaterL       := EnsureRange(CapWaterL, 0.0, 1000.0);
      CapHydrazineKg  := EnsureRange(CapHydrazineKg, 0.0, 2000.0);
      CapSparePartsKg := EnsureRange(CapSparePartsKg, 0.0, 800.0);
      MaxCrewSlots    := EnsureRange(MaxCrewSlots, 0, MAX_CREW_MEMBERS);
      if HasRadiationShelter then
        EmergencyShelterSlots := EnsureRange(EmergencyShelterSlots, MaxCrewSlots, MAX_CREW_MEMBERS)
      else
        EmergencyShelterSlots := MaxCrewSlots;

      FoldedPowerMultiplier    := EnsureRange(FoldedPowerMultiplier, 0.05, 0.50);
      FoldedRadiatorMultiplier := EnsureRange(FoldedRadiatorMultiplier, 0.10, 0.60);
      ResearchRateUnmannedPctDay := EnsureRange(ResearchRateUnmannedPctDay, 0.0, 30.0);
      ResearchRateCrewedPctDay   := EnsureRange(ResearchRateCrewedPctDay, ResearchRateUnmannedPctDay, 50.0);
      ActiveWaterConsumeLDay     := EnsureRange(ActiveWaterConsumeLDay, 0.0, 10.0);
      ActiveO2ProduceKgDay       := EnsureRange(ActiveO2ProduceKgDay, 0.0, 3.0);
      ActiveCO2ScrubKgDay        := EnsureRange(ActiveCO2ScrubKgDay, 0.0, 3.0);
      StandbyO2BoiloffKgDay      := EnsureRange(StandbyO2BoiloffKgDay, 0.0, 10.0);
    end;
  end;
end;

procedure TConfigLoader.SanitizeEventConfig;
var
  ET: TEventType;
  SC: TOrbitScenarioType;
begin
  FEventConfig.GracePeriodDays         := EnsureRange(FEventConfig.GracePeriodDays, 0, LIMIT_MAX_GRACE_PERIOD_DAYS);
  FEventConfig.MaxConcurrentEvents     := EnsureRange(FEventConfig.MaxConcurrentEvents, 1, MAX_ACTIVE_EVENTS);
  FEventConfig.GlobalCooldownHours     := EnsureRange(FEventConfig.GlobalCooldownHours, 4.0, 72.0);
  FEventConfig.EvaluationIntervalHours := EnsureRange(FEventConfig.EvaluationIntervalHours, 1.0, 24.0);
  FEventConfig.WeeklyEscalationRelPct  := EnsureRange(FEventConfig.WeeklyEscalationRelPct, 0.0, 50.0);
  FEventConfig.MaxEscalationMultiplier := EnsureRange(FEventConfig.MaxEscalationMultiplier, 1.0, 4.0);
  FEventConfig.DroughtThresholdDays    := EnsureRange(FEventConfig.DroughtThresholdDays, 2, 14);
  FEventConfig.DroughtBonusPctPerDay   := EnsureRange(FEventConfig.DroughtBonusPctPerDay, 0.0, 10.0);
  FEventConfig.DroughtMaxBonusPct      := EnsureRange(FEventConfig.DroughtMaxBonusPct, 0.0, 30.0);

  FEventConfig.SevereLeakKpaHr        := EnsureRange(FEventConfig.SevereLeakKpaHr, 6.0, 30.0);
  FEventConfig.SevereLeakO2LossKgHr   := EnsureRange(FEventConfig.SevereLeakO2LossKgHr, 1.0, 8.0);
  FEventConfig.SevereLeakRepairHours  := EnsureRange(FEventConfig.SevereLeakRepairHours, 1.5, 10.0);
  FEventConfig.SevereLeakSparePartsKg := EnsureRange(FEventConfig.SevereLeakSparePartsKg, 3.0, 25.0);

  for ET := Low(TEventType) to High(TEventType) do
  begin
    FEventConfig.BaseDailyProb[ET] := EnsureRange(FEventConfig.BaseDailyProb[ET], 0.01, 0.50);
    FEventConfig.CooldownDays[ET]  := EnsureRange(FEventConfig.CooldownDays[ET], 1.0, 14.0);
  end;

  for SC := Low(TOrbitScenarioType) to High(TOrbitScenarioType) do
  begin
    with FEventConfig.Scenarios[SC] do
    begin
      ScenarioType        := SC;
      Code                := ScenarioTypeToCode(SC);
      InitialAltitudeKm   := EnsureRange(InitialAltitudeKm, 320.0, LIMIT_MAX_ALT_KM);
      GracePeriodDays     := EnsureRange(GracePeriodDays, 0, LIMIT_MAX_GRACE_PERIOD_DAYS);
      GlobalCooldownHours := EnsureRange(GlobalCooldownHours, 4.0, 72.0);
      MaxConcurrentEvents := EnsureRange(MaxConcurrentEvents, 1, MAX_ACTIVE_EVENTS);
      for ET := Low(TEventType) to High(TEventType) do
        EventMultipliers[ET] := EnsureRange(EventMultipliers[ET], 0.25, 3.0);
    end;
  end;
end;

function TConfigLoader.ReadIniFloat(AIni: TIniFile; const ASection, AKey: string; ADefault: Double): Double;
var
  RawVal: string;
begin
  RawVal := Trim(AIni.ReadString(ASection, AKey, ''));
  if (RawVal = '') or (not TryStrToFloat(RawVal, Result, FInvariantFS)) or
     IsNan(Result) or IsInfinite(Result) then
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
    if (FS.Size <= 0) or (FS.Size > MAX_CONFIG_FILE_BYTES) then
    begin
      FLastError := 'Config file size out of safe bounds: ' + ExtractFileName(AFilePath);
      Exit;
    end;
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
  V: Double;
begin
  Result := ADefault;
  if AParent = nil then Exit;
  Node := AParent.Find(AKey);
  if (Node <> nil) and (Node.JSONType = jtNumber) then
  begin
    V := Node.AsFloat;
    if (not IsNan(V)) and (not IsInfinite(V)) then
      Result := V;
  end;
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
  FIntegrityState := isOfficial;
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

    SanitizeAppSettings;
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
  SanitizeAppSettings;
  if AFilePath <> '' then
    Path := AFilePath
  else
    Path := ResolvePath(FAppSettings.ConfigDir + FILE_APP_SETTINGS);

  ForceDirectories(ExtractFileDir(Path));
  Ini := TIniFile.Create(Path);
  try
    try
      Ini.WriteInteger('Display', 'WindowWidth', FAppSettings.WindowWidth);
      Ini.WriteInteger('Display', 'WindowHeight', FAppSettings.WindowHeight);
      Ini.WriteBool('Display', 'Maximized', FAppSettings.Maximized);
      Ini.WriteBool('Display', 'VSync', FAppSettings.VSync);
      Ini.WriteInteger('Display', 'TargetFPS', FAppSettings.TargetFPS);
      Ini.WriteInteger('Display', 'UIRefreshIntervalMs', FAppSettings.UIRefreshIntervalMs);
      Ini.WriteInteger('Display', 'MaxLogEntries', FAppSettings.MaxLogEntries);

      Ini.WriteBool('Simulation', 'ShowGrid', FAppSettings.ShowGrid);
      Ini.WriteBool('Simulation', 'ShowModuleLabels', FAppSettings.ShowModuleLabels);
      Ini.WriteInteger('Simulation', 'AutoPauseMode', Ord(FAppSettings.AutoPauseMode));
      Ini.WriteInteger('Simulation', 'DefaultOverlayMode', Ord(FAppSettings.DefaultOverlayMode));
      Ini.WriteInteger('Simulation', 'DefaultTimeScale', FAppSettings.DefaultTimeScale);
      Ini.WriteInteger('Simulation', 'TelemetryHistoryMinutes', FAppSettings.TelemetryHistoryMinutes);

      WriteIniFloat(Ini, 'Camera', 'DefaultZoom', FAppSettings.DefaultZoom);
      WriteIniFloat(Ini, 'Camera', 'MinZoom', FAppSettings.MinZoom);
      WriteIniFloat(Ini, 'Camera', 'MaxZoom', FAppSettings.MaxZoom);
      WriteIniFloat(Ini, 'Camera', 'ZoomStep', FAppSettings.ZoomStep);
      WriteIniFloat(Ini, 'Camera', 'PanSpeed', FAppSettings.PanSpeed);

      Ini.WriteBool('Audio', 'AudioEnabled', FAppSettings.AudioEnabled);
      WriteIniFloat(Ini, 'Audio', 'MasterVolume', FAppSettings.MasterVolume);
      WriteIniFloat(Ini, 'Audio', 'AmbientVolume', FAppSettings.AmbientVolume);
      WriteIniFloat(Ini, 'Audio', 'SFXVolume', FAppSettings.SFXVolume);
      Ini.WriteBool('Audio', 'EnableAlarmDucking', FAppSettings.EnableAlarmDucking);
      Ini.WriteInteger('Audio', 'AlarmCooldownMs', FAppSettings.AlarmCooldownMs);

      Ini.WriteBool('Persistence', 'AutoSaveEnabled', FAppSettings.AutoSaveEnabled);
      Ini.WriteInteger('Persistence', 'AutoSaveIntervalSimHours', FAppSettings.AutoSaveIntervalSimHours);
      Ini.WriteString('Persistence', 'DatabasePath', FAppSettings.DatabasePath);
      Ini.WriteString('Persistence', 'SchemaPath', FAppSettings.SchemaPath);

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
    VerifyJsonIntegrity(Root, 'helios4_balancing');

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
      FBalancing.BatteryChargeEfficiency           := JsonFloat(Sec, 'battery_charge_efficiency', FBalancing.BatteryChargeEfficiency);
      FBalancing.BatteryDegradationSocThreshold    := JsonFloat(Sec, 'battery_degradation_soc_threshold', FBalancing.BatteryDegradationSocThreshold);
      FBalancing.BatteryOverheatThresholdC         := JsonFloat(Sec, 'battery_overheat_threshold_c', FBalancing.BatteryOverheatThresholdC);
      FBalancing.BatteryOverheatDeratingMultiplier := JsonFloat(Sec, 'battery_overheat_derating_multiplier', FBalancing.BatteryOverheatDeratingMultiplier);
      FBalancing.SolarFoldedPowerMultiplier        := JsonFloat(Sec, 'solar_folded_power_multiplier', FBalancing.SolarFoldedPowerMultiplier);
      FBalancing.SolarEfficiencyWarningThreshold   := JsonFloat(Sec, 'solar_efficiency_warning_threshold', FBalancing.SolarEfficiencyWarningThreshold);
      FBalancing.BlackoutFatalGraceSec             := JsonFloat(Sec, 'blackout_fatal_grace_sec', FBalancing.BlackoutFatalGraceSec);
    end;

    Sec := JsonObj(Root, 'thermal_atcs');
    if Sec <> nil then
    begin
      FBalancing.ElectricToHeatRatio    := JsonFloat(Sec, 'electric_to_heat_ratio', FBalancing.ElectricToHeatRatio);
      FBalancing.CabinAirHeatCapacity   := JsonFloat(Sec, 'cabin_air_heat_capacity_kwh_per_c_100m3', FBalancing.CabinAirHeatCapacity);
      FBalancing.CabinTempNominalMinC   := JsonFloat(Sec, 'cabin_temp_nominal_min_c', FBalancing.CabinTempNominalMinC);
      FBalancing.CabinTempNominalMaxC   := JsonFloat(Sec, 'cabin_temp_nominal_max_c', FBalancing.CabinTempNominalMaxC);
      FBalancing.CabinTempInitialC      := JsonFloat(Sec, 'cabin_temp_initial_c', FBalancing.CabinTempInitialC);
      FBalancing.CabinTempFatalMinC     := JsonFloat(Sec, 'cabin_temp_fatal_min_c', FBalancing.CabinTempFatalMinC);
      FBalancing.CabinTempFatalMaxC     := JsonFloat(Sec, 'cabin_temp_fatal_max_c', FBalancing.CabinTempFatalMaxC);
      FBalancing.CabinTempFatalGraceSec := JsonFloat(Sec, 'cabin_temp_fatal_grace_sec', FBalancing.CabinTempFatalGraceSec);
      FBalancing.CoolantTempMaxC        := JsonFloat(Sec, 'coolant_temp_max_c', FBalancing.CoolantTempMaxC);
      FBalancing.PumpThrottleMin        := JsonFloat(Sec, 'pump_throttle_min', FBalancing.PumpThrottleMin);
      FBalancing.PumpThrottleMax        := JsonFloat(Sec, 'pump_throttle_max', FBalancing.PumpThrottleMax);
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
      FBalancing.CO2FatalGraceSec              := JsonFloat(Sec, 'co2_fatal_grace_sec', FBalancing.CO2FatalGraceSec);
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

    Sec := JsonObj(Root, 'research');
    if Sec <> nil then
    begin
      FBalancing.SciLabUnmannedPctDay := JsonFloat(Sec, 'scilab_unmanned_pct_day', FBalancing.SciLabUnmannedPctDay);
      FBalancing.SciLabMannedPctDay   := JsonFloat(Sec, 'scilab_manned_pct_day', FBalancing.SciLabMannedPctDay);
      FBalancing.BioLabUnmannedPctDay := JsonFloat(Sec, 'biolab_unmanned_pct_day', FBalancing.BioLabUnmannedPctDay);
      FBalancing.BioLabMannedPctDay   := JsonFloat(Sec, 'biolab_manned_pct_day', FBalancing.BioLabMannedPctDay);
      FBalancing.DebrisBurnPauseHours := JsonFloat(Sec, 'debris_burn_pause_hours', FBalancing.DebrisBurnPauseHours);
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
      FBalancing.CargoRescheduleMinDays     := JsonInt(Sec, 'reschedule_delay_min_days', FBalancing.CargoRescheduleMinDays);
      FBalancing.CargoRescheduleMaxDays     := JsonInt(Sec, 'reschedule_delay_max_days', FBalancing.CargoRescheduleMaxDays);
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

    SanitizeBalancing;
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
    VerifyJsonIntegrity(Root, 'helios4_modules_catalog');

    ModArr := JsonArr(Root, 'modules');
    if ModArr = nil then
      Exit(False);

    for I := 0 to ModArr.Count - 1 do
    begin
      if ModArr.Items[I].JSONType <> jtObject then
        Continue;

      ModObj := TJSONObject(ModArr.Items[I]);
      ModCode := JsonStr(ModObj, 'id', '');
      if not TryCodeToModuleType(ModCode, MT) then
        Continue;

      with FModuleCatalog[MT] do
      begin
        ModuleType          := MT;
        Code                := ModuleTypeToCode(MT);
        DisplayName         := JsonStr(ModObj, 'name', DisplayName);
        Category            := JsonStr(ModObj, 'category', Category);
        IsStarter           := JsonBool(ModObj, 'is_starter', IsStarter);
        MaxCount            := JsonInt(ModObj, 'max_count', MaxCount);
        BuildSparePartsKg   := JsonFloat(ModObj, 'build_spare_parts_kg', BuildSparePartsKg);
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
          HasRadiationShelter        := JsonBool(SpecObj, 'has_radiation_shelter', HasRadiationShelter);
          EmergencyShelterSlots      := JsonInt(SpecObj, 'emergency_shelter_slots', EmergencyShelterSlots);
          HasMainThrusters           := JsonBool(SpecObj, 'has_main_thrusters', HasMainThrusters);
          HasEVAAirlock              := JsonBool(SpecObj, 'has_eva_airlock', HasEVAAirlock);
          CanFold                    := JsonBool(SpecObj, 'can_fold', CanFold);
          FoldedPowerMultiplier      := JsonFloat(SpecObj, 'folded_power_multiplier', FoldedPowerMultiplier);
          FoldedRadiatorMultiplier   := JsonFloat(SpecObj, 'folded_radiator_multiplier', FoldedRadiatorMultiplier);
          ExternalRadiatorEVAOnly    := JsonBool(SpecObj, 'external_radiator_eva_only', ExternalRadiatorEVAOnly);
          AdjustablePumpSpeed        := JsonBool(SpecObj, 'adjustable_pump_speed', AdjustablePumpSpeed);
          ModuleDockingPorts         := JsonInt(SpecObj, 'module_docking_ports', ModuleDockingPorts);
          CargoDockingPorts          := JsonInt(SpecObj, 'cargo_docking_ports', CargoDockingPorts);
          ResearchRateUnmannedPctDay := JsonFloat(SpecObj, 'research_rate_unmanned_pct_day', ResearchRateUnmannedPctDay);
          ResearchRateCrewedPctDay   := JsonFloat(SpecObj, 'research_rate_crewed_pct_day', ResearchRateCrewedPctDay);
          ActiveWaterConsumeLDay     := JsonFloat(SpecObj, 'active_water_consume_l_day', ActiveWaterConsumeLDay);
          ActiveO2ProduceKgDay       := JsonFloat(SpecObj, 'active_o2_produce_kg_day', ActiveO2ProduceKgDay);
          ActiveCO2ScrubKgDay        := JsonFloat(SpecObj, 'active_co2_scrub_kg_day', ActiveCO2ScrubKgDay);
          StandbyO2BoiloffKgDay      := JsonFloat(SpecObj, 'standby_o2_boiloff_kg_day', StandbyO2BoiloffKgDay);
        end;
      end;
    end;

    SanitizeModuleCatalog;
    Result := True;
  finally
    Raw.Free;
  end;
end;

function TConfigLoader.LoadEventsConfig(const AFilePath: string): Boolean;
var
  Path, ItemId: string;
  Raw: TJSONData;
  Root, DirObj, EvtObj, EffObj, ScenObj, MultObj: TJSONObject;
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
    VerifyJsonIntegrity(Root, 'helios4_events');

    // Director global rules
    DirObj := JsonObj(Root, 'director');
    if DirObj <> nil then
    begin
      FEventConfig.GracePeriodDays                := JsonInt(DirObj, 'grace_period_days', FEventConfig.GracePeriodDays);
      FEventConfig.MaxConcurrentEvents            := JsonInt(DirObj, 'max_concurrent_events', FEventConfig.MaxConcurrentEvents);
      FEventConfig.GlobalCooldownHours            := JsonFloat(DirObj, 'global_cooldown_hours', FEventConfig.GlobalCooldownHours);
      FEventConfig.EvaluationIntervalHours        := JsonFloat(DirObj, 'evaluation_interval_hours', FEventConfig.EvaluationIntervalHours);
      FEventConfig.WeeklyEscalationRelPct         := JsonFloat(DirObj, 'weekly_escalation_rel_pct', FEventConfig.WeeklyEscalationRelPct);
      FEventConfig.MaxEscalationMultiplier        := JsonFloat(DirObj, 'max_escalation_multiplier', FEventConfig.MaxEscalationMultiplier);
      FEventConfig.DroughtThresholdDays           := JsonInt(DirObj, 'drought_protection_days_threshold', FEventConfig.DroughtThresholdDays);
      FEventConfig.DroughtBonusPctPerDay          := JsonFloat(DirObj, 'drought_protection_bonus_pct_per_day', FEventConfig.DroughtBonusPctPerDay);
      FEventConfig.DroughtMaxBonusPct             := JsonFloat(DirObj, 'drought_protection_max_bonus_pct', FEventConfig.DroughtMaxBonusPct);
      FEventConfig.BlockEVAImpactDuringSolarStorm := JsonBool(DirObj, 'block_eva_impact_during_solar_storm', FEventConfig.BlockEVAImpactDuringSolarStorm);
    end;

    // Event base probabilities, cooldowns & severe debris leak params
    Arr := JsonArr(Root, 'events');
    if Arr <> nil then
    begin
      for I := 0 to Arr.Count - 1 do
      begin
        if Arr.Items[I].JSONType <> jtObject then Continue;
        EvtObj := TJSONObject(Arr.Items[I]);
        ItemId := JsonStr(EvtObj, 'id', '');
        if not TryCodeToEventType(ItemId, ET) then Continue;

        if ET = etCargoDelay then
          FEventConfig.BaseDailyProb[ET] := JsonFloat(EvtObj, 'schedule_trigger_probability', FEventConfig.BaseDailyProb[ET])
        else
          FEventConfig.BaseDailyProb[ET] := JsonFloat(EvtObj, 'base_daily_probability', FEventConfig.BaseDailyProb[ET]);

        FEventConfig.CooldownDays[ET] := JsonFloat(EvtObj, 'cooldown_days', FEventConfig.CooldownDays[ET]);

        if ET = etSpaceDebris then
        begin
          EffObj := JsonObj(EvtObj, 'effects');
          if EffObj <> nil then
          begin
            FEventConfig.SevereLeakKpaHr        := JsonFloat(EffObj, 'collision_severe_leak_kpa_hr', FEventConfig.SevereLeakKpaHr);
            FEventConfig.SevereLeakO2LossKgHr   := JsonFloat(EffObj, 'collision_severe_o2_loss_kg_hr', FEventConfig.SevereLeakO2LossKgHr);
            FEventConfig.SevereLeakRepairHours  := JsonFloat(EffObj, 'collision_severe_repair_hours', FEventConfig.SevereLeakRepairHours);
            FEventConfig.SevereLeakSparePartsKg := JsonFloat(EffObj, 'collision_severe_spare_parts_kg', FEventConfig.SevereLeakSparePartsKg);
          end;
        end;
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
        if not TryCodeToScenarioType(ItemId, SC) then Continue;

        with FEventConfig.Scenarios[SC] do
        begin
          ScenarioType        := SC;
          Code                := ScenarioTypeToCode(SC);
          DisplayName         := JsonStr(ScenObj, 'name', DisplayName);
          InitialAltitudeKm   := JsonFloat(ScenObj, 'initial_altitude_km', InitialAltitudeKm);
          GracePeriodDays     := JsonInt(ScenObj, 'grace_period_days', GracePeriodDays);
          GlobalCooldownHours := JsonFloat(ScenObj, 'global_cooldown_hours', GlobalCooldownHours);
          MaxConcurrentEvents := JsonInt(ScenObj, 'max_concurrent_events', MaxConcurrentEvents);

          MultObj := JsonObj(ScenObj, 'multipliers');
          if MultObj <> nil then
            for ET := Low(TEventType) to High(TEventType) do
              EventMultipliers[ET] := JsonFloat(MultObj, EventTypeToCode(ET), 1.0);
        end;
      end;
    end;

    SanitizeEventConfig;
    Result := True;
  finally
    Raw.Free;
  end;
end;

end.
