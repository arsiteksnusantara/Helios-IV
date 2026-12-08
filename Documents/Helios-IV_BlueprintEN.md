# HELIOS-IV: Orbital Station Operations Control
**Game Design Blueprint, Conceptual Architecture & Balancing Configuration**  
*Target Platform: 2D Single-Window Desktop Application (Lazarus IDE / Free Pascal / BGRABitmap)*

---

## 1. Title, Visual Perspective & Core Concept

* **Game Title:** **HELIOS-IV: Orbital Station Operations Control**
* **Simulation Field:** Operation of a Space Station in Low Earth Orbit (nominal altitude 420 km).
* **Brief Premise:** The player serves as Flight Operations Director controlling all vital subsystems of a modular space station in real time. Amidst the extreme orbital day-night cycle, limited supplies from Earth, and space environment threats, the player must maintain crew safety while completing scientific research contracts.
* **2D Visual Perspective:** Orthographic schematic top-down view styled like a dark mission control telemetry screen. Station modules are depicted as technical cylinders and connecting nodes with concise visual cutaways showing power lines, coolant pipes, airlock door status, and crew positions directly inside the rooms.
* **Main Appeal:** A tightly thermodynamically and logistically constrained closed ecosystem simulation. No action stands alone; turning on research equipment adds electrical load, generates waste heat that must be rejected by external radiators, and forces solar panel angle adjustments which in turn increase thin-atmosphere drag and accelerate orbital decay.

---

## 2. Core Gameplay Loop & End Conditions

### Micro Game Cycle (Seconds to Minutes Scale)
1. **Telemetry Observation:** Monitor global indicators on the Header Panel, trend graphs on the Bottom Panel, and status color overlays on the station canvas.
2. **Diagnosis & Selection:** Click on modules, connections, or external devices showing anomalies to read detailed parameters in the Inspector on the Right Panel.
3. **System Intervention:** Adjust power allocation, open or close airlock hatch valves, set coolant pump speeds, rotate solar panel angles, or assign crew to perform repairs.
4. **Stability Verification:** Observe telemetry curve changes and system log confirmations until all parameters return to normal operating thresholds.

### Macro Game Cycle (90-Minute Orbit to Daily Scale)
1. **Light-Eclipse Cycle Management:** Maximize battery charging during the 55-minute sunlit phase so that reserves are sufficient to sustain operations during the 35-minute Earth shadow phase.
2. **Orbit Maintenance & Logistics:** Perform periodic thruster burns to compensate for orbital altitude decay and approve docking schedules for cargo vehicles carrying oxygen, water, and spare parts.
3. **Expansion & Research:** Install new modules according to the mission budget and allocate remaining power to run high-value scientific experiments.

### End Conditions
* **Win Condition:** Successfully maintain station operations for the full contract duration (30 simulation days), keep the average safety index at least 85 percent, and complete 5 major orbital experiment projects.
* **Lose Condition:** Any of the following fatal failures occurs: uncontrolled decompression of all active habitation modules, carbon dioxide concentration or room temperature exceeding crew survival limits beyond emergency tolerance time, total electrical power depletion permanently disabling life support systems, or orbital altitude decaying below 250 km triggering station re-entry into the atmosphere.
* **Endless Mode:** After achieving the contract target, the player may continue operations indefinitely with an ever-increasing component wear rate to pursue the highest survival duration record.

---

## 3. Mechanics, Variables & Simulation Systems

### Subsystem Mapping and Main Variables

| Subsystem | Main Variables | Unit | Nominal Operating Range |
| :--- | :--- | :--- | :--- |
| **Electrical (EPS)** | Solar Generation, Total Load, Battery Reserve, Solar Cell Efficiency | kW, kW, kWh, percent | Battery reserve 30 to 100 percent; cell efficiency above 80 percent |
| **Thermal Management (ATCS)** | Module Cabin Temperature, Internal Heat Load, Radiator Heat Rejection, Coolant Fluid Temperature | $^\circ\text{C}$, kW thermal, kW thermal, $^\circ\text{C}$ | Cabin temperature 18 to 26 $^\circ\text{C}$; fluid temperature below 65 $^\circ\text{C}$ |
| **Life Support (ECLSS)** | Total Cabin Pressure, Oxygen Partial Pressure, Carbon Dioxide Level, Water Reserve, Hull Integrity | kPa, kPa, ppm, liters, percent | Pressure 98 to 103 kPa; Oxygen 19 to 23 kPa; Carbon Dioxide below 1,000 ppm |
| **Orbital & Propulsion (GNC)** | Orbital Altitude, Orbital Decay Rate, Hydrazine Propellant Reserve, Orbital Angle Phase | km, meters per day, kg, degrees | Altitude 380 to 430 km; decay 50 to 150 meters per day |
| **Crew & Mission** | Crew Stamina, Experiment Progress, Spare Parts Reserve | percent, percent, kg | Stamina above 40 percent for optimal repair rate |

