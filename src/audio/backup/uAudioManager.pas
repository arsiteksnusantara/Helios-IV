unit uAudioManager;

{$mode objfpc}{$H+}

interface

uses
  Windows,
  SysUtils,
  SyncObjs,
  uConstants,
  uTypes,
  bass;

type
  { TAudioManager
    Thread-safe, low-latency multi-channel audio manager backed by BASS 2.4 (Win32).
    Gracefully degrades to silent mode if bass.dll or an audio output device is
    unavailable. Supports looped ambient streaming, polyphonic RAM-cached SFX,
    per-clip cooldown debouncing, and smooth ambient ducking during alarms. }
  TAudioManager = class
  private
    FLock: TCriticalSection;
    FInitialized: Boolean;
    FAudioEnabled: Boolean;
    FSimPaused: Boolean;
    FAudioDir: string;

    FMasterVolume: Single;
    FAmbientVolume: Single;
    FSFXVolume: Single;
    FEnableAlarmDucking: Boolean;
    FAlarmCooldownMs: Cardinal;

    FAmbientStream: HSTREAM;
    FSamples: array[TAudioClipId] of HSAMPLE;
    FLastPlayTick: array[TAudioClipId] of QWord;
    FClipCooldownMs: array[TAudioClipId] of Cardinal;

    FIsDucked: Boolean;
    FDuckUntilTick: QWord;
    FLastError: string;

    function Clamp01(AValue: Single): Single; inline;
    function GetClipFileName(AClip: TAudioClipId): string;
    function IsUIClip(AClip: TAudioClipId): Boolean; inline;
    function IsAlarmClip(AClip: TAudioClipId): Boolean; inline;
    function CalcEffectiveAmbientVolume: Single; inline;
    function CalcEffectiveSFXVolume(AScale: Single): Single; inline;

    procedure ConfigureDefaultCooldowns;
    procedure PreloadAudioAssets;
    procedure UnloadAudioAssets;
    procedure ApplyAmbientVolumeSlide(ADurationMs: DWORD);
    procedure TriggerAmbientDucking(ANowTick: QWord);
  public
    constructor Create;
    destructor Destroy; override;

    // Loads bass.dll, initializes the Win32 audio device, and preloads WAV assets.
    function Initialize(
      AWindowHandle: HWND;
      const AAudioDir: string;
      const ASettings: TAppSettings;
      const ADllPath: string = ''
    ): Boolean;

    // Releases all BASS streams, samples, and device resources safely.
    procedure Shutdown;

    // Synchronizes volume, mute, ducking, and cooldown settings at runtime.
    procedure ApplySettings(const ASettings: TAppSettings);

    // Controls looped station ambient background stream.
    procedure StartAmbient;
    procedure StopAmbient;

    // Plays a preloaded WAV SFX with debounce filtering and polyphony limits.
    procedure PlaySFX(AClip: TAudioClipId; AVolumeScale: Single = 1.0);
    procedure StopSFX(AClip: TAudioClipId);
    procedure StopAllSimulationSFX;

    // Adjusts playback state when simulation is paused or resumed.
    procedure SetSimulationPaused(APaused: Boolean);

    // Master/bus controls.
    procedure SetEnabled(AEnabled: Boolean);
    procedure SetMasterVolume(AVolume: Single);
    procedure SetAmbientVolume(AVolume: Single);
    procedure SetSFXVolume(AVolume: Single);

    // Call periodically (e.g., UI refresh timer) to restore ducked ambient volume.
    procedure Update;

    property IsInitialized: Boolean read FInitialized;
    property AudioEnabled: Boolean read FAudioEnabled write SetEnabled;
    property MasterVolume: Single read FMasterVolume write SetMasterVolume;
    property AmbientVolume: Single read FAmbientVolume write SetAmbientVolume;
    property SFXVolume: Single read FSFXVolume write SetSFXVolume;
    property LastError: string read FLastError;
  end;

implementation

const
  DUCK_HOLD_DURATION_MS     = 1800; // Keep ambient ducked for 1.8s after alarm trigger
  DUCK_ATTACK_SLIDE_MS      = 120;  // Fast fade-down when alarm sounds
  DUCK_RELEASE_SLIDE_MS     = 600;  // Smooth recovery after alarm finishes
  PAUSE_AMBIENT_FACTOR      = 0.50; // Dim ambient loop while simulation is paused
  COOLDOWN_UI_CLICK_MS      = 45;
  COOLDOWN_UI_TOGGLE_MS     = 60;
  COOLDOWN_AIRLOCK_MS       = 250;
  COOLDOWN_THRUSTER_MS      = 800;

{ TAudioManager }

