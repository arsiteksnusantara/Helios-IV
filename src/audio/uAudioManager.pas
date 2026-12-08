unit uAudioManager;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  SysUtils,
  Math,
  SyncObjs,
  BASS;

type
  TAudioClipId = (
    acUIClick,
    acUIToggle,
    acAirlockSeal,
    acThrusterBurn,
    acAlarmWarning,
    acAlarmCritical
  );

  { TAudioManager
    Thread-safe, zero-allocation runtime audio engine for HELIOS-IV built on
    official BASS 2.4 static bindings. Loads optional WAV/OGG overrides from
    assets/sounds/ using BASS_UNICODE, or synthesizes crisp 16-bit PCM fallback
    cues once at startup. Enforces per-clip debounce cooldowns on hot paths. }
  TAudioManager = class
  private
    FLock: TCriticalSection;
    FInitialized: Boolean;
    FBassOwned: Boolean;
    FSoundsDir: string;

    FSamples: array[TAudioClipId] of HSAMPLE;
    FLastPlayTick: array[TAudioClipId] of QWord;
    FCooldownMs: array[TAudioClipId] of QWord;
    FClipGain: array[TAudioClipId] of Single;

    FAmbientStream: HSTREAM;
    FAmbientSample: HSAMPLE;
    FAmbientChannel: HCHANNEL;

    FMuted: Boolean;
    FSimPaused: Boolean;
    FMasterVolume: Single;
    FAmbientVolume: Single;
    FSFXVolume: Single;

    function Clamp01(AValue: Single): Single; inline;
    function EffectiveAmbientVolume: Single; inline;
    function EffectiveSFXVolume(AClip: TAudioClipId): Single; inline;

    function TryLoadSampleFile(
      const ABaseName: string;
      AMaxVoices: DWORD;
      AFlags: DWORD
    ): HSAMPLE;
    function TryLoadAmbientStream(const ABaseName: string): HSTREAM;

    function CreatePCM16Sample(
      const AData: array of SmallInt;
      ASampleCount: Integer;
      AMaxVoices: DWORD;
      AFlags: DWORD
    ): HSAMPLE;
    function BakeFallbackSFX(AClip: TAudioClipId): HSAMPLE;
    function BakeFallbackAmbient: HSAMPLE;

    procedure UpdateAmbientGain(ASlideMs: DWORD);
    procedure FreeHandlesInternal;
  public
    constructor Create;
    destructor Destroy; override;

    // Initializes BASS 2.4 output device and preloads/synthesizes all clips.
    function Initialize(const ASoundsDir: string = ''; AWindowHandle: HWND = 0): Boolean;

    // Stops playback and frees all BASS handles safely.
    procedure Shutdown;

    // Thread-safe, debounced, zero-allocation SFX trigger.
    procedure PlaySFX(AClip: TAudioClipId);

    // Smoothly ducks ambient station hum when simulation is paused.
    procedure SetSimulationPaused(APaused: Boolean);

    // Volume & mute controls.
    procedure SetMuted(AMuted: Boolean);
    procedure SetMasterVolume(AVolume: Single);
    procedure SetAmbientVolume(AVolume: Single);
    procedure SetSFXVolume(AVolume: Single);
    procedure SetVolumes(AMaster, AAmbient, ASFX: Single);

    property Initialized: Boolean read FInitialized;
    property Muted: Boolean read FMuted write SetMuted;
    property MasterVolume: Single read FMasterVolume write SetMasterVolume;
    property AmbientVolume: Single read FAmbientVolume write SetAmbientVolume;
    property SFXVolume: Single read FSFXVolume write SetSFXVolume;
  end;

implementation

const
  AUDIO_SAMPLE_RATE     = 44100;
  AMBIENT_PAUSE_DUCK    = 0.35;
  TWO_PI                = 2.0 * Pi;

  CLIP_FILE_NAMES: array[TAudioClipId] of string = (
    'ui_click',
    'ui_toggle',
    'airlock_seal',
    'thruster_burn',
    'alarm_warning',
    'alarm_critical'
  );