### Cause-and-Effect Relationships Between Variables
* **Electrical and Orbital Cycle:** During Earth's eclipse phase, solar panel generation drops to zero kilowatts and all device needs are switched entirely to batteries. The larger the electrical load maintained during eclipse, the deeper the discharge cycle, which gradually reduces maximum battery capacity over the long term.
* **Power-to-Heat Conversion:** Almost all electrical energy consumed inside the module is converted into internal heat. Circulation pumps move this heat to external radiators for rejection into vacuum. When the station side faces full sunlight, external thermal radiation reduces radiator heat rejection efficiency so that coolant fluid temperature rises more quickly.
* **Crew Metabolism and Air Quality:** Each crew member continuously consumes oxygen and releases carbon dioxide and body heat. Air purifier units require constant electrical power to absorb carbon dioxide. If power to this unit is cut to save battery, carbon dioxide levels rise above 3,000 ppm and trigger a drastic decline in crew stamina and work speed.
* **Panel Geometry and Atmospheric Drag:** Expanding the station with additional modules or positioning solar panels perpendicular to the orbital motion direction increases the cross-sectional area of thin-atmosphere drag. This accelerates orbital altitude decay, forcing more frequent propellant burns.

### Chain Crisis Mechanism
A micrometeoroid impact damaging one radiator fin cuts heat rejection capacity by 40 percent. Temperature in the battery module begins to exceed 45 $^\circ\text{C}$, which triggers automatic reduction of battery power output to prevent permanent thermal damage. This electrical supply reduction causes the air purifier and backup coolant pump to lose power. Without rapid intervention in the form of shutting down non-essential laboratory modules, isolating airlock doors, and assigning crew to spacewalk repairs, the surge in carbon dioxide and heat will paralyze the entire station within minutes.

### Difficulty Escalation & Random Events
* **Gradual Degradation:** Every pump, door seal, and solar cell experiences daily wear. Without a preventive maintenance schedule using spare parts, component efficiency declines and power consumption for the same work output continuously increases.
* **Probability-Based Random Events:**
  * *Solar Radiation Storm:* Triggers a surge in solar panel degradation, temporary telemetry reading disturbances, and forces crew to shelter in the shielded core module for several simulation hours.
  * *Micrometeoroid Impact:* Instantly damages external components or the hull with a risk of secondary leaks.
  * *Micro Hull Leak:* Slow air pressure decline in one particular module requiring rapid tracking, bulkhead isolation, and patching before oxygen is depleted.
  * *Space Debris Warning:* Gives the player a tight deadline to execute an avoidance maneuver at the cost of propellant reserves, or take the risk of physical impact on a random module.
  * *Cargo Vehicle Delay:* Shifts the supply arrival schedule by several days, forcing strict rationing of water, oxygen, and spare parts.

---

## 4. Interface Mapping (MainForm) & Interaction Flow

### Header Panel (Top)
* **Time Control:** Simulation day and hour indicator, orbital phase indicator (Sunlit or Eclipse with remaining duration), and time speed button group (Pause, 1x, 5x, 20x, 60x).
* **Global Vital Metrics Indicators:** Four summary number blocks with colored progress bars for Net Power Balance (kW), Battery Reserve (percent), Average Cabin Pressure and Carbon Dioxide Level, and Orbital Altitude (km).
* **Score & Critical Warnings:** Mission Performance Index indicator (0 to 1,000 scale) and critical status warning buttons that light up yellow or red; clicking a warning button immediately centers the canvas view on the module causing the problem.

### Main Panel (Center) & Bottom Panel
* **Interactive BGRABitmap Canvas:** Displays the entire space station configuration. Left-click selects modules, bulkhead doors, solar panels, radiators, or docking ports. Right-click drag moves the camera freely, while mouse wheel rotation adjusts zoom level in steps.
* **Overlay Mode Selector (Small Bar on Canvas Edge):** Four radio buttons to switch data visualization layers between Normal Schematic View, Thermal Heat Map, Electrical Flow, and Atmospheric Pressure.
* **Bottom Panel (Split into Two Columns):**
  * *Left Column (Telemetry Trend Graphs):* Displays real-time line curves comparing power generation versus load, highest module temperature trends, and oxygen reserve over the last orbital cycle.
  * *Right Column (Event Log & System Console):* Chronological list of system events with severity filter buttons (All, Warning, Critical). Clicking a log entry related to a particular module immediately selects that module.

