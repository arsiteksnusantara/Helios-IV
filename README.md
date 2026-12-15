# Helios-IV
![Lazarus Supported](https://img.shields.io/badge/Lazarus-Supported-blue.svg)
![FPC Supported](https://img.shields.io/badge/FPC-Supported-yellow.svg)
![BGRABitmap](https://img.shields.io/badge/Dependency-BGRABitmap-brightgreen.svg)

HELIOS-IV is a 2D real-time space station management simulator where every action has a strict thermodynamic and logistical consequence. As the Flight Operations Director, you must keep the crew alive, maintain structural integrity, and fulfill scientific contracts while managing the extreme day/night orbital cycles of Low Earth Orbit (LEO).

<img width="819" height="430" alt="image" src="https://github.com/user-attachments/assets/3153e53f-b35e-45bc-8dea-b63eb1bfb7e8" />

---

There are no isolated systems in HELIOS-IV. Powering up a high-energy research lab generates internal heat that must be expelled by external radiators, which in turn affects your solar panel angles, increasing atmospheric drag and accelerating orbital decay. 

## 🌌 Core Gameplay
* **Strict Thermodynamic Ecosystem:** Manage the delicate balance between electrical load, internal heat generation, and radiator dissipation. 
* **Orbital Mechanics & Logistics:** Survive the 90-minute orbital cycles (55 min daylight / 35 min eclipse). Manage battery degradation, hydrazine propellant for orbital reboosts, and cargo docking schedules.
* **Life Support (ECLSS):** Monitor cabin pressure, O2/CO2 levels, and water recycling. Keep your crew's stamina high and deploy them for critical EVA repairs or shelter them during solar storms.
* **Dynamic Hazard Events:** Respond to micrometeoroid strikes, micro-hull leaks, space debris warnings, and delayed cargo shipments. Every crisis requires rapid resource reallocation.
* **Modular Expansion:** Start with a 3-module core and expand up to 8 specialized modules (Biolabs, Cryogenics, Solar Trusses) while managing the physical topology and power routing.

## 🛠️ Tech Stack & Architecture
This project is built from the ground up as a native desktop application, focusing on high-performance 2D rendering and complex state management without relying on heavy game engines.

* **Language:** Free Pascal / Object Pascal
* **IDE:** Lazarus
* **Graphics Engine:** BGRABitmap (Custom layered rendering pipeline)
* **UI Paradigm:** Single-window desktop application featuring a dark, schematic telemetry-style interface.
* **Simulation Engine:** Decoupled fixed-timestep logic (physics/resource calculation) and variable-timestep rendering (30-60 FPS) to ensure numerical stability during time-acceleration.

## 📊 Key Technical Highlights
* **Layered BGRABitmap Rendering:** Optimized CPU usage by caching static structural layers and only redrawing dynamic flows, thermal overlays, and crew animations per frame.
* **Complex State Machine:** Hierarchical entity management (World -> Station -> Modules -> Bulkheads/Devices) with contextual inspector UI synchronization.
* **Procedural Event Director:** A probability-based event system that scales in difficulty, ensuring no two 30-day contract runs play out the same way.

---
*Note: This is an independent simulation project designed to model closed-ecosystem resource management and orbital mechanics.*

## License

This project is licensed under the GNU General Public License v3.0 — see the [LICENSE](LICENSE) file for details.  
*(Note: `BASS` audio library is subject to its own licensing terms by Un4seen Developments.)*
