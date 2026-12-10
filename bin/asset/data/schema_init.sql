PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;

BEGIN TRANSACTION;

-- 1. Save Slots & Global Mission State
CREATE TABLE IF NOT EXISTS save_slots (
    slot_id                 INTEGER PRIMARY KEY CHECK (slot_id >= 0 AND slot_id <= 10),
    slot_name               TEXT    NOT NULL CHECK (length(trim(slot_name)) > 0),
    schema_version          INTEGER NOT NULL DEFAULT 2 CHECK (schema_version >= 1),
    orbit_scenario_id       TEXT    NOT NULL DEFAULT 'NOMINAL_420KM'
                                    CHECK (orbit_scenario_id IN ('NOMINAL_420KM', 'VERY_LOW_360KM', 'HIGH_INCLINATION', 'VETERAN_CRISIS')),
    mission_state           INTEGER NOT NULL DEFAULT 0 CHECK (mission_state BETWEEN 0 AND 4),
    is_endless_mode         INTEGER NOT NULL DEFAULT 0 CHECK (is_endless_mode IN (0, 1)),
    sim_elapsed_sec         REAL    NOT NULL DEFAULT 0.0 CHECK (sim_elapsed_sec >= 0.0),
    sim_day                 INTEGER NOT NULL DEFAULT 1 CHECK (sim_day >= 1),
    orbit_angle_deg         REAL    NOT NULL DEFAULT 0.0 CHECK (orbit_angle_deg >= 0.0 AND orbit_angle_deg < 360.0),
    altitude_km             REAL    NOT NULL DEFAULT 420.0 CHECK (altitude_km BETWEEN 200.0 AND 600.0),
    velocity_kms            REAL    NOT NULL DEFAULT 7.66 CHECK (velocity_kms BETWEEN 6.5 AND 8.5),
    mission_score           INTEGER NOT NULL DEFAULT 900 CHECK (mission_score BETWEEN 0 AND 1000),
    safety_index_pct        REAL    NOT NULL DEFAULT 100.0 CHECK (safety_index_pct BETWEEN 0.0 AND 100.0),
    safe_time_sec           REAL    NOT NULL DEFAULT 0.0 CHECK (safe_time_sec >= 0.0),
    total_tracked_sec       REAL    NOT NULL DEFAULT 0.0 CHECK (total_tracked_sec >= 0.0),
    auto_shed_priority      INTEGER NOT NULL DEFAULT 0 CHECK (auto_shed_priority BETWEEN 0 AND 3),
    next_cargo_arrival_sec  REAL    NOT NULL DEFAULT 604800.0 CHECK (next_cargo_arrival_sec >= 0.0),
    next_cargo_capacity_kg  REAL    NOT NULL DEFAULT 1200.0 CHECK (next_cargo_capacity_kg BETWEEN 0.0 AND 1200.0),
    cargo_delay_pending     INTEGER NOT NULL DEFAULT 0 CHECK (cargo_delay_pending IN (0, 1)),
    drought_elapsed_sec     REAL    NOT NULL DEFAULT 0.0 CHECK (drought_elapsed_sec >= 0.0),
    global_event_cd_sec     REAL    NOT NULL DEFAULT 0.0 CHECK (global_event_cd_sec >= 0.0),
    is_official             INTEGER NOT NULL DEFAULT 1 CHECK (is_official IN (0, 1)),
    integrity_hash          TEXT    NOT NULL DEFAULT '',
    updated_at              TEXT    NOT NULL DEFAULT (datetime('now'))
);