### Right Panel (Inspector & Controls)
* **Contextual Property Inspector (Top Section):** Contents change entirely following the object selected on the canvas:
  * *When selecting an Internal Module:* Displays physical condition, temperature, pressure, and power consumption of that module; equipped with a main power breaker toggle switch, open or close airlock door command buttons on each side of the module, local coolant power limit slider, and repair assignment command button for crew.
  * *When selecting a Solar Panel or Radiator:* Displays current efficiency and drag area; equipped with a manual tilt angle slider, automatic sun-tracking mode toggle, and emergency folding button to reduce drag during storms or maneuvers.
  * *When no object is selected:* Displays Global Station Summary, full crew task allocation list, and new module installation queue button.
* **Operations & Maneuver Controls (Middle Section):** Automatic shutdown priority selection dropdown during critical power, orbital altitude target slider, thruster burn execution button with propellant usage estimate, and cargo docking schedule confirmation button.
* **Simulation Settings (Bottom Section):** Background grid display toggle, compact number labels above modules toggle, and auto-pause setting dropdown when critical warnings appear.

### Canvas-to-Right-Panel Synchronization Flow
When the user clicks an area on the canvas, the system maps screen coordinates to station coordinates and matches them against the geometry bounds of the topmost object. The selected object is immediately marked with a high-contrast highlight frame on the canvas. Simultaneously, all input components in the Right Panel take on the actual values of that object and adjust the visibility of their action buttons. Each time the user moves a slider or presses a switch in the Right Panel, the new target value is sent directly to the simulation state manager, affecting calculations in the next logic cycle, and producing immediate visual changes in the flow or module indicators on the canvas.

---

## 5. BGRABitmap Rendering Strategy & Performance Optimization

### Rendering Layer Separation

| Layer Order | Layer Name | Update Frequency | Procedural Visual Elements |
| :--- | :--- | :--- | :--- |
| **Layer 1** | Space Background & Horizon | Only when window size changes or significant orbital phase changes | Deep dark background, static star field, and Earth atmosphere arc gradient shifting between bright blue and dark night. |
| **Layer 2** | Static Station Structure | Only when new modules are installed, camera scale is changed, or hull integrity changes | Module cylinder bodies, connecting trusses, permanent pipe lines, and smooth-edged panel line textures (*anti-aliased*) stored in intermediate buffers. |
| **Layer 3** | Animation & Dynamic Flow | Every frame (30 to 60 times per second) | Visual angle changes of solar panels and radiators, moving dashed lines along power cables and coolant pipes according to flow rate, transparent circle particle jets on thrusters, and crew position icons moving between modules. |
| **Layer 4** | Data Overlay & Interaction | Every frame | Semi-transparent color wash over modules according to active overlay mode (e.g., blue-to-red gradient for temperature), selected module highlight frame, pulsing warning rings for problem modules, and compact number labels. |

### CPU Load Optimization Techniques
* **Tiered Buffer Caching:** Layers 1 and 2 are stored as saved images in memory. On each routine frame cycle, the graphics engine simply copies the combined result of these static layers to the main buffer before drawing Layers 3 and 4 on top, so the processor does not need to recompute hundreds of module truss lines dozens of times per second.
* **Pre-Rendered Glow Assets:** Indicator light glow effects, thruster gas plume effects, and crew symbols are created once at application startup into small image pieces with transparency channels. During simulation, these effects are simply pasted repeatedly without expensive real-time blur or drop shadow computations on the CPU.
* **Scheduled Graph Updates:** Telemetry graphs in the Bottom Panel are not redrawn on every main canvas frame, but updated every one second of simulation time or when new data is recorded to history, keeping processor usage low even on high-resolution monitors.
* **Deferred Rendering When Inactive:** Canvas drawing is paused temporarily when the application window is minimized, and pure double-buffer copy techniques ensure a flicker-free interface.

---

## 6. State Architecture & Simulation Cycle (Conceptual)

### Entity & Module Hierarchy
* **Simulation World Manager (Top Level):** Stores simulation clock, orbital angle position, solar illumination status, list of active random events, metric history for graphs, and mission contract target status.
* **Parent Station:** Acts as an internal network coordinator that maps physical interconnectivity between modules (which module connects to which through which bulkhead door), calculates integrated power balance, and manages shared coolant distribution and logistics reserves.
* **Station Module (Node Entity):** Stores independent data such as room volume, list of installed devices, cabin temperature, air pressure, gas composition, and hull integrity percentage. Each connection between modules is managed by a Bulkhead Door entity that determines air flow openness status and crew movement paths.
* **Support Entities:** Includes the Crew Unit list (storing current module location, stamina level, and ongoing repair or research tasks) and Visiting Vehicle entities that track approach position, docking status, and cargo payload.

