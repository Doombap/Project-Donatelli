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
	offset_bottom = 562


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


func reset_for_vehicle(in_vehicle: bool) -> void:
	reset_peaks()
	if not in_vehicle:
		_tel = {}
	if visible:
		queue_redraw()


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
	draw_string(font, Vector2(tx, 92), "RPM: %d  G:%s  Clt:%d%%" % [int(_tel.get("rpm", 0)), str(_tel.get("gear", "1")), int(round(float(_tel.get("clutch", 0.0)) * 100.0))], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.75, 0.92, 1.0))
	draw_string(font, Vector2(tx, 110), "Torque: %.0f Nm" % float(_tel.get("engine_torque_nm", 0.0)), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.75, 0.92, 1.0))

	var blink_on := fmod(Time.get_ticks_msec() * 0.001 * 8.0, 1.0) > 0.42
	_draw_assist_badge(font, Vector2(tx, 122), 38.0, "ABS", bool(_tel.get("abs_enabled", true)), bool(_tel.get("abs_active", false)), blink_on, Color(1.0, 0.68, 0.10))
	_draw_assist_badge(font, Vector2(tx + 44, 122), 38.0, "TCS", bool(_tel.get("tcs_enabled", true)), bool(_tel.get("tcs_active", false)), blink_on, Color(1.0, 0.68, 0.10))
	_draw_assist_badge(font, Vector2(tx + 88, 122), 62.0, "ESC [V]", bool(_tel.get("esc_enabled", false)), bool(_tel.get("esc_active", false)), blink_on, Color(1.0, 0.32, 0.20))

	# Handbrake status badge + progressive pull bar (OFF / % / LOCKED)
	var hb_pct := clampf(float(_tel.get("handbrake_pct", 0.0)), 0.0, 1.0)
	var hb_locked := bool(_tel.get("handbrake_latched", false))
	var hb_rect := Rect2(Vector2(tx, 143), Vector2(150.0, 16.0))
	draw_rect(hb_rect, Color(0.14, 0.15, 0.18, 0.65), true)
	if hb_locked:
		draw_rect(hb_rect, Color(0.95, 0.22, 0.20, 0.92), true)
		draw_rect(hb_rect, Color(1.0, 0.85, 0.80), false, 1.1)
		draw_string(font, Vector2(tx + 6, 155), "HB: LOCKED (100%)", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.98, 0.98))
	elif hb_pct > 0.05:
		draw_rect(Rect2(Vector2(tx, 143), Vector2(150.0 * hb_pct, 16.0)), Color(0.98, 0.56, 0.14, 0.90), true)
		draw_rect(hb_rect, Color(0.98, 0.72, 0.28), false, 1.0)
		draw_string(font, Vector2(tx + 6, 155), "HB: %d%%" % int(round(hb_pct * 100.0)), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.98, 0.98, 1.0))
	else:
		draw_rect(hb_rect, Color(0.28, 0.32, 0.38, 0.55), false, 1.0)
		draw_string(font, Vector2(tx + 6, 155), "HB: OFF", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.55, 0.60, 0.68))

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

	# 3. SETA 4-Zone Tire Temperatures (I / M / O Tread Strips + Carcass Core)
	var ty := 376.0
	draw_line(Vector2(12, ty - 6), Vector2(size.x - 12, ty - 6), Color(0.25, 0.35, 0.45, 0.5), 1.0)
	draw_string(font, Vector2(12, ty + 8), "TIRE TEMPS I|M|O + CORE (Opt 75-95 C)", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.60, 0.82, 0.96))

	var cx := size.x * 0.5
	# Chassis axle & spine lines
	draw_line(Vector2(cx - 46, ty + 34), Vector2(cx + 46, ty + 34), Color(0.4, 0.48, 0.58, 0.5), 2.0)
	draw_line(Vector2(cx - 46, ty + 84), Vector2(cx + 46, ty + 84), Color(0.4, 0.48, 0.58, 0.5), 2.0)
	draw_line(Vector2(cx, ty + 34), Vector2(cx, ty + 84), Color(0.4, 0.48, 0.58, 0.5), 2.0)

	var tire_pos: Array[Vector2] = [
		Vector2(cx - 66, ty + 18), # FL
		Vector2(cx + 42, ty + 18), # FR
		Vector2(cx - 66, ty + 68), # RL
		Vector2(cx + 42, ty + 68), # RR
	]
	for i in range(min(wdata.size(), 4)):
		var wd_t: Dictionary = wdata[i]
		var temp_c := float(wd_t.get("temp_c", 55.0))
		var t_i := float(wd_t.get("temp_i", temp_c))
		var t_m := float(wd_t.get("temp_m", temp_c))
		var t_o := float(wd_t.get("temp_o", temp_c))
		var t_core := float(wd_t.get("temp_core", temp_c))
		# Left wheels: Outer=left, Mid=center, Inner=right; Right wheels: Inner=left, Mid=center, Outer=right
		var zones := [t_o, t_m, t_i] if (i % 2 == 0) else [t_i, t_m, t_o]
		var pos := tire_pos[i]
		for z in range(3):
			draw_rect(Rect2(pos + Vector2(float(z) * 8.0, 0.0), Vector2(8.0, 29.0)), _temp_to_color(zones[z]), true)
		# Bottom carcass core bar across tire width
		draw_rect(Rect2(pos + Vector2(0.0, 30.0), Vector2(24.0, 4.0)), _temp_to_color(t_core), true)
		draw_rect(Rect2(pos, Vector2(24.0, 34.0)), Color(0.9, 0.95, 1.0, 0.45), false, 1.0)

		var t_col := _temp_to_color(temp_c)
		var lbl := "%s %d° (C:%d)" % [labels[i], int(round(temp_c)), int(round(t_core))]
		var psi_v := float(wd_t.get("psi", 32.0))
		var brk_t := float(wd_t.get("brake_temp_c", 140.0))
		var sub := "%d|%d|%d %.0fp B:%d°" % [int(round(zones[0])), int(round(zones[1])), int(round(zones[2])), psi_v, int(round(brk_t))]
		var lx: float = pos.x - 94.0 if (i % 2 == 0) else pos.x + 28.0
		draw_string(font, Vector2(lx, pos.y + 14), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, t_col.lightened(0.25))
		draw_string(font, Vector2(lx, pos.y + 28), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.75, 0.85, 0.94))

	# 4. Mechanical Subsystems Strip (Oil, Clutch, IC, Fuel, DCCD)
	var sy := 518.0
	draw_line(Vector2(12, sy - 6), Vector2(size.x - 12, sy - 6), Color(0.25, 0.35, 0.45, 0.5), 1.0)
	var oil_c := float(_tel.get("oil_temp_c", 82.0))
	var clt_c := float(_tel.get("clutch_temp_c", 55.0))
	var ic_c := float(_tel.get("ic_temp_c", 35.0))
	var fuel_v := float(_tel.get("fuel_l", 35.0))
	var dccd_f := int(round(float(_tel.get("dccd_front", 0.35)) * 100.0))
	var dccd_r := int(round(float(_tel.get("dccd_rear", 0.65)) * 100.0))
	draw_string(font, Vector2(12, sy + 10), "Oil:%d° Clt:%d° IC:%d° Fuel:%.1fL Split:%d/%d" % [
		int(round(oil_c)), int(round(clt_c)), int(round(ic_c)), fuel_v, dccd_f, dccd_r
	], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.78, 0.88, 0.96))