-- 2. Installed Station Modules (Isolated per Slot via Composite PK)
CREATE TABLE IF NOT EXISTS station_modules (
    slot_id                 INTEGER NOT NULL REFERENCES save_slots(slot_id) ON DELETE CASCADE,
    module_uid              INTEGER NOT NULL CHECK (module_uid >= 1),
    module_type_id          TEXT    NOT NULL
                                    CHECK (module_type_id IN ('CORE', 'NODE', 'HAB', 'SOLAR', 'ATCS', 'SCILAB', 'BIOLAB', 'CRYO')),
    grid_x                  INTEGER NOT NULL CHECK (grid_x BETWEEN -32 AND 32),
    grid_y                  INTEGER NOT NULL CHECK (grid_y BETWEEN -32 AND 32),
    rotation_deg            REAL    NOT NULL DEFAULT 0.0 CHECK (rotation_deg >= 0.0 AND rotation_deg < 360.0),
    integrity_pct           REAL    NOT NULL DEFAULT 100.0 CHECK (integrity_pct BETWEEN 0.0 AND 100.0),
    efficiency_pct          REAL    NOT NULL DEFAULT 100.0 CHECK (efficiency_pct BETWEEN 0.0 AND 100.0),
    temperature_c           REAL    NOT NULL DEFAULT 21.4 CHECK (temperature_c BETWEEN -100.0 AND 150.0),
    coolant_temp_c          REAL    NOT NULL DEFAULT 24.0 CHECK (coolant_temp_c BETWEEN -50.0 AND 150.0),
    pressure_kpa            REAL    NOT NULL DEFAULT 101.2 CHECK (pressure_kpa BETWEEN 0.0 AND 150.0),
    o2_partial_kpa          REAL    NOT NULL DEFAULT 21.1 CHECK (o2_partial_kpa BETWEEN 0.0 AND 50.0),
    co2_ppm                 REAL    NOT NULL DEFAULT 680.0 CHECK (co2_ppm BETWEEN 0.0 AND 20000.0),
    battery_max_kwh         REAL    NOT NULL DEFAULT 14.0 CHECK (battery_max_kwh BETWEEN 0.0 AND 60.0),
    battery_charge_kwh      REAL    NOT NULL DEFAULT 14.0 CHECK (battery_charge_kwh >= 0.0 AND battery_charge_kwh <= battery_max_kwh),
    power_enabled           INTEGER NOT NULL DEFAULT 1 CHECK (power_enabled IN (0, 1)),
    is_folded               INTEGER NOT NULL DEFAULT 0 CHECK (is_folded IN (0, 1)),
    solar_auto_track        INTEGER NOT NULL DEFAULT 1 CHECK (solar_auto_track IN (0, 1)),
    solar_angle_deg         REAL    NOT NULL DEFAULT 0.0 CHECK (solar_angle_deg BETWEEN -90.0 AND 90.0),
    pump_throttle           REAL    NOT NULL DEFAULT 1.0 CHECK (pump_throttle BETWEEN 0.25 AND 1.0),
    o2_stored_kg            REAL    NOT NULL DEFAULT 0.0 CHECK (o2_stored_kg BETWEEN 0.0 AND 250.0),
    water_stored_l          REAL    NOT NULL DEFAULT 0.0 CHECK (water_stored_l BETWEEN 0.0 AND 1000.0),
    hydrazine_stored_kg     REAL    NOT NULL DEFAULT 0.0 CHECK (hydrazine_stored_kg BETWEEN 0.0 AND 2000.0),
    spare_parts_stored_kg   REAL    NOT NULL DEFAULT 0.0 CHECK (spare_parts_stored_kg BETWEEN 0.0 AND 800.0),
    has_leak                INTEGER NOT NULL DEFAULT 0 CHECK (has_leak IN (0, 1)),
    leak_detected           INTEGER NOT NULL DEFAULT 0 CHECK (leak_detected IN (0, 1)),
    leak_severity           INTEGER NOT NULL DEFAULT 0 CHECK (leak_severity BETWEEN 0 AND 3),
    PRIMARY KEY (slot_id, module_uid),
    UNIQUE (slot_id, grid_x, grid_y)
) WITHOUT ROWID;

