unit bass;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  SysUtils,
  DynLibs;

const
  BASS_DLL_NAME = 'bass.dll';
  BASSVERSION   = $204; // BASS 2.4 API version

  // Error codes returned by BASS_ErrorGetCode
  BASS_OK                 = 0;
  BASS_ERROR_MEM          = 1;
  BASS_ERROR_FILEOPEN     = 2;
  BASS_ERROR_DRIVER       = 3;
  BASS_ERROR_BUFLOST      = 4;
  BASS_ERROR_HANDLE       = 5;
  BASS_ERROR_FORMAT       = 6;
  BASS_ERROR_POSITION     = 7;
  BASS_ERROR_INIT         = 8;
  BASS_ERROR_START        = 9;
  BASS_ERROR_ALREADY      = 14;
  BASS_ERROR_NOCHAN       = 18;
  BASS_ERROR_ILLTYPE      = 19;
  BASS_ERROR_ILLPARAM     = 20;
  BASS_ERROR_NO3D         = 21;
  BASS_ERROR_NOEAX        = 22;
  BASS_ERROR_DEVICE       = 23;
  BASS_ERROR_NOPLAY       = 24;
  BASS_ERROR_FREQ         = 25;
  BASS_ERROR_NOTFILE      = 27;
  BASS_ERROR_NOHW         = 29;
  BASS_ERROR_EMPTY        = 31;
  BASS_ERROR_NONET        = 32;
  BASS_ERROR_CREATE       = 33;
  BASS_ERROR_NOFX         = 34;
  BASS_ERROR_NOTAVAIL     = 37;
  BASS_ERROR_DECODE       = 38;
  BASS_ERROR_DX           = 39;
  BASS_ERROR_TIMEOUT      = 40;
  BASS_ERROR_FILEFORM     = 41;
  BASS_ERROR_SPEAKER      = 42;
  BASS_ERROR_VERSION      = 43;
  BASS_ERROR_CODEC        = 44;
  BASS_ERROR_ENDED        = 45;
  BASS_ERROR_BUSY         = 46;
  BASS_ERROR_UNSTREAMABLE = 47;
  BASS_ERROR_UNKNOWN      = -1;

  // BASS_SetConfig / BASS_GetConfig options
  BASS_CONFIG_BUFFER       = 0;
  BASS_CONFIG_UPDATEPERIOD = 1;
  BASS_CONFIG_GVOL_SAMPLE  = 4;
  BASS_CONFIG_GVOL_STREAM  = 5;
  BASS_CONFIG_GVOL_MUSIC   = 6;
  BASS_CONFIG_PAUSE_NOPLAY = 13;
  BASS_CONFIG_DEV_BUFFER   = 27;
  BASS_CONFIG_DEV_DEFAULT  = 36;
  BASS_CONFIG_UNICODE      = 42;

  // BASS_Init flags
  BASS_DEVICE_8BITS   = 1;
  BASS_DEVICE_MONO    = 2;
  BASS_DEVICE_3D      = 4;
  BASS_DEVICE_16BITS  = 8;
  BASS_DEVICE_LATENCY = $100;
  BASS_DEVICE_FREQ    = $4000;
  BASS_DEVICE_STEREO  = $8000;

  // Sample & stream flags
  BASS_SAMPLE_8BITS     = 1;
  BASS_SAMPLE_FLOAT     = 256;
  BASS_SAMPLE_MONO      = 2;
  BASS_SAMPLE_LOOP      = 4;
  BASS_SAMPLE_3D        = 8;
  BASS_SAMPLE_SOFTWARE  = 16;
  BASS_SAMPLE_MUTEMAX   = 32;
  BASS_SAMPLE_VAM       = 64;
  BASS_SAMPLE_FX        = 128;
  BASS_SAMPLE_OVER_VOL  = $10000;  // Override lowest volume channel
  BASS_SAMPLE_OVER_POS  = $20000;  // Override longest playing channel
  BASS_SAMPLE_OVER_DIST = $30000;  // Override furthest from listener

  BASS_STREAM_PRESCAN  = $20000;
  BASS_STREAM_AUTOFREE = $40000;
  BASS_STREAM_DECODE   = $200000;
  BASS_UNICODE         = DWORD($80000000);

  // BASS_SampleGetChannel flags (BASS 2.4.16+)
  BASS_SAMCHAN_NEW    = 1;
  BASS_SAMCHAN_STREAM = 2;

  // BASS_ChannelIsActive return values
  BASS_ACTIVE_STOPPED       = 0;
  BASS_ACTIVE_PLAYING       = 1;
  BASS_ACTIVE_STALLED       = 2;
  BASS_ACTIVE_PAUSED        = 3;
  BASS_ACTIVE_PAUSED_DEVICE = 4;

  // Channel attributes
  BASS_ATTRIB_FREQ     = 1;
  BASS_ATTRIB_VOL      = 2;
  BASS_ATTRIB_PAN      = 3;
  BASS_ATTRIB_EAXMIX   = 4;
  BASS_ATTRIB_NOBUFFER = 5;
  BASS_ATTRIB_CPU      = 7;
  BASS_ATTRIB_SRC      = 8;
  BASS_ATTRIB_NORAMP   = 11;

  // Position modes
  BASS_POS_BYTE = 0;

