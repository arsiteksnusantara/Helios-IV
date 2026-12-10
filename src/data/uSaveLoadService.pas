unit uSaveLoadService;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  Math,
  DB,
  SQLDB,
  uConstants,
  uTypes,
  uSimSnapshot,
  uDatabaseManager;

type
  // Summary metadata for rendering the Save/Load slot selection dialog
  TSaveSlotInfo = record
    SlotID: Integer;
    SlotName: string;
    ScenarioType: TOrbitScenarioType;
    SimDay: Integer;
    SimElapsedSec: Double;
    AltitudeKm: Double;
    MissionScore: Integer;
    SafetyIndexPct: Double;
    IsOfficial: Boolean;
    UpdatedAt: string;
  end;

  TSaveSlotInfoArray = array of TSaveSlotInfo;

  // Complete serializable mission payload (Snapshot + internal simulation trackers + logs)
  TSaveGameState = record
    SlotID: Integer;
    SlotName: string;
    IntegrityState: TIntegrityState;
    NextCargoCapacityKg: Double;
    Snapshot: TSimSnapshot;
    SafeTimeSec: Double;
    TotalTrackedSec: Double;
    DroughtElapsedSec: Double;
    GlobalEventCooldownSec: Double;
    EventCooldowns: array[TEventType] of Double;
    LogCount: Integer;
    Logs: array[0..MAX_LOG_ENTRIES - 1] of TLogEntryRec;
  end;

  { TSaveLoadService
    Transactional, prepared-statement SQLite persistence service for HELIOS-IV.
    Supports schema v2 composite primary keys (including Autosave Slot 0),
    salted SHA-256 save integrity verification, and strict load-time clamping. }
  TSaveLoadService = class
  private
    FDB: TDatabaseManager;
    FLastError: string;
    FInvariantFS: TFormatSettings;

    type
      TUidMapEntry = record
        OldUID: Integer;
        NewUID: Integer;
      end;
      TUidMapArray = array[0..MAX_STATION_MODULES - 1] of TUidMapEntry;

    function SafeFloat(AVal, AMin, AMax, ADefault: Double): Double; inline;
    function MapModuleUID(
      const AMap: TUidMapArray;
      ACount: Integer;
      AOldUID: Integer;
      AFallbackUID: Integer
    ): Integer; inline;

    function ComputeSaveIntegrityHash(const AState: TSaveGameState): string;
    procedure SanitizeLoadedState(var AState: TSaveGameState);

    procedure ClearSlotData(ASlotID: Integer);
    procedure SaveSlotHeader(
      ASlotID: Integer;
      const ASlotName: string;
      const AState: TSaveGameState;
      const AIntegrityHash: string
    );
    procedure SaveModules(ASlotID: Integer; const ASnap: TSimSnapshot; out AUidMap: TUidMapArray);
    procedure SaveBulkheads(ASlotID: Integer; const ASnap: TSimSnapshot; const AUidMap: TUidMapArray);
    procedure SaveCrew(ASlotID: Integer; const ASnap: TSimSnapshot; const AUidMap: TUidMapArray);
    procedure SaveResearch(ASlotID: Integer; const ASnap: TSimSnapshot);
    procedure SaveActiveEvents(ASlotID: Integer; const ASnap: TSimSnapshot; const AUidMap: TUidMapArray);
    procedure SaveEventCooldowns(ASlotID: Integer; const AState: TSaveGameState);
    procedure SaveTelemetryHistory(ASlotID: Integer; const ASnap: TSimSnapshot);
    procedure SaveEventLogs(ASlotID: Integer; const AState: TSaveGameState; const AUidMap: TUidMapArray);

    function LoadSlotHeader(
      ASlotID: Integer;
      var AState: TSaveGameState;
      out AStoredHash: string;
      out AStoredOfficial: Boolean
    ): Boolean;
    procedure LoadModules(ASlotID: Integer; var ASnap: TSimSnapshot);
    procedure LoadBulkheads(ASlotID: Integer; var ASnap: TSimSnapshot);
    procedure LoadCrew(ASlotID: Integer; var ASnap: TSimSnapshot);
    procedure LoadResearch(ASlotID: Integer; var ASnap: TSimSnapshot);
    procedure LoadActiveEvents(ASlotID: Integer; var ASnap: TSimSnapshot);
    procedure LoadEventCooldowns(ASlotID: Integer; var AState: TSaveGameState);
    procedure LoadTelemetryHistory(ASlotID: Integer; var ASnap: TSimSnapshot);
    procedure LoadEventLogs(ASlotID: Integer; var AState: TSaveGameState);

    procedure RecomputeDerivedSnapshotFields(var ASnap: TSimSnapshot);
  public
    constructor Create(ADatabaseManager: TDatabaseManager);

    // Persists full mission state atomically to the specified slot (0 = Autosave, 1..10 = Manual).
    function SaveGame(ASlotID: Integer; const ASlotName: string; const AState: TSaveGameState): Boolean;

    // Loads full mission state from the specified slot into AState with integrity check & clamping.
    function LoadGame(ASlotID: Integer; out AState: TSaveGameState): Boolean;

    // Deletes a save slot and all dependent rows cleanly.
    function DeleteSlot(ASlotID: Integer): Boolean;

    // Checks whether a save slot exists in the database.
    function SlotExists(ASlotID: Integer): Boolean;

    // Retrieves summary metadata for all available save slots ordered by SlotID.
    function ListSaveSlots(out ASlots: TSaveSlotInfoArray): Boolean;

    property LastError: string read FLastError;
  end;

procedure InitEmptySaveGameState(out AState: TSaveGameState);

implementation

const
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

procedure InitEmptySaveGameState(out AState: TSaveGameState);
begin
  AState := Default(TSaveGameState);
  AState.SlotID := 1;
  AState.SlotName := 'New Mission';
  AState.IntegrityState := isOfficial;
  AState.NextCargoCapacityKg := 1200.0;
  InitEmptySnapshot(AState.Snapshot);
end;

{ TSaveLoadService }

constructor TSaveLoadService.Create(ADatabaseManager: TDatabaseManager);
begin
  inherited Create;
  FDB := ADatabaseManager;
  FLastError := '';
  FInvariantFS := DefaultFormatSettings;
  FInvariantFS.DecimalSeparator := '.';
  FInvariantFS.ThousandSeparator := ',';
end;

function TSaveLoadService.SafeFloat(AVal, AMin, AMax, ADefault: Double): Double;
begin
  if IsNan(AVal) or IsInfinite(AVal) then
    Result := ADefault
  else
    Result := EnsureRange(AVal, AMin, AMax);
end;

function TSaveLoadService.MapModuleUID(
  const AMap: TUidMapArray;
  ACount: Integer;
  AOldUID: Integer;
  AFallbackUID: Integer
): Integer;
var
  I: Integer;
begin
  if AOldUID = 0 then
    Exit(0);

  for I := 0 to ACount - 1 do
    if AMap[I].OldUID = AOldUID then
      Exit(AMap[I].NewUID);

  Result := AFallbackUID;
end;

function TSaveLoadService.ComputeSaveIntegrityHash(const AState: TSaveGameState): string;
var
  SB: TStringList;
  I: Integer;
  ET: TEventType;
  Payload: RawByteString;
begin
  SB := TStringList.Create;
  try
    SB.LineBreak := '|';
    SB.Add(INTEGRITY_SALT_TOKEN);
    SB.Add(IntToStr(DB_SCHEMA_VERSION));
    SB.Add(ScenarioTypeToCode(AState.Snapshot.ScenarioType));
    SB.Add(IntToStr(Ord(AState.Snapshot.MissionState)));
    SB.Add(IntToStr(AState.Snapshot.SimDay));
    SB.Add(IntToStr(Round(AState.Snapshot.SimElapsedSec)));
    SB.Add(IntToStr(Round(AState.Snapshot.AltitudeKm * 100.0)));
    SB.Add(IntToStr(AState.Snapshot.MissionScore));
    SB.Add(IntToStr(Round(AState.Snapshot.SafetyIndexPct * 100.0)));
    SB.Add(IntToStr(Round(AState.NextCargoCapacityKg)));
    SB.Add(IntToStr(Ord(AState.Snapshot.CargoDelayPending)));

    // Modules
    SB.Add('M:' + IntToStr(AState.Snapshot.ModuleCount));
    for I := 0 to AState.Snapshot.ModuleCount - 1 do
      with AState.Snapshot.Modules[I] do
        SB.Add(Format('%d,%d,%d,%d,%d,%d,%d,%d,%d,%d', [
          Ord(ModuleType), GridX, GridY,
          Round(IntegrityPct * 10.0), Round(EfficiencyPct * 10.0),
          Round(BatteryChargeKwh * 10.0),
          Round(O2StoredKg * 10.0), Round(WaterStoredL * 10.0),
          Round(HydrazineStoredKg * 10.0), Round(SparePartsStoredKg * 10.0)
        ], FInvariantFS));

    // Research
    SB.Add('R:' + IntToStr(AState.Snapshot.ResearchCount));
    for I := 0 to AState.Snapshot.ResearchCount - 1 do
      with AState.Snapshot.Research[I] do
        SB.Add(Format('%s,%d,%d,%d', [
          string(ProjectCode), Round(ProgressPct * 10.0), Ord(IsActive), Ord(IsCompleted)
        ], FInvariantFS));

    // Active events & cooldowns (prevents deleting disasters from SQLite)
    SB.Add('E:' + IntToStr(AState.Snapshot.ActiveEventCount));
    for I := 0 to AState.Snapshot.ActiveEventCount - 1 do
      if AState.Snapshot.ActiveEvents[I].IsActive then
        with AState.Snapshot.ActiveEvents[I] do
          SB.Add(Format('%d,%d,%d,%d', [
            Ord(EventType), Severity, Round(LeadTimeRemSec), Round(DurationRemSec)
          ], FInvariantFS));

    for ET := Low(TEventType) to High(TEventType) do
      SB.Add(IntToStr(Round(AState.EventCooldowns[ET])));

    Payload := RawByteString(SB.Text);
    Result := ComputeSHA256Hex(Payload);
  finally
    SB.Free;
  end;
