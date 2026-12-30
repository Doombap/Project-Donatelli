# AI Vehicle Physics Analyzer Workflow

## Architecture
The analyzer system lives in two places:
- **Rust Workspace:** `C:\Users\memo\Desktop\car_dlls\vehicle_analyzer\`
  - `analyzer_core`: 64-float packed telemetry schema, `.vtel` binary v1 format, flexible CSV parsers (`VirtualTestRunner` + `TelemetryLogger`), 11 deterministic pathology detectors, benchmark grading, `AiBrief` JSON/Markdown, A/B diffing, and pure-Rust PNG visual renderer.
  - `analyzer_gdext` → `addons/vehicle_analyzer/bin/vehicle_analyzer.dll`: Godot 4 GDExtension (`VehicleAnalyzerBridge`) with a 7,200-frame (60s @ 120 Hz) ring buffer, background `.vtel` writer thread, rolling 10s pathology checks, and localhost HTTP/JSON server on `127.0.0.1:47291`.
  - `analyzer_cli` → `tools/vehicle_analyzer_cli.exe`: Standalone CLI orchestrator (`run`, `analyze`, `compare`, `live`).
- **Godot Integration:**
  - `addons/vehicle_analyzer/` — GDExtension descriptor & plugin.
  - `scripts/tools/vehicle_debug_gizmo.gd` — `[F4]` 3D force-vector debug gizmo (`Fz` green, `Fx` red, `Fy` cyan, velocity yellow).
  - `scripts/tools/vehicle_analyzer_client.gd` — 120 Hz packed telemetry feeder & command handler.
  - `scripts/tools/virtual_test_runner.gd` — Enriched CSV columns, `lift_off` & `kerb_bump` maneuvers, `--visual` chase-cam + gizmo snapshot capture.

## Quick Commands
```powershell
# Run virtual test suite and generate ai_brief.json + PNG diagnostics
.\tools\vehicle_analyzer_cli.exe run --car=supra --test=skidpad,braking,lift_off,kerb_bump --tag=baseline

# Run visually with 3D force vectors & contact sheet
.\tools\vehicle_analyzer_cli.exe run --car=supra --test=skidpad,lift_off --tag=vis --visual

# A/B comparison
.\tools\vehicle_analyzer_cli.exe run --car=supra --test=all --override="tire_base_grip=1.08" --ab-override="arb_rear_ratio=0.45"

# Analyze an existing [F9] session or .vtel / .csv file
.\tools\vehicle_analyzer_cli.exe analyze "<path>"

# Compare two analyzed folders
.\tools\vehicle_analyzer_cli.exe compare "<dir_a>" "<dir_b>"

# Live running game inspection (127.0.0.1:47291)
.\tools\vehicle_analyzer_cli.exe live status
.\tools\vehicle_analyzer_cli.exe live dump --seconds 15 --out ".\live_dump"
.\tools\vehicle_analyzer_cli.exe live cmd toggle_gizmo
.\tools\vehicle_analyzer_cli.exe live cmd snapshot
.\tools\vehicle_analyzer_cli.exe live cmd reload_config
```

## Live Hotkeys In-Game
- `[F4]`: Toggle 3D force-vector debug gizmo (`Fz`, `Fx`, `Fy`, velocity/heading).
- `[F9]`: Start/stop synchronized CSV + screenshot + binary `.vtel` recording.

## `.vtel` Binary v1 Format
- Magic: `b"VTEL"` (4 bytes)
- Version: `1` (`u16` LE)
- Frame width: `64` (`u16` LE)
- Metadata JSON length: `u32` LE + UTF-8 JSON (`preset`, `vehicle_name`, `hz`, `timestamp`, `tag`, `source_type`, `overrides`)
- Stream of little-endian `[f32; 64]` frames (exact index layout documented in `crates/analyzer_core/src/schema.rs` and `scripts/tools/vehicle_analyzer_client.gd`).

## Output Artifacts
Every analysis creates:
- `ai_brief.json` — Compact, AI-ready verdict, health score, pathologies with exact timestamps & hints, KPIs, and artifact paths.
- `ai_summary.md` — Readable 1-page markdown report.
- `diag_timeseries.png` — 5 synchronized time-axis panels with pathology highlight bands.
- `diag_dynamics.png` — G-G friction circle, understeer curve, and top-down 4-wheel force-vector snapshot.
- `diag_contact_sheet.png` — 3×2 grid of viewport screenshots (generated when `.jpg`/`.png` captures exist).