type
  QWORD    = UInt64;
  HSAMPLE  = DWORD;
  HCHANNEL = DWORD;
  HSTREAM  = DWORD;
  HMUSIC   = DWORD;

  // Win32 stdcall API function pointer types for dynamic DLL binding
  TBASS_GetVersion           = function: DWORD; stdcall;
  TBASS_ErrorGetCode         = function: LongInt; stdcall;
  TBASS_SetConfig            = function(option, value: DWORD): BOOL; stdcall;
  TBASS_GetConfig            = function(option: DWORD): DWORD; stdcall;
  TBASS_Init                 = function(device: LongInt; freq, flags: DWORD; win: HWND; clsid: Pointer): BOOL; stdcall;
  TBASS_Free                 = function: BOOL; stdcall;
  TBASS_Start                = function: BOOL; stdcall;
  TBASS_Stop                 = function: BOOL; stdcall;
  TBASS_Pause                = function: BOOL; stdcall;
  TBASS_SetVolume            = function(volume: Single): BOOL; stdcall;
  TBASS_GetVolume            = function: Single; stdcall;

  TBASS_StreamCreateFile     = function(mem: BOOL; f: Pointer; offset, length: QWORD; flags: DWORD): HSTREAM; stdcall;
  TBASS_StreamFree           = function(handle: HSTREAM): BOOL; stdcall;

  TBASS_SampleLoad           = function(mem: BOOL; f: Pointer; offset: QWORD; length, max, flags: DWORD): HSAMPLE; stdcall;
  TBASS_SampleFree           = function(handle: HSAMPLE): BOOL; stdcall;
  TBASS_SampleGetChannel     = function(handle: HSAMPLE; flags: DWORD): HCHANNEL; stdcall;
  TBASS_SampleStop           = function(handle: HSAMPLE): BOOL; stdcall;

  TBASS_ChannelPlay          = function(handle: DWORD; restart: BOOL): BOOL; stdcall;
  TBASS_ChannelStop          = function(handle: DWORD): BOOL; stdcall;
  TBASS_ChannelPause         = function(handle: DWORD): BOOL; stdcall;
  TBASS_ChannelIsActive      = function(handle: DWORD): DWORD; stdcall;
  TBASS_ChannelFlags         = function(handle, flags, mask: DWORD): DWORD; stdcall;
  TBASS_ChannelSetAttribute  = function(handle, attrib: DWORD; value: Single): BOOL; stdcall;
  TBASS_ChannelGetAttribute  = function(handle, attrib: DWORD; var value: Single): BOOL; stdcall;
  TBASS_ChannelSlideAttribute = function(handle, attrib: DWORD; value: Single; time: DWORD): BOOL; stdcall;
  TBASS_ChannelIsSliding     = function(handle, attrib: DWORD): BOOL; stdcall;
  TBASS_ChannelSetPosition   = function(handle: DWORD; pos: QWORD; mode: DWORD): BOOL; stdcall;
  TBASS_ChannelGetPosition   = function(handle, mode: DWORD): QWORD; stdcall;
  TBASS_ChannelGetLength     = function(handle, mode: DWORD): QWORD; stdcall;