-- 3. Inter-Module Bulkheads & Airlock Seals
CREATE TABLE IF NOT EXISTS module_bulkheads (
    slot_id                 INTEGER NOT NULL,
    bulkhead_id             INTEGER NOT NULL CHECK (bulkhead_id >= 1),
    module_a_uid            INTEGER NOT NULL,
    module_b_uid            INTEGER NOT NULL,
    is_open                 INTEGER NOT NULL DEFAULT 1 CHECK (is_open IN (0, 1)),
    seal_integrity_pct      REAL    NOT NULL DEFAULT 100.0 CHECK (seal_integrity_pct BETWEEN 0.0 AND 100.0),
    PRIMARY KEY (slot_id, bulkhead_id),
    CHECK (module_a_uid <> module_b_uid),
    FOREIGN KEY (slot_id) REFERENCES save_slots(slot_id) ON DELETE CASCADE,
    FOREIGN KEY (slot_id, module_a_uid) REFERENCES station_modules(slot_id, module_uid) ON DELETE CASCADE,
    FOREIGN KEY (slot_id, module_b_uid) REFERENCES station_modules(slot_id, module_uid) ON DELETE CASCADE
) WITHOUT ROWID;

-- 4. Crew Roster & Task Assignments
CREATE TABLE IF NOT EXISTS crew_members (
    slot_id                 INTEGER NOT NULL,
    crew_id                 INTEGER NOT NULL CHECK (crew_id >= 1),
    crew_name               TEXT    NOT NULL CHECK (length(trim(crew_name)) > 0),
    specialty               TEXT    NOT NULL,
    current_module_uid      INTEGER NOT NULL,
    target_module_uid       INTEGER NOT NULL DEFAULT 0 CHECK (target_module_uid >= 0),
    stamina_pct             REAL    NOT NULL DEFAULT 100.0 CHECK (stamina_pct BETWEEN 0.0 AND 100.0),
    task_type               INTEGER NOT NULL DEFAULT 0 CHECK (task_type BETWEEN 0 AND 6),
    task_progress_pct       REAL    NOT NULL DEFAULT 0.0 CHECK (task_progress_pct BETWEEN 0.0 AND 100.0),
    is_eva                  INTEGER NOT NULL DEFAULT 0 CHECK (is_eva IN (0, 1)),
    is_sheltered            INTEGER NOT NULL DEFAULT 0 CHECK (is_sheltered IN (0, 1)),
    PRIMARY KEY (slot_id, crew_id),
    FOREIGN KEY (slot_id) REFERENCES save_slots(slot_id) ON DELETE CASCADE,
    FOREIGN KEY (slot_id, current_module_uid) REFERENCES station_modules(slot_id, module_uid) ON DELETE CASCADE
) WITHOUT ROWID;

-- 5. Orbital Research Contracts (5 Required for Victory)
CREATE TABLE IF NOT EXISTS research_projects (
    slot_id                 INTEGER NOT NULL REFERENCES save_slots(slot_id) ON DELETE CASCADE,
    project_id              INTEGER NOT NULL CHECK (project_id >= 1),
    project_code            TEXT    NOT NULL,
    title                   TEXT    NOT NULL,
    required_module_type    TEXT    NOT NULL CHECK (required_module_type IN ('SCILAB', 'BIOLAB')),
    progress_pct            REAL    NOT NULL DEFAULT 0.0 CHECK (progress_pct BETWEEN 0.0 AND 100.0),
    is_active               INTEGER NOT NULL DEFAULT 0 CHECK (is_active IN (0, 1)),
    is_completed            INTEGER NOT NULL DEFAULT 0 CHECK (is_completed IN (0, 1)),
    PRIMARY KEY (slot_id, project_id),
    UNIQUE (slot_id, project_code)
) WITHOUT ROWID;

