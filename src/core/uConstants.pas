unit uConstants;

{$mode objfpc}{$H+}

interface

uses
  Graphics;

const
  // ===========================================================================
  // Application Metadata & Schema Versions
  // ===========================================================================
  APP_TITLE            = 'HELIOS-IV: Orbital Station Operations Control';
  APP_SHORT_NAME       = 'HELIOS-IV';
  APP_VERSION          = '1.1.0';
  {$IFDEF CPUX86_64}
  APP_TARGET_ARCH      = 'Win64-x86_64';
  {$ELSE}
  APP_TARGET_ARCH      = 'Win32-i386';
  {$ENDIF}

  CONFIG_SCHEMA_VERSION = 2;
  DB_SCHEMA_VERSION     = 2;
  AUTOSAVE_SLOT_ID      = 0;
  MIN_SAVE_SLOT_ID      = 0;
  MAX_SAVE_SLOT_ID      = 10;

  // Internal compile-time salt for salted SHA-256 config & save integrity checks
  INTEGRITY_SALT_TOKEN  = 'H4-ORB-9F2A-7C4E-81B0-3D6F';

  // ===========================================================================
  // Relative Asset & Configuration Paths (Resolved from executable directory)
  // ===========================================================================
  DIR_ASSET            = 'asset\';
  DIR_CONFIG           = 'asset\config\';
  DIR_AUDIO            = 'asset\audio\';
  DIR_DATA             = 'asset\data\';
  DIR_FONTS            = 'asset\fonts\';

  FILE_APP_SETTINGS    = 'app_settings.ini';
  FILE_BALANCING_JSON  = 'balancing_constants.json';
  FILE_MODULES_JSON    = 'modules_catalog.json';
  FILE_EVENTS_JSON     = 'events_config.json';
  FILE_DATABASE        = 'helios_save.db';
  FILE_SCHEMA_SQL      = 'schema_init.sql';

  // Embedded/Private Font Filenames & Family Names
  FONT_FILE_UI         = 'Rajdhani-SemiBold.ttf';
  FONT_FILE_MONO       = 'JetBrainsMono-Regular.ttf';
  FONT_NAME_UI         = 'Rajdhani SemiBold';
  FONT_NAME_MONO       = 'JetBrains Mono';

  // Audio Asset Filenames (WAV)
  AUDIO_AMB_STATION    = 'amb_station_hum.wav';
  AUDIO_SFX_ALARM_CRIT = 'sfx_alarm_critical.wav';
  AUDIO_SFX_ALARM_WARN = 'sfx_alarm_warning.wav';
  AUDIO_SFX_AIRLOCK    = 'sfx_airlock_seal.wav';
  AUDIO_SFX_THRUSTER   = 'sfx_thruster_burn.wav';
  AUDIO_SFX_UI_CLICK   = 'sfx_ui_click.wav';
  AUDIO_SFX_UI_TOGGLE  = 'sfx_ui_toggle.wav';

  // ===========================================================================
  // Fixed Array Bounds (Zero-Allocation Flat Snapshots for L1/L2 Cache)
  // ===========================================================================
  MAX_STATION_MODULES   = 16;
  MAX_BULKHEADS         = 24;
  MAX_CREW_MEMBERS      = 6;
  MAX_RESEARCH_PROJECTS = 5;
  MAX_ACTIVE_EVENTS     = 4;
  MAX_TELEMETRY_SAMPLES = 180; // 90-min orbit window at 30 sim-sec intervals
  MAX_COMMAND_QUEUE     = 128;
  MAX_LOG_ENTRIES       = 300;
  MAX_EVENT_TYPES       = 5;
  MAX_CATALOG_MODULES   = 8;

  // ===========================================================================
  // Simulation Loop, Threading & Timing Constants
  // ===========================================================================
  SIM_FIXED_DT_SEC          = 1.0;    // 1 physics tick = 1 simulation second
  SIM_MAX_STEPS_PER_FRAME   = 12;     // Safety clamp against spiral of death
  SIM_THREAD_SLEEP_MS       = 4;      // Yield slice to prevent 100% CPU burn
  TELEMETRY_SAMPLE_STEP_SEC = 30.0;   // Record chart point every 30 sim-sec
  DEFAULT_TARGET_FPS        = 60;
  DEFAULT_UI_REFRESH_MS     = 250;    // 4 Hz HUD / Inspector text refresh
  SECONDS_PER_MINUTE        = 60.0;
  SECONDS_PER_HOUR          = 3600.0;
  SECONDS_PER_DAY           = 86400.0;

  // Discrete Time Acceleration Multipliers
  TIME_SCALE_PAUSE = 0;
  TIME_SCALE_1X    = 1;
  TIME_SCALE_5X    = 5;
  TIME_SCALE_20X   = 20;
  TIME_SCALE_60X   = 60;

  // ===========================================================================
  // Canonical Module, Event & Scenario Identifiers
  // ===========================================================================
  MOD_ID_CORE   = 'CORE';
  MOD_ID_NODE   = 'NODE';
  MOD_ID_HAB    = 'HAB';
  MOD_ID_SOLAR  = 'SOLAR';
  MOD_ID_ATCS   = 'ATCS';
  MOD_ID_SCILAB = 'SCILAB';
  MOD_ID_BIOLAB = 'BIOLAB';
  MOD_ID_CRYO   = 'CRYO';

  EVT_ID_SOLAR_STORM    = 'EVT_SOLAR_STORM';
  EVT_ID_MICROMETEOROID = 'EVT_MICROMETEOROID';
  EVT_ID_MICRO_LEAK     = 'EVT_MICRO_LEAK';
  EVT_ID_SPACE_DEBRIS   = 'EVT_SPACE_DEBRIS';
  EVT_ID_CARGO_DELAY    = 'EVT_CARGO_DELAY';

  SCEN_ID_NOMINAL       = 'NOMINAL_420KM';
  SCEN_ID_VERY_LOW      = 'VERY_LOW_360KM';
  SCEN_ID_HIGH_INCL     = 'HIGH_INCLINATION';
  SCEN_ID_VETERAN       = 'VETERAN_CRISIS';

  // ===========================================================================
  // Default Physics & Balancing Fallbacks (Overridden by balancing_constants.json)
  // ===========================================================================
  DEF_CONTRACT_DAYS         = 30;
  DEF_MIN_SAFETY_WIN_PCT    = 85.0;
  DEF_TARGET_EXPERIMENTS    = 5;
  DEF_MAX_SCORE             = 1000;
  DEF_INIT_SCORE            = 900;
  DEF_DEORBIT_ALT_KM        = 250.0;
  DEF_NOMINAL_ALT_KM        = 420.0;
  DEF_SAFE_MIN_ALT_KM       = 380.0;
  DEF_CRITICAL_ALT_KM       = 320.0;
  DEF_NOMINAL_VEL_KMS       = 7.66;
  DEF_ORBIT_DURATION_SEC    = 5400.0; // 90 min
  DEF_SUNLIT_DURATION_SEC   = 3300.0; // 55 min
  DEF_ECLIPSE_DURATION_SEC  = 2100.0; // 35 min

  // EPS & Thermal Fallbacks
  DEF_BATT_CHARGE_EFF           = 0.90;
  DEF_BATTERY_OVERHEAT_C        = 45.0;
  DEF_BATTERY_OVERHEAT_DERATE   = 0.60;
  DEF_BATTERY_LOW_SOC_PCT       = 30.0;
  DEF_SOLAR_FOLDED_MULT         = 0.15;
  DEF_BLACKOUT_FATAL_GRACE_SEC  = 1800.0;

  DEF_HEAT_CAPACITY_100M3       = 0.16;
  DEF_CABIN_TEMP_INIT_C         = 21.4;
  DEF_CABIN_TEMP_MIN_C          = 18.0;
  DEF_CABIN_TEMP_MAX_C          = 26.0;
  DEF_CABIN_TEMP_FATAL_MIN_C    = 2.0;
  DEF_CABIN_TEMP_FATAL_MAX_C    = 55.0;
  DEF_CABIN_TEMP_FATAL_GRACE_SEC = 600.0;
  DEF_COOLANT_MAX_C             = 65.0;
  DEF_PUMP_THROTTLE_MIN         = 0.25;
  DEF_PUMP_THROTTLE_MAX         = 1.00;
  DEF_RADIATOR_FOLDED_MULT      = 0.25;

  // ECLSS & Crew Fallbacks
  DEF_PRESSURE_INIT_KPA         = 101.2;
  DEF_PRESSURE_MIN_KPA          = 98.0;
  DEF_PRESSURE_MAX_KPA          = 103.0;
  DEF_PRESSURE_HYPOXIA_KPA      = 70.0;
  DEF_PRESSURE_SUIT_KPA         = 60.0;
  DEF_PRESSURE_FATAL_KPA        = 40.0;
  DEF_DECOMP_FATAL_GRACE_SEC    = 600.0;
  DEF_O2_PARTIAL_INIT_KPA       = 21.1;
  DEF_CO2_INIT_PPM              = 680.0;
  DEF_CO2_WARN_PPM              = 1000.0;
  DEF_CO2_PENALTY_PPM           = 3000.0;
  DEF_CO2_FATAL_PPM             = 5000.0;
  DEF_CO2_FATAL_GRACE_SEC       = 900.0;
  DEF_HAB_CO2_SCRUB_KG_DAY      = 7.8;

  DEF_EVA_STAMINA_DRAIN_PCT_HR  = 18.0;
  DEF_EVA_REPAIR_RATE_PCT_HR    = 6.5;
  DEF_INT_STAMINA_DRAIN_PCT_HR  = 10.0;
  DEF_INT_REPAIR_RATE_PCT_HR    = 8.0;
  DEF_MAX_ESCALATION_MULT       = 2.25;
  DEF_MAX_DROUGHT_BONUS_PCT     = 12.0;

  // ===========================================================================
  // Anti-Tamper Hard Clamping Limits (Enforced by uConfigLoader & uSaveLoadService)
  // ===========================================================================
  LIMIT_CONTRACT_MIN_DAYS       = 7;
  LIMIT_CONTRACT_MAX_DAYS       = 365;
  LIMIT_MIN_SAFETY_WIN_PCT      = 50.0;
  LIMIT_MAX_SAFETY_WIN_PCT      = 100.0;
  LIMIT_MIN_TARGET_EXPERIMENTS  = 1;
  LIMIT_MAX_SCORE               = 1000;
  LIMIT_MIN_ALT_KM              = 200.0;
  LIMIT_MAX_ALT_KM              = 600.0;
  LIMIT_MIN_DRY_MASS_TON        = 5.0;
  LIMIT_MAX_DRY_MASS_TON        = 100.0;
  LIMIT_MIN_CABIN_VOL_M3        = 10.0;
  LIMIT_MAX_CABIN_VOL_M3        = 250.0;
  LIMIT_MIN_DRAG_AREA_M2        = 5.0;
  LIMIT_MIN_ELEC_TO_HEAT        = 0.80;
  LIMIT_MAX_ELEC_TO_HEAT        = 1.25;
  LIMIT_MIN_HEAT_CAP_100M3      = 0.04;
  LIMIT_MAX_HEAT_CAP_100M3      = 0.50;
  LIMIT_MAX_AVOID_ALT_BONUS_KM  = 2.0;
  LIMIT_MAX_GRACE_PERIOD_DAYS   = 5;
  LIMIT_GRID_COORD_ABS          = 32;

  // ===========================================================================
  // World Space, Camera & Schematic Rendering Geometry
  // ===========================================================================
  WORLD_TILE_SIZE           = 128.0;  // Pixels per grid cell at zoom 1.0
  CAM_DEFAULT_ZOOM          = 1.0;
  CAM_MIN_ZOOM              = 0.5;
  CAM_MAX_ZOOM              = 2.5;
  CAM_ZOOM_STEP             = 0.15;

  // ===========================================================================
  // Audio Engine Defaults
  // ===========================================================================
  AUDIO_DEFAULT_FREQ        = 44100;
  AUDIO_MAX_POLYPHONY       = 4;
  AUDIO_ALARM_COOLDOWN_MS   = 400;
  AUDIO_DUCK_FACTOR         = 0.35;   // Ambient multiplier while alarm plays

  // ===========================================================================
  // Dark Telemetry UI Color Palette (Win32 TColor format: $00BBGGRR)
  // ===========================================================================
  CLR_BG_SPACE      = TColor($1A110B); // #0B111A Deep orbital dark navy
  CLR_BG_PANEL      = TColor($261A11); // #111A26 Panel surface
  CLR_BG_CONTROL    = TColor($322217); // #172232 Button / input fill
  CLR_BG_HOVER      = TColor($453122); // #223145 Interactive hover fill
  CLR_BORDER_SUBTLE = TColor($44301F); // #1F3044 Thin panel border
  CLR_BORDER_ACTIVE = TColor($E6C42E); // #2EC4E6 Highlighted selection border

  CLR_ACCENT_CYAN   = TColor($E6C42E); // #2EC4E6 Primary telemetry cyan
  CLR_ACCENT_GREEN  = TColor($71CC2E); // #2ECC71 Nominal / power surplus
  CLR_ACCENT_AMBER  = TColor($129CF3); // #F39C12 Warning / thermal alert
  CLR_ACCENT_RED    = TColor($3C4CE7); // #E74C3C Critical alert / hazard
  CLR_TEXT_PRIMARY  = TColor($F5EEE6); // #E6EEF5 High-contrast label text
  CLR_TEXT_MUTED    = TColor($AA957F); // #7F95AA Secondary captions / units

  // RGB Hex Constants for BGRABitmap (ARGB: $AARRGGBB)
  BGRA_HEX_BG_SPACE    = $FF0B111A;
  BGRA_HEX_GRID_LINE   = $282A435E;
  BGRA_HEX_CYAN        = $FF2EC4E6;
  BGRA_HEX_GREEN       = $FF2ECC71;
  BGRA_HEX_AMBER       = $FFF39C12;
  BGRA_HEX_RED         = $FFE74C3C;
  BGRA_HEX_TEXT_MAIN   = $FFE6EEF5;
  BGRA_HEX_TEXT_MUTED  = $FF7F95AA;

implementation

end.
