unit uDatabaseManager;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  SysUtils,
  SyncObjs,
  ctypes,
  DB,
  SQLDB,
  SQLite3Conn,
  sqlite3dyn,
  uConstants;

type
  { TDatabaseManager
    Thread-safe SQLite3 connection manager for HELIOS-IV.
    Loads sqlite3.dll explicitly, enforces hardened WAL & security pragmas,
    verifies schema v2 readiness (auto-backing up incompatible v1 DBs),
    and provides prepared TSQLQuery factories for TSaveLoadService. }
  TDatabaseManager = class
  private
    FLock: TCriticalSection;
    FConn: TSQLite3Connection;
    FTrans: TSQLTransaction;
    FDatabasePath: string;
    FDllPath: string;
    FLastError: string;
    FLibraryLoaded: Boolean;

    function GetIsConnected: Boolean;
    function GetInTransaction: Boolean;
    function GetLastError: string;
    function LoadSQLiteLibrary: Boolean;
    function ApplyConnectionPragmas: Boolean;
    function CheckDatabaseIntegrity: Boolean;
    function ExecNativeSQL(const ASqlUtf8: UTF8String): Boolean;
    function ReadUtf8FileStripBOM(const AFilePath: string; out AContent: UTF8String): Boolean;
    function IsSchemaV2Ready: Boolean;
    function BackupAndResetDatabase: Boolean;
  public
    constructor Create(const ADllPath: string = '');
    destructor Destroy; override;

    // Opens (or creates) the SQLite database file and applies hardened WAL pragmas.
    function Open(const ADatabasePath: string): Boolean;

    // Flushes WAL, closes active transactions, and disconnects cleanly.
    procedure Close;

    // Ensures schema v2 tables/columns exist; auto-migrates legacy v1 DBs safely.
    function EnsureSchemaInitialized(const ASchemaFilePath: string): Boolean;

    // Executes a multi-statement SQL script natively via sqlite3_exec (must not be in transaction).
    function ExecuteScript(const ASqlScript: UTF8String): Boolean;

    // Executes a single non-query SQL statement (uses active transaction if open).
    function ExecuteSQL(const ASql: string): Boolean;

    // Explicit transaction control for atomic multi-table save operations.
    function BeginTransaction: Boolean;
    function CommitTransaction: Boolean;
    procedure RollbackTransaction;

    // Factory for caller-owned parameterized TSQLQuery bound to this connection.
    function CreateQuery(const ASql: string = ''): TSQLQuery;

    // Lightweight metadata and scalar lookup helpers.
    function TableExists(const ATableName: string): Boolean;
    function ColumnExists(const ATableName, AColumnName: string): Boolean;
    function GetScalarInt(const ASql: string; ADefault: Integer = 0): Integer;
    function GetScalarFloat(const ASql: string; ADefault: Double = 0.0): Double;
    function GetScalarString(const ASql: string; const ADefault: string = ''): string;

    // Performs WAL checkpoint and VACUUM to keep database footprint minimal.
    function CompactDatabase: Boolean;

    // Explicit lock helpers for multi-statement atomic blocks in TSaveLoadService.
    procedure Lock; inline;
    procedure Unlock; inline;

    property IsConnected: Boolean read GetIsConnected;
    property InTransaction: Boolean read GetInTransaction;
    property DatabasePath: string read FDatabasePath;
    property LastError: string read GetLastError;
    property Connection: TSQLite3Connection read FConn;
    property Transaction: TSQLTransaction read FTrans;
  end;

implementation

const
  SQLITE_BUSY_TIMEOUT_MS = 5000;
  MAX_SCHEMA_FILE_BYTES  = 1024 * 1024; // 1 MB safety cap

{ TDatabaseManager }