end;

procedure TSaveLoadService.SanitizeLoadedState(var AState: TSaveGameState);
var
  I: Integer;
  ET: TEventType;
begin
  with AState.Snapshot do
  begin
    SimElapsedSec       := SafeFloat(SimElapsedSec, 0.0, 1e9, 0.0);
    SimDay              := EnsureRange(SimDay, 1, 99999);
    OrbitAngleDeg       := SafeFloat(OrbitAngleDeg, 0.0, 359.999, 0.0);
    AltitudeKm          := SafeFloat(AltitudeKm, LIMIT_MIN_ALT_KM, LIMIT_MAX_ALT_KM, DEF_NOMINAL_ALT_KM);
    VelocityKms         := SafeFloat(VelocityKms, 6.5, 8.5, DEF_NOMINAL_VEL_KMS);
    MissionScore        := EnsureRange(MissionScore, 0, LIMIT_MAX_SCORE);
    SafetyIndexPct      := SafeFloat(SafetyIndexPct, 0.0, 100.0, 100.0);
    NextCargoArrivalSec := SafeFloat(NextCargoArrivalSec, 0.0, 1e9, 604800.0);

    for I := 0 to ModuleCount - 1 do
      with Modules[I] do
      begin
        GridX              := EnsureRange(GridX, -LIMIT_GRID_COORD_ABS, LIMIT_GRID_COORD_ABS);
        GridY              := EnsureRange(GridY, -LIMIT_GRID_COORD_ABS, LIMIT_GRID_COORD_ABS);
        IntegrityPct       := SafeFloat(IntegrityPct, 0.0, 100.0, 100.0);
        EfficiencyPct      := SafeFloat(EfficiencyPct, 0.0, 100.0, 100.0);
        TemperatureC       := SafeFloat(TemperatureC, -100.0, 150.0, DEF_CABIN_TEMP_INIT_C);
        CoolantTempC       := SafeFloat(CoolantTempC, -50.0, 150.0, 24.0);
        PressureKpa        := SafeFloat(PressureKpa, 0.0, 150.0, DEF_PRESSURE_INIT_KPA);
        O2PartialKpa       := SafeFloat(O2PartialKpa, 0.0, 50.0, DEF_O2_PARTIAL_INIT_KPA);
        CO2Ppm             := SafeFloat(CO2Ppm, 0.0, 20000.0, DEF_CO2_INIT_PPM);
        BatteryMaxKwh      := SafeFloat(BatteryMaxKwh, 0.0, 60.0, 4.0);
        BatteryChargeKwh   := SafeFloat(BatteryChargeKwh, 0.0, BatteryMaxKwh, BatteryMaxKwh);
        SolarAngleDeg      := Single(SafeFloat(SolarAngleDeg, -90.0, 90.0, 0.0));
        PumpThrottle       := SafeFloat(PumpThrottle, DEF_PUMP_THROTTLE_MIN, DEF_PUMP_THROTTLE_MAX, 1.0);
        O2StoredKg         := SafeFloat(O2StoredKg, 0.0, 250.0, 0.0);
        WaterStoredL       := SafeFloat(WaterStoredL, 0.0, 1000.0, 0.0);
        HydrazineStoredKg  := SafeFloat(HydrazineStoredKg, 0.0, 2000.0, 0.0);
        SparePartsStoredKg := SafeFloat(SparePartsStoredKg, 0.0, 800.0, 0.0);
      end;

    for I := 0 to BulkheadCount - 1 do
      Bulkheads[I].SealIntegrityPct := SafeFloat(Bulkheads[I].SealIntegrityPct, 0.0, 100.0, 100.0);

    for I := 0 to CrewCount - 1 do
    begin
      Crew[I].StaminaPct      := SafeFloat(Crew[I].StaminaPct, 0.0, 100.0, 100.0);
      Crew[I].TaskProgressPct := SafeFloat(Crew[I].TaskProgressPct, 0.0, 100.0, 0.0);
    end;

    for I := 0 to ResearchCount - 1 do
      Research[I].ProgressPct := SafeFloat(Research[I].ProgressPct, 0.0, 100.0, 0.0);
  end;

  AState.NextCargoCapacityKg    := SafeFloat(AState.NextCargoCapacityKg, 0.0, 1200.0, 1200.0);
  AState.SafeTimeSec            := SafeFloat(AState.SafeTimeSec, 0.0, 1e9, 0.0);
  AState.TotalTrackedSec        := SafeFloat(AState.TotalTrackedSec, 0.0, 1e9, 0.0);
  AState.DroughtElapsedSec      := SafeFloat(AState.DroughtElapsedSec, 0.0, 1e9, 0.0);
  AState.GlobalEventCooldownSec := SafeFloat(AState.GlobalEventCooldownSec, 0.0, 1e7, 0.0);

  for ET := Low(TEventType) to High(TEventType) do
    AState.EventCooldowns[ET] := SafeFloat(AState.EventCooldowns[ET], 0.0, 1e7, 0.0);
end;

procedure TSaveLoadService.ClearSlotData(ASlotID: Integer);
const
  // Ordered child-first to satisfy foreign key constraints deterministically
  TABLES_TO_CLEAR: array[0..8] of string = (
    'event_logs',
    'telemetry_history',
    'event_cooldowns',
    'active_events',
    'research_projects',
    'crew_members',
    'module_bulkheads',
    'station_modules',
    'save_slots'
  );
var
  Q: TSQLQuery;
  I: Integer;
begin
  Q := FDB.CreateQuery;
  try
    for I := Low(TABLES_TO_CLEAR) to High(TABLES_TO_CLEAR) do
    begin
      Q.SQL.Text := 'DELETE FROM ' + TABLES_TO_CLEAR[I] + ' WHERE slot_id = :slot_id;';
      Q.ParamByName('slot_id').AsInteger := ASlotID;
      Q.ExecSQL;
    end;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.SaveSlotHeader(
  ASlotID: Integer;
  const ASlotName: string;
  const AState: TSaveGameState;
  const AIntegrityHash: string
);
var
  Q: TSQLQuery;
  CleanName: string;
