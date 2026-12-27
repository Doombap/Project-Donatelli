class_name DebugTelemetryOverlay
extends Control

## Toggleable Developer Physics Telemetry Overlay ([F3])
## Shows:
## - Per-wheel suspension compression %, Fz (N), slip ratio, slip angle (deg), surface
## - Live G-G Friction Circle Diagram (0.5G / 1.0G / 1.5G rings + peak G)
## - Drivetrain RPM, torque, wheel omegas, and ABS / TCS / ESC status

var _tel: Dictionary = {}
var _peak_lat_g: float = 0.0
var _peak_long_g: float = 0.0


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	offset_left = -350
	offset_top = 20
	offset_right = -20
	offset_bottom = 410


func update_telemetry(tel: Dictionary) -> void:
	_tel = tel
	var glat := absf(float(tel.get("g_lat", 0.0)))
	var glong := absf(float(tel.get("g_long", 0.0)))
	if glat > _peak_lat_g:
		_peak_lat_g = glat
	if glong > _peak_long_g:
		_peak_long_g = glong
	if visible:
		queue_redraw()


func reset_peaks() -> void:
	_peak_lat_g = 0.0
	_peak_long_g = 0.0


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var rect := Rect2(Vector2.ZERO, size)
	draw_rect(rect, Color(0.04, 0.06, 0.09, 0.84), true)
	draw_rect(rect, Color(0.22, 0.78, 0.96, 0.55), false, 1.5)

	draw_string(font, Vector2(12, 22), "PHYSICS TELEMETRY [F3]  |  [F5] Hot-Reload JSON", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.32, 0.88, 1.0))

	# 1. G-G Friction Circle (top-left of panel)
	var center := Vector2(78, 102)
	var max_r := 58.0 # represents 1.5 G
	for g_ring in [0.5, 1.0, 1.5]:
		var r: float = (float(g_ring) / 1.5) * max_r
		draw_arc(center, r, 0.0, TAU, 36, Color(0.45, 0.55, 0.65, 0.45), 1.0)
	draw_line(center + Vector2(-max_r, 0), center + Vector2(max_r, 0), Color(0.4, 0.5, 0.6, 0.35), 1.0)
	draw_line(center + Vector2(0, -max_r), center + Vector2(0, max_r), Color(0.4, 0.5, 0.6, 0.35), 1.0)

	var g_lat := clampf(float(_tel.get("g_lat", 0.0)), -1.5, 1.5)
	var g_long := clampf(float(_tel.get("g_long", 0.0)), -1.5, 1.5)
	var dot_pos := center + Vector2((g_lat / 1.5) * max_r, (-g_long / 1.5) * max_r)
	draw_circle(dot_pos, 5.0, Color(1.0, 0.32, 0.22))

	# Drivetrain & G readout next to G-G circle
	var tx := 152.0
	draw_string(font, Vector2(tx, 54), "Lat G: %.2f (Pk %.2f)" % [g_lat, _peak_lat_g], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.92, 0.95, 1.0))
	draw_string(font, Vector2(tx, 72), "Lng G: %.2f (Pk %.2f)" % [g_long, _peak_long_g], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.92, 0.95, 1.0))
	draw_string(font, Vector2(tx, 92), "RPM: %d  G:%s" % [int(_tel.get("rpm", 0)), str(_tel.get("gear", "1"))], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.75, 0.92, 1.0))
	draw_string(font, Vector2(tx, 110), "Torque: %.0f Nm" % float(_tel.get("engine_torque_nm", 0.0)), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.75, 0.92, 1.0))

	var abs_col := Color(1.0, 0.65, 0.1) if bool(_tel.get("abs_active", false)) else (Color(0.35, 0.85, 0.5) if bool(_tel.get("abs_enabled", true)) else Color(0.45, 0.45, 0.45))
	var tcs_col := Color(1.0, 0.65, 0.1) if bool(_tel.get("tcs_active", false)) else (Color(0.35, 0.85, 0.5) if bool(_tel.get("tcs_enabled", true)) else Color(0.45, 0.45, 0.45))
	var esc_col := Color(1.0, 0.35, 0.2) if bool(_tel.get("esc_active", false)) else (Color(0.35, 0.85, 0.5) if bool(_tel.get("esc_enabled", true)) else Color(0.45, 0.45, 0.45))
	draw_string(font, Vector2(tx, 134), "ABS", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, abs_col)
	draw_string(font, Vector2(tx + 44, 134), "TCS", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, tcs_col)
	draw_string(font, Vector2(tx + 88, 134), "ESC [V]", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, esc_col)

	# 2. Per-Wheel Telemetry Table & Compression Bars
	var y := 184.0
	draw_string(font, Vector2(12, y - 6), "WHL   COMP%     Fz(N)    SLIP_K   ANG(d)  SURF", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.60, 0.72, 0.84))
	var wdata: Array = _tel.get("wheels", [])
	var labels := ["FL", "FR", "RL", "RR"]
	for i in range(min(wdata.size(), 4)):
		var wd: Dictionary = wdata[i]
		var comp_pct := clampf(float(wd.get("comp_pct", 0.0)), 0.0, 1.0)
		var fz := float(wd.get("fz", 0.0))
		var sk := float(wd.get("slip_ratio", 0.0))
		var sa := float(wd.get("slip_angle_deg", 0.0))
		var surf := str(wd.get("surface", "dry")).substr(0, 6).to_upper()

		var row_y := y + float(i) * 46.0
		var line_txt := "%s    %3d%%    %5.0f   %+5.2f   %+5.1f   %s" % [labels[i], int(comp_pct * 100.0), fz, sk, sa, surf]
		draw_string(font, Vector2(12, row_y + 14), line_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.94, 0.96, 1.0))

		# Suspension compression bar
		draw_rect(Rect2(12, row_y + 20, 145, 8), Color(0.15, 0.18, 0.22), true)
		var bar_col := Color(0.25, 0.82, 0.95) if comp_pct < 0.85 else Color(1.0, 0.32, 0.22)
		draw_rect(Rect2(12, row_y + 20, 145.0 * comp_pct, 8), bar_col, true)

		# Grip utilization bar
		var util := clampf(float(wd.get("grip_util", 0.0)), 0.0, 1.0)
		draw_rect(Rect2(170, row_y + 20, 145, 8), Color(0.15, 0.18, 0.22), true)
		var g_col := Color(0.32, 0.88, 0.48).lerp(Color(1.0, 0.25, 0.20), util)
		draw_rect(Rect2(170, row_y + 20, 145.0 * util, 8), g_col, true)
