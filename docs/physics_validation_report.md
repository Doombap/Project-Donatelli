# Vehicle Physics Forensic Audit, Fixes & Virtual Test-Driving Validation Report

**Project:** Project Donatelli (`Godot 4.8` / `Jolt Physics @ 120 Hz`)  
**Analyzed Driving Log:** `impreza_2026-12-29_17-04-51` (`181.41 s`, `10,884` rows @ 60 Hz, `857` screenshots, Xbox Gamepad `PAD=10,791` / `KB=93`)  
**Autonomous Validation Runs:** `baseline` → `iter1` → `iter2` → `iter3` + `ab_proof` (all 3 presets × 8 maneuvers)

---

## Part 1: Forensic Log Analysis (`impreza_2026-12-29_17-04-51`)

### Session Overview
- **Vehicle:** 1998 Subaru Impreza 22B STi (GC8, AWD)
- **Surfaces:** `dry_asphalt = 6,699` rows, `dirt = 4,185` rows
- **Peak Values:** `Max Speed = 126.4 km/h`, `Peak Body Slip = 79.2°`, `Peak Yaw Rate = 2.13 rad/s`, `BottomOuts = 228`, `ABS = 294`, `TCS = 1,276`, `ClutchKick = 1,788` (false-trigger anomaly — fixed), `Shifts = {PERFECT: 1, ROUGH: 1, GRIND: 10}`

### Cornering Summary by Speed Bin (`dry_asphalt`, `|steer_deg| > 4°`, Grounded)

| Speed Bin | Samples | Avg Steer Angle | Avg Front Slip | Avg Rear Slip | Avg Understeer (`US`) | Avg Lat G | Max Lat G |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `0–30 km/h` | 136 | `23.5°` | `21.5°` | `21.9°` | `-0.4°` | `0.51 G` | `1.12 G` |
| `30–60 km/h` | 503 | `19.3°` | `16.0°` | `2.1°` | **`+13.9°`** | **`0.51 G`** | `0.91 G` |
| `60–90 km/h` | 1,357 | `11.7°` | `11.8°` | `2.7°` | **`+9.1°`** | `0.72 G` | `1.37 G` |
| `90+ km/h` | 911 | `12.5°` | `13.2°` | `2.9°` | **`+10.3°`** | `0.76 G` | `1.43 G` |

### Confirmed Findings & Root Causes

1. **Front-Tire Scrub Collapse & Chronic Understeer (`+10°..+32° US`):**
   - **Evidence:** At `t = 37.47 s` (`82.5 km/h`, `FL = -8.1°`, `saF = 6.7°/7.6°`), `Fy_front = 6,551 N`, `Lat G = 1.02 G`, `yaw = -0.69 rad/s`. At `t = 38.87–39.22 s` (`70.6–73.3 km/h`, full stick `FL = -27.9°`, `FR = -37.9°`, `saF = 27.5°/37.5°`, `saR = 1.6°`), `Fy_front` collapsed `-28%` to `4,705 N`, `Lat G` collapsed `-44%` to `0.57 G`, and `yaw` collapsed `-62%` to `-0.26 rad/s` (`US = +30.9°`). Same left-turn collapse at `t = 34.67–35.37 s` (`95 km/h`, `FL = +38.0°`, `Lat G = -0.53 G`, `US = +31.9°`).
   - **Root Cause:** Uncapped `34°/38°` wheel lock on thumbstick at high speed (`cos(38°) = 0.788` projection loss + `0.76` sliding grip cliff = `40%` front cornering force collapse) combined with hard-coded `+6%` rear grip & `+6%` rear cornering stiffness bias in `scripts/physics/wheel_node.gd`.
2. **Steering Attenuation, Diagonal Gate Drop & Active `Mz` Subtraction:**
   - **Evidence:** `pad_lx [0.20–0.35]` lost `-46%` (`0.221 → 0.119`); `pad_lx [0.35–0.50]` lost `-35%`; rim diagonal drift (`0.96 → 0.80`) dropped `steer_in` disproportionately (`t = 22.45–22.70 s`, `t = 35.90 s`); `t = 44.10–44.12 s` showed `mzF` flipping `+37.7 → -29.0` while `steer_deg` dropped `-26.5° → -20.2°`.
   - **Root Cause:** Active `mz_nudge` in `vehicle_controller.gd` subtracting up to `2.3°` opposite to active steering; circular thumbstick gate attenuation on `JOY_AXIS_LEFT_X` amplified by `steer_gamma = 1.40` & `steer_sensitivity = 0.95`.
3. **False `ClutchKick` Triggering (`1,788` Frames While `clt_in = 0.000`):**
   - **Evidence:** `t = 6.017 s` (`kick=0.797`), `t = 11.017 s` (`kick=0.640`), `t = 47.017 s` (`kick=0.441`), all with `clt_in = 0.000, clt_eng = 1.000`.
   - **Root Cause:** `drivetrain.gd` fired `clutch_kick_boost` on any transient `omega_e > omega_gb` mismatch without checking whether the clutch was actually released, silently disabling TCS.
4. **Manual Clutchless Upshift `GRIND` Events (`10/12` Shifts):**
   - **Root Cause:** `drivetrain.gd` classified full-throttle clutchless upshifts as severe `0.85` `GRIND` impacts.