begin
  CleanName := Trim(ASlotName);
  if CleanName = '' then
    CleanName := 'Slot ' + IntToStr(ASlotID);

  Q := FDB.CreateQuery(
    'INSERT INTO save_slots (' +
    '  slot_id, slot_name, schema_version, orbit_scenario_id, mission_state,' +
    '  is_endless_mode, sim_elapsed_sec, sim_day, orbit_angle_deg, altitude_km,' +
    '  velocity_kms, mission_score, safety_index_pct, safe_time_sec, total_tracked_sec,' +
    '  auto_shed_priority, next_cargo_arrival_sec, next_cargo_capacity_kg,' +
    '  cargo_delay_pending, drought_elapsed_sec, global_event_cd_sec,' +
    '  is_official, integrity_hash, updated_at' +
    ') VALUES (' +
    '  :slot_id, :slot_name, :schema_version, :orbit_scenario_id, :mission_state,' +
    '  :is_endless_mode, :sim_elapsed_sec, :sim_day, :orbit_angle_deg, :altitude_km,' +
    '  :velocity_kms, :mission_score, :safety_index_pct, :safe_time_sec, :total_tracked_sec,' +
    '  :auto_shed_priority, :next_cargo_arrival_sec, :next_cargo_capacity_kg,' +
    '  :cargo_delay_pending, :drought_elapsed_sec, :global_event_cd_sec,' +
    '  :is_official, :integrity_hash, datetime(''now'')' +
    ');'
  );
  try
    Q.ParamByName('slot_id').AsInteger               := ASlotID;
    Q.ParamByName('slot_name').AsString              := CleanName;
    Q.ParamByName('schema_version').AsInteger        := DB_SCHEMA_VERSION;
    Q.ParamByName('orbit_scenario_id').AsString      := ScenarioTypeToCode(AState.Snapshot.ScenarioType);
    Q.ParamByName('mission_state').AsInteger         := Ord(AState.Snapshot.MissionState);
    Q.ParamByName('is_endless_mode').AsInteger       := Ord(AState.Snapshot.MissionState = msEndless);
    Q.ParamByName('sim_elapsed_sec').AsFloat         := AState.Snapshot.SimElapsedSec;
    Q.ParamByName('sim_day').AsInteger               := AState.Snapshot.SimDay;
    Q.ParamByName('orbit_angle_deg').AsFloat         := AState.Snapshot.OrbitAngleDeg;
    Q.ParamByName('altitude_km').AsFloat             := AState.Snapshot.AltitudeKm;
    Q.ParamByName('velocity_kms').AsFloat            := AState.Snapshot.VelocityKms;
    Q.ParamByName('mission_score').AsInteger         := AState.Snapshot.MissionScore;
    Q.ParamByName('safety_index_pct').AsFloat        := AState.Snapshot.SafetyIndexPct;
    Q.ParamByName('safe_time_sec').AsFloat           := AState.SafeTimeSec;
    Q.ParamByName('total_tracked_sec').AsFloat       := AState.TotalTrackedSec;
    Q.ParamByName('auto_shed_priority').AsInteger    := Ord(AState.Snapshot.AutoShedPriority);
    Q.ParamByName('next_cargo_arrival_sec').AsFloat  := AState.Snapshot.NextCargoArrivalSec;
    Q.ParamByName('next_cargo_capacity_kg').AsFloat  := AState.NextCargoCapacityKg;
    Q.ParamByName('cargo_delay_pending').AsInteger   := Ord(AState.Snapshot.CargoDelayPending);
    Q.ParamByName('drought_elapsed_sec').AsFloat     := AState.DroughtElapsedSec;
    Q.ParamByName('global_event_cd_sec').AsFloat     := AState.GlobalEventCooldownSec;
    Q.ParamByName('is_official').AsInteger           := Ord(AState.IntegrityState = isOfficial);
    Q.ParamByName('integrity_hash').AsString         := AIntegrityHash;
    Q.ExecSQL;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.SaveModules(
  ASlotID: Integer;
  const ASnap: TSimSnapshot;
  out AUidMap: TUidMapArray
);
var
  Q: TSQLQuery;
  I, NewUID: Integer;
  pSlot, pUID, pType, pGX, pGY, pRot, pInteg, pEff, pTemp, pCool, pPres: TParam;
  pO2P, pCO2, pBattMax, pBatt, pPwr, pFold, pAutoTrk, pSolAng, pPump: TParam;
  pO2S, pWat, pHyd, pSpare, pLeak, pLeakDet, pSev: TParam;
begin
  FillChar(AUidMap, SizeOf(AUidMap), 0);
  if ASnap.ModuleCount <= 0 then
    Exit;

  Q := FDB.CreateQuery(
    'INSERT INTO station_modules (' +
    '  slot_id, module_uid, module_type_id, grid_x, grid_y, rotation_deg,' +
    '  integrity_pct, efficiency_pct, temperature_c, coolant_temp_c, pressure_kpa,' +
    '  o2_partial_kpa, co2_ppm, battery_max_kwh, battery_charge_kwh, power_enabled,' +
    '  is_folded, solar_auto_track, solar_angle_deg, pump_throttle,' +
    '  o2_stored_kg, water_stored_l, hydrazine_stored_kg, spare_parts_stored_kg,' +
    '  has_leak, leak_detected, leak_severity' +
    ') VALUES (' +
    '  :slot_id, :module_uid, :module_type_id, :grid_x, :grid_y, :rotation_deg,' +
    '  :integrity_pct, :efficiency_pct, :temperature_c, :coolant_temp_c, :pressure_kpa,' +
    '  :o2_partial_kpa, :co2_ppm, :battery_max_kwh, :battery_charge_kwh, :power_enabled,' +
    '  :is_folded, :solar_auto_track, :solar_angle_deg, :pump_throttle,' +
    '  :o2_stored_kg, :water_stored_l, :hydrazine_stored_kg, :spare_parts_stored_kg,' +
    '  :has_leak, :leak_detected, :leak_severity' +
    ');'
  );
  try
    Q.Prepare;
    pSlot    := Q.ParamByName('slot_id');
    pUID     := Q.ParamByName('module_uid');
    pType    := Q.ParamByName('module_type_id');
    pGX      := Q.ParamByName('grid_x');
    pGY      := Q.ParamByName('grid_y');
    pRot     := Q.ParamByName('rotation_deg');
    pInteg   := Q.ParamByName('integrity_pct');
    pEff     := Q.ParamByName('efficiency_pct');
    pTemp    := Q.ParamByName('temperature_c');
    pCool    := Q.ParamByName('coolant_temp_c');
    pPres    := Q.ParamByName('pressure_kpa');
    pO2P     := Q.ParamByName('o2_partial_kpa');
    pCO2     := Q.ParamByName('co2_ppm');
    pBattMax := Q.ParamByName('battery_max_kwh');
    pBatt    := Q.ParamByName('battery_charge_kwh');
    pPwr     := Q.ParamByName('power_enabled');
    pFold    := Q.ParamByName('is_folded');
    pAutoTrk := Q.ParamByName('solar_auto_track');
    pSolAng  := Q.ParamByName('solar_angle_deg');
    pPump    := Q.ParamByName('pump_throttle');
    pO2S     := Q.ParamByName('o2_stored_kg');
    pWat     := Q.ParamByName('water_stored_l');
    pHyd     := Q.ParamByName('hydrazine_stored_kg');
    pSpare   := Q.ParamByName('spare_parts_stored_kg');
    pLeak    := Q.ParamByName('has_leak');
    pLeakDet := Q.ParamByName('leak_detected');
    pSev     := Q.ParamByName('leak_severity');

    pSlot.AsInteger := ASlotID;

    for I := 0 to ASnap.ModuleCount - 1 do
    begin
      // Clean per-slot 1..N UIDs guaranteed unique by composite PK (slot_id, module_uid)
      NewUID := I + 1;
      AUidMap[I].OldUID := ASnap.Modules[I].UID;
      AUidMap[I].NewUID := NewUID;

      pUID.AsInteger     := NewUID;
      pType.AsString     := ModuleTypeToCode(ASnap.Modules[I].ModuleType);
      pGX.AsInteger      := ASnap.Modules[I].GridX;
      pGY.AsInteger      := ASnap.Modules[I].GridY;
      pRot.AsFloat       := ASnap.Modules[I].RotationDeg;
      pInteg.AsFloat     := ASnap.Modules[I].IntegrityPct;
      pEff.AsFloat       := ASnap.Modules[I].EfficiencyPct;
      pTemp.AsFloat      := ASnap.Modules[I].TemperatureC;
      pCool.AsFloat      := ASnap.Modules[I].CoolantTempC;
      pPres.AsFloat      := ASnap.Modules[I].PressureKpa;
      pO2P.AsFloat       := ASnap.Modules[I].O2PartialKpa;
      pCO2.AsFloat       := ASnap.Modules[I].CO2Ppm;
      pBattMax.AsFloat   := Max(ASnap.Modules[I].BatteryMaxKwh, ASnap.Modules[I].BatteryChargeKwh);
      pBatt.AsFloat      := ASnap.Modules[I].BatteryChargeKwh;
      pPwr.AsInteger     := Ord(ASnap.Modules[I].PowerEnabled);
      pFold.AsInteger    := Ord(ASnap.Modules[I].IsFolded);
      pAutoTrk.AsInteger := Ord(ASnap.Modules[I].SolarAutoTrack);
      pSolAng.AsFloat    := ASnap.Modules[I].SolarAngleDeg;
      pPump.AsFloat      := EnsureRange(ASnap.Modules[I].PumpThrottle, DEF_PUMP_THROTTLE_MIN, DEF_PUMP_THROTTLE_MAX);
      pO2S.AsFloat       := ASnap.Modules[I].O2StoredKg;
      pWat.AsFloat       := ASnap.Modules[I].WaterStoredL;
      pHyd.AsFloat       := ASnap.Modules[I].HydrazineStoredKg;
      pSpare.AsFloat     := ASnap.Modules[I].SparePartsStoredKg;
      pLeak.AsInteger    := Ord(ASnap.Modules[I].HasLeak);
      pLeakDet.AsInteger := Ord(ASnap.Modules[I].LeakDetected);
      pSev.AsInteger     := Ord(ASnap.Modules[I].LeakSeverity);
      Q.ExecSQL;
    end;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.SaveBulkheads(
  ASlotID: Integer;
  const ASnap: TSimSnapshot;
  const AUidMap: TUidMapArray
);
var
  Q: TSQLQuery;
  I, NextID, ModA, ModB: Integer;
  pSlot, pID, pModA, pModB, pOpen, pSeal: TParam;