func _draw_assist_badge(font: Font, pos: Vector2, width: float, label: String, enabled: bool, active: bool, blink_on: bool, active_col: Color) -> void:
	var r := Rect2(pos, Vector2(width, 17.0))
	if active:
		if blink_on:
			draw_rect(r, active_col, true)
			draw_rect(r, Color(1.0, 0.96, 0.75), false, 1.2)
			draw_string(font, pos + Vector2(5.0, 12.5), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.06, 0.06, 0.08))
		else:
			draw_rect(r, Color(active_col.r, active_col.g, active_col.b, 0.18), true)
			draw_rect(r, active_col, false, 1.0)
			draw_string(font, pos + Vector2(5.0, 12.5), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, active_col)
	elif enabled:
		draw_rect(r, Color(0.16, 0.34, 0.24, 0.45), true)
		draw_rect(r, Color(0.35, 0.85, 0.50, 0.65), false, 1.0)
		draw_string(font, pos + Vector2(5.0, 12.5), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.45, 0.92, 0.60))
	else:
		draw_rect(r, Color(0.15, 0.16, 0.18, 0.45), true)
		draw_string(font, pos + Vector2(5.0, 12.5), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.48, 0.50, 0.54))


static func _temp_to_color(temp_c: float) -> Color:
	if temp_c < 55.0:
		return Color(0.22, 0.52, 0.98).lerp(Color(0.15, 0.85, 0.95), clampf((temp_c - 35.0) / 20.0, 0.0, 1.0))
	elif temp_c < 75.0:
		return Color(0.15, 0.85, 0.95).lerp(Color(0.18, 0.86, 0.42), clampf((temp_c - 55.0) / 20.0, 0.0, 1.0))
	elif temp_c <= 95.0:
		return Color(0.18, 0.86, 0.42)
	elif temp_c < 110.0:
		return Color(0.18, 0.86, 0.42).lerp(Color(0.96, 0.72, 0.12), clampf((temp_c - 95.0) / 15.0, 0.0, 1.0))
	else:
		return Color(0.96, 0.72, 0.12).lerp(Color(0.96, 0.22, 0.20), clampf((temp_c - 110.0) / 15.0, 0.0, 1.0))