-- 6. Active & Pending Random Events
CREATE TABLE IF NOT EXISTS active_events (
    slot_id                 INTEGER NOT NULL REFERENCES save_slots(slot_id) ON DELETE CASCADE,
    event_uid               INTEGER NOT NULL CHECK (event_uid >= 1),
    event_type_id           TEXT    NOT NULL
                                    CHECK (event_type_id IN ('EVT_SOLAR_STORM', 'EVT_MICROMETEOROID', 'EVT_MICRO_LEAK', 'EVT_SPACE_DEBRIS', 'EVT_CARGO_DELAY')),
    severity                INTEGER NOT NULL DEFAULT 1 CHECK (severity BETWEEN 0 AND 3),
    target_module_uid       INTEGER NOT NULL DEFAULT 0 CHECK (target_module_uid >= 0),
    lead_time_rem_sec       REAL    NOT NULL DEFAULT 0.0 CHECK (lead_time_rem_sec >= 0.0),
    duration_rem_sec        REAL    NOT NULL DEFAULT 0.0 CHECK (duration_rem_sec >= 0.0),
    collision_risk_pct      REAL    NOT NULL DEFAULT 0.0 CHECK (collision_risk_pct BETWEEN 0.0 AND 100.0),
    PRIMARY KEY (slot_id, event_uid)
) WITHOUT ROWID;

-- 7. Event Director Cooldowns
CREATE TABLE IF NOT EXISTS event_cooldowns (
    slot_id                 INTEGER NOT NULL REFERENCES save_slots(slot_id) ON DELETE CASCADE,
    event_type_id           TEXT    NOT NULL
                                    CHECK (event_type_id IN ('EVT_SOLAR_STORM', 'EVT_MICROMETEOROID', 'EVT_MICRO_LEAK', 'EVT_SPACE_DEBRIS', 'EVT_CARGO_DELAY')),
    cooldown_rem_sec        REAL    NOT NULL DEFAULT 0.0 CHECK (cooldown_rem_sec >= 0.0),
    PRIMARY KEY (slot_id, event_type_id)
) WITHOUT ROWID;

-- 8. Telemetry Trend History (90-Minute Orbital Window)
CREATE TABLE IF NOT EXISTS telemetry_history (
    slot_id                 INTEGER NOT NULL REFERENCES save_slots(slot_id) ON DELETE CASCADE,
    sample_id               INTEGER NOT NULL CHECK (sample_id >= 1),
    sim_elapsed_sec         REAL    NOT NULL CHECK (sim_elapsed_sec >= 0.0),
    power_gen_kw            REAL    NOT NULL CHECK (power_gen_kw >= 0.0),
    power_load_kw           REAL    NOT NULL CHECK (power_load_kw >= 0.0),
    max_temp_c              REAL    NOT NULL CHECK (max_temp_c BETWEEN -100.0 AND 150.0),
    avg_o2_pct              REAL    NOT NULL CHECK (avg_o2_pct BETWEEN 0.0 AND 50.0),
    PRIMARY KEY (slot_id, sample_id)
) WITHOUT ROWID;

-- 9. System Console & Event Logs
CREATE TABLE IF NOT EXISTS event_logs (
    slot_id                 INTEGER NOT NULL REFERENCES save_slots(slot_id) ON DELETE CASCADE,
    log_id                  INTEGER NOT NULL CHECK (log_id >= 1),
    sim_time_label          TEXT    NOT NULL,
    severity                INTEGER NOT NULL DEFAULT 0 CHECK (severity BETWEEN 0 AND 3),
    message                 TEXT    NOT NULL,
    target_module_uid       INTEGER NOT NULL DEFAULT 0 CHECK (target_module_uid >= 0),
    PRIMARY KEY (slot_id, log_id)
) WITHOUT ROWID;

-- Secondary Indexes (Composite PKs already cover slot_id lookups; add time ordering for telemetry)
CREATE INDEX IF NOT EXISTS idx_telemetry_slot_time ON telemetry_history(slot_id, sim_elapsed_sec);

-- ============================================================================
-- SEED DATA: Default New Game State (Slot 1 - HELIOS-IV Starter Configuration)
-- ============================================================================