### Separation of Logic and Screen Rendering Rhythm
* **Fixed Logic Cycle:** Physics and resource balance calculations are always run using a uniform simulation time step (one logic step represents one second of simulation time). The update order within one step is always fixed: orbital position and illumination update, power production and allocation calculation, heat transfer calculation, per-module atmosphere consumption and filtering update, crew movement evaluation, then hazard condition checking.
* **Independent Rendering Cycle:** BGRABitmap canvas drawing is triggered by a separate screen timer with a target of 30 to 60 frames per second. The drawing process only reads the current state from the Simulation World Manager and never modifies physics variables.
* **Interface Control Update Throttling:** Refresh of number labels, progress bars, and standard control lists on the Header Panel and Right Panel is limited to about four times per second so that the desktop interface system remains responsive and is not burdened by text display update queues.

### Time Speed Change Handling
* **Pause Mode:** The logic cycle is halted entirely so no physics values or resource consumption change. However, the screen rendering cycle and all user interactions (moving camera, checking modules, adjusting valves or power priorities) remain fully active so the player can strategize emergency handling without time pressure.
* **Time Acceleration Mode (5x to 60x):** The simulation engine executes several fixed logic steps consecutively between two rendering frames to maintain numerical stability and energy conservation accuracy without increasing the time step size. There is a safety limit on the maximum number of steps per timer cycle so the interface does not freeze on low-spec devices, along with an automatic slowdown mechanism back to normal speed or immediate pause if a critical anomaly is detected.

---

## 7. Progression, Scoring & Player Targets

### Performance Scoring System
The final score and Mission Performance Index are calculated cumulatively from four main components evaluated at each simulation day transition:
1. **Safety Stability (Largest Weight):** Measured from the percentage of time all occupied modules remain within safe temperature, pressure, and air quality zones without crew injury records or emergency shutdowns.
2. **Resource Efficiency:** Assesses how optimally solar power is utilized, the minimal depth of battery discharge cycles, and fuel-efficient use of propellant in maintaining ideal orbital altitude.
3. **Research Productivity:** Calculated from the number of experiment projects successfully completed on time without being halted midway due to power shortages or unstable room temperatures.
4. **Logistics & Maintenance Discipline:** Measures the punctuality of cargo vehicle arrival schedules without delay penalties and success in keeping average mechanical component condition above critical wear thresholds.

### Short-Term & Long-Term Targets
* **Short-Term Targets (Per Orbit to Daily):** Keep battery reserve always above 25 percent at the end of each eclipse phase, complete daily maintenance schedules before pump efficiency drops below 80 percent, and balance heat rejection when running high-power research equipment.
* **Long-Term Targets (Weekly to End of Contract):** Develop the initial three-module configuration into an integrated eight-module complex including a biology laboratory, additional power generation module, and cryogenic storage room; improve water and oxygen recycling system efficiency above 85 percent; and complete five major space agency experiments.

### Replayability Drivers
* **Initial Orbit Profile Variations:** Players can choose different orbital scenarios before starting, such as a very low orbit that enables more frequent cargo deliveries but demands much greater propellant corrections, or a high-inclination orbit with more aggressive solar radiation exposure.
* **Freedom of Module Assembly Topology:** Because players are free to decide which docking ports to attach new expansion modules to, different physical station structures will create unique power disconnection points, heat distribution, and crew evacuation routes in each game session.
* **Challenge Scenarios & Random Seed Variations:** A crisis recovery mode is available that places the player directly in the middle of a station with half the systems broken in the first minute, along with an anomaly schedule randomization system ensuring no two game sessions have identical disruption patterns.

---

## 8. Simulation Data Configuration & Balancing

### 8.1. Global Constants & Environmental Parameters

| Parameter | Configuration Value | Unit | Mechanical Description |
| :--- | :---: | :--- | :--- |
| **Full Orbit Duration** | 90 | minutes | 55 minutes Sunlit Phase (0.917 hours) + 35 minutes Eclipse Phase (0.583 hours) |
| **Battery Charging Efficiency** | 90 | percent | 10% of charging power lost as waste heat in the battery module |
| **Electricity-to-Heat Conversion** | 100 | percent | 1 kW electrical load inside the module produces 1 kWt internal heat load |
| **Battery Degradation Threshold** | Below 30 | percent SoC | Discharge below 30% accelerates maximum capacity decline |
| **Cabin Air Heat Capacity** | 0.04 | $\text{kWh} / (^\circ\text{C} \cdot 100\,\text{m}^3)$ | Determines how quickly module temperature rises/falls when heat balance is imbalanced |
| **Water-to-$O_2$ Electrolysis Ratio** | 1.125 | liters water / kg $O_2$ | Amount of water split by ECLSS generator to produce 1 kg oxygen |
| **$CO_2$ Hazard Limits** | 1,000 / 3,000 / 5,000 | ppm | Warning / Crew Stamina Penalty / Critical Toxicity (triggers lose condition) |