constructor TDatabaseManager.Create(const ADllPath: string);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FConn := TSQLite3Connection.Create(nil);
  FTrans := TSQLTransaction.Create(nil);

  // Default to rollback on unexpected disconnect so partial saves never corrupt data
  FTrans.Action := caRollback;
  FTrans.DataBase := FConn;
  FConn.Transaction := FTrans;
  FConn.CharSet := 'UTF8';

  if ADllPath <> '' then
    FDllPath := ADllPath
  else
    FDllPath := ExtractFilePath(ParamStr(0)) + 'sqlite3.dll';

  FDatabasePath := '';
  FLastError := '';
  FLibraryLoaded := False;
end;

destructor TDatabaseManager.Destroy;
begin
  Close;
  FTrans.Free;
  FConn.Free;
  if FLibraryLoaded then
  begin
    ReleaseSQLite;
    FLibraryLoaded := False;
  end;
  FLock.Free;
  inherited Destroy;
end;

function TDatabaseManager.GetIsConnected: Boolean;
begin
  FLock.Acquire;
  try
    Result := FConn.Connected;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.GetInTransaction: Boolean;
begin
  FLock.Acquire;
  try
    Result := FTrans.Active;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.GetLastError: string;
begin
  FLock.Acquire;
  try
    Result := FLastError;
  finally
    FLock.Release;
  end;
end;

procedure TDatabaseManager.Lock;
begin
  FLock.Acquire;
end;

procedure TDatabaseManager.Unlock;
begin
  FLock.Release;
end;

function TDatabaseManager.LoadSQLiteLibrary: Boolean;
begin
  if FLibraryLoaded then
    Exit(True);

  try
    if FileExists(FDllPath) then
      InitializeSQLite(UnicodeString(FDllPath))
    else
      InitializeSQLite;

    FLibraryLoaded := True;
    Result := True;
  except
    on E: Exception do
    begin
      FLastError := 'Failed to load sqlite3.dll (' + FDllPath + '): ' + E.Message;
      Result := False;
    end;
  end;
end;

function TDatabaseManager.ExecNativeSQL(const ASqlUtf8: UTF8String): Boolean;
var
  ErrMsg: PAnsiChar;
  RC: cint;
begin
  Result := False;
  if (not FConn.Connected) or (FConn.Handle = nil) then
  begin
    FLastError := 'Database connection is not active.';
    Exit;
  end;

  if not Assigned(sqlite3_exec) then
  begin
    FLastError := 'sqlite3_exec entry point unavailable in loaded DLL.';
    Exit;
  end;

  ErrMsg := nil;
  RC := sqlite3_exec(Psqlite3(FConn.Handle), PAnsiChar(ASqlUtf8), nil, nil, @ErrMsg);
  if RC = SQLITE_OK then
    Result := True
  else
  begin
    if ErrMsg <> nil then
    begin
      FLastError := 'SQLite error (' + IntToStr(RC) + '): ' + string(ErrMsg);
      if Assigned(sqlite3_free) then
        sqlite3_free(ErrMsg);
    end
    else
      FLastError := 'SQLite error code: ' + IntToStr(RC);
  end;
end;

function TDatabaseManager.ApplyConnectionPragmas: Boolean;
const
  PRAGMA_INIT_SQL: UTF8String =
    'PRAGMA foreign_keys = ON;' + LineEnding +
    'PRAGMA trusted_schema = OFF;' + LineEnding +
    'PRAGMA cell_size_check = ON;' + LineEnding +
    'PRAGMA journal_mode = WAL;' + LineEnding +
    'PRAGMA synchronous = NORMAL;' + LineEnding +
    'PRAGMA temp_store = MEMORY;' + LineEnding +
    'PRAGMA cache_size = -8000;'; // 8 MB page cache
begin
  if Assigned(sqlite3_busy_timeout) and (FConn.Handle <> nil) then
    sqlite3_busy_timeout(Psqlite3(FConn.Handle), SQLITE_BUSY_TIMEOUT_MS);

  Result := ExecNativeSQL(PRAGMA_INIT_SQL);
end;

function TDatabaseManager.CheckDatabaseIntegrity: Boolean;
var
  Res: string;
