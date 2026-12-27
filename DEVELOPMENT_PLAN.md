# Grounded Multiplayer Car Simulation — Master Development Plan

> **Status:** Planning Complete (No Code Written Yet)  
> **Engine:** Godot 4.4+ (3D Physics: **Jolt Physics** — *not* GodotPhysics3D)  
> **Primary Language:** GDScript (modular, data-driven `.tres` / JSON vehicle configs)  
> **Multiplayer Transport:** **GodotSteam** (Day 1 — Steam P2P Lobbies & Friend Invites for 2–8 players)  
> **Target Feel:** Grounded Sim (Assetto Corsa / BeamNG weight & tire feel, accessible on gamepad & keyboard)  
> **Disk Footprint Goal:** Lightweight (shared trim sheets, modular assets, real-world data configs, zero bloated 4K-per-prop packs)

---

## Table of Contents
1. [High-Level Architecture](#1-high-level-architecture)
2. [Phase 0: Asset Sourcing & Licensing (Always First)](#2-phase-0-asset-sourcing--licensing-always-first)
3. [Phase 1: Core Vehicle Physics & CSG Test World (v1)](#3-phase-1-core-vehicle-physics--csg-test-world-v1)
4. [Phase 2: Speed Sensation, Audio & Controls (v1)](#4-phase-2-speed-sensation-audio--controls-v1)
5. [Phase 3: First-Person Interior, On-Foot & Driver Animation (v1)](#5-phase-3-first-person-interior-on-foot--driver-animation-v1)
6. [Phase 4: UI & Gauges via Nano Banana (v1)](#6-phase-4-ui--gauges-via-nano-banana-v1)
7. [Phase 5: Multiplayer Foundation — GodotSteam (v1)](#7-phase-5-multiplayer-foundation--godotsteam-v1)
8. [Phase 6: Post-v1 World Architecture & Progression Loop](#8-phase-6-post-v1-world-architecture--progression-loop)
9. [Phase 7: Optional / Experimental — CarPlay-Style Infotainment](#9-phase-7-optional--experimental--carplay-style-infotainment)
10. [Proposed Project Structure & v1 Definition of Done](#10-proposed-project-structure--v1-definition-of-done)

---

## 1. High-Level Architecture

The project is split into decoupled layers so physics, visuals, UI, and networking can be iterated independently without breaking each other:

* **Simulation Core (120 Hz Physics Tick):** Custom Jolt `RigidBody3D` + 4 `ShapeCast3D` wheel sweeps, Brush tire model, Hooke's law suspension, real-world engine/drivetrain/differential math, and surface physics tags.
* **Vehicle Data Layer:** Real-world specs stored as Godot `Resource` (`.tres`) files (curb weight, CoM offset, wheelbase/track, RPM-to-Nm torque curve, gear ratios, final drive, drivetrain layout, brake bias, aero $C_d$/$C_l$).
* **Presentation & Sensory Layer:** First-person spring-damper G-force camera, dynamic FOV, layered procedural audio (engine, wind, tires, cabin), surface particles, and 2-bone Arm IK driver hands.
* **UI & Telemetry Layer:** Nano Banana-generated modern motorsport/OEM gauge assets wired to live telemetry, rendered both in-cabin (`SubViewport` diegetic dashboard) and as a toggleable 2D HUD.
* **Networking Layer:** GodotSteam P2P (`SteamMultiplayerPeer`) using a **Hybrid Authority Model** — Owner-Authoritative vehicles (zero input lag) with smooth remote snapshot interpolation + Host-Authoritative world/jobs/economy.

---

## 2. Phase 0: Asset Sourcing & Licensing (Always First)

> **Rule:** Zero gameplay code is written until the core v1 assets are sourced, verified for scale/rigging/interiors, and logged with their exact licenses.

### Required v1 Asset Checklist
| Category | Qty | Requirements | Preferred Sources |
| :--- | :--- | :--- | :--- |
| **Car Models (Interior-First)** | 3 | **1 FWD** (hatchback/compact), **1 RWD** (sports/sedan), **1 AWD** (rally/coupe). Must include modeled interior, separate wheel meshes, and a separate steering wheel mesh. | Sketchfab (CC0 / CC-BY), Quaternius, Poly Pizza, OpenGameArt |
| **Driver / Player Character** | 1 | Rigged humanoid (`.glb`/`.fbx`) with standard shoulder/elbow/wrist hierarchy for 2-bone Arm IK. | Mixamo (free license), Quaternius, Kenney |
| **Prototype & Surface Textures** | Set | User-provided prototype textures + CC0 tileable textures for asphalt, wet asphalt, dirt, gravel, ice, and kerbs. | User-provided + AmbientCG / Poly Haven (CC0) |
| **Audio Pack** | Set | Seamless engine on-load/off-load loops, wind rush, tire roll, tire squeal/scrub, gravel/dirt grit, suspension thump, gear clunk, UI clicks. | Freesound (CC0 / CC-BY), Sonniss GDC, OpenGameArt |
| **UI & Gauge Kit** | Set | Modern motorsport/OEM dial faces (no needles), separate needles, warning icons, HUD frames. | Generated via **Nano Banana** |

### Licensing Rules & Manifest Format
Every downloaded or generated asset must be logged in an asset manifest table before importing into Godot:
* **Allowed:** `CC0` (Public Domain), `CC-BY` (with attribution in credits), `MIT` / `Apache-2.0`, Royalty-Free with commercial/distribution rights (e.g., Mixamo, Sonniss GDC).
* **Avoid:** `NC` (Non-Commercial) if you ever plan to release on Steam, or `ND` (No Derivatives) if you need to edit meshes/interiors.

```markdown
| Asset ID | Category | File Path | Source URL | Author | License | Attribution Required? | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `car_fwd_01` | Vehicle | `assets/vehicles/fwd/` | ... | ... | CC-BY 4.0 | Yes | Separate wheels + interior |
```

---

## 3. Phase 1: Core Vehicle Physics & CSG Test World (v1)

### 3.1 Physics Engine Setup
* Enable **Jolt Physics** in Godot 4 Project Settings (`physics/3d/physics_engine = Jolt Physics`).
* Set `physics/common/physics_ticks_per_second = 120` for crisp suspension and high-speed stability.
* **Do NOT use `VehicleBody3D` / `VehicleWheel3D`.** Build a custom `VehicleController` on a Jolt `RigidBody3D` with 4 child `ShapeCast3D` nodes (sphere or cylinder sweep) so wheels roll smoothly over CSG seams and kerbs without snagging.
* Ensure wheel `ShapeCast3D` collision masks exclude the vehicle's own chassis layer/RID to prevent self-collision explosions.

### 3.2 Core Physics Subsystems (Using GeVP & VitaVehicle as Math References)
1. **Suspension & Weight Transfer:**
   * Hooke's Law spring force ($F_s = k \cdot x$) + asymmetric **bump and rebound damping** ($F_d = c \cdot v_{\text{susp}}$) + **anti-roll bars** (connecting left/right wheel compression).
   * Apply suspension and tire forces at `contact_point - global_position` so Jolt naturally generates realistic brake dive, launch squat, and cornering roll.
   * Feed dynamic normal load ($F_z$) from each wheel directly into the tire model every physics tick.
2. **Brush Tire Model (with Combined Slip & Load Sensitivity):**
   * Semi-analytical physical model: stable down to `0 km/h` (avoids Pacejka's low-speed division-by-zero jitter) while delivering progressive breakaway at the grip limit.
   * **Combined Slip (Friction Ellipse):** Limits total longitudinal + lateral force so heavy braking reduces available cornering grip (trail braking works naturally).
   * **Load Sensitivity:** Grip scales sub-linearly with vertical load ($F_z$), making weight transfer and suspension tuning matter.
3. **Drivetrain & Differentials:**
   * **Engine:** Real-world RPM-to-Torque `Curve` (Nm), idle/redline rev limiter, engine braking, and flywheel inertia.
   * **Transmission:** Clutch engagement, multi-gear ratios + reverse + final drive ratio, shift delay.
   * **Layouts:** Data-driven **FWD**, **RWD**, and **AWD** (configurable front/rear torque split).
   * **Differentials:** **Open**, **Locked (Spool)**, and **Limited-Slip (LSD)** torque-biasing logic.
4. **Braking & Aerodynamics:**
   * Configurable front/rear brake bias + toggleable **ABS** and **TCS** assists.
   * Speed-squared drag ($F_d = \frac{1}{2} \rho v^2 C_d A$) and downforce ($F_l = \frac{1}{2} \rho v^2 C_l A$) split front/rear.

### 3.3 v1 Test Cars (Real-World Data Presets)
Create 3 distinct `.tres` vehicle configs using real-world specs:
1. **FWD Hatchback** (e.g., ~1,250 kg, 60/40 weight distribution, ~200 Nm, Open/Helical LSD).
2. **RWD Sports Coupe/Sedan** (e.g., ~1,400 kg, 52/48 weight distribution, ~320 Nm, Clutch LSD).
3. **AWD Rally/Performance** (e.g., ~1,450 kg, 55/45 weight distribution, ~380 Nm, 40/60 AWD split).

### 3.4 CSG Test World & Surface Types
Build a lightweight test arena using Godot CSG nodes + your prototype textures, divided into zones:
* **Skidpad** (large flat circle with radius markers for steady-state cornering & understeer/oversteer tuning).
* **High-Speed Straight** (with roadside distance poles for speed sensation & aero/top-speed testing).
* **Slalom & Handling Course** (kerbs, hairpins, elevation changes).
* **Suspension & Bump Strip** (washboard bumps, speed bumps, ramps).
* **Multi-Surface Pads** (each collider carries a `SurfaceData` resource modifying grip, slip stiffness, rolling resistance, audio, and particles):
  * `dry_asphalt`, `wet_asphalt`, `dirt`, `gravel`, `ice`, `kerb`.

---

## 4. Phase 2: Speed Sensation, Audio & Controls (v1)

### 4.1 Conveying Speed Without Motion Blur
1. **Dynamic FOV:** Smooth, non-linear curve (`65°` at rest → `78°–82°` at high speed) + subtle temporary kick during hard acceleration.
2. **Spring-Damper Head & Chassis Camera:**
   * Longitudinal G-force pushes the camera back on launch and forward under braking.
   * Lateral G-force adds subtle roll/lean in corners.
   * High-frequency micro-vibration scaled by speed, suspension compression velocity, and surface roughness.
3. **Layered Procedural Audio:**
   * **Engine:** Crossfade between on-throttle and off-throttle loops with RPM pitch mapping + low-pass filter opening under load.
   * **Wind:** Filtered noise ramping exponentially above ~80 km/h.
   * **Tires & Road:** Surface-dependent rolling rumble + progressive slip squeal/scrub tied directly to Brush tire slip.
   * **Cabin:** Suspension thuds on hard bumps and transmission shift clunks.
4. **Peripheral Visual Cues & Particles:**
   * Near-camera roadside poles, guardrails, cones, and dashed lines for strong peripheral optic flow.
   * Surface-aware tire particles (tire smoke on high asphalt slip, dust/gravel spray on dirt/gravel).

### 4.2 Controls (Gamepad + Keyboard)
* **Gamepad:** Speed-sensitive steering curve, analog throttle/brake, and **dual-motor haptics** (`Input.start_joy_vibration`) mapped to road texture, kerbs, wheelspin, ABS pulses, and collisions.
* **Keyboard:** Smooth speed-sensitive steering ramp/return rate + optional auto-shift and ABS/TCS assists so keyboard players remain competitive.

---

## 5. Phase 3: First-Person Interior, On-Foot & Driver Animation (v1)

* **Enter / Exit State Machine:**
  * `OnFootPlayer` (`CharacterBody3D` + capsule collider + first-person camera + interact raycast).
  * Pressing **Interact** near a car door smoothly transitions camera and control to the `VehicleSeat` rig; pressing **Exit** raycasts the driver door for clearance (falling back to passenger door if blocked) and spawns the player outside.
* **Dynamic Steering-Wheel & Driver Hands (v1 Scope):**
  * Parent two `Marker3D` grip targets (9-and-3 positions) to the rotating steering wheel mesh.
  * Drive the character's left and right arms with **2-bone Arm IK (`SkeletonModifier3D`)** targeting the wheel grips.
  * **v1 Visual Range:** Visual steering wheel rotates cleanly up to `±180°` so hands stay locked on 9-and-3 without wrist-twisting artifacts, while the underlying physics steering still uses the full realistic steering lock.

---

## 6. Phase 4: UI & Gauges via Nano Banana (v1)

* **Visual Style:** Clean modern motorsport / OEM cluster (crisp dark dial faces, high-contrast markings, glowing needles).
* **Nano Banana Asset Pipeline:**
  1. Generate **needle-less** tachometer and speedometer dial faces on flat, high-contrast backgrounds.
  2. Generate separate needle sprites, warning/assist icons (ABS, TCS, Handbrake, Low Fuel), and minimalist HUD frames.
  3. Clean/crop alpha transparency and import into Godot as lossless UI textures.
* **Live Telemetry Wiring:**
  * Rotate needle `TextureRect`s and update digital speed/gear/RPM `Label`s directly from the vehicle controller.
  * **Dual Display:** Render the cluster inside a `SubViewport` mapped to the 3D car dashboard (`ViewportTexture`) **and** provide a toggleable minimalist 2D HUD overlay.

---

## 7. Phase 5: Multiplayer Foundation — GodotSteam (v1)

* **Transport (Day 1):** **GodotSteam** (`SteamMultiplayerPeer`) for zero-port-forwarding P2P lobbies, Steam friend invites, and lobby metadata.
* **Authority Model (Hybrid — Optimized for 2–8 Friends):**
  * **Owner-Authoritative Vehicles:** The player driving a car runs its Jolt physics locally (zero input lag, crisp sim feel) and broadcasts compact unreliable state packets at **20–30 Hz** (`position`, `quaternion`, `linear_velocity`, `angular_velocity`, `steering`, `wheel_rpm`, `brake_lights`).
  * **Remote Vehicle Smoothing:** Other clients render remote cars using **snapshot interpolation + velocity extrapolation** so cars glide smoothly without jitter.
  * **Host-Authoritative World & Progression:** The lobby host owns vehicle assignment, job state, money, and inventory to prevent desyncs.
* **Future Upgrade Path:** If public competitive servers are ever needed, the input/tick structure can be migrated to Server-Authoritative + Client-Side Prediction using a rollback library like `netfox`.

---

## 8. Phase 6: Post-v1 World Architecture & Progression Loop

### 8.1 Post-v1 World Comparison (Keeping Disk Size Low)
| Approach | Disk Size | Performance | Team Effort | Best For |
| :--- | :--- | :--- | :--- | :--- |
| **Hub-Based / Connected Zones** *(Recommended)* | **Very Low** (shared trim sheets & modular roads) | **High** (1 zone loaded at a time) | **Low–Medium** | Jobs, garages, touge/highway/city districts |
| **Hand-Crafted Chunked Open World** | **Medium** (LODs + HLODs) | **Medium–High** (requires streaming) | **High** | Seamless cruising with friends |
| **Procedural Road/City Generation** | **Lowest** (rules/seeds) | **Medium** (runtime instancing) | **Medium** | Endless highway / delivery runs |

### 8.2 Progression, Jobs & Customization
* **Jobs:** Delivery runs, taxi/chauffeur, time-trial contracts, towing/recovery (co-op friendly).
* **Economy & Garage:** Earn money → buy/swap parts (tires, suspension, LSD, turbo/engine tunes, brake pads) that directly modify the vehicle's `.tres` physics parameters, plus cosmetic customization (paint, wheels, interior trim).

---

## 9. Phase 7: Optional / Experimental — CarPlay-Style Infotainment

> **Note:** Explicitly deferred to a post-v1 optional phase.

### 9.1 Window Capture Approach (Streaming Open PC Browser into Dashboard)
* **How It Works:** Use a Windows-native Godot 4 GDExtension such as **`punikonta/godot-gdextension-window-capture`** (`Windows.Graphics.Capture` API) or **`gd-desktop-caster`** (`DXGI Desktop Duplication`). It captures a target window (e.g., Chrome/Spotify) on a background thread and writes frames to an `ImageTexture` applied to the 3D dashboard screen.
* **Technical & Legal Limits:**
  * **DRM / HDCP Black Screen:** Protected streams (Spotify Web DRM, Netflix, some YouTube content) often capture as a black rectangle unless browser hardware acceleration is disabled.
  * **OS Lock-In:** `Windows.Graphics.Capture` is Windows 10/11 only.
  * **Legal / Multiplayer Limits:** Capturing your own local browser for your own screen is fine, **but** re-streaming copyrighted video/audio to other players violates copyright/ToS. Multiplayer sync must only share metadata/links, never raw copyrighted streams.

### 9.2 Recommended Alternatives
1. **Windows Media Session Control (SMTC) *(Best Lightweight Option)*:** Display "Now Playing" track info, album art, and play/pause/skip buttons on the in-car CarPlay screen while the player's own Spotify/YouTube plays natively in the background—zero DRM issues, tiny footprint, works with every app.
2. **Native Internet Radio / Local Audio:** Stream Icecast/Shoutcast URLs or local `.ogg`/`.mp3` playlists inside a custom Godot CarPlay UI.
3. **Embedded Browser (`godot_cef`):** Not recommended due to +150–300 MB disk size overhead.

---

## 10. Proposed Project Structure & v1 Definition of Done

```text
car/
├── DEVELOPMENT_PLAN.md
├── ASSET_MANIFEST.md          # Created in Phase 0
├── addons/
│   └── godotsteam/            # Steam P2P transport
├── assets/
│   ├── vehicles/              # 3 interior-first cars (FWD, RWD, AWD)
│   ├── character/             # Rigged driver model
│   ├── textures/              # Prototype + surface textures
│   ├── audio/                 # Engine, wind, tire, cabin, UI SFX
│   └── ui/                    # Nano Banana gauge & HUD textures
├── data/
│   ├── vehicles/              # .tres real-world car configs
│   └── surfaces/              # .tres surface physics profiles
├── scenes/
│   ├── test_world/            # CSG test arena with multi-surface pads
│   ├── vehicles/              # Base vehicle scene + 3 car variants
│   ├── player/                # On-foot CharacterBody3D + Arm IK driver
│   └── ui/                    # 3D dashboard SubViewport + 2D HUD
└── scripts/
    ├── physics/               # Jolt ShapeCast3D, Brush tire, drivetrain, diff
    ├── camera/                # Dynamic FOV + G-force spring-damper rig
    ├── audio/                 # Layered procedural vehicle audio
    └── network/               # GodotSteam lobby + vehicle state sync
```

### v1 Definition of Done
- [ ] **Phase 0:** All v1 assets sourced, license-verified, and logged in `ASSET_MANIFEST.md`.
- [ ] **Phase 1:** FWD, RWD, and AWD cars drive believably on Jolt Physics (120 Hz) across all CSG surface types.
- [ ] **Phase 2:** Strong sense of speed without motion blur; gamepad (with haptics) and keyboard both feel great.
- [ ] **Phase 3:** Smooth on-foot ↔ in-car transition with dynamic 9-and-3 steering-wheel Arm IK.
- [ ] **Phase 4:** Nano Banana modern motorsport gauges live on both the 3D dashboard and toggleable 2D HUD.
- [ ] **Phase 5:** 2–8 friends can join via GodotSteam and drive together smoothly in the test world.