constructor TAudioManager.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FInitialized := False;
  FAudioEnabled := True;
  FSimPaused := False;
  FAudioDir := '';

  FMasterVolume := 0.85;
  FAmbientVolume := 0.45;
  FSFXVolume := 0.90;
  FEnableAlarmDucking := True;
  FAlarmCooldownMs := AUDIO_ALARM_COOLDOWN_MS;

  FAmbientStream := 0;
  FillChar(FSamples, SizeOf(FSamples), 0);
  FillChar(FLastPlayTick, SizeOf(FLastPlayTick), 0);
  ConfigureDefaultCooldowns;

  FIsDucked := False;
  FDuckUntilTick := 0;
  FLastError := '';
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

function TAudioManager.GetClipFileName(AClip: TAudioClipId): string;
begin
  case AClip of
    acAmbientStation: Result := AUDIO_AMB_STATION;
    acAlarmCritical:  Result := AUDIO_SFX_ALARM_CRIT;
    acAlarmWarning:   Result := AUDIO_SFX_ALARM_WARN;
    acAirlockSeal:    Result := AUDIO_SFX_AIRLOCK;
    acThrusterBurn:   Result := AUDIO_SFX_THRUSTER;
    acUIClick:        Result := AUDIO_SFX_UI_CLICK;
    acUIToggle:       Result := AUDIO_SFX_UI_TOGGLE;
  else
    Result := '';
  end;
end;

function TAudioManager.IsUIClip(AClip: TAudioClipId): Boolean;
begin
  // Airlock seal remains audible during pause since tactical bulkhead control is active
  Result := AClip in [acUIClick, acUIToggle, acAirlockSeal];
end;

function TAudioManager.IsAlarmClip(AClip: TAudioClipId): Boolean;
begin
  Result := AClip in [acAlarmCritical, acAlarmWarning];
end;

function TAudioManager.CalcEffectiveAmbientVolume: Single;
begin
  if not FAudioEnabled then
    Exit(0.0);

  Result := FMasterVolume * FAmbientVolume;
  if FSimPaused then
    Result := Result * PAUSE_AMBIENT_FACTOR;
  if FIsDucked and FEnableAlarmDucking then
    Result := Result * AUDIO_DUCK_FACTOR;

  Result := Clamp01(Result);
end;

function TAudioManager.CalcEffectiveSFXVolume(AScale: Single): Single;
begin
  if not FAudioEnabled then
    Exit(0.0);

  Result := Clamp01(FMasterVolume * FSFXVolume * AScale);
end;

procedure TAudioManager.ConfigureDefaultCooldowns;
begin
  FClipCooldownMs[acAmbientStation] := 0;
  FClipCooldownMs[acAlarmCritical]  := FAlarmCooldownMs;
  FClipCooldownMs[acAlarmWarning]   := FAlarmCooldownMs;
  FClipCooldownMs[acAirlockSeal]    := COOLDOWN_AIRLOCK_MS;
  FClipCooldownMs[acThrusterBurn]   := COOLDOWN_THRUSTER_MS;
  FClipCooldownMs[acUIClick]        := COOLDOWN_UI_CLICK_MS;
  FClipCooldownMs[acUIToggle]       := COOLDOWN_UI_TOGGLE_MS;
end;

procedure TAudioManager.PreloadAudioAssets;
var
  Clip: TAudioClipId;
  FullPath: string;
  WPath: UnicodeString;
begin
  // Load looped ambient stream from disk (keeps Win32 RAM footprint small)
  FullPath := FAudioDir + GetClipFileName(acAmbientStation);
  if FileExists(FullPath) then
  begin
    WPath := UnicodeString(FullPath);
    FAmbientStream := BASS_StreamCreateFile(
      False,
      PWideChar(WPath),
      0,
      0,
      BASS_SAMPLE_LOOP or BASS_UNICODE
    );
  end;

  // Load short SFX clips into RAM for zero-latency polyphonic playback
  for Clip := Low(TAudioClipId) to High(TAudioClipId) do
  begin
    if Clip = acAmbientStation then
      Continue;

    FullPath := FAudioDir + GetClipFileName(Clip);
    if FileExists(FullPath) then
    begin
      WPath := UnicodeString(FullPath);
      FSamples[Clip] := BASS_SampleLoad(
        False,
        PWideChar(WPath),
        0,
        0,
        AUDIO_MAX_POLYPHONY,
        BASS_SAMPLE_OVER_POS or BASS_UNICODE
      );
    end;
  end;
end;

procedure TAudioManager.UnloadAudioAssets;
var
  Clip: TAudioClipId;