begin
  if (ASnap.BulkheadCount <= 0) or (ASnap.ModuleCount <= 0) then
    Exit;

  Q := FDB.CreateQuery(
    'INSERT INTO module_bulkheads (' +
    '  slot_id, bulkhead_id, module_a_uid, module_b_uid, is_open, seal_integrity_pct' +
    ') VALUES (' +
    '  :slot_id, :bulkhead_id, :module_a_uid, :module_b_uid, :is_open, :seal_integrity_pct' +
    ');'
  );
  try
    Q.Prepare;
    pSlot := Q.ParamByName('slot_id');
    pID   := Q.ParamByName('bulkhead_id');
    pModA := Q.ParamByName('module_a_uid');
    pModB := Q.ParamByName('module_b_uid');
    pOpen := Q.ParamByName('is_open');
    pSeal := Q.ParamByName('seal_integrity_pct');

    pSlot.AsInteger := ASlotID;
    NextID := 1;

    for I := 0 to ASnap.BulkheadCount - 1 do
    begin
      ModA := MapModuleUID(AUidMap, ASnap.ModuleCount, ASnap.Bulkheads[I].ModuleAUID, 0);
      ModB := MapModuleUID(AUidMap, ASnap.ModuleCount, ASnap.Bulkheads[I].ModuleBUID, 0);
      if (ModA = 0) or (ModB = 0) or (ModA = ModB) then
        Continue;

      pID.AsInteger   := NextID;
      pModA.AsInteger := ModA;
      pModB.AsInteger := ModB;
      pOpen.AsInteger := Ord(ASnap.Bulkheads[I].IsOpen);
      pSeal.AsFloat   := ASnap.Bulkheads[I].SealIntegrityPct;
      Q.ExecSQL;
      Inc(NextID);
    end;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.SaveCrew(
  ASlotID: Integer;
  const ASnap: TSimSnapshot;
  const AUidMap: TUidMapArray
);
var
  Q: TSQLQuery;
  I, DefaultModUID: Integer;
  pSlot, pID, pName, pSpec, pCur, pTgt, pStam, pTask, pProg, pEVA, pShelt: TParam;
begin
  if (ASnap.CrewCount <= 0) or (ASnap.ModuleCount <= 0) then
    Exit;

  DefaultModUID := AUidMap[0].NewUID;

  Q := FDB.CreateQuery(
    'INSERT INTO crew_members (' +
    '  slot_id, crew_id, crew_name, specialty, current_module_uid,' +
    '  target_module_uid, stamina_pct, task_type, task_progress_pct,' +
    '  is_eva, is_sheltered' +
    ') VALUES (' +
    '  :slot_id, :crew_id, :crew_name, :specialty, :current_module_uid,' +
    '  :target_module_uid, :stamina_pct, :task_type, :task_progress_pct,' +
    '  :is_eva, :is_sheltered' +
    ');'
  );
  try
    Q.Prepare;
    pSlot  := Q.ParamByName('slot_id');
    pID    := Q.ParamByName('crew_id');
    pName  := Q.ParamByName('crew_name');
    pSpec  := Q.ParamByName('specialty');
    pCur   := Q.ParamByName('current_module_uid');
    pTgt   := Q.ParamByName('target_module_uid');
    pStam  := Q.ParamByName('stamina_pct');
    pTask  := Q.ParamByName('task_type');
    pProg  := Q.ParamByName('task_progress_pct');
    pEVA   := Q.ParamByName('is_eva');
    pShelt := Q.ParamByName('is_sheltered');

    pSlot.AsInteger := ASlotID;

    for I := 0 to ASnap.CrewCount - 1 do
    begin
      pID.AsInteger    := I + 1;
      pName.AsString   := string(ASnap.Crew[I].CrewName);
      pSpec.AsString   := string(ASnap.Crew[I].Specialty);
      pCur.AsInteger   := MapModuleUID(AUidMap, ASnap.ModuleCount, ASnap.Crew[I].CurrentModuleUID, DefaultModUID);
      pTgt.AsInteger   := MapModuleUID(AUidMap, ASnap.ModuleCount, ASnap.Crew[I].TargetModuleUID, 0);
      pStam.AsFloat    := ASnap.Crew[I].StaminaPct;
      pTask.AsInteger  := Ord(ASnap.Crew[I].TaskType);
      pProg.AsFloat    := ASnap.Crew[I].TaskProgressPct;
      pEVA.AsInteger   := Ord(ASnap.Crew[I].IsEVA);
      pShelt.AsInteger := Ord(ASnap.Crew[I].IsSheltered);
      Q.ExecSQL;
    end;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.SaveResearch(ASlotID: Integer; const ASnap: TSimSnapshot);
var
  Q: TSQLQuery;
  I: Integer;
  pSlot, pID, pCode, pTitle, pReqMod, pProg, pAct, pComp: TParam;
begin
  if ASnap.ResearchCount <= 0 then
    Exit;

  Q := FDB.CreateQuery(
    'INSERT INTO research_projects (' +
    '  slot_id, project_id, project_code, title, required_module_type,' +
    '  progress_pct, is_active, is_completed' +
    ') VALUES (' +
    '  :slot_id, :project_id, :project_code, :title, :required_module_type,' +
    '  :progress_pct, :is_active, :is_completed' +
    ');'
  );
  try
    Q.Prepare;
    pSlot   := Q.ParamByName('slot_id');
    pID     := Q.ParamByName('project_id');
    pCode   := Q.ParamByName('project_code');
    pTitle  := Q.ParamByName('title');
    pReqMod := Q.ParamByName('required_module_type');
    pProg   := Q.ParamByName('progress_pct');
    pAct    := Q.ParamByName('is_active');
    pComp   := Q.ParamByName('is_completed');

    pSlot.AsInteger := ASlotID;

    for I := 0 to ASnap.ResearchCount - 1 do
    begin
      pID.AsInteger    := I + 1;
      pCode.AsString   := string(ASnap.Research[I].ProjectCode);
      pTitle.AsString  := string(ASnap.Research[I].Title);
      pReqMod.AsString := ModuleTypeToCode(ASnap.Research[I].RequiredModuleType);
      pProg.AsFloat    := ASnap.Research[I].ProgressPct;
      pAct.AsInteger   := Ord(ASnap.Research[I].IsActive);
      pComp.AsInteger  := Ord(ASnap.Research[I].IsCompleted);
      Q.ExecSQL;
    end;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.SaveActiveEvents(
  ASlotID: Integer;
  const ASnap: TSimSnapshot;
  const AUidMap: TUidMapArray
);
var
  Q: TSQLQuery;
  I, NextUID: Integer;
  pSlot, pUID, pType, pSev, pTgt, pLead, pDur, pRisk: TParam;
begin
  if ASnap.ActiveEventCount <= 0 then
    Exit;

  Q := FDB.CreateQuery(
    'INSERT INTO active_events (' +
    '  slot_id, event_uid, event_type_id, severity, target_module_uid,' +
    '  lead_time_rem_sec, duration_rem_sec, collision_risk_pct' +
    ') VALUES (' +
    '  :slot_id, :event_uid, :event_type_id, :severity, :target_module_uid,' +
    '  :lead_time_rem_sec, :duration_rem_sec, :collision_risk_pct' +
    ');'
  );
  try
    Q.Prepare;
    pSlot := Q.ParamByName('slot_id');
    pUID  := Q.ParamByName('event_uid');
    pType := Q.ParamByName('event_type_id');
    pSev  := Q.ParamByName('severity');
    pTgt  := Q.ParamByName('target_module_uid');
    pLead := Q.ParamByName('lead_time_rem_sec');
    pDur  := Q.ParamByName('duration_rem_sec');
    pRisk := Q.ParamByName('collision_risk_pct');

    pSlot.AsInteger := ASlotID;
    NextUID := 1;

    for I := 0 to ASnap.ActiveEventCount - 1 do
    begin
      if not ASnap.ActiveEvents[I].IsActive then
        Continue;

      pUID.AsInteger := NextUID;
      pType.AsString := EventTypeToCode(ASnap.ActiveEvents[I].EventType);
      pSev.AsInteger := ASnap.ActiveEvents[I].Severity;
      pTgt.AsInteger := MapModuleUID(AUidMap, ASnap.ModuleCount, ASnap.ActiveEvents[I].TargetModuleUID, 0);
      pLead.AsFloat  := ASnap.ActiveEvents[I].LeadTimeRemSec;
      pDur.AsFloat   := ASnap.ActiveEvents[I].DurationRemSec;
      pRisk.AsFloat  := ASnap.ActiveEvents[I].CollisionRiskPct;
      Q.ExecSQL;
      Inc(NextUID);
    end;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.SaveEventCooldowns(ASlotID: Integer; const AState: TSaveGameState);
var
  Q: TSQLQuery;
  ET: TEventType;
  pSlot, pType, pCD: TParam;
begin
  Q := FDB.CreateQuery(
    'INSERT INTO event_cooldowns (slot_id, event_type_id, cooldown_rem_sec) ' +
    'VALUES (:slot_id, :event_type_id, :cooldown_rem_sec);'
  );
  try
    Q.Prepare;
    pSlot := Q.ParamByName('slot_id');
    pType := Q.ParamByName('event_type_id');
    pCD   := Q.ParamByName('cooldown_rem_sec');

    pSlot.AsInteger := ASlotID;

    for ET := Low(TEventType) to High(TEventType) do
    begin
      pType.AsString := EventTypeToCode(ET);
      pCD.AsFloat    := Max(0.0, AState.EventCooldowns[ET]);
      Q.ExecSQL;
    end;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.SaveTelemetryHistory(ASlotID: Integer; const ASnap: TSimSnapshot);
var
  Q: TSQLQuery;
  I, NextID: Integer;
  Sample: TTelemetrySampleRec;
  pSlot, pID, pElapsed, pGen, pLoad, pTemp, pO2: TParam;