var
  // Exported BASS 2.4 function pointers (bound at runtime by LoadBASSLibrary)
  BASS_GetVersion:            TBASS_GetVersion = nil;
  BASS_ErrorGetCode:          TBASS_ErrorGetCode = nil;
  BASS_SetConfig:             TBASS_SetConfig = nil;
  BASS_GetConfig:             TBASS_GetConfig = nil;
  BASS_Init:                  TBASS_Init = nil;
  BASS_Free:                  TBASS_Free = nil;
  BASS_Start:                 TBASS_Start = nil;
  BASS_Stop:                  TBASS_Stop = nil;
  BASS_Pause:                 TBASS_Pause = nil;
  BASS_SetVolume:             TBASS_SetVolume = nil;
  BASS_GetVolume:             TBASS_GetVolume = nil;

  BASS_StreamCreateFile:      TBASS_StreamCreateFile = nil;
  BASS_StreamFree:            TBASS_StreamFree = nil;

  BASS_SampleLoad:            TBASS_SampleLoad = nil;
  BASS_SampleFree:            TBASS_SampleFree = nil;
  BASS_SampleGetChannel:      TBASS_SampleGetChannel = nil;
  BASS_SampleStop:            TBASS_SampleStop = nil;

  BASS_ChannelPlay:           TBASS_ChannelPlay = nil;
  BASS_ChannelStop:           TBASS_ChannelStop = nil;
  BASS_ChannelPause:          TBASS_ChannelPause = nil;
  BASS_ChannelIsActive:       TBASS_ChannelIsActive = nil;
  BASS_ChannelFlags:          TBASS_ChannelFlags = nil;
  BASS_ChannelSetAttribute:   TBASS_ChannelSetAttribute = nil;
  BASS_ChannelGetAttribute:   TBASS_ChannelGetAttribute = nil;
  BASS_ChannelSlideAttribute: TBASS_ChannelSlideAttribute = nil;
  BASS_ChannelIsSliding:      TBASS_ChannelIsSliding = nil;
  BASS_ChannelSetPosition:    TBASS_ChannelSetPosition = nil;
  BASS_ChannelGetPosition:    TBASS_ChannelGetPosition = nil;
  BASS_ChannelGetLength:      TBASS_ChannelGetLength = nil;

// Dynamic loader API (prevents hard startup crash if bass.dll is absent)
function LoadBASSLibrary(const ADllPath: string = ''): Boolean;
procedure UnloadBASSLibrary;
function IsBASSLoaded: Boolean; inline;
function BASS_ErrorToString(AErrorCode: LongInt): string;

implementation

var
  GBassLibHandle: TLibHandle = NilHandle;

procedure ClearFunctionPointers;
begin
  BASS_GetVersion            := nil;
  BASS_ErrorGetCode          := nil;
  BASS_SetConfig             := nil;
  BASS_GetConfig             := nil;
  BASS_Init                  := nil;
  BASS_Free                  := nil;
  BASS_Start                 := nil;
  BASS_Stop                  := nil;
  BASS_Pause                 := nil;
  BASS_SetVolume             := nil;
  BASS_GetVolume             := nil;

  BASS_StreamCreateFile      := nil;
  BASS_StreamFree            := nil;

  BASS_SampleLoad            := nil;
  BASS_SampleFree            := nil;
  BASS_SampleGetChannel      := nil;
  BASS_SampleStop            := nil;

  BASS_ChannelPlay           := nil;
  BASS_ChannelStop           := nil;
  BASS_ChannelPause          := nil;
  BASS_ChannelIsActive       := nil;
  BASS_ChannelFlags          := nil;
  BASS_ChannelSetAttribute   := nil;
  BASS_ChannelGetAttribute   := nil;
  BASS_ChannelSlideAttribute := nil;
  BASS_ChannelIsSliding      := nil;
  BASS_ChannelSetPosition    := nil;
  BASS_ChannelGetPosition    := nil;
  BASS_ChannelGetLength      := nil;
end;

function BindProc(const AProcName: AnsiString; out ATarget: Pointer): Boolean; inline;
begin
  ATarget := GetProcedureAddress(GBassLibHandle, AProcName);
  Result := (ATarget <> nil);
end;

function LoadBASSLibrary(const ADllPath: string): Boolean;
var
  LibPath: string;
  AllBound: Boolean;