INSERT OR IGNORE INTO save_slots (
    slot_id, slot_name, schema_version, orbit_scenario_id, sim_elapsed_sec, sim_day,
    orbit_angle_deg, altitude_km, velocity_kms, mission_score,
    safety_index_pct, next_cargo_arrival_sec, next_cargo_capacity_kg
) VALUES (
    1, 'Default Mission - Nominal Orbit', 2, 'NOMINAL_420KM', 0.0, 1,
    15.0, 420.0, 7.66, 900,
    100.0, 604800.0, 1200.0
);

-- Starter Modules: CORE (1), NODE (2), HAB (3)
INSERT OR IGNORE INTO station_modules (
    slot_id, module_uid, module_type_id, grid_x, grid_y,
    integrity_pct, efficiency_pct, temperature_c, coolant_temp_c, pressure_kpa,
    o2_partial_kpa, co2_ppm, battery_max_kwh, battery_charge_kwh, power_enabled,
    o2_stored_kg, water_stored_l, hydrazine_stored_kg, spare_parts_stored_kg
) VALUES
    (1, 1, 'CORE', 0, 0, 100.0, 100.0, 21.2, 24.0, 101.2, 21.1, 650.0, 14.0, 14.0, 1, 40.0, 150.0, 400.0, 100.0),
    (1, 2, 'NODE', 1, 0, 100.0, 100.0, 21.0, 24.0, 101.2, 21.1, 660.0,  4.0,  4.0, 1, 15.0,  50.0, 100.0,  80.0),
    (1, 3, 'HAB',  2, 0, 100.0, 100.0, 21.5, 24.0, 101.2, 21.1, 680.0,  4.0,  4.0, 1, 45.0, 250.0,   0.0,  60.0);

-- Starter Bulkhead Connections
INSERT OR IGNORE INTO module_bulkheads (
    slot_id, bulkhead_id, module_a_uid, module_b_uid, is_open, seal_integrity_pct
) VALUES
    (1, 1, 1, 2, 1, 100.0),
    (1, 2, 2, 3, 1, 100.0);

-- Starter Crew (2 Astronauts)
INSERT OR IGNORE INTO crew_members (
    slot_id, crew_id, crew_name, specialty, current_module_uid, stamina_pct, task_type
) VALUES
    (1, 1, 'Cmdr. Elena Vance', 'Flight Operations', 1, 100.0, 0),
    (1, 2, 'Eng. Marcus Chen',  'Systems & EVA',     3, 100.0, 0);

-- 5 Primary Orbital Research Projects
INSERT OR IGNORE INTO research_projects (
    slot_id, project_id, project_code, title, required_module_type, progress_pct, is_active, is_completed
) VALUES
    (1, 1, 'EXP-01', 'Microgravity Alloy Crystallization',    'SCILAB', 0.0, 0, 0),
    (1, 2, 'EXP-02', 'Closed-Loop Algae Oxygenation',       'BIOLAB', 0.0, 0, 0),
    (1, 3, 'EXP-03', 'Zero-G Fluid Capillary Dynamics',     'SCILAB', 0.0, 0, 0),
    (1, 4, 'EXP-04', 'Hydroponic Wheat Radiation Assay',    'BIOLAB', 0.0, 0, 0),
    (1, 5, 'EXP-05', 'Superconducting Plasma Containment',  'SCILAB', 0.0, 0, 0);

-- Initial Event Cooldowns
INSERT OR IGNORE INTO event_cooldowns (slot_id, event_type_id, cooldown_rem_sec) VALUES
    (1, 'EVT_SOLAR_STORM',    0.0),
    (1, 'EVT_MICROMETEOROID', 0.0),
    (1, 'EVT_MICRO_LEAK',     0.0),
    (1, 'EVT_SPACE_DEBRIS',   0.0),
    (1, 'EVT_CARGO_DELAY',    0.0);

-- Initial Console Log Entry
INSERT OR IGNORE INTO event_logs (
    slot_id, log_id, sim_time_label, severity, message, target_module_uid
) VALUES (
    1, 1, '[00:00:00]', 0, 'SYSTEM: HELIOS-IV flight telemetry online. Nominal orbit 420.0 km.', 1
);

COMMIT;