begin
  if ASnap.TelemetryCount <= 0 then
    Exit;

  // Explicit sample_id required by WITHOUT ROWID composite primary key
  Q := FDB.CreateQuery(
    'INSERT INTO telemetry_history (' +
    '  slot_id, sample_id, sim_elapsed_sec, power_gen_kw, power_load_kw, max_temp_c, avg_o2_pct' +
    ') VALUES (' +
    '  :slot_id, :sample_id, :sim_elapsed_sec, :power_gen_kw, :power_load_kw, :max_temp_c, :avg_o2_pct' +
    ');'
  );
  try
    Q.Prepare;
    pSlot    := Q.ParamByName('slot_id');
    pID      := Q.ParamByName('sample_id');
    pElapsed := Q.ParamByName('sim_elapsed_sec');
    pGen     := Q.ParamByName('power_gen_kw');
    pLoad    := Q.ParamByName('power_load_kw');
    pTemp    := Q.ParamByName('max_temp_c');
    pO2      := Q.ParamByName('avg_o2_pct');

    pSlot.AsInteger := ASlotID;
    NextID := 1;

    for I := 0 to ASnap.TelemetryCount - 1 do
    begin
      if GetTelemetrySampleOrdered(ASnap, I, Sample) then
      begin
        pID.AsInteger    := NextID;
        pElapsed.AsFloat := Max(0.0, Sample.SimElapsedSec);
        pGen.AsFloat     := Max(0.0, Sample.PowerGenKw);
        pLoad.AsFloat    := Max(0.0, Sample.PowerLoadKw);
        pTemp.AsFloat    := EnsureRange(Sample.MaxTempC, -100.0, 150.0);
        pO2.AsFloat      := EnsureRange(Sample.AvgO2Pct, 0.0, 50.0);
        Q.ExecSQL;
        Inc(NextID);
      end;
    end;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.SaveEventLogs(
  ASlotID: Integer;
  const AState: TSaveGameState;
  const AUidMap: TUidMapArray
);
var
  Q: TSQLQuery;
  I, MaxCount: Integer;
  pSlot, pID, pTime, pSev, pMsg, pTgt: TParam;
begin
  MaxCount := Min(AState.LogCount, MAX_LOG_ENTRIES);
  if MaxCount <= 0 then
    Exit;

  // Explicit log_id required by WITHOUT ROWID composite primary key
  Q := FDB.CreateQuery(
    'INSERT INTO event_logs (' +
    '  slot_id, log_id, sim_time_label, severity, message, target_module_uid' +
    ') VALUES (' +
    '  :slot_id, :log_id, :sim_time_label, :severity, :message, :target_module_uid' +
    ');'
  );
  try
    Q.Prepare;
    pSlot := Q.ParamByName('slot_id');
    pID   := Q.ParamByName('log_id');
    pTime := Q.ParamByName('sim_time_label');
    pSev  := Q.ParamByName('severity');
    pMsg  := Q.ParamByName('message');
    pTgt  := Q.ParamByName('target_module_uid');

    pSlot.AsInteger := ASlotID;

    for I := 0 to MaxCount - 1 do
    begin
      pID.AsInteger  := I + 1;
      pTime.AsString := string(AState.Logs[I].SimTimeLabel);
      pSev.AsInteger := Ord(AState.Logs[I].Severity);
      pMsg.AsString  := string(AState.Logs[I].MessageText);
      pTgt.AsInteger := MapModuleUID(AUidMap, AState.Snapshot.ModuleCount, AState.Logs[I].TargetModuleUID, 0);
      Q.ExecSQL;
    end;
  finally
    Q.Free;
  end;
end;

function TSaveLoadService.LoadSlotHeader(
  ASlotID: Integer;
  var AState: TSaveGameState;
  out AStoredHash: string;
  out AStoredOfficial: Boolean
): Boolean;
var
  Q: TSQLQuery;
  ShedOrd, StateOrd: Integer;
  Scen: TOrbitScenarioType;
begin
  Result := False;
  AStoredHash := '';
  AStoredOfficial := False;

  Q := FDB.CreateQuery(
    'SELECT slot_name, orbit_scenario_id, mission_state, is_endless_mode,' +
    '       sim_elapsed_sec, sim_day, orbit_angle_deg, altitude_km, velocity_kms,' +
    '       mission_score, safety_index_pct, safe_time_sec, total_tracked_sec,' +
    '       auto_shed_priority, next_cargo_arrival_sec, next_cargo_capacity_kg,' +
    '       cargo_delay_pending, drought_elapsed_sec, global_event_cd_sec,' +
    '       is_official, integrity_hash ' +
    'FROM save_slots WHERE slot_id = :slot_id LIMIT 1;'
  );
  try
    Q.ParamByName('slot_id').AsInteger := ASlotID;
    Q.Open;
    if Q.EOF then
    begin
      FLastError := 'Save slot ' + IntToStr(ASlotID) + ' not found.';
      Exit(False);
    end;

    AState.SlotID   := ASlotID;
    AState.SlotName := Q.FieldByName('slot_name').AsString;

    if TryCodeToScenarioType(Q.FieldByName('orbit_scenario_id').AsString, Scen) then
      AState.Snapshot.ScenarioType := Scen
    else
      AState.Snapshot.ScenarioType := osNominal;

    StateOrd := Q.FieldByName('mission_state').AsInteger;
    if (StateOrd >= Ord(Low(TMissionState))) and (StateOrd <= Ord(High(TMissionState))) then
      AState.Snapshot.MissionState := TMissionState(StateOrd)
    else
      AState.Snapshot.MissionState := msRunning;

    if (Q.FieldByName('is_endless_mode').AsInteger <> 0) and (AState.Snapshot.MissionState = msVictory) then
      AState.Snapshot.MissionState := msEndless;

    AState.Snapshot.SimElapsedSec       := Q.FieldByName('sim_elapsed_sec').AsFloat;
    AState.Snapshot.SimDay              := Q.FieldByName('sim_day').AsInteger;
    AState.Snapshot.OrbitAngleDeg       := Q.FieldByName('orbit_angle_deg').AsFloat;
    AState.Snapshot.AltitudeKm          := Q.FieldByName('altitude_km').AsFloat;
    AState.Snapshot.VelocityKms         := Q.FieldByName('velocity_kms').AsFloat;
    AState.Snapshot.MissionScore        := Q.FieldByName('mission_score').AsInteger;
    AState.Snapshot.SafetyIndexPct      := Q.FieldByName('safety_index_pct').AsFloat;
    AState.SafeTimeSec                  := Q.FieldByName('safe_time_sec').AsFloat;
    AState.TotalTrackedSec              := Q.FieldByName('total_tracked_sec').AsFloat;
    AState.Snapshot.NextCargoArrivalSec := Q.FieldByName('next_cargo_arrival_sec').AsFloat;
    AState.NextCargoCapacityKg          := Q.FieldByName('next_cargo_capacity_kg').AsFloat;
    AState.Snapshot.CargoDelayPending   := (Q.FieldByName('cargo_delay_pending').AsInteger <> 0);
    AState.DroughtElapsedSec            := Q.FieldByName('drought_elapsed_sec').AsFloat;
    AState.GlobalEventCooldownSec       := Q.FieldByName('global_event_cd_sec').AsFloat;

    AStoredOfficial := (Q.FieldByName('is_official').AsInteger <> 0);
    AStoredHash     := LowerCase(Trim(Q.FieldByName('integrity_hash').AsString));

    ShedOrd := Q.FieldByName('auto_shed_priority').AsInteger;
    if (ShedOrd >= Ord(Low(TAutoShedPriority))) and (ShedOrd <= Ord(High(TAutoShedPriority))) then
      AState.Snapshot.AutoShedPriority := TAutoShedPriority(ShedOrd)
    else
      AState.Snapshot.AutoShedPriority := aspNonEssential;

    Q.Close;
    Result := True;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.LoadModules(ASlotID: Integer; var ASnap: TSimSnapshot);
var
  Q: TSQLQuery;
  Idx, LeakOrd: Integer;
  MT: TModuleType;
  fUID, fType, fGX, fGY, fRot, fInteg, fEff, fTemp, fCool, fPres, fO2P, fCO2: TField;
  fBattMax, fBatt, fPwr, fFold, fAutoTrk, fSolAng, fPump: TField;
  fO2S, fWat, fHyd, fSpare, fLeak, fLeakDet, fSev: TField;