### 8.2. Main Balancing Table for 8 Station Modules
The first three modules constitute the **Initial Configuration (Starter)**, while modules 4 through 8 are **Expansion Modules**.

| No | Module Name (ID) | Dry Mass (tons) | Cabin Volume ($\text{m}^3$) | Standby / Active Power (kW) | Max Solar Generation (kW) | Battery Capacity (kWh) | Standby / Active Heat (kWt) | Radiator Rejection Sunlit / Eclipse (kWt) | Normal / Folded Drag Area ($\text{m}^2$) |
| :-: | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **1** | **Core Control Module** *(CORE)* | 20.0 | 80 | 1.8 / 3.5 | 18.0 | 14.0 | 1.8 / 3.5 | 7.0 / 9.0 | 28 / 14 |
| **2** | **Node & Docking** *(NODE)* | 12.0 | 45 | 0.5 / 1.5 | 0.0 | 4.0 | 0.5 / 1.5 | 1.0 / 1.2 | 10 / 10 |
| **3** | **Habitation & ECLSS** *(HAB)* | 16.0 | 75 | 1.5 / 3.5 | 0.0 | 4.0 | 1.5 / 3.5 | 1.5 / 1.8 | 12 / 12 |
| **4** | **Solar Array & EPS** *(SOLAR)* | 14.5 | 0* | 0.3 / 0.8 | 36.0 | 40.0 | 0.5 / 1.2 | 2.0 / 2.5 | 65 / 18 |
| **5** | **Radiator Array** *(ATCS)* | 11.0 | 15 | 0.5 / 2.2 | 0.0 | 2.0 | 0.5 / 2.2 | 28.0 / 36.0 | 35 / 12 |
| **6** | **Main Research Lab** *(SCILAB)* | 15.0 | 70 | 2.5 / 9.5 | 0.0 | 4.0 | 2.5 / 9.5 | 1.5 / 1.8 | 14 / 14 |
| **7** | **Biology & Hydroponics Lab** *(BIOLAB)* | 13.5 | 65 | 2.0 / 6.5 | 0.0 | 4.0 | 2.0 / 6.5 | 1.5 / 1.8 | 13 / 13 |
| **8** | **Cryogenic Storage** *(CRYO)* | 10.5 | 50 | 0.5 / 3.0 | 0.0 | 6.0 | 0.5 / 3.0 | 2.0 / 2.4 | 11 / 11 |

*\*Note: The `SOLAR` module is an unpressurized external truss (0 $\text{m}^3$), so it requires no air supply and repairs can only be performed via EVA (extravehicular activity) or robotic arm.*

### 8.3. Logistics Capacity, Special Functions & Expansion Parameters

| Module ID | $O_2$ Capacity (kg) | Water Capacity (L) | Hydrazine Capacity (kg) | Spare Parts Capacity (kg) | Max Crew Slots | Special Function & Rules |
| :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| **CORE** | 40 | 150 | 400 | 100 | 2 | Has radiation shielding (crew shelter during solar storms) and main thrusters. |
| **NODE** | 15 | 50 | 100 | 80 | 2 | Provides 4 module connection ports and 1 cargo vehicle docking port; equipped with 1 EVA airlock. |
| **HAB** | 45 | 250 | 0 | 60 | 4 | Main ECLSS unit: $CO_2$ absorption capacity 6.5 kg/day, water recycling 85%, crew stamina recovery +25%/hour. |
| **SOLAR** | 0 | 0 | 0 | 0 | 0 | Panel folding reduces power generation to 15%, but cuts atmospheric drag by 72%. |
| **ATCS** | 0 | 0 | 0 | 40 | 1 | Pump power adjustable 25%–100% via slider; heat rejection efficiency directly proportional to pump speed. |
| **SCILAB** | 10 | 40 | 0 | 50 | 2 | Runs physics/material experiments; research rate +10%/day (without crew) or +25%/day (with 1 active crew). |
| **BIOLAB** | 15 | 120 | 0 | 40 | 2 | When active: uses 1.5 L/day water, produces +0.45 kg/day $O_2$, absorbs 0.55 kg/day $CO_2$, and runs biology research. |
| **CRYO** | 180 | 800 | 1,500 | 600 | 1 | If power is reduced to Standby (0.5 kW), cryogenic cooling stops and $O_2$ boil-off of 2.5 kg/day occurs. |