begin
  Res := LowerCase(Trim(GetScalarString('PRAGMA quick_check(1);', '')));
  Result := (Res = 'ok');
  if not Result then
    FLastError := 'SQLite integrity check failed: ' + Res;
end;

function TDatabaseManager.ReadUtf8FileStripBOM(
  const AFilePath: string;
  out AContent: UTF8String
): Boolean;
var
  FS: TFileStream;
  RawBytes: RawByteString;
  Size: Int64;
begin
  AContent := '';
  Result := False;
  if not FileExists(AFilePath) then
  begin
    FLastError := 'SQL schema file not found: ' + AFilePath;
    Exit;
  end;

  try
    FS := TFileStream.Create(AFilePath, fmOpenRead or fmShareDenyWrite);
    try
      Size := FS.Size;
      if (Size <= 0) or (Size > MAX_SCHEMA_FILE_BYTES) then
      begin
        FLastError := 'SQL schema file size out of safe bounds.';
        Exit;
      end;

      SetLength(RawBytes, Size);
      FS.ReadBuffer(RawBytes[1], Size);
      // Strip UTF-8 BOM if present so sqlite3_exec parses the first statement cleanly
      if (Size >= 3) and
         (Byte(RawBytes[1]) = $EF) and
         (Byte(RawBytes[2]) = $BB) and
         (Byte(RawBytes[3]) = $BF) then
        Delete(RawBytes, 1, 3);
      AContent := UTF8String(RawBytes);
      Result := True;
    finally
      FS.Free;
    end;
  except
    on E: Exception do
      FLastError := 'Failed reading SQL file: ' + E.Message;
  end;
end;

function TDatabaseManager.IsSchemaV2Ready: Boolean;
begin
  Result := TableExists('save_slots') and
            TableExists('station_modules') and
            ColumnExists('save_slots', 'integrity_hash') and
            ColumnExists('save_slots', 'schema_version') and
            ColumnExists('station_modules', 'coolant_temp_c');
end;

function TDatabaseManager.BackupAndResetDatabase: Boolean;
var
  BackupPath: string;
begin
  Result := False;
  if FDatabasePath = '' then
    Exit;

  Close;

  if FileExists(FDatabasePath) then
  begin
    BackupPath := FDatabasePath + '.v1.bak';
    if FileExists(BackupPath) then
      DeleteFile(BackupPath);
    RenameFile(FDatabasePath, BackupPath);
  end;
  if FileExists(FDatabasePath + '-wal') then
    DeleteFile(FDatabasePath + '-wal');
  if FileExists(FDatabasePath + '-shm') then
    DeleteFile(FDatabasePath + '-shm');

  Result := Open(FDatabasePath);
end;

function TDatabaseManager.Open(const ADatabasePath: string): Boolean;
var
  DirPath: string;
begin
  Result := False;
  FLock.Acquire;
  try
    Close;
    FLastError := '';

    if not LoadSQLiteLibrary then
      Exit;

    DirPath := ExtractFileDir(ADatabasePath);
    if (DirPath <> '') and (not DirectoryExists(DirPath)) then
      ForceDirectories(DirPath);

    FDatabasePath := ADatabasePath;
    FConn.DatabaseName := FDatabasePath;

    try
      FConn.Connected := True;
      // Ensure no implicit transaction is open before applying WAL pragmas
      if FTrans.Active then
        FTrans.Rollback;

      if not ApplyConnectionPragmas then
      begin
        Close;
        Exit;
      end;

      if not CheckDatabaseIntegrity then
      begin
        Close;
        Exit;
      end;

      Result := True;
    except
      on E: Exception do
      begin
        FLastError := 'Failed to open SQLite database: ' + E.Message;
        Close;
      end;
    end;
  finally
    FLock.Release;
  end;
end;