{ TAudioManager }

constructor TAudioManager.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;

  FInitialized    := False;
  FBassOwned      := False;
  FSoundsDir      := '';
  FAmbientStream  := 0;
  FAmbientSample  := 0;
  FAmbientChannel := 0;

  FMuted         := False;
  FSimPaused     := False;
  FMasterVolume  := 0.85;
  FAmbientVolume := 0.30;
  FSFXVolume     := 0.80;

  FillChar(FSamples, SizeOf(FSamples), 0);
  FillChar(FLastPlayTick, SizeOf(FLastPlayTick), 0);

  // Per-clip debounce cooldowns (ms) to prevent tick-rate audio flooding
  FCooldownMs[acUIClick]       := 35;
  FCooldownMs[acUIToggle]      := 45;
  FCooldownMs[acAirlockSeal]   := 220;
  FCooldownMs[acThrusterBurn]  := 850;
  FCooldownMs[acAlarmWarning]  := 1500;
  FCooldownMs[acAlarmCritical] := 1200;

  // Balanced relative gain per clip
  FClipGain[acUIClick]       := 0.55;
  FClipGain[acUIToggle]      := 0.60;
  FClipGain[acAirlockSeal]   := 0.78;
  FClipGain[acThrusterBurn]  := 0.75;
  FClipGain[acAlarmWarning]  := 0.85;
  FClipGain[acAlarmCritical] := 0.95;
end;

destructor TAudioManager.Destroy;
begin
  Shutdown;
  FLock.Free;
  inherited Destroy;
end;

function TAudioManager.Clamp01(AValue: Single): Single;
begin
  if AValue < 0.0 then
    Result := 0.0
  else if AValue > 1.0 then
    Result := 1.0
  else
    Result := AValue;
end;

function TAudioManager.EffectiveAmbientVolume: Single;
begin
  if FMuted then
    Exit(0.0);
  Result := FMasterVolume * FAmbientVolume;
  if FSimPaused then
    Result := Result * AMBIENT_PAUSE_DUCK;
end;

function TAudioManager.EffectiveSFXVolume(AClip: TAudioClipId): Single;
begin
  if FMuted then
    Exit(0.0);
  Result := Clamp01(FMasterVolume * FSFXVolume * FClipGain[AClip]);
end;

function TAudioManager.TryLoadSampleFile(
  const ABaseName: string;
  AMaxVoices: DWORD;
  AFlags: DWORD
): HSAMPLE;
const
  EXTS: array[0..2] of string = ('.wav', '.ogg', '.mp3');
var
  I: Integer;
  FullPath: string;
  WPath: UnicodeString;
begin
  Result := 0;
  if FSoundsDir = '' then
    Exit;

  for I := Low(EXTS) to High(EXTS) do
  begin
    FullPath := FSoundsDir + ABaseName + EXTS[I];
    if FileExists(FullPath) then
    begin
      WPath  := UTF8Decode(FullPath);
      Result := BASS_SampleLoad(False, PWideChar(WPath), 0, 0, AMaxVoices, AFlags or BASS_UNICODE);
      if Result <> 0 then
        Exit;
    end;
  end;
end;

function TAudioManager.TryLoadAmbientStream(const ABaseName: string): HSTREAM;
const
  EXTS: array[0..2] of string = ('.ogg', '.wav', '.mp3');
var
  I: Integer;
  FullPath: string;
  WPath: UnicodeString;
begin
  Result := 0;
  if FSoundsDir = '' then
    Exit;

  for I := Low(EXTS) to High(EXTS) do
  begin
    FullPath := FSoundsDir + ABaseName + EXTS[I];
    if FileExists(FullPath) then
    begin
      WPath  := UTF8Decode(FullPath);
      Result := BASS_StreamCreateFile(False, PWideChar(WPath), 0, 0, BASS_SAMPLE_LOOP or BASS_UNICODE);
      if Result <> 0 then
        Exit;
    end;
  end;