### 8.4. Crew Metabolism, Consumption & Performance
All figures are stated **per 1 crew member**. The initial station starts with **2 crew** and can accommodate up to **6 crew** after expansion.

| Crew Attribute | Rest / Normal Condition | Heavy Work / Repair Condition | Unit | System Impact |
| :--- | :---: | :---: | :--- | :--- |
| **Oxygen ($O_2$) Consumption** | 0.84 | 1.25 | kg / day | Drawn directly from the module where the crew is located |
| **Carbon Dioxide ($CO_2$) Production** | 1.00 | 1.50 | kg / day | Increases ppm concentration in that module |
| **Gross Water Consumption** | 3.50 | 4.20 | liters / day | With 85% recycling in `HAB`, net loss is only **0.53 L/day** |
| **Metabolic Body Heat** | 0.12 | 0.25 | kWt | Added to the heat load of the module where the crew is located |
| **Stamina Change** | +25 (in `HAB`) / -2 (on watch) | -12 (internal) / -25 (EVA) | percent / hour | Below 40%, repair and research speed drops by 50% |
| **Module Repair Rate** | — | +8 (internal) / +5 (EVA) | percent integrity / hour | Consumes **2.5 kg spare parts** per +10% integrity repair |

### 8.5. Orbital, Propulsion & Component Degradation Parameters
* **Orbital Altitude Decay:**
  * Calculated from the ratio of *Total Drag Area ($\text{m}^2$) divided by Total Station Mass (tons)*.
  * **Altitude 420 km (Nominal):** 63 meters/day per unit ratio ($\text{m}^2/\text{ton}$).
  * **Altitude 380 km (Lower Safe Limit):** 125 meters/day per unit ratio.
  * **Altitude 320 km (Critical):** 340 meters/day per unit ratio.
* **Propellant Consumption (Reboost & Debris Avoidance Maneuvers):**
  * **Orbit Raise (*Reboost*):** **0.25 kg hydrazine per ton total station mass for each +1 km altitude** (Example: raising a 120-ton station by +2 km consumes 60 kg hydrazine).
  * **Debris Avoidance Maneuver:** Requires a rapid burn equivalent to 0.40 kg hydrazine per ton station mass (reduces impact risk to 0%).
* **Daily Component Degradation Rate (Without Random Events):**
  * **Solar Cells (`CORE`, `SOLAR`):** Decline **0.4% efficiency per day** (surges to 3.0%/day during Radiation Storm).
  * **Coolant Pumps (`ATCS`) & ECLSS Unit (`HAB`):** Decline **1.2% condition per day** at full load.
  * **Door Seals & Module Hull:** Decline **0.2% integrity per day** due to orbital day-night thermal expansion cycles.
* **Standard Payload of 1 Supply Cargo Vehicle (Arrives every 7 Days):**
  * Carries total capacity 1,200 kg (default combination customizable by player before launch: 120 kg $O_2$, 300 L water, 500 kg hydrazine, and 280 kg spare parts).

### 8.6. Simulation Balance Verification (*Sanity Check*)

| Balance Metric | Initial Station (3 Modules, 2 Crew) | Full Station (8 Active Modules, 6 Crew) | Gameplay Analysis |
| :--- | :---: | :---: | :--- |
| **Total Dry Mass** | 48.0 tons | 112.5 tons | Full station (+logistics ~125 tons) realistically equivalent to a modern orbital station |
| **Active Electrical Load** | 8.5 kW | 30.5 kW | — |
| **Energy Requirement for 1 Orbit** *(including battery losses)* | 13.30 kWh | 47.73 kWh | — |
| **Solar Production for 1 Orbit** *(55 minutes sunlit, 100% eff)* | 16.50 kWh *(Surplus +3.20 kWh)* | 49.50 kWh *(Surplus +1.77 kWh)* | At full station, just 5% solar cell degradation already forces the player to shut down some labs during eclipse or immediately maintain the panels |
| **Battery Discharge per Eclipse** | 4.96 of 22.0 kWh (drops to 77%) | 17.79 of 78.0 kWh (drops to 77%) | Reserve is safely sufficient under prime conditions, but shrinks rapidly if battery damage or solar panel folding occurs |
| **Internal Heat vs Radiator Rejection (Sunlit)** | 8.74 kWt vs 9.50 kWt | 31.22 kWt vs 44.50 kWt | Initial margin is very tight (+0.76 kWt); at full station, 40% `ATCS` damage immediately creates a heat deficit in the sunlit phase |
| **Orbital Decay Rate (at 420 km)** | ~65 meters / day | ~95 meters / day | Requires routine propellant corrections every 5–7 days; solar panel folding cuts full station decay to ~52 m/day |