begin
  if GBassLibHandle <> NilHandle then
    Exit(True);

  if ADllPath <> '' then
    LibPath := ADllPath
  else
    LibPath := ExtractFilePath(ParamStr(0)) + BASS_DLL_NAME;

  if not FileExists(LibPath) then
    LibPath := BASS_DLL_NAME;

  GBassLibHandle := SafeLoadLibrary(LibPath);
  if GBassLibHandle = NilHandle then
    Exit(False);

  AllBound :=
    BindProc('BASS_GetVersion',            Pointer(BASS_GetVersion)) and
    BindProc('BASS_ErrorGetCode',          Pointer(BASS_ErrorGetCode)) and
    BindProc('BASS_SetConfig',             Pointer(BASS_SetConfig)) and
    BindProc('BASS_GetConfig',             Pointer(BASS_GetConfig)) and
    BindProc('BASS_Init',                  Pointer(BASS_Init)) and
    BindProc('BASS_Free',                  Pointer(BASS_Free)) and
    BindProc('BASS_Start',                 Pointer(BASS_Start)) and
    BindProc('BASS_Stop',                  Pointer(BASS_Stop)) and
    BindProc('BASS_Pause',                 Pointer(BASS_Pause)) and
    BindProc('BASS_SetVolume',             Pointer(BASS_SetVolume)) and
    BindProc('BASS_GetVolume',             Pointer(BASS_GetVolume)) and
    BindProc('BASS_StreamCreateFile',      Pointer(BASS_StreamCreateFile)) and
    BindProc('BASS_StreamFree',            Pointer(BASS_StreamFree)) and
    BindProc('BASS_SampleLoad',            Pointer(BASS_SampleLoad)) and
    BindProc('BASS_SampleFree',            Pointer(BASS_SampleFree)) and
    BindProc('BASS_SampleGetChannel',      Pointer(BASS_SampleGetChannel)) and
    BindProc('BASS_SampleStop',            Pointer(BASS_SampleStop)) and
    BindProc('BASS_ChannelPlay',           Pointer(BASS_ChannelPlay)) and
    BindProc('BASS_ChannelStop',           Pointer(BASS_ChannelStop)) and
    BindProc('BASS_ChannelPause',          Pointer(BASS_ChannelPause)) and
    BindProc('BASS_ChannelIsActive',       Pointer(BASS_ChannelIsActive)) and
    BindProc('BASS_ChannelFlags',          Pointer(BASS_ChannelFlags)) and
    BindProc('BASS_ChannelSetAttribute',   Pointer(BASS_ChannelSetAttribute)) and
    BindProc('BASS_ChannelGetAttribute',   Pointer(BASS_ChannelGetAttribute)) and
    BindProc('BASS_ChannelSlideAttribute', Pointer(BASS_ChannelSlideAttribute)) and
    BindProc('BASS_ChannelIsSliding',      Pointer(BASS_ChannelIsSliding)) and
    BindProc('BASS_ChannelSetPosition',    Pointer(BASS_ChannelSetPosition)) and
    BindProc('BASS_ChannelGetPosition',    Pointer(BASS_ChannelGetPosition)) and
    BindProc('BASS_ChannelGetLength',      Pointer(BASS_ChannelGetLength));

  if (not AllBound) or (HiWord(BASS_GetVersion) <> BASSVERSION) then
  begin
    UnloadBASSLibrary;
    Exit(False);
  end;

  Result := True;
end;

procedure UnloadBASSLibrary;
begin
  if GBassLibHandle <> NilHandle then
  begin
    UnloadLibrary(GBassLibHandle);
    GBassLibHandle := NilHandle;
  end;
  ClearFunctionPointers;
end;

function IsBASSLoaded: Boolean;
begin
  Result := (GBassLibHandle <> NilHandle);
end;

function BASS_ErrorToString(AErrorCode: LongInt): string;
begin
  case AErrorCode of
    BASS_OK:                 Result := 'OK';
    BASS_ERROR_MEM:          Result := 'Memory error';
    BASS_ERROR_FILEOPEN:     Result := 'Cannot open audio file';
    BASS_ERROR_DRIVER:       Result := 'No free/valid audio driver';
    BASS_ERROR_BUFLOST:      Result := 'Sample buffer lost';
    BASS_ERROR_HANDLE:       Result := 'Invalid BASS handle';
    BASS_ERROR_FORMAT:       Result := 'Unsupported sample format';
    BASS_ERROR_POSITION:     Result := 'Invalid playback position';
    BASS_ERROR_INIT:         Result := 'BASS_Init has not been called';
    BASS_ERROR_START:        Result := 'BASS_Start has not been called';
    BASS_ERROR_ALREADY:      Result := 'Already initialized/paused';
    BASS_ERROR_NOCHAN:       Result := 'No free playback channel';
    BASS_ERROR_ILLTYPE:      Result := 'Illegal type specified';
    BASS_ERROR_ILLPARAM:     Result := 'Illegal parameter specified';
    BASS_ERROR_DEVICE:       Result := 'Illegal audio device number';
    BASS_ERROR_NOPLAY:       Result := 'Channel is not playing';
    BASS_ERROR_FREQ:         Result := 'Illegal sample rate';
    BASS_ERROR_NOTFILE:      Result := 'Stream is not a file stream';
    BASS_ERROR_EMPTY:        Result := 'Audio file has no sample data';
    BASS_ERROR_NOTAVAIL:     Result := 'Requested feature not available';
    BASS_ERROR_DECODE:       Result := 'Channel is a decoding channel';
    BASS_ERROR_FILEFORM:     Result := 'Unsupported audio file format';
    BASS_ERROR_VERSION:      Result := 'Incompatible BASS.dll version';
    BASS_ERROR_CODEC:        Result := 'Audio codec not available';
    BASS_ERROR_ENDED:        Result := 'Channel playback has ended';
    BASS_ERROR_BUSY:         Result := 'Audio device is busy';
  else
    Result := 'Unknown BASS error (' + IntToStr(AErrorCode) + ')';
  end;
end;

finalization
  UnloadBASSLibrary;

end.