begin
  ASnap.ModuleCount := 0;
  Q := FDB.CreateQuery(
    'SELECT module_uid, module_type_id, grid_x, grid_y, rotation_deg,' +
    '       integrity_pct, efficiency_pct, temperature_c, coolant_temp_c, pressure_kpa,' +
    '       o2_partial_kpa, co2_ppm, battery_max_kwh, battery_charge_kwh, power_enabled,' +
    '       is_folded, solar_auto_track, solar_angle_deg, pump_throttle,' +
    '       o2_stored_kg, water_stored_l, hydrazine_stored_kg, spare_parts_stored_kg,' +
    '       has_leak, leak_detected, leak_severity ' +
    'FROM station_modules WHERE slot_id = :slot_id ORDER BY module_uid ASC;'
  );
  try
    Q.ParamByName('slot_id').AsInteger := ASlotID;
    Q.Open;

    fUID     := Q.FieldByName('module_uid');
    fType    := Q.FieldByName('module_type_id');
    fGX      := Q.FieldByName('grid_x');
    fGY      := Q.FieldByName('grid_y');
    fRot     := Q.FieldByName('rotation_deg');
    fInteg   := Q.FieldByName('integrity_pct');
    fEff     := Q.FieldByName('efficiency_pct');
    fTemp    := Q.FieldByName('temperature_c');
    fCool    := Q.FieldByName('coolant_temp_c');
    fPres    := Q.FieldByName('pressure_kpa');
    fO2P     := Q.FieldByName('o2_partial_kpa');
    fCO2     := Q.FieldByName('co2_ppm');
    fBattMax := Q.FieldByName('battery_max_kwh');
    fBatt    := Q.FieldByName('battery_charge_kwh');
    fPwr     := Q.FieldByName('power_enabled');
    fFold    := Q.FieldByName('is_folded');
    fAutoTrk := Q.FieldByName('solar_auto_track');
    fSolAng  := Q.FieldByName('solar_angle_deg');
    fPump    := Q.FieldByName('pump_throttle');
    fO2S     := Q.FieldByName('o2_stored_kg');
    fWat     := Q.FieldByName('water_stored_l');
    fHyd     := Q.FieldByName('hydrazine_stored_kg');
    fSpare   := Q.FieldByName('spare_parts_stored_kg');
    fLeak    := Q.FieldByName('has_leak');
    fLeakDet := Q.FieldByName('leak_detected');
    fSev     := Q.FieldByName('leak_severity');

    while (not Q.EOF) and (ASnap.ModuleCount < MAX_STATION_MODULES) do
    begin
      if not TryCodeToModuleType(fType.AsString, MT) then
      begin
        Q.Next;
        Continue;
      end;

      Idx := ASnap.ModuleCount;
      FillChar(ASnap.Modules[Idx], SizeOf(TModuleStateRec), 0);
      with ASnap.Modules[Idx] do
      begin
        UID                := fUID.AsInteger;
        ModuleType         := MT;
        GridX              := fGX.AsInteger;
        GridY              := fGY.AsInteger;
        RotationDeg        := Single(fRot.AsFloat);
        SolarAutoTrack     := (fAutoTrk.AsInteger <> 0);
        SolarAngleDeg      := Single(fSolAng.AsFloat);
        IntegrityPct       := fInteg.AsFloat;
        EfficiencyPct      := fEff.AsFloat;
        TemperatureC       := fTemp.AsFloat;
        CoolantTempC       := fCool.AsFloat;
        PressureKpa        := fPres.AsFloat;
        O2PartialKpa       := fO2P.AsFloat;
        CO2Ppm             := fCO2.AsFloat;
        BatteryMaxKwh      := fBattMax.AsFloat;
        BatteryChargeKwh   := fBatt.AsFloat;
        PowerEnabled       := (fPwr.AsInteger <> 0);
        IsFolded           := (fFold.AsInteger <> 0);
        PumpThrottle       := fPump.AsFloat;
        O2StoredKg         := fO2S.AsFloat;
        WaterStoredL       := fWat.AsFloat;
        HydrazineStoredKg  := fHyd.AsFloat;
        SparePartsStoredKg := fSpare.AsFloat;
        HasLeak            := (fLeak.AsInteger <> 0);
        LeakDetected       := (fLeakDet.AsInteger <> 0);

        LeakOrd := fSev.AsInteger;
        if (LeakOrd >= Ord(Low(TLeakSeverity))) and (LeakOrd <= Ord(High(TLeakSeverity))) then
          LeakSeverity := TLeakSeverity(LeakOrd)
        else
          LeakSeverity := lsNone;
      end;

      Inc(ASnap.ModuleCount);
      Q.Next;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.LoadBulkheads(ASlotID: Integer; var ASnap: TSimSnapshot);
var
  Q: TSQLQuery;
  Idx: Integer;
  fID, fModA, fModB, fOpen, fSeal: TField;
begin
  ASnap.BulkheadCount := 0;
  Q := FDB.CreateQuery(
    'SELECT bulkhead_id, module_a_uid, module_b_uid, is_open, seal_integrity_pct ' +
    'FROM module_bulkheads WHERE slot_id = :slot_id ORDER BY bulkhead_id ASC;'
  );
  try
    Q.ParamByName('slot_id').AsInteger := ASlotID;
    Q.Open;

    fID   := Q.FieldByName('bulkhead_id');
    fModA := Q.FieldByName('module_a_uid');
    fModB := Q.FieldByName('module_b_uid');
    fOpen := Q.FieldByName('is_open');
    fSeal := Q.FieldByName('seal_integrity_pct');

    while (not Q.EOF) and (ASnap.BulkheadCount < MAX_BULKHEADS) do
    begin
      Idx := ASnap.BulkheadCount;
      with ASnap.Bulkheads[Idx] do
      begin
        BulkheadID       := fID.AsInteger;
        ModuleAUID       := fModA.AsInteger;
        ModuleBUID       := fModB.AsInteger;
        IsOpen           := (fOpen.AsInteger <> 0);
        SealIntegrityPct := fSeal.AsFloat;
      end;
      Inc(ASnap.BulkheadCount);
      Q.Next;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.LoadCrew(ASlotID: Integer; var ASnap: TSimSnapshot);
var
  Q: TSQLQuery;
  Idx, TaskOrd: Integer;
  fID, fName, fSpec, fCur, fTgt, fStam, fTask, fProg, fEVA, fShelt: TField;
begin
  ASnap.CrewCount := 0;
  Q := FDB.CreateQuery(
    'SELECT crew_id, crew_name, specialty, current_module_uid, target_module_uid,' +
    '       stamina_pct, task_type, task_progress_pct, is_eva, is_sheltered ' +
    'FROM crew_members WHERE slot_id = :slot_id ORDER BY crew_id ASC;'
  );
  try
    Q.ParamByName('slot_id').AsInteger := ASlotID;
    Q.Open;

    fID    := Q.FieldByName('crew_id');
    fName  := Q.FieldByName('crew_name');
    fSpec  := Q.FieldByName('specialty');
    fCur   := Q.FieldByName('current_module_uid');
    fTgt   := Q.FieldByName('target_module_uid');
    fStam  := Q.FieldByName('stamina_pct');
    fTask  := Q.FieldByName('task_type');
    fProg  := Q.FieldByName('task_progress_pct');
    fEVA   := Q.FieldByName('is_eva');
    fShelt := Q.FieldByName('is_sheltered');

    while (not Q.EOF) and (ASnap.CrewCount < MAX_CREW_MEMBERS) do
    begin
      Idx := ASnap.CrewCount;
      FillChar(ASnap.Crew[Idx], SizeOf(TCrewStateRec), 0);
      with ASnap.Crew[Idx] do
      begin
        CrewID           := fID.AsInteger;
        CrewName         := ShortString(Copy(fName.AsString, 1, 32));
        Specialty        := ShortString(Copy(fSpec.AsString, 1, 24));
        CurrentModuleUID := fCur.AsInteger;
        TargetModuleUID  := fTgt.AsInteger;
        StaminaPct       := fStam.AsFloat;
        TaskProgressPct  := fProg.AsFloat;
        IsEVA            := (fEVA.AsInteger <> 0);
        IsSheltered      := (fShelt.AsInteger <> 0);

        TaskOrd := fTask.AsInteger;
        if (TaskOrd >= Ord(Low(TCrewTaskType))) and (TaskOrd <= Ord(High(TCrewTaskType))) then
          TaskType := TCrewTaskType(TaskOrd)
        else
          TaskType := ctIdle;
      end;
      Inc(ASnap.CrewCount);
      Q.Next;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.LoadResearch(ASlotID: Integer; var ASnap: TSimSnapshot);
var
  Q: TSQLQuery;
  Idx: Integer;
  ReqMod: TModuleType;
  fID, fCode, fTitle, fReqMod, fProg, fAct, fComp: TField;
begin
  ASnap.ResearchCount := 0;
  Q := FDB.CreateQuery(
    'SELECT project_id, project_code, title, required_module_type,' +
    '       progress_pct, is_active, is_completed ' +
    'FROM research_projects WHERE slot_id = :slot_id ORDER BY project_id ASC;'
  );
  try
    Q.ParamByName('slot_id').AsInteger := ASlotID;
    Q.Open;

    fID     := Q.FieldByName('project_id');
    fCode   := Q.FieldByName('project_code');
    fTitle  := Q.FieldByName('title');
    fReqMod := Q.FieldByName('required_module_type');
    fProg   := Q.FieldByName('progress_pct');
    fAct    := Q.FieldByName('is_active');
    fComp   := Q.FieldByName('is_completed');

    while (not Q.EOF) and (ASnap.ResearchCount < MAX_RESEARCH_PROJECTS) do
    begin
      if not TryCodeToModuleType(fReqMod.AsString, ReqMod) then
        ReqMod := mtSciLab;

      Idx := ASnap.ResearchCount;
      with ASnap.Research[Idx] do
      begin
        ProjectID          := fID.AsInteger;
        ProjectCode        := ShortString(Copy(fCode.AsString, 1, 12));
        Title              := ShortString(Copy(fTitle.AsString, 1, 64));
        RequiredModuleType := ReqMod;
        ProgressPct        := fProg.AsFloat;
        IsActive           := (fAct.AsInteger <> 0);
        IsCompleted        := (fComp.AsInteger <> 0);
      end;
      Inc(ASnap.ResearchCount);
      Q.Next;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.LoadActiveEvents(ASlotID: Integer; var ASnap: TSimSnapshot);