---

## 9. Random Event & Crisis Scenario Configuration

### 9.1. Global Event Director Rules

| Director Parameter | Configuration Value | Unit | Mechanical Function |
| :--- | :---: | :--- | :--- |
| **Initial Grace Period** | 3 | simulation days | No random events on Days 1–3 so the player has time to stabilize the initial station |
| **Max Concurrent Active Events** | 2 | events | Maximum 2 simultaneous active events (except secondary leaks from impacts) |
| **Global Inter-Event Cooldown** | 18 | simulation hours | Minimum time after one event is triggered before a new event roll is opened |
| **Roll Evaluation Interval** | 6 | simulation hours | Daily probability divided evenly into 4 checks per day |
| **Weekly Escalation Factor** | +15 | relative percent / week | Starting Week 2, base probability of all events increases gradually until Day 30 |
| **Anti-Stagnation Protection** | +2 | percent / day without event | If 5 consecutive days without an event, probability increases gradually to keep the pace lively |

### 9.2. Master Configuration Table of 5 Random Events
All probability values below apply to the **Nominal Orbit scenario (420 km, Medium Inclination)**.

| Event ID | Event Name | Base Daily Probability | Early Warning (*Lead Time*) | Event Duration | Special Cooldown | System Target |
| :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| **EVT_SOLAR_STORM** | **Solar Radiation Storm** | 6.0% | 30 minutes | 3 – 8 hours (2 – 5 orbits) | 5 days | Solar Panels, Sensors, Crew |
| **EVT_MICROMETEOROID** | **Micrometeoroid Impact** | 5.0% + 0.02% per $\text{m}^2$ drag | 0 minutes (Instant) | Instant (persistent damage) | 3 days | Radiator, Solar Panel, or Hull |
| **EVT_MICRO_LEAK** | **Micro Hull Leak** | 6.0% (+3.0% per module below 80% integrity) | Detected when pressure drops 1.5 kPa | Until patched by crew | 3 days | 1 random pressurized module |
| **EVT_SPACE_DEBRIS** | **Space Debris Warning** | 5.0% | 45 – 90 minutes | Instant at closest approach | 4 days | Entire Station / 1 random module |
| **EVT_CARGO_DELAY** | **Cargo Vehicle Delay** | 18.0% per cargo schedule* | 24 hours before docking schedule | Delay 2 – 4 days | 1 cargo cycle (7 days) | Logistics & `NODE` Docking Schedule |

*\*Note: `EVT_CARGO_DELAY` is evaluated only once on D-1 before the routine cargo arrival schedule (Days 6, 13, 20, and 27), equivalent to an effective daily probability of about 2.6%.*

### 9.3. Numerical Impact, Mitigation & Recovery Cost Matrix

#### A. Solar Radiation Storm (`EVT_SOLAR_STORM`)
| Aspect | Condition Without Mitigation | Condition With Mitigation | Mechanical Description |
| :--- | :--- | :--- | :--- |
| **Solar Cell Degradation** | **3.0% / day** (0.125% / hour) | **1.5% / day** (panels folded) | Returns to 0.4%/day when storm ends; folding cuts solar power to 15% |
| **Crew Impact** | Stamina **-18% / hour**; Safety Penalty **-15 points / hour** | **0 penalty** if crew shelters in `CORE` | EVA tasks automatically locked until storm ends |
| **Telemetry Disturbance** | Reading noise **$\pm 8\%$** on non-critical sensors | Cannot be fully mitigated | Power and temperature measurements on graphs fluctuate falsely during storm |

#### B. Micrometeoroid Impact (`EVT_MICROMETEOROID`)
| Impact Target (Weight) | Condition / Integrity Reduction | Direct Subsystem Impact | Recovery Cost & Mode |
| :--- | :---: | :--- | :--- |
| **Radiator `ATCS` / `CORE` (35%)** | Integrity **-30% to -45%** | Heat rejection capacity drops proportionally up to **-40%** | Requires EVA; 6 – 9 hours crew work; **7.5 – 11.25 kg** spare parts |
| **Solar Panel `SOLAR` / `CORE` (35%)** | Efficiency **-15% to -25%** | Peak solar generation directly cut permanently | Requires EVA; 3 – 5 hours crew work; **3.75 – 6.25 kg** spare parts |
| **Pressurized Module Hull (30%)** | Integrity **-20% to -35%** | **60% chance** immediately triggers `EVT_MICRO_LEAK` at Moderate level | Internal repair; 2.5 – 4.5 hours work; **5.0 – 8.75 kg** spare parts |