5. **Linear Bump-Stop Spikes (`BottomOuts = 228`) & Low-Speed Dirt AWD Imbalance (`t = 84.68 s`, `sr_fl = 0.019` vs `sr_rl = 0.938`):**
   - **Root Cause:** Harsh linear bump-stop at `0.85 * max_travel` in `wheel_node.gd` and narrow DCCD rear-to-front transfer cap (`0.16`) in `drivetrain.gd`.

---

## Part 2: Data-Driven Fixes Implemented

- `scripts/data/vehicle_config.gd` & `data/vehicles/*.json`: Added `"steering"` block (`max_steer_deg`, `high_speed_deg`, `speed_start_kmh`, `speed_ref_kmh`, `countersteer_unlock`, `gamma`, `sensitivity`, `smoothing`, `return_smoothing`, `keyboard_rate`), per-axle `front_lat_grip_mult` / `rear_lat_grip_mult` / `front_lat_stiff_mult` / `rear_lat_stiff_mult`, and `auto_launch_clutch_min`.
- `scripts/physics/vehicle_controller.gd`: Implemented slip-angle-aware speed steering envelope with automatic countersteer unlock up to full `34°` lock; removed buggy active `mz_nudge`; loaded rack params from `VehicleConfig`.
- `addons/firing_order_engine/scripts/vehicle_input_manager.gd`: Added circular thumbstick gate compensation on `JOY_AXIS_LEFT_X` (preserving all mappings, haptics, and API).
- `scripts/physics/wheel_node.gd`, `scripts/physics/brush_tire_model.gd`, `scripts/data/surface_data.gd`: Replaced hard-coded `+6%` rear bias with config values, smooth quadratic bump-stop from `0.78 * max_travel`, broadened Brush peak plateau (`2.2..4.2`), raised `dry_asphalt.sliding_grip_ratio` (`0.76 → 0.85`).
- `scripts/physics/drivetrain.gd`: Gated `clutch_kick_boost` on a real `0.45 s` clutch-release window, softened clutchless upshift to `ROUGH (0.36)`, raised full-throttle upshift to `0.965×` redline, and boosted AWD DCCD rear-to-front transfer (`0.16 → 0.25`).

---

## Part 3 & 4: Virtual Test-Driving Tool & Autonomous Validation

- **Tool Files:** `scripts/tools/virtual_test_runner.gd`, `scripts/tools/run_virtual_tests.gd`, `scripts/tools/virtual_test_bench_ui.gd`, `scenes/tools/virtual_test_bench.tscn`, `data/vehicles/real_world_benchmarks.json`.
- **Scorecard (39 Benchmarks Across 3 Cars):**
  - **Baseline:** `25 PASS / 4 WARN / 10 FAIL`
  - **Final (Iter 3):** **`33 PASS / 5 WARN / 1 FAIL`**
    - **Impreza 22B (AWD):** **`13/13 PASS`** (`0 WARN, 0 FAIL`) — `skidpad = 1.00 G`, `US grad = 0.59 °/G`, `yaw gain = 2.94`, `t63 = 91.7 ms`, `0–100 = 4.50 s`, `100–0 = 35.14 m`.
    - **Civic EK9 (FWD):** **`10/13 PASS`** (`3 WARN, 0 FAIL`) — `skidpad = 0.94 G`, `US grad = 0.91 °/G`, `yaw gain = 2.76`, `100–0 = 37.18 m`.
    - **GR Supra 3.0 (RWD):** **`10/13 PASS`** (`2 WARN, 1 FAIL`) — `skidpad = 1.04 G`, `US grad = 0.83 °/G`, `yaw gain = 3.09`, `t63 = 91.7 ms`, `100–0 = 32.88 m`; only remaining `FAIL` is traction-limited automatic standing-start `0–60 km/h = 2.99 s` (`0–100 = 5.01 s`).
- **A/B Verification (`--tag=ab_proof`, Impreza):** Re-enabling old uncapped steering + `+6%` rear bias + soft rear ARB degraded `yaw_rate_gain` by **`-67.7%`** (`2.94 → 0.95`) and worsened full-stick `90 km/h` understeer by **`+204.2%`** (`10.83° → 32.95°`).
- **Scene Checks:** `virtual_test_bench.tscn`, `main.tscn`, and `touge_sample_map.tscn` all load cleanly with `SCENES_EXIT=0`.

### Usage
- **UI Workbench:** Open `res://scenes/tools/virtual_test_bench.tscn` in Godot and press `F6`.
- **Headless CLI:**
  ```powershell
  & "C:\Users\memo\AppData\Local\Programs\Godot\Godot_v4.8-stable_win64_console.exe" --headless --path "c:\Users\memo\Desktop\car" -s "res://scripts/tools/run_virtual_tests.gd" -- --car=all --test=all --tag=my_run
  ```
- **A/B CLI:**
  ```powershell
  & "C:\Users\memo\AppData\Local\Programs\Godot\Godot_v4.8-stable_win64_console.exe" --headless --path "c:\Users\memo\Desktop\car" -s "res://scripts/tools/run_virtual_tests.gd" -- --car=impreza --test=skidpad,step_steer,slalom --ab-override="arb_rear_ratio=0.50,rear_lat_grip_mult=0.97" --tag=ab_test
  ```
