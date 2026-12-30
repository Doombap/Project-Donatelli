---
name: car-physics-analyzer
description: Closed-loop vehicle physics testing, pathology diagnosis, visual plot inspection, A/B setup comparison, and live Godot telemetry inspection using the Rust Vehicle Physics Analyzer (`tools/vehicle_analyzer_cli.exe` and `addons/vehicle_analyzer`). Use whenever tuning handling/tires/suspension/brakes, running virtual driving tests, diagnosing physics glitches, or checking a live running car.
---

# Car Physics Analyzer Skill (AI Closed-Loop Workflow)

Never tune vehicle physics blindly from summary PASS/FAIL numbers alone. Use the Rust analyzer + visual diagnostic PNGs to **see** what the car is actually doing.

## 1. Mandatory Visual Verification Rule
After every `run`, `analyze`, or `live dump` call, you **MUST** inspect the generated visual PNGs with `read_file` alongside `ai_brief.json` before declaring any physics edit fixed or improved:
1. `diag_timeseries.png` — 5 synchronized panels (speed/pedals, G/yaw, Fz + bump-stop line, slip angles/US/body slip, expected `drive_torque/R` vs actual `Fx`) with red/amber pathology bands.
2. `diag_dynamics.png` — G-G friction circle, understeer curve, and top-down 4-wheel force vector snapshot at the worst frame.
3. `diag_contact_sheet.png` (when `--visual` or `[F9]` screenshots exist) — 3D viewport shots with force-vector gizmos.

## 2. Running Automated Virtual Test Maneuvers
From `c:\Users\memo\Desktop\car`:

```powershell
# Headless fast diagnostic run (single or comma-separated maneuvers)
.\tools\vehicle_analyzer_cli.exe run --car=supra --test=skidpad,braking,lift_off,kerb_bump --tag=diag --json

# Visual run (windowed chase camera + 3D force vector gizmos + contact sheet)
.\tools\vehicle_analyzer_cli.exe run --car=supra --test=skidpad,lift_off --tag=vis --visual --json

# A/B comparison in a single command
.\tools\vehicle_analyzer_cli.exe run --car=supra --test=all --override="tire_base_grip=1.08" --ab-override="rear_lat_grip_mult=0.96,arb_rear_ratio=0.45" --tag=ab_tune --json
```

Available maneuvers: `skidpad`, `step_steer`, `sine_sweep`, `slalom`, `lane_change`, `braking`, `acceleration`, `straight_stability`, `lift_off`, `kerb_bump`, or `all`.

## 3. Analyzing Existing Logs or Comparing Two Runs
```powershell
.\tools\vehicle_analyzer_cli.exe analyze "<path_to_log_dir_or_vtel_or_csv>" --json
.\tools\vehicle_analyzer_cli.exe compare "<dir_a>" "<dir_b>"
```

## 4. Inspecting a Live Running Game (`127.0.0.1:47291`)
While the game is running (`VehicleAnalyzerBridge` starts automatically when not headless):
```powershell
.\tools\vehicle_analyzer_cli.exe live status
.\tools\vehicle_analyzer_cli.exe live dump --seconds 15 --out "c:\Users\memo\Desktop\car\docs\live_dump"
.\tools\vehicle_analyzer_cli.exe live cmd snapshot
.\tools\vehicle_analyzer_cli.exe live cmd toggle_gizmo
.\tools\vehicle_analyzer_cli.exe live cmd reload_config
.\tools\vehicle_analyzer_cli.exe live cmd override --params '{"tire_base_grip":1.05}'
```

## 5. Pathology Code -> File Mapping
- `TORQUE_FX_MISMATCH`: `scripts/physics/wheel_node.gd` (`angular_velocity` integration uses approximate `k_tire`/`max_road_torque` instead of actual `BrushTireModel` `Fx * radius`).
- `TIRE_SATURATION_CLIFF` / `UNDERSTEER_PLOW`: `scripts/physics/brush_tire_model.gd` (friction-ellipse scaling / slip plateau) and per-axle grip multipliers in `data/vehicles/*.tres`.
- `FZ_TICK_SPIKE` / `SUSPENSION_BOTTOM_OUT` / `SUSPENSION_BOUNCE_OSCILLATION`: `scripts/physics/wheel_node.gd` (`compression_vel`, `bump_stop`, dampers) and `scripts/physics/vehicle_controller.gd` (ARB).
- `SNAP_YAW_INSTABILITY` / `YAW_OR_STEER_CHATTER`: `scripts/physics/vehicle_controller.gd` (caster assist, ARB balance), `scripts/physics/wheel_node.gd` (relaxation length).
- `LOW_SPEED_CREEP_OR_JITTER`: `scripts/physics/brush_tire_model.gd` (low-speed blend) and static hold clamp in `scripts/physics/vehicle_controller.gd`.
- `ASYMMETRIC_PULL`: toe/camber asymmetry or ABS balance in `scripts/physics/wheel_node.gd` / `vehicle_controller.gd`.