end;

function TAudioManager.CreatePCM16Sample(
  const AData: array of SmallInt;
  ASampleCount: Integer;
  AMaxVoices: DWORD;
  AFlags: DWORD
): HSAMPLE;
var
  ByteLen: DWORD;
begin
  Result := 0;
  if ASampleCount <= 0 then
    Exit;

  ByteLen := DWORD(ASampleCount) * SizeOf(SmallInt);
  Result  := BASS_SampleCreate(ByteLen, AUDIO_SAMPLE_RATE, 1, AMaxVoices, AFlags);
  if Result = 0 then
    Exit;

  if not BASS_SampleSetData(Result, @AData[0]) then
  begin
    BASS_SampleFree(Result);
    Result := 0;
  end;
end;

function TAudioManager.BakeFallbackSFX(AClip: TAudioClipId): HSAMPLE;
var
  PCM: array of SmallInt;
  SampleCount, I: Integer;
  T, DurSec, Env, Sig, Freq, Noise: Double;
  Rng: Cardinal;
begin
  case AClip of
    acUIClick:       DurSec := 0.045;
    acUIToggle:      DurSec := 0.075;
    acAirlockSeal:   DurSec := 0.340;
    acThrusterBurn:  DurSec := 0.620;
    acAlarmWarning:  DurSec := 0.420;
    acAlarmCritical: DurSec := 0.560;
  else
    DurSec := 0.060;
  end;

  SampleCount := Round(AUDIO_SAMPLE_RATE * DurSec);
  SetLength(PCM, SampleCount);
  Rng := $13579BDF xor Cardinal(Ord(AClip) * 2654435761);

  for I := 0 to SampleCount - 1 do
  begin
    T := I / AUDIO_SAMPLE_RATE;

    // Fast deterministic noise generator for pneumatic/thruster hiss
    Rng   := Rng xor (Rng shl 13);
    Rng   := Rng xor (Rng shr 17);
    Rng   := Rng xor (Rng shl 5);
    Noise := (Integer(Rng and $FFFF) / 32768.0) - 1.0;

    case AClip of
      acUIClick:
        begin
          Env := Exp(-T * 75.0);
          Sig := (Sin(TWO_PI * 1350.0 * T) * 0.65 + Sin(TWO_PI * 2700.0 * T) * 0.35) * Env;
        end;

      acUIToggle:
        begin
          Env  := Exp(-T * 38.0);
          Freq := 820.0 + (T / DurSec) * 440.0;
          Sig  := Sin(TWO_PI * Freq * T) * Env * 0.85;
        end;

      acAirlockSeal:
        begin
          // Mechanical latch thump + filtered pneumatic pressure hiss
          Env := Sin(Pi * (T / DurSec));
          Sig := (Sin(TWO_PI * 115.0 * T) * Exp(-T * 14.0) * 0.70) +
                 (Noise * Env * 0.32);
        end;

      acThrusterBurn:
        begin
          // Low-frequency hydrazine rumble + propellant plume noise
          Env := Min(1.0, T / 0.06) * Min(1.0, (DurSec - T) / 0.14);
          Sig := (Sin(TWO_PI * 68.0 * T) * 0.45 +
                  Sin(TWO_PI * 112.0 * T) * 0.25 +
                  Noise * 0.38) * Env;
        end;

      acAlarmWarning:
        begin
          // Dual-tone aerospace caution chime
          if T < (DurSec * 0.45) then
          begin
            Env := Min(1.0, T / 0.01) * Exp(-T * 9.0);
            Sig := Sin(TWO_PI * 780.0 * T) * Env * 0.85;
          end
          else if T > (DurSec * 0.52) then
          begin
            Env := Min(1.0, (T - DurSec * 0.52) / 0.01) * Exp(-(T - DurSec * 0.52) * 9.0);
            Sig := Sin(TWO_PI * 620.0 * T) * Env * 0.85;
          end
          else
            Sig := 0.0;
        end;

      acAlarmCritical:
        begin
          // Urgent triple-pulse klaxon
          if (Frac(T * 5.4) < 0.62) then
          begin
            Freq := 960.0 + 180.0 * Sin(TWO_PI * 16.0 * T);
            Env  := Min(1.0, T / 0.015) * Min(1.0, (DurSec - T) / 0.04);
            Sig  := (Sin(TWO_PI * Freq * T) * 0.70 + Sin(TWO_PI * Freq * 2.0 * T) * 0.25) * Env;
          end
          else
            Sig := 0.0;
        end;
    else
      Sig := 0.0;
    end;

    PCM[I] := SmallInt(Round(EnsureRange(Sig, -1.0, 1.0) * 28000.0));
  end;

  Result := CreatePCM16Sample(PCM, SampleCount, 4, BASS_SAMPLE_OVER_POS);