begin
  if not IsBASSLoaded then
  begin
    FAmbientStream := 0;
    FillChar(FSamples, SizeOf(FSamples), 0);
    Exit;
  end;

  if FAmbientStream <> 0 then
  begin
    BASS_ChannelStop(FAmbientStream);
    BASS_StreamFree(FAmbientStream);
    FAmbientStream := 0;
  end;

  for Clip := Low(TAudioClipId) to High(TAudioClipId) do
  begin
    if FSamples[Clip] <> 0 then
    begin
      BASS_SampleStop(FSamples[Clip]);
      BASS_SampleFree(FSamples[Clip]);
      FSamples[Clip] := 0;
    end;
  end;
end;

procedure TAudioManager.ApplyAmbientVolumeSlide(ADurationMs: DWORD);
var
  TargetVol: Single;
begin
  if (not FInitialized) or (FAmbientStream = 0) then
    Exit;

  TargetVol := CalcEffectiveAmbientVolume;
  if ADurationMs = 0 then
    BASS_ChannelSetAttribute(FAmbientStream, BASS_ATTRIB_VOL, TargetVol)
  else
    BASS_ChannelSlideAttribute(FAmbientStream, BASS_ATTRIB_VOL, TargetVol, ADurationMs);
end;

procedure TAudioManager.TriggerAmbientDucking(ANowTick: QWord);
begin
  if (not FEnableAlarmDucking) or (FAmbientStream = 0) then
    Exit;

  FDuckUntilTick := ANowTick + DUCK_HOLD_DURATION_MS;
  if not FIsDucked then
  begin
    FIsDucked := True;
    ApplyAmbientVolumeSlide(DUCK_ATTACK_SLIDE_MS);
  end;
end;

function TAudioManager.Initialize(
  AWindowHandle: HWND;
  const AAudioDir: string;
  const ASettings: TAppSettings;
  const ADllPath: string
): Boolean;
begin
  Result := False;
  FLock.Acquire;
  try
    Shutdown;
    FLastError := '';

    FAudioDir := IncludeTrailingPathDelimiter(AAudioDir);
    FAudioEnabled := ASettings.AudioEnabled;
    FMasterVolume := Clamp01(ASettings.MasterVolume);
    FAmbientVolume := Clamp01(ASettings.AmbientVolume);
    FSFXVolume := Clamp01(ASettings.SFXVolume);
    FEnableAlarmDucking := ASettings.EnableAlarmDucking;
    if ASettings.AlarmCooldownMs > 0 then
      FAlarmCooldownMs := Cardinal(ASettings.AlarmCooldownMs)
    else
      FAlarmCooldownMs := AUDIO_ALARM_COOLDOWN_MS;
    ConfigureDefaultCooldowns;

    if not LoadBASSLibrary(ADllPath) then
    begin
      FLastError := 'Failed to load bass.dll; running in silent mode.';
      Exit(False);
    end;

    // Low-latency buffer settings suitable for Win32 desktop mixing
    BASS_SetConfig(BASS_CONFIG_BUFFER, 200);
    BASS_SetConfig(BASS_CONFIG_UPDATEPERIOD, 20);
    BASS_SetConfig(BASS_CONFIG_DEV_DEFAULT, 1);

    if not BASS_Init(-1, AUDIO_DEFAULT_FREQ, 0, AWindowHandle, nil) then
    begin
      FLastError := 'BASS_Init failed: ' + BASS_ErrorToString(BASS_ErrorGetCode);
      Exit(False);
    end;

    FInitialized := True;
    PreloadAudioAssets;
    ApplyAmbientVolumeSlide(0);
    Result := True;
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.Shutdown;
begin
  FLock.Acquire;
  try
    if FInitialized then
    begin
      UnloadAudioAssets;
      if IsBASSLoaded then
        BASS_Free;
      FInitialized := False;
    end;
    FIsDucked := False;
    FDuckUntilTick := 0;
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.ApplySettings(const ASettings: TAppSettings);
begin
  FLock.Acquire;
  try
    FAudioEnabled := ASettings.AudioEnabled;
    FMasterVolume := Clamp01(ASettings.MasterVolume);
    FAmbientVolume := Clamp01(ASettings.AmbientVolume);
    FSFXVolume := Clamp01(ASettings.SFXVolume);
    FEnableAlarmDucking := ASettings.EnableAlarmDucking;
    if ASettings.AlarmCooldownMs > 0 then
      FAlarmCooldownMs := Cardinal(ASettings.AlarmCooldownMs)
    else
      FAlarmCooldownMs := AUDIO_ALARM_COOLDOWN_MS;
    ConfigureDefaultCooldowns;

    if not FEnableAlarmDucking then
      FIsDucked := False;

    ApplyAmbientVolumeSlide(150);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.StartAmbient;
