# Phase 0 — Asset Manifest & License Registry

All v1 assets are tracked here with their exact source, author, license, and disk size to keep the repository lightweight and legally clean.

---

## 1. Downloaded & Ready Assets (~33.7 MB Total)

| Asset ID | Category | Local Path | Size | Source URL | Author | License | Attribution Required? | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `car_fwd_01` | Vehicle (FWD) | `assets/vehicles/fwd/2000_honda_civic_type_r_ek9.glb` | 5.45 MB | User-provided (`2000_honda_civic_type_r_ek9.glb`) | Verify original source | **Verify License** | Check source | 2000 Honda Civic Type R (EK9) — specs in `data/vehicles/honda_civic_ek9_type_r.json` |
| `car_rwd_01` | Vehicle (RWD) | `assets/vehicles/rwd/2025_toyota_gr_supra_adro_widebody_kit.glb` | 19.76 MB | User-provided (`2025_toyota_gr_supra_adro_widebody_kit.glb`) | Verify original source | **Verify License** | Check source | 2025 Toyota GR Supra 3.0 ADRO Widebody — specs in `data/vehicles/toyota_gr_supra_2025.json` |
| `car_awd_01` | Vehicle (AWD) | `assets/vehicles/awd/source/1998_subaru_impreza_22b_sti.glb` | 5.47 MB (+textures) | User-provided (`subaru-impreza-22b-sti-1998-wwwvecarzcom.zip`) | Verify original source (`vecarz`) | **Verify License** | Check source | 1998 Subaru Impreza 22B STi — specs in `data/vehicles/subaru_impreza_22b_sti_1998.json` |
| `driver_01` | Character | `assets/character/driver_rigged.glb` | 0.43 MB | [Khronos glTF-Sample-Assets (CesiumMan)](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/CesiumMan) | Analytical Graphics, Inc. (Cesium) | **CC-BY 4.0** | **Yes** | Rigged humanoid skeleton ready for 2-bone Arm IK |
| `ui_tach_01` | UI Gauge | `assets/ui/tachometer_dial.jpg` | 0.43 MB | Generated locally via Nano Banana | Project Team | Project Owned | No | 0–8k RPM modern motorsport dial, needle-less, pure black bg |
| `ui_speedo_01` | UI Gauge | `assets/ui/speedometer_dial.jpg` | 0.47 MB | Generated locally via Nano Banana | Project Team | Project Owned | No | 0–260 km/h modern motorsport dial, needle-less, pure black bg |
| `ui_needle_icons` | UI Sprites | `assets/ui/gauge_needle_and_icons.jpg` | 0.20 MB | Generated locally via Nano Banana | Project Team | Project Owned | No | Glowing red-orange needle + 5 warning icons (ABS, TCS, Handbrake, Headlights, Check Engine) |

---

## 2. User-Provided & Optional Audio Items (Drop-In Slots)

| Asset ID | Category | Target Path | Status | Recommended Source / Action |
| :--- | :--- | :--- | :--- | :--- |
| `tex_proto_set` | Textures | `assets/textures/` | Waiting on user | Drop your prototype textures here (+ optional 512px CC0 asphalt/dirt/gravel from [AmbientCG](https://ambientcg.com/)) |
| `sfx_engine_01` | Audio | `assets/audio/` | Optional / Phase 2 | Export lightweight `.ogg` loops (< 200 KB) from [engine-sound-lab](https://github.com/geoffmyers/engine-sound-lab) or CC0 loops from [Freesound](https://freesound.org/) |
| `sfx_tires_wind` | Audio | `assets/audio/` | Optional / Phase 2 | Download CC0 tire squeal, wind rush, gravel roll, and gear clunk (`.ogg`, < 200 KB each) from [Freesound](https://freesound.org/) |

---

## 3. Attribution Notice (For Game Credits)
* **Driver Model (`CesiumMan`):** Model by Analytical Graphics, Inc. (Cesium), licensed under [CC-BY 4.0](https://creativecommons.org/licenses/by/4.0/), sourced via Khronos glTF-Sample-Assets.
* **Vehicle Models (`Scitizia Rally Fleet 64`):** Created by Kayque Rotondo (`kayquer`), licensed under CC0 1.0 Public Domain.