procedure TDatabaseManager.Close;
begin
  FLock.Acquire;
  try
    if FTrans.Active then
    begin
      try
        FTrans.Rollback;
      except
        // Suppress disconnect rollback exceptions during shutdown
      end;
    end;

    if FConn.Connected then
    begin
      try
        // Flush WAL frames back into main DB file cleanly before disconnect
        ExecNativeSQL('PRAGMA wal_checkpoint(TRUNCATE);');
      except
      end;

      try
        FConn.Connected := False;
      except
        // Suppress close exceptions during shutdown
      end;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.EnsureSchemaInitialized(const ASchemaFilePath: string): Boolean;
var
  ScriptSql: UTF8String;
begin
  Result := False;
  FLock.Acquire;
  try
    if not FConn.Connected then
    begin
      FLastError := 'Cannot initialize schema: database not connected.';
      Exit;
    end;

    // Fast path: verify v2 schema tables and integrity columns already exist
    if IsSchemaV2Ready then
      Exit(True);

    // Legacy v1 DB detected: archive backup and rebuild clean v2 database
    if TableExists('save_slots') then
    begin
      if not BackupAndResetDatabase then
        Exit;
    end;

    if not ReadUtf8FileStripBOM(ASchemaFilePath, ScriptSql) then
      Exit;

    Result := ExecuteScript(ScriptSql);
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.ExecuteScript(const ASqlScript: UTF8String): Boolean;
begin
  Result := False;
  FLock.Acquire;
  try
    if not FConn.Connected then
    begin
      FLastError := 'Cannot execute script: database not connected.';
      Exit;
    end;

    if FTrans.Active then
    begin
      FLastError := 'ExecuteScript cannot run while an explicit transaction is active.';
      Exit;
    end;

    Result := ExecNativeSQL(ASqlScript);
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.ExecuteSQL(const ASql: string): Boolean;
begin
  Result := False;
  FLock.Acquire;
  try
    if not FConn.Connected then
    begin
      FLastError := 'Cannot execute SQL: database not connected.';
      Exit;
    end;

    try
      if FTrans.Active then
      begin
        FConn.ExecuteDirect(ASql);
        Result := True;
      end
      else
        Result := ExecNativeSQL(UTF8String(ASql));
    except
      on E: Exception do
        FLastError := 'SQL execution error: ' + E.Message;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.BeginTransaction: Boolean;
begin
  Result := False;
  FLock.Acquire;
  try
    if not FConn.Connected then
    begin
      FLastError := 'Cannot begin transaction: database not connected.';
      Exit;
    end;

    if FTrans.Active then
      Exit(True);

    try
      FTrans.StartTransaction;
      Result := True;
    except
      on E: Exception do
        FLastError := 'Failed to start transaction: ' + E.Message;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.CommitTransaction: Boolean;
begin
  Result := False;
  FLock.Acquire;
  try
    if not FTrans.Active then
      Exit(True);

    try
      FTrans.Commit;
      Result := True;
    except
      on E: Exception do
      begin
        FLastError := 'Failed to commit transaction: ' + E.Message;
        try
          FTrans.Rollback;
        except
        end;
      end;
    end;
  finally
    FLock.Release;
  end;
end;

procedure TDatabaseManager.RollbackTransaction;
begin
  FLock.Acquire;
  try
    if FTrans.Active then
    begin
      try
        FTrans.Rollback;
      except
      end;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.CreateQuery(const ASql: string): TSQLQuery;
begin
  Result := TSQLQuery.Create(nil);
  Result.DataBase := FConn;
  Result.Transaction := FTrans;
  Result.UniDirectional := True; // Avoid unnecessary client-side row buffering
  if ASql <> '' then
    Result.SQL.Text := ASql;
end;

function TDatabaseManager.TableExists(const ATableName: string): Boolean;
var
  Q: TSQLQuery;
  StartedLocalTrans: Boolean;