var
  Q: TSQLQuery;
  Idx: Integer;
  ET: TEventType;
  fUID, fType, fSev, fTgt, fLead, fDur, fRisk: TField;
begin
  ASnap.ActiveEventCount := 0;
  Q := FDB.CreateQuery(
    'SELECT event_uid, event_type_id, severity, target_module_uid,' +
    '       lead_time_rem_sec, duration_rem_sec, collision_risk_pct ' +
    'FROM active_events WHERE slot_id = :slot_id ORDER BY event_uid ASC;'
  );
  try
    Q.ParamByName('slot_id').AsInteger := ASlotID;
    Q.Open;

    fUID  := Q.FieldByName('event_uid');
    fType := Q.FieldByName('event_type_id');
    fSev  := Q.FieldByName('severity');
    fTgt  := Q.FieldByName('target_module_uid');
    fLead := Q.FieldByName('lead_time_rem_sec');
    fDur  := Q.FieldByName('duration_rem_sec');
    fRisk := Q.FieldByName('collision_risk_pct');

    while (not Q.EOF) and (ASnap.ActiveEventCount < MAX_ACTIVE_EVENTS) do
    begin
      if not TryCodeToEventType(fType.AsString, ET) then
      begin
        Q.Next;
        Continue;
      end;

      Idx := ASnap.ActiveEventCount;
      with ASnap.ActiveEvents[Idx] do
      begin
        EventUID         := fUID.AsInteger;
        EventType        := ET;
        Severity         := fSev.AsInteger;
        TargetModuleUID  := fTgt.AsInteger;
        LeadTimeRemSec   := fLead.AsFloat;
        DurationRemSec   := fDur.AsFloat;
        CollisionRiskPct := fRisk.AsFloat;
        IsActive         := True;
      end;
      Inc(ASnap.ActiveEventCount);
      Q.Next;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.LoadEventCooldowns(ASlotID: Integer; var AState: TSaveGameState);
var
  Q: TSQLQuery;
  ET: TEventType;
  fType, fCD: TField;
begin
  for ET := Low(TEventType) to High(TEventType) do
    AState.EventCooldowns[ET] := 0.0;

  Q := FDB.CreateQuery(
    'SELECT event_type_id, cooldown_rem_sec ' +
    'FROM event_cooldowns WHERE slot_id = :slot_id;'
  );
  try
    Q.ParamByName('slot_id').AsInteger := ASlotID;
    Q.Open;

    fType := Q.FieldByName('event_type_id');
    fCD   := Q.FieldByName('cooldown_rem_sec');

    while not Q.EOF do
    begin
      if TryCodeToEventType(fType.AsString, ET) then
        AState.EventCooldowns[ET] := fCD.AsFloat;
      Q.Next;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.LoadTelemetryHistory(ASlotID: Integer; var ASnap: TSimSnapshot);
var
  Q: TSQLQuery;
  Sample: TTelemetrySampleRec;
  fElapsed, fGen, fLoad, fTemp, fO2: TField;
begin
  ASnap.TelemetryCount := 0;
  ASnap.TelemetryWriteIdx := 0;

  Q := FDB.CreateQuery(
    'SELECT sim_elapsed_sec, power_gen_kw, power_load_kw, max_temp_c, avg_o2_pct ' +
    'FROM (' +
    '  SELECT sim_elapsed_sec, power_gen_kw, power_load_kw, max_temp_c, avg_o2_pct ' +
    '  FROM telemetry_history WHERE slot_id = :slot_id ' +
    '  ORDER BY sim_elapsed_sec DESC LIMIT :max_rows' +
    ') ORDER BY sim_elapsed_sec ASC;'
  );
  try
    Q.ParamByName('slot_id').AsInteger  := ASlotID;
    Q.ParamByName('max_rows').AsInteger := MAX_TELEMETRY_SAMPLES;
    Q.Open;

    fElapsed := Q.FieldByName('sim_elapsed_sec');
    fGen     := Q.FieldByName('power_gen_kw');
    fLoad    := Q.FieldByName('power_load_kw');
    fTemp    := Q.FieldByName('max_temp_c');
    fO2      := Q.FieldByName('avg_o2_pct');

    while not Q.EOF do
    begin
      Sample.SimElapsedSec := SafeFloat(fElapsed.AsFloat, 0.0, 1e9, 0.0);
      Sample.PowerGenKw    := Single(SafeFloat(fGen.AsFloat, 0.0, 500.0, 0.0));
      Sample.PowerLoadKw   := Single(SafeFloat(fLoad.AsFloat, 0.0, 500.0, 0.0));
      Sample.MaxTempC      := Single(SafeFloat(fTemp.AsFloat, -100.0, 150.0, DEF_CABIN_TEMP_INIT_C));
      Sample.AvgO2Pct      := Single(SafeFloat(fO2.AsFloat, 0.0, 50.0, DEF_O2_PARTIAL_INIT_KPA));
      PushTelemetrySample(ASnap, Sample);
      Q.Next;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.LoadEventLogs(ASlotID: Integer; var AState: TSaveGameState);
var
  Q: TSQLQuery;
  Idx, SevOrd: Integer;
  fID, fTime, fSev, fMsg, fTgt: TField;
begin
  AState.LogCount := 0;
  Q := FDB.CreateQuery(
    'SELECT log_id, sim_time_label, severity, message, target_module_uid ' +
    'FROM (' +
    '  SELECT log_id, sim_time_label, severity, message, target_module_uid ' +
    '  FROM event_logs WHERE slot_id = :slot_id ' +
    '  ORDER BY log_id DESC LIMIT :max_rows' +
    ') ORDER BY log_id ASC;'
  );
  try
    Q.ParamByName('slot_id').AsInteger  := ASlotID;
    Q.ParamByName('max_rows').AsInteger := MAX_LOG_ENTRIES;
    Q.Open;

    fID   := Q.FieldByName('log_id');
    fTime := Q.FieldByName('sim_time_label');
    fSev  := Q.FieldByName('severity');
    fMsg  := Q.FieldByName('message');
    fTgt  := Q.FieldByName('target_module_uid');

    while (not Q.EOF) and (AState.LogCount < MAX_LOG_ENTRIES) do
    begin
      Idx := AState.LogCount;
      with AState.Logs[Idx] do
      begin
        LogID           := fID.AsInteger;
        SimTimeLabel    := ShortString(Copy(fTime.AsString, 1, 16));
        MessageText     := ShortString(Copy(fMsg.AsString, 1, 160));
        TargetModuleUID := fTgt.AsInteger;

        SevOrd := fSev.AsInteger;
        if (SevOrd >= Ord(Low(TAlertSeverity))) and (SevOrd <= Ord(High(TAlertSeverity))) then
          Severity := TAlertSeverity(SevOrd)
        else
          Severity := asInfo;
      end;
      Inc(AState.LogCount);
      Q.Next;
    end;
    Q.Close;
  finally
    Q.Free;
  end;
end;

procedure TSaveLoadService.RecomputeDerivedSnapshotFields(var ASnap: TSimSnapshot);
var
  DaySec: Int64;
  OrbitFrac, SunlitFrac: Double;
  I: Integer;
begin
  DaySec := Trunc(ASnap.SimElapsedSec) mod 86400;
  if DaySec < 0 then
    DaySec := 0;
  ASnap.SimHour   := Integer(DaySec div 3600);
  ASnap.SimMinute := Integer((DaySec mod 3600) div 60);

  OrbitFrac := (ASnap.OrbitAngleDeg - (360.0 * Int(ASnap.OrbitAngleDeg / 360.0))) / 360.0;
  if OrbitFrac < 0.0 then
    OrbitFrac := OrbitFrac + 1.0;

  SunlitFrac := DEF_SUNLIT_DURATION_SEC / DEF_ORBIT_DURATION_SEC;
  if OrbitFrac < SunlitFrac then
  begin
    ASnap.OrbitPhase := opSunlit;
    ASnap.PhaseRemainingSec := (SunlitFrac - OrbitFrac) * DEF_ORBIT_DURATION_SEC;
  end
  else
  begin
    ASnap.OrbitPhase := opEclipse;
    ASnap.PhaseRemainingSec := (1.0 - OrbitFrac) * DEF_ORBIT_DURATION_SEC;
  end;

  ASnap.CompletedExperiments := 0;
  for I := 0 to ASnap.ResearchCount - 1 do
    if ASnap.Research[I].IsCompleted then
      Inc(ASnap.CompletedExperiments);

  Inc(ASnap.TopologyVersion);
end;