begin
  FLock.Acquire;
  try
    if (not FInitialized) or (FAmbientStream = 0) then
      Exit;

    ApplyAmbientVolumeSlide(0);
    if BASS_ChannelIsActive(FAmbientStream) <> BASS_ACTIVE_PLAYING then
      BASS_ChannelPlay(FAmbientStream, False);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.StopAmbient;
begin
  FLock.Acquire;
  try
    if (not FInitialized) or (FAmbientStream = 0) then
      Exit;

    BASS_ChannelStop(FAmbientStream);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.PlaySFX(AClip: TAudioClipId; AVolumeScale: Single);
var
  NowTick: QWord;
  Cooldown: Cardinal;
  Chan: HCHANNEL;
  Vol: Single;
begin
  if (not FInitialized) or (not FAudioEnabled) or (AClip = acAmbientStation) then
    Exit;

  FLock.Acquire;
  try
    if FSamples[AClip] = 0 then
      Exit;

    // Suppress simulation alarms/thrusters while paused; keep tactical UI clicks audible
    if FSimPaused and (not IsUIClip(AClip)) then
      Exit;

    // Per-clip debounce prevents audio clipping during 20x-60x time acceleration
    NowTick := GetTickCount64;
    Cooldown := FClipCooldownMs[AClip];
    if (Cooldown > 0) and (FLastPlayTick[AClip] > 0) and
       ((NowTick - FLastPlayTick[AClip]) < Cooldown) then
      Exit;

    Chan := BASS_SampleGetChannel(FSamples[AClip], 0);
    if Chan = 0 then
      Exit;

    Vol := CalcEffectiveSFXVolume(AVolumeScale);
    BASS_ChannelSetAttribute(Chan, BASS_ATTRIB_VOL, Vol);
    if BASS_ChannelPlay(Chan, True) then
    begin
      FLastPlayTick[AClip] := NowTick;
      if IsAlarmClip(AClip) then
        TriggerAmbientDucking(NowTick);
    end;
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.StopSFX(AClip: TAudioClipId);
begin
  if not FInitialized then
    Exit;

  FLock.Acquire;
  try
    if (AClip <> acAmbientStation) and (FSamples[AClip] <> 0) then
      BASS_SampleStop(FSamples[AClip]);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.StopAllSimulationSFX;
begin
  if not FInitialized then
    Exit;

  FLock.Acquire;
  try
    if FSamples[acAlarmCritical] <> 0 then BASS_SampleStop(FSamples[acAlarmCritical]);
    if FSamples[acAlarmWarning]  <> 0 then BASS_SampleStop(FSamples[acAlarmWarning]);
    if FSamples[acThrusterBurn]  <> 0 then BASS_SampleStop(FSamples[acThrusterBurn]);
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
    if FSimPaused then
    begin
      if FInitialized then
      begin
        if FSamples[acAlarmCritical] <> 0 then BASS_SampleStop(FSamples[acAlarmCritical]);
        if FSamples[acAlarmWarning]  <> 0 then BASS_SampleStop(FSamples[acAlarmWarning]);
        if FSamples[acThrusterBurn]  <> 0 then BASS_SampleStop(FSamples[acThrusterBurn]);
      end;
      FIsDucked := False;
    end;

    ApplyAmbientVolumeSlide(250);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.SetEnabled(AEnabled: Boolean);
begin
  FLock.Acquire;
  try
    if FAudioEnabled = AEnabled then
      Exit;

    FAudioEnabled := AEnabled;
    if not FAudioEnabled then
    begin
      if FInitialized then
        StopAllSimulationSFX;
    end;
    ApplyAmbientVolumeSlide(120);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.SetMasterVolume(AVolume: Single);
begin
  FLock.Acquire;
  try
    FMasterVolume := Clamp01(AVolume);
    ApplyAmbientVolumeSlide(80);
  finally
    FLock.Release;
  end;
end;

procedure TAudioManager.SetAmbientVolume(AVolume: Single);
begin
  FLock.Acquire;
  try
    FAmbientVolume := Clamp01(AVolume);
    ApplyAmbientVolumeSlide(80);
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

procedure TAudioManager.Update;
begin
  if (not FInitialized) or (not FIsDucked) then
    Exit;

  FLock.Acquire;
  try
    if FIsDucked and (GetTickCount64 >= FDuckUntilTick) then
    begin
      FIsDucked := False;
      ApplyAmbientVolumeSlide(DUCK_RELEASE_SLIDE_MS);
    end;
  finally
    FLock.Release;
  end;
end;

end.