#### C. Micro Hull Leak (`EVT_MICRO_LEAK`)
Divided into two severity levels: **Minor (75% weight)** from natural seal wear, and **Moderate (25% weight or micrometeoroid trigger)**.

| Leak Parameter | Minor Level | Moderate Level | Simulation Notes |
| :--- | :---: | :---: | :--- |
| **Pressure Drop Rate** | **-2.5 kPa / hour** | **-6.0 kPa / hour** | Applies to isolated module; distributed evenly to connected modules if bulkhead doors are open |
| **Oxygen ($O_2$) Loss** | **0.40 kg / hour** | **1.10 kg / hour** | Continuously drains main tanks while `ECLSS` pressure compensation valve is active |
| **Crew Hazard Threshold** | Below **70 kPa** (stamina -20%/hour) | Below **40 kPa** (fatal within 10 minutes) | Closing bulkhead doors isolates the leak to only 1 module |
| **Recovery (Patching)** | **1.5 hours** work + **3.0 kg** spare parts | **3.0 hours** work + **6.0 kg** spare parts | If room pressure is below 60 kPa, crew work speed slows by 35% (pressure suit required) |

#### D. Space Debris Warning (`EVT_SPACE_DEBRIS`)
| Player Decision | Direct Cost | Collision Risk | Impact If Collision Occurs |
| :--- | :--- | :---: | :--- |
| **Execute Avoidance Maneuver** | **0.40 kg hydrazine / ton station mass** (~20 kg initial; ~50 kg full station) | **0%** | Bonus orbit raise **+0.5 to +1.2 km**; vibration-sensitive experiments in `SCILAB` delayed 2 hours |
| **Ignore / Insufficient Propellant** | 0 kg hydrazine | **25% – 45%** (displayed on warning) | If missed: safe. If hits 1 random module: integrity **-60% to -85%**, severe leak **-18 kPa / hour**, local power loss, and crew inside module injured (**-60% stamina**) |

#### E. Cargo Vehicle Delay (`EVT_CARGO_DELAY`)
| Response Option | Delay Duration | Cargo Payload Capacity | Score & Logistics Impact |
| :--- | :--- | :--- | :--- |
| **Accept Rescheduling** | **+2 to +4 days** (next cycle shifts following actual arrival) | **1,200 kg** (full) | No score penalty; forces reserves to withstand extra consumption (6-crew station needs extra reserve ~15 kg $O_2$ and ~10 L water for 3 days) |
| **Request Emergency Launch** | **+1 day** | Cut to **750 kg** | Mission Performance Index penalty **-40 points** due to agency emergency cost |

### 9.4. Probability Modifiers Based on Orbit Scenario

| Orbit Scenario | Solar Storm | Micrometeoroid | Micro Leak | Space Debris | Cargo Delay | Challenge Characteristics |
| :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| **Nominal Orbit (420 km)** | 1.0x | 1.0x | 1.0x | 1.0x | 1.0x | Balanced standard experience |
| **Very Low Orbit (360 km)** | 0.8x | 1.0x | 1.2x | 1.6x | 0.6x | More reliable cargo, but propellant-hungry due to high drag and dense debris |
| **High Inclination Orbit ($51.6^\circ+$)** | 2.0x | 1.2x | 1.0x | 1.3x | 1.3x | Frequent solar storms; solar panels wear out quickly and crew often shelters in `CORE` |
| **Crisis / Veteran Mode** | 1.5x | 1.5x | 1.5x | 1.5x | 1.5x | Global cooldown drops to 10 hours and concurrent event limit rises to 3 |

### 9.5. 30-Day Frequency Verification (*Sanity Check*)

| Random Event | Expected Occurrence Count (30 Days) | Typical Range per Session | Additional Resource Burden per Session |
| :--- | :---: | :---: | :--- |
| **Solar Radiation Storm** | ~1.9 times | 1 – 3 times | Extra panel degradation ~2% – 5% |
| **Micrometeoroid Impact** | ~2.2 times | 2 – 3 times | ~15 – 25 kg spare parts + 1 – 2 EVA missions |
| **Micro Hull Leak** | ~2.1 times *(including secondary)* | 2 – 3 times | ~8 – 15 kg spare parts + ~3 – 8 kg $O_2$ lost |
| **Space Debris Warning** | ~1.6 times | 1 – 2 times | ~40 – 100 kg hydrazine (if all avoided) |
| **Cargo Vehicle Delay** | ~0.7 times | 0 – 1 time | Tests the limit of full 3-day reserves |
| **Total Disruptions per Contract** | **~8.5 events** | **6 – 11 events** | Average **1 event every 3.2 days**, challenging enough without overwhelming the player |