function TSaveLoadService.SaveGame(
  ASlotID: Integer;
  const ASlotName: string;
  const AState: TSaveGameState
): Boolean;
var
  UidMap: TUidMapArray;
  HashStr: string;
begin
  Result := False;
  FLastError := '';

  if (FDB = nil) or (not FDB.IsConnected) then
  begin
    FLastError := 'SaveGame failed: database is not connected.';
    Exit;
  end;

  if (ASlotID < MIN_SAVE_SLOT_ID) or (ASlotID > MAX_SAVE_SLOT_ID) then
  begin
    FLastError := Format('SaveGame failed: slot ID must be between %d and %d.',
      [MIN_SAVE_SLOT_ID, MAX_SAVE_SLOT_ID]);
    Exit;
  end;

  HashStr := ComputeSaveIntegrityHash(AState);

  FDB.Lock;
  try
    if not FDB.BeginTransaction then
    begin
      FLastError := FDB.LastError;
      Exit;
    end;

    try
      ClearSlotData(ASlotID);
      SaveSlotHeader(ASlotID, ASlotName, AState, HashStr);
      SaveModules(ASlotID, AState.Snapshot, UidMap);
      SaveBulkheads(ASlotID, AState.Snapshot, UidMap);
      SaveCrew(ASlotID, AState.Snapshot, UidMap);
      SaveResearch(ASlotID, AState.Snapshot);
      SaveActiveEvents(ASlotID, AState.Snapshot, UidMap);
      SaveEventCooldowns(ASlotID, AState);
      SaveTelemetryHistory(ASlotID, AState.Snapshot);
      SaveEventLogs(ASlotID, AState, UidMap);

      Result := FDB.CommitTransaction;
      if not Result then
        FLastError := FDB.LastError;
    except
      on E: Exception do
      begin
        FDB.RollbackTransaction;
        FLastError := 'SaveGame transaction aborted: ' + E.Message;
        Result := False;
      end;
    end;
  finally
    FDB.Unlock;
  end;
end;

function TSaveLoadService.LoadGame(ASlotID: Integer; out AState: TSaveGameState): Boolean;
var
  StoredHash, CalcHash: string;
  StoredOfficial: Boolean;
begin
  Result := False;
  FLastError := '';
  InitEmptySaveGameState(AState);

  if (FDB = nil) or (not FDB.IsConnected) then
  begin
    FLastError := 'LoadGame failed: database is not connected.';
    Exit;
  end;

  if (ASlotID < MIN_SAVE_SLOT_ID) or (ASlotID > MAX_SAVE_SLOT_ID) then
  begin
    FLastError := 'LoadGame failed: slot ID out of valid range.';
    Exit;
  end;

  FDB.Lock;
  try
    if not FDB.BeginTransaction then
    begin
      FLastError := FDB.LastError;
      Exit;
    end;

    try
      if not LoadSlotHeader(ASlotID, AState, StoredHash, StoredOfficial) then
      begin
        FDB.RollbackTransaction;
        Exit(False);
      end;

      LoadModules(ASlotID, AState.Snapshot);
      LoadBulkheads(ASlotID, AState.Snapshot);
      LoadCrew(ASlotID, AState.Snapshot);
      LoadResearch(ASlotID, AState.Snapshot);
      LoadActiveEvents(ASlotID, AState.Snapshot);
      LoadEventCooldowns(ASlotID, AState);
      LoadTelemetryHistory(ASlotID, AState.Snapshot);
      LoadEventLogs(ASlotID, AState);

      SanitizeLoadedState(AState);

      // Verify salted SHA-256 signature (allow unsealed fresh seed slot at SimElapsedSec = 0)
      if (StoredHash = '') and (AState.Snapshot.SimElapsedSec <= 0.1) and StoredOfficial then
        AState.IntegrityState := isOfficial
      else
      begin
        CalcHash := ComputeSaveIntegrityHash(AState);
        if StoredOfficial and (StoredHash <> '') and (StoredHash = CalcHash) then
          AState.IntegrityState := isOfficial
        else
          AState.IntegrityState := isTamperedSave;
      end;

      RecomputeDerivedSnapshotFields(AState.Snapshot);

      FDB.RollbackTransaction;
      Result := True;
    except
      on E: Exception do
      begin
        FDB.RollbackTransaction;
        FLastError := 'LoadGame failed: ' + E.Message;
        Result := False;
      end;
    end;
  finally
    FDB.Unlock;
  end;
end;

function TSaveLoadService.DeleteSlot(ASlotID: Integer): Boolean;
begin
  Result := False;
  FLastError := '';

  if (FDB = nil) or (not FDB.IsConnected) then
  begin
    FLastError := 'DeleteSlot failed: database is not connected.';
    Exit;
  end;

  if (ASlotID < MIN_SAVE_SLOT_ID) or (ASlotID > MAX_SAVE_SLOT_ID) then
  begin
    FLastError := 'DeleteSlot failed: slot ID out of valid range.';
    Exit;
  end;

  FDB.Lock;
  try
    if not FDB.BeginTransaction then
    begin
      FLastError := FDB.LastError;
      Exit;
    end;

    try
      ClearSlotData(ASlotID);
      Result := FDB.CommitTransaction;
      if not Result then
        FLastError := FDB.LastError;
    except
      on E: Exception do
      begin
        FDB.RollbackTransaction;
        FLastError := 'DeleteSlot failed: ' + E.Message;
        Result := False;
      end;
    end;
  finally
    FDB.Unlock;
  end;
end;

function TSaveLoadService.SlotExists(ASlotID: Integer): Boolean;
var
  Q: TSQLQuery;
begin
  Result := False;
  if (FDB = nil) or (not FDB.IsConnected) then
    Exit;

  FDB.Lock;
  try
    if not FDB.BeginTransaction then
      Exit;
    Q := FDB.CreateQuery('SELECT 1 FROM save_slots WHERE slot_id = :slot_id LIMIT 1;');
    try
      try
        Q.ParamByName('slot_id').AsInteger := ASlotID;
        Q.Open;
        Result := not Q.EOF;
        Q.Close;
      except
        on E: Exception do
          FLastError := 'SlotExists check failed: ' + E.Message;
      end;
    finally
      Q.Free;
      FDB.RollbackTransaction;
    end;
  finally
    FDB.Unlock;
  end;
end;

function TSaveLoadService.ListSaveSlots(out ASlots: TSaveSlotInfoArray): Boolean;
var
  Q: TSQLQuery;
  Count: Integer;
  Scen: TOrbitScenarioType;
  fID, fName, fScen, fDay, fElap, fAlt, fScore, fSafe, fOff, fUpd: TField;
begin
  SetLength(ASlots, 0);
  Result := False;
  FLastError := '';

  if (FDB = nil) or (not FDB.IsConnected) then
  begin
    FLastError := 'ListSaveSlots failed: database is not connected.';
    Exit;
  end;

  FDB.Lock;
  try
    if not FDB.BeginTransaction then
    begin
      FLastError := FDB.LastError;
      Exit;
    end;

    Q := FDB.CreateQuery(
      'SELECT slot_id, slot_name, orbit_scenario_id, sim_day, sim_elapsed_sec,' +
      '       altitude_km, mission_score, safety_index_pct, is_official, updated_at ' +
      'FROM save_slots ORDER BY slot_id ASC;'
    );
    try
      try
        Q.Open;
        fID    := Q.FieldByName('slot_id');
        fName  := Q.FieldByName('slot_name');
        fScen  := Q.FieldByName('orbit_scenario_id');
        fDay   := Q.FieldByName('sim_day');
        fElap  := Q.FieldByName('sim_elapsed_sec');
        fAlt   := Q.FieldByName('altitude_km');
        fScore := Q.FieldByName('mission_score');
        fSafe  := Q.FieldByName('safety_index_pct');
        fOff   := Q.FieldByName('is_official');
        fUpd   := Q.FieldByName('updated_at');

        Count := 0;
        while not Q.EOF do
        begin
          if Count >= Length(ASlots) then
            SetLength(ASlots, Count + 8);

          ASlots[Count].SlotID         := fID.AsInteger;
          ASlots[Count].SlotName       := fName.AsString;
          if TryCodeToScenarioType(fScen.AsString, Scen) then
            ASlots[Count].ScenarioType := Scen
          else
            ASlots[Count].ScenarioType := osNominal;
          ASlots[Count].SimDay         := fDay.AsInteger;
          ASlots[Count].SimElapsedSec  := fElap.AsFloat;
          ASlots[Count].AltitudeKm     := fAlt.AsFloat;
          ASlots[Count].MissionScore   := fScore.AsInteger;
          ASlots[Count].SafetyIndexPct := fSafe.AsFloat;
          ASlots[Count].IsOfficial     := (fOff.AsInteger <> 0);
          ASlots[Count].UpdatedAt      := fUpd.AsString;
          Inc(Count);
          Q.Next;
        end;
        SetLength(ASlots, Count);
        Q.Close;
        Result := True;
      except
        on E: Exception do
        begin
          FLastError := 'ListSaveSlots failed: ' + E.Message;
          SetLength(ASlots, 0);
        end;
      end;
    finally
      Q.Free;
      FDB.RollbackTransaction;
    end;
  finally
    FDB.Unlock;
  end;
end;

end.