end;

function TAudioManager.BakeFallbackAmbient: HSAMPLE;
var
  PCM: array of SmallInt;
  SampleCount, I: Integer;
  T, Sig: Double;
begin
  // Seamless 2.0s orbital cabin ventilation & inverter hum (integer harmonic cycles)
  SampleCount := AUDIO_SAMPLE_RATE * 2;
  SetLength(PCM, SampleCount);

  for I := 0 to SampleCount - 1 do
  begin
    T := I / AUDIO_SAMPLE_RATE;
    Sig := Sin(TWO_PI * 55.0 * T)  * 0.42 +
           Sin(TWO_PI * 110.0 * T) * 0.24 +
           Sin(TWO_PI * 165.0 * T) * 0.10 +
           Sin(TWO_PI * 2.0 * T)   * 0.04 * Sin(TWO_PI * 82.0 * T);
    PCM[I] := SmallInt(Round(EnsureRange(Sig, -1.0, 1.0) * 14000.0));
  end;

  Result := CreatePCM16Sample(PCM, SampleCount, 1, BASS_SAMPLE_LOOP);
end;

procedure TAudioManager.UpdateAmbientGain(ASlideMs: DWORD);
var
  TargetVol: Single;
begin
  if FAmbientChannel = 0 then
    Exit;

  TargetVol := EffectiveAmbientVolume;
  if ASlideMs > 0 then
    BASS_ChannelSlideAttribute(FAmbientChannel, BASS_ATTRIB_VOL, TargetVol, ASlideMs)
  else
    BASS_ChannelSetAttribute(FAmbientChannel, BASS_ATTRIB_VOL, TargetVol);
end;

procedure TAudioManager.FreeHandlesInternal;
var
  Clip: TAudioClipId;
begin
  if FAmbientChannel <> 0 then
  begin
    BASS_ChannelStop(FAmbientChannel);
    FAmbientChannel := 0;
  end;

  if FAmbientStream <> 0 then
  begin
    BASS_StreamFree(FAmbientStream);
    FAmbientStream := 0;
  end;

  if FAmbientSample <> 0 then
  begin
    BASS_SampleFree(FAmbientSample);
    FAmbientSample := 0;
  end;

  for Clip := Low(TAudioClipId) to High(TAudioClipId) do
  begin
    if FSamples[Clip] <> 0 then
    begin
      BASS_SampleFree(FSamples[Clip]);
      FSamples[Clip] := 0;
    end;
  end;
end;

function TAudioManager.Initialize(const ASoundsDir: string; AWindowHandle: HWND): Boolean;
var
  Clip: TAudioClipId;
  ErrCode: LongInt;