begin
  Result := False;
  FLock.Acquire;
  try
    if not FConn.Connected then
      Exit;

    StartedLocalTrans := not FTrans.Active;
    Q := CreateQuery('SELECT 1 FROM sqlite_master WHERE type = ''table'' AND name = :tbl LIMIT 1;');
    try
      try
        Q.ParamByName('tbl').AsString := ATableName;
        Q.Open;
        Result := not Q.EOF;
        Q.Close;
      except
        on E: Exception do
          FLastError := 'TableExists check failed: ' + E.Message;
      end;
    finally
      Q.Free;
      if StartedLocalTrans and FTrans.Active then
        FTrans.Rollback;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.ColumnExists(const ATableName, AColumnName: string): Boolean;
var
  Q: TSQLQuery;
  StartedLocalTrans: Boolean;
begin
  Result := False;
  FLock.Acquire;
  try
    if not FConn.Connected then
      Exit;

    StartedLocalTrans := not FTrans.Active;
    Q := CreateQuery('SELECT 1 FROM pragma_table_info(:tbl) WHERE name = :col LIMIT 1;');
    try
      try
        Q.ParamByName('tbl').AsString := ATableName;
        Q.ParamByName('col').AsString := AColumnName;
        Q.Open;
        Result := not Q.EOF;
        Q.Close;
      except
        on E: Exception do
          FLastError := 'ColumnExists check failed: ' + E.Message;
      end;
    finally
      Q.Free;
      if StartedLocalTrans and FTrans.Active then
        FTrans.Rollback;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.GetScalarInt(const ASql: string; ADefault: Integer): Integer;
var
  Q: TSQLQuery;
  StartedLocalTrans: Boolean;
begin
  Result := ADefault;
  FLock.Acquire;
  try
    if not FConn.Connected then
      Exit;

    StartedLocalTrans := not FTrans.Active;
    Q := CreateQuery(ASql);
    try
      try
        Q.Open;
        if (not Q.EOF) and (not Q.Fields[0].IsNull) then
          Result := Q.Fields[0].AsInteger;
        Q.Close;
      except
        on E: Exception do
          FLastError := 'GetScalarInt failed: ' + E.Message;
      end;
    finally
      Q.Free;
      if StartedLocalTrans and FTrans.Active then
        FTrans.Rollback;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.GetScalarFloat(const ASql: string; ADefault: Double): Double;
var
  Q: TSQLQuery;
  StartedLocalTrans: Boolean;
begin
  Result := ADefault;
  FLock.Acquire;
  try
    if not FConn.Connected then
      Exit;

    StartedLocalTrans := not FTrans.Active;
    Q := CreateQuery(ASql);
    try
      try
        Q.Open;
        if (not Q.EOF) and (not Q.Fields[0].IsNull) then
          Result := Q.Fields[0].AsFloat;
        Q.Close;
      except
        on E: Exception do
          FLastError := 'GetScalarFloat failed: ' + E.Message;
      end;
    finally
      Q.Free;
      if StartedLocalTrans and FTrans.Active then
        FTrans.Rollback;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.GetScalarString(const ASql: string; const ADefault: string): string;
var
  Q: TSQLQuery;
  StartedLocalTrans: Boolean;
begin
  Result := ADefault;
  FLock.Acquire;
  try
    if not FConn.Connected then
      Exit;

    StartedLocalTrans := not FTrans.Active;
    Q := CreateQuery(ASql);
    try
      try
        Q.Open;
        if (not Q.EOF) and (not Q.Fields[0].IsNull) then
          Result := Q.Fields[0].AsString;
        Q.Close;
      except
        on E: Exception do
          FLastError := 'GetScalarString failed: ' + E.Message;
      end;
    finally
      Q.Free;
      if StartedLocalTrans and FTrans.Active then
        FTrans.Rollback;
    end;
  finally
    FLock.Release;
  end;
end;

function TDatabaseManager.CompactDatabase: Boolean;
begin
  Result := False;
  FLock.Acquire;
  try
    if (not FConn.Connected) or FTrans.Active then
      Exit;

    Result := ExecNativeSQL('PRAGMA wal_checkpoint(TRUNCATE); VACUUM;');
  finally
    FLock.Release;
  end;
end;

end.
