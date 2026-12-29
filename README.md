# NerdsPanel (WotLK 3.3.5a)

**Obsidian HUD AddOn Control Panel, Live Memory/CPU Profiler & Deep Tree Usage Inspector** for World of Warcraft: Wrath of the Lich King (`3.3.5a`, Interface `30300`).

Part of the **Council of Nerds** suite — auto-docks cleanly into [NerdsDock](https://github.com/ItsRavensLand/NerdsDock) (`CP` slot).

![Addons & Tree Inspector](docs/preview-tree.png)

## Features

- **Live Telemetry Ribbon** — Real-time FPS, Loaded/Total AddOns, Total AddOn RAM + live allocation rate (`KB/s`), Lua Heap, CPU Profiler status (`scriptProfile` CVar), 1-click `Run GC`, and pending-change-aware `Reload UI`.
- **Addons & Deep Tree Inspector (`/np`)**
  - Search, filter (`All | Loaded | Enabled | LoD | Off`), and sort (`RAM | CPU | KB/s | Name`).
  - Auto-groups AddOn families (`DBM-*`, `ElvUI_*`, `Details_*`, `AtlasLoot_*`, `XLoot_*`, `Blizzard_*`, plus TOC dependencies).
  - Expand **any loaded addon** into its live internal breakdown:
    - **Sub-AddOns** (child `.toc` modules)
    - **Internal Modules & Parts** (`AceAddon-3.0`, `ElvUI` modules, `Pathfinder` / `QuestieLoader` / `TomTom` / `Leatrix_Maps`, `DBM.Mods`, and global addon subtables) with cycle-safe Lua 5.1 footprint estimates and per-module `GetFunctionCPUUsage`
    - **SavedVariables** memory footprint & entry counts
    - **Frames & `OnUpdate` Scripts** (`EnumerateFrames` + per-frame CPU)
  - Right-hand **Deep Inspector** with 2×2 KPI cards, proportional breakdown bars, `Load Now` (LoD), `Deep Scan`, and metadata.
- **Frames, Events & Leak Watch**
  - **Hot Frames:** Active `OnUpdate` and CPU-consuming frames with parent-chain owner resolution.
  - **Hot Events:** Profiles 48 core WotLK 3.3.5a events via `GetEventCPUUsage`.
  - **Leak Watch:** Ranks loaded addons by live allocation rate (`+KB/s`) with 1-click jump to tree.
- **Sets & Profiles** — Save, load, overwrite, and delete custom AddOn Sets + 1-click `Minimal Core`, `Enable All`, and `Disable All (Safe)`.
- **Tools & Options** — Toggle `CPU Profiler`, live refresh rate (`1s | 2s | 5s | Manual`), family grouping, core addon protection, `ESC Game Menu` button, `scriptErrors`, `Toggle FrameStack`, and `Deep Scan All Loaded`.

![Frames & Events](docs/preview-frames.png)

![Tools & Options](docs/preview-tools.png)

## Installation

1. Download or clone this repository.
2. Copy the inner `NerdsPanel` folder into `World of Warcraft/Interface/AddOns/NerdsPanel`.
3. Relaunch WoW and open with `/np`, `/panel`, the **NerdsPanel** ESC menu button, or the `CP` slot in **NerdsDock**.