begin
  FLock.Acquire;
  try
    if FInitialized then
      Exit(True);

    if ASoundsDir <> '' then
      FSoundsDir := IncludeTrailingPathDelimiter(ASoundsDir)
    else
      FSoundsDir := '';

    if not BASS_Init(-1, AUDIO_SAMPLE_RATE, 0, AWindowHandle, nil) then
    begin
      ErrCode := BASS_ErrorGetCode;
      if ErrCode <> BASS_ERROR_ALREADY then
        Exit(False);
      FBassOwned := False;
    end
    else
      FBassOwned := True;

    BASS_SetVolume(1.0);

    // Load or synthesize SFX clips
    for Clip := Low(TAudioClipId) to High(TAudioClipId) do
    begin
      FSamples[Clip] := TryLoadSampleFile(CLIP_FILE_NAMES[Clip], 4, BASS_SAMPLE_OVER_POS);
      if FSamples[Clip] = 0 then
        FSamples[Clip] := BakeFallbackSFX(Clip);
    end;

    // Load or synthesize continuous station ambient hum
    FAmbientStream := TryLoadAmbientStream('ambient_hum');
    if FAmbientStream <> 0 then
      FAmbientChannel := FAmbientStream
    else
    begin
      FAmbientSample := BakeFallbackAmbient;
      if FAmbientSample <> 0 then
        FAmbientChannel := BASS_SampleGetChannel(FAmbientSample, False);
    end;

    if FAmbientChannel <> 0 then
    begin
      BASS_ChannelSetAttribute(FAmbientChannel, BASS_ATTRIB_VOL, EffectiveAmbientVolume);
      BASS_ChannelPlay(FAmbientChannel, False);
    end;

    FInitialized := True;
    Result := True;
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.Shutdown;
begin
  FLock.Acquire;
  try
    if not FInitialized then
      Exit;

    FreeHandlesInternal;

    if FBassOwned then
    begin
      BASS_Free;
      FBassOwned := False;
    end;

    FInitialized := False;
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.PlaySFX(AClip: TAudioClipId);
var
  NowTick: QWord;
  Chan: HCHANNEL;
  Vol: Single;
begin
  FLock.Acquire;
  try
    if (not FInitialized) or FMuted or (FSamples[AClip] = 0) then
      Exit;

    NowTick := GetTickCount64;
    if (NowTick - FLastPlayTick[AClip]) < FCooldownMs[AClip] then
      Exit;

    Vol := EffectiveSFXVolume(AClip);
    if Vol <= 0.001 then
      Exit;

    Chan := BASS_SampleGetChannel(FSamples[AClip], False);
    if Chan <> 0 then
    begin
      BASS_ChannelSetAttribute(Chan, BASS_ATTRIB_VOL, Vol);
      if BASS_ChannelPlay(Chan, True) then
        FLastPlayTick[AClip] := NowTick;
    end;
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.SetSimulationPaused(APaused: Boolean);
begin
  FLock.Acquire;
  try
    if FSimPaused = APaused then
      Exit;
    FSimPaused := APaused;
    if FInitialized then
      UpdateAmbientGain(180);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.SetMuted(AMuted: Boolean);
begin
  FLock.Acquire;
  try
    if FMuted = AMuted then
      Exit;
    FMuted := AMuted;
    if FInitialized then
      UpdateAmbientGain(80);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.SetMasterVolume(AVolume: Single);
begin
  FLock.Acquire;
  try
    FMasterVolume := Clamp01(AVolume);
    if FInitialized then
      UpdateAmbientGain(60);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.SetAmbientVolume(AVolume: Single);
begin
  FLock.Acquire;
  try
    FAmbientVolume := Clamp01(AVolume);
    if FInitialized then
      UpdateAmbientGain(60);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.SetSFXVolume(AVolume: Single);
begin
  FLock.Acquire;
  try
    FSFXVolume := Clamp01(AVolume);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.SetVolumes(AMaster, AAmbient, ASFX: Single);
begin
  FLock.Acquire;
  try
    FMasterVolume  := Clamp01(AMaster);
    FAmbientVolume := Clamp01(AAmbient);
    FSFXVolume     := Clamp01(ASFX);
    if FInitialized then
      UpdateAmbientGain(60);
  finally
    FLock.Release;
  end;
end;

end.
