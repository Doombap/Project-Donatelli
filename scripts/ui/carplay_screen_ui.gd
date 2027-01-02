class_name CarPlayScreenUI
extends Control

## 16:9 (1280x720) OEM Automotive Tablet OS UI
## - Clean top status bar (clock, app name, status dot, 5G, battery)
## - 6 real squircle PNG app icons in a 3x2 grid
## - Live interactive drag-to-exit home gesture (app scales/slides smoothly with finger/mouse!)
## - Redesigned Sürüş (RPM arc tachometer + digital speedo + sleek media card)
## - Redesigned Telemetri (live G-Force friction circle + 4-wheel visual tire heatmap + boost bar)
## - Redesigned Tuning (2-column layout + styled orange sliders + factory Reset button)
## - Security: plain Labels only (zero BBCode), 2 MB album art cap, manual-only window capture.

signal play_pause_requested
signal next_requested
signal prev_requested
signal seek_requested(position_s: float)
signal refresh_windows_requested
signal start_capture_requested(hwnd: int)
signal stop_capture_requested
signal close_floating_requested
signal tuning_changed(key: String, value: float)
signal tuning_reset_requested

const VIEW_W := 1280
const VIEW_H := 720
const MAX_THUMB_BYTES := 2 * 1024 * 1024
const ICON_DIR := "res://assets/ui/carplay/"

const TAB_HOME_APPS := 0
const TAB_DASH := 1
const TAB_MUSIC := 2
const TAB_VIDEO := 3
const TAB_TUNING := 4
const TAB_TELEMETRY := 5
const TAB_SETTINGS := 6

var _tabs: Array[Control] = []
var _active_tab: int = TAB_HOME_APPS
var _night_dim_rect: ColorRect
var _transition_tween: Tween = null
var _pulse_time: float = 0.0

# Top Status Bar
var _clock_label: Label
var _status_dot: ColorRect
var _status_app_label: Label

# Interactive Swipe-Up Home Gesture
var _content_stack: Control
var _gesture_zone: Control
var _home_pill: ColorRect
var _swipe_active: bool = false
var _swipe_start_global_y: float = 0.0
var _swipe_drag_dist: float = 0.0

# App icon refs
var _tuning_icon_btn: Button
var _tuning_icon_lbl: Label

# App 1: Sürüş (Dash)
var _dash_tach: TachArcGauge
var _home_car_name: Label
var _dash_chip_layout: Label
var _dash_chip_surf: Label
var _dash_chip_abs: Label
var _dash_chip_tcs: Label
var _dash_chip_esc: Label
var _dash_g_lbl: Label
var _dash_boost_lbl: Label
var _home_np_title: Label
var _home_np_artist: Label
var _home_np_art: TextureRect
var _home_np_prog: ProgressBar
var _home_play_btn: Button

# App 2: Music
var _music_card: PanelContainer
var _music_art: TextureRect
var _music_title: Label
var _music_artist: Label
var _music_album: Label
var _music_app: Label
var _music_seek: HSlider
var _music_time_cur: Label
var _music_time_end: Label
var _music_play_btn: Button
var _music_accent: Color = Color(0.56, 0.34, 0.96)
var _music_duration_s: float = 0.0
var _music_seeking: bool = false

# App 3: Video
var _win_dropdown: OptionButton
var _win_toggle_btn: Button
var _win_status_label: Label
var _video_rect: TextureRect
var _window_hwnds: Array[int] = []
var _capturing: bool = false

# App 4: Tuning
var _tuning_supported: bool = false
var _tune_car_lbl: Label
var _tune_unsupported_lbl: Label
var _tune_grid: HBoxContainer
var _tune_abs_btn: Button
var _tune_tcs_btn: Button
var _tune_esc_btn: Button
var _tune_dccd_row: VBoxContainer
var _tune_dccd_slider: HSlider
var _tune_dccd_val: Label
var _tune_boost_row: VBoxContainer
var _tune_boost_slider: HSlider
var _tune_boost_val: Label
var _tune_bias_slider: HSlider
var _tune_bias_val: Label
var _tune_tire_btns: Array[Button] = []
var _tune_dp_btns: Array[Button] = []
var _tune_bov_row: VBoxContainer
var _tune_bov_btns: Array[Button] = []
var _tune_gb_btns: Array[Button] = []
var _tune_whine_slider: HSlider
var _tune_whine_val: Label
var _tune_vol_slider: HSlider
var _tune_vol_val: Label
var _tune_reset_btn: Button
var _tune_syncing: bool = false

# App 5: Telemetry
var _g_radar: GForceRadar
var _tire_map: TireHeatmap
var _veh_title: Label
var _veh_specs: Label
var _veh_g_lat_lbl: Label
var _veh_g_lng_lbl: Label
var _veh_g_peak_lbl: Label
var _veh_boost_bar: ProgressBar
var _veh_boost_label: Label
var _peak_g: float = 0.0

# App 6: Settings
var _set_bridge_lbl: Label
var _set_bright_val: Label
var _set_bright_slider: HSlider
var _set_speed_steer_btn: Button
var _set_feel_btns: Array[Button] = []
var _set_dyn_cam_btn: Button
var _set_vignette_btn: Button
var _set_sens_slider: HSlider
var _set_sens_val: Label
var _set_main_box: VBoxContainer
var _set_curve_box: VBoxContainer
var _set_curve_graph: SteerCurveGraph
var _set_curve_val_lbls: Array[Label] = []
var _set_curve_ys: Array[float] = [1.0, 0.90, 0.72, 0.54, 0.40]

var _bridge_available: bool = false
var _fallback_art: ImageTexture


# ==============================================================================
# CUSTOM VECTOR WIDGETS (Tachometer Arc, G-Force Radar, 4-Wheel Tire Heatmap)
# ==============================================================================

class SteerCurveGraph extends Control:
	signal point_changed(idx: int, new_val: float)
	const SPEEDS: Array[int] = [0, 50, 100, 150, 200]
	var values: Array[float] = [1.0, 0.90, 0.72, 0.54, 0.40]
	var _drag_idx: int = -1

	func _init() -> void:
		custom_minimum_size = Vector2(0, 210)
		mouse_filter = Control.MOUSE_FILTER_STOP

	func set_values(vals: Array[float]) -> void:
		if vals.size() == 5:
			values = vals.duplicate()
			queue_redraw()

	func _plot_rect() -> Rect2:
		return Rect2(Vector2(54.0, 16.0), Vector2(maxf(size.x - 76.0, 120.0), maxf(size.y - 46.0, 80.0)))

	func _pt_pos(idx: int, rect: Rect2) -> Vector2:
		var tx: float = float(idx) / 4.0
		var ty: float = 1.0 - clampf((values[idx] - 0.15) / 0.85, 0.0, 1.0)
		return Vector2(rect.position.x + tx * rect.size.x, rect.position.y + ty * rect.size.y)

	func _gui_input(event: InputEvent) -> void:
		var rect: Rect2 = _plot_rect()
		if event is InputEventMouseButton:
			var mb: InputEventMouseButton = event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.pressed:
					var best_i: int = -1
					var best_d: float = 34.0
					for i: int in range(5):
						var d: float = mb.position.distance_to(_pt_pos(i, rect))
						if d < best_d:
							best_d = d
							best_i = i
					if best_i == -1 and rect.has_point(mb.position):
						best_i = clampi(int(round(((mb.position.x - rect.position.x) / rect.size.x) * 4.0)), 0, 4)
					_drag_idx = best_i
					if _drag_idx >= 0:
						_apply_mouse_y(mb.position.y, rect)
				else:
					_drag_idx = -1
		elif event is InputEventMouseMotion and _drag_idx >= 0:
			_apply_mouse_y((event as InputEventMouseMotion).position.y, rect)

	func _apply_mouse_y(my: float, rect: Rect2) -> void:
		var ny: float = 1.0 - clampf((my - rect.position.y) / maxf(rect.size.y, 1.0), 0.0, 1.0)
		var val: float = clampf(0.15 + ny * 0.85, 0.15, 1.0)
		val = snappedf(val, 0.02)
		values[_drag_idx] = val
		queue_redraw()
		point_changed.emit(_drag_idx, val)

	func _draw() -> void:
		var rect: Rect2 = _plot_rect()
		var font: Font = ThemeDB.fallback_font
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.08, 0.10, 0.14, 0.92), true)
		draw_rect(rect, Color(0.12, 0.15, 0.20, 0.95), true)

		# Horizontal grid (20%..100%)
		for pct: int in [20, 40, 60, 80, 100]:
			var v: float = float(pct) / 100.0
			var y: float = rect.position.y + (1.0 - clampf((v - 0.15) / 0.85, 0.0, 1.0)) * rect.size.y
			draw_line(Vector2(rect.position.x, y), Vector2(rect.end.x, y), Color(0.24, 0.28, 0.36, 0.55), 1.0)
			draw_string(font, Vector2(8.0, y + 4.0), "%d%%" % pct, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.65, 0.72, 0.82))

		# Vertical grid (0, 50, 100, 150, 200 km/h)
		var pts: PackedVector2Array = PackedVector2Array()
		for i: int in range(5):
			var p: Vector2 = _pt_pos(i, rect)
			pts.append(p)
			draw_line(Vector2(p.x, rect.position.y), Vector2(p.x, rect.end.y), Color(0.24, 0.28, 0.36, 0.55), 1.0)
			draw_string(font, Vector2(p.x - 18.0, rect.end.y + 18.0), "%d km/h" % SPEEDS[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.65, 0.72, 0.82))

		# Filled area under curve
		var poly: PackedVector2Array = PackedVector2Array()
		poly.append(Vector2(pts[0].x, rect.end.y))
		for p: Vector2 in pts:
			poly.append(p)
		poly.append(Vector2(pts[4].x, rect.end.y))
		draw_colored_polygon(poly, Color(0.95, 0.52, 0.15, 0.18))

		# Curve polyline + control handles
		draw_polyline(pts, Color(0.98, 0.58, 0.18, 1.0), 3.0, true)
		for i: int in range(5):
			var p: Vector2 = pts[i]
			draw_circle(p, 8.0, Color(0.98, 0.58, 0.18, 1.0))
			draw_circle(p, 4.0, Color(0.08, 0.10, 0.14, 1.0))
			draw_string(font, Vector2(p.x - 14.0, p.y - 12.0), "%d%%" % int(round(values[i] * 100.0)), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.96, 0.96, 0.98))


class TachArcGauge extends Control:
	var speed_kmh: int = 0
	var gear_text: String = "N"
	var rpm: float = 800.0
	var redline: float = 8000.0

	func _init() -> void:
		custom_minimum_size = Vector2(360, 290)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_values(spd: int, g_txt: String, r: float, red: float) -> void:
		if speed_kmh == spd and gear_text == g_txt and absf(rpm - r) < 15.0 and absf(redline - red) < 1.0:
			return
		speed_kmh = spd
		gear_text = g_txt
		rpm = r
		redline = maxf(red, 1000.0)
		queue_redraw()

	func _draw() -> void:
		var c := Vector2(size.x * 0.5, size.y * 0.56)
		var rad := minf(size.x, size.y) * 0.44
		var start_ang := deg_to_rad(135.0)
		var sweep := deg_to_rad(270.0)
		var frac := clampf(rpm / redline, 0.0, 1.0)

		# Track background arc
		draw_arc(c, rad, start_ang, start_ang + sweep, 64, Color(0.16, 0.19, 0.25, 1.0), 16.0, true)
		# Redline zone tick arc (85%..100%)
		draw_arc(c, rad + 12.0, start_ang + sweep * 0.85, start_ang + sweep, 20, Color(0.95, 0.26, 0.24, 0.75), 4.0, true)

		# Active RPM arc
		var arc_col := Color(0.26, 0.78, 1.0)
		if frac >= 0.88:
			arc_col = Color(0.98, 0.28, 0.24)
		elif frac >= 0.72:
			arc_col = Color(0.98, 0.68, 0.18)
		if frac > 0.005:
			draw_arc(c, rad, start_ang, start_ang + sweep * frac, 48, arc_col, 16.0, true)

		# Tick marks
		for i in range(9):
			var t := float(i) / 8.0
			var a := start_ang + sweep * t
			var p0 := c + Vector2(cos(a), sin(a)) * (rad - 18.0)
			var p1 := c + Vector2(cos(a), sin(a)) * (rad - 8.0)
			draw_line(p0, p1, Color(0.95, 0.30, 0.26, 0.8) if t >= 0.87 else Color(0.55, 0.62, 0.72, 0.65), 2.5, true)

		var font := ThemeDB.fallback_font
		# Big centered Speed
		var spd_str := "%d" % speed_kmh
		var spd_sz := font.get_string_size(spd_str, HORIZONTAL_ALIGNMENT_CENTER, -1, 78)
		draw_string(font, c + Vector2(-spd_sz.x * 0.5, 14.0), spd_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 78, Color(0.96, 0.98, 1.0))

		var unit_str := "KM/H"
		var u_sz := font.get_string_size(unit_str, HORIZONTAL_ALIGNMENT_CENTER, -1, 15)
		draw_string(font, c + Vector2(-u_sz.x * 0.5, 38.0), unit_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.56, 0.62, 0.72))

		# Gear pill badge inside lower opening
		var gear_pos := c + Vector2(0, rad * 0.68)
		draw_rect(Rect2(gear_pos.x - 28, gear_pos.y - 20, 56, 38), Color(0.12, 0.24, 0.36, 0.95), true)
		draw_rect(Rect2(gear_pos.x - 28, gear_pos.y - 20, 56, 38), arc_col, false, 2.0)
		var g_sz := font.get_string_size(gear_text, HORIZONTAL_ALIGNMENT_CENTER, -1, 26)
		draw_string(font, gear_pos + Vector2(-g_sz.x * 0.5, 9.0), gear_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, arc_col)

		# RPM numeric below arc
		var rpm_str := "%04d RPM" % int(round(rpm))
		var r_sz := font.get_string_size(rpm_str, HORIZONTAL_ALIGNMENT_CENTER, -1, 14)
		draw_string(font, c + Vector2(-r_sz.x * 0.5, -rad * 0.42), rpm_str, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.70, 0.78, 0.88))


class GForceRadar extends Control:
	var g_lat: float = 0.0
	var g_lng: float = 0.0
	var peak_g: float = 0.0
	var trail: Array[Vector2] = []

	func _init() -> void:
		custom_minimum_size = Vector2(360, 360)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_g(lat: float, lng: float) -> void:
		var mag := sqrt(lat * lat + lng * lng)
		if mag > peak_g:
			peak_g = mag
		if absf(g_lat - lat) < 0.008 and absf(g_lng - lng) < 0.008:
			return
		g_lat = lat
		g_lng = lng
		trail.append(Vector2(lat, lng))
		if trail.size() > 24:
			trail.pop_front()
		queue_redraw()

	func reset_peak() -> void:
		peak_g = 0.0
		trail.clear()
		queue_redraw()

	func _draw() -> void:
		var c := size * 0.5
		var max_r := minf(size.x, size.y) * 0.43
		var max_g := 1.5

		# Background circle
		draw_circle(c, max_r, Color(0.055, 0.064, 0.082, 1.0))
		# Concentric G rings: 0.5G, 1.0G, 1.5G
		var font := ThemeDB.fallback_font
		for g_ring: float in [0.5, 1.0, 1.5]:
			var r: float = max_r * (g_ring / max_g)
			var col := Color(0.22, 0.82, 0.76, 0.28) if g_ring == 1.0 else Color(0.28, 0.34, 0.42, 0.45)
			draw_arc(c, r, 0.0, TAU, 64, col, 1.8 if g_ring == 1.0 else 1.2, true)
			draw_string(font, c + Vector2(6.0, -r + 14.0), "%.1fG" % g_ring, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.55, 0.64, 0.72, 0.8))

		# Crosshairs
		draw_line(c + Vector2(-max_r, 0), c + Vector2(max_r, 0), Color(0.28, 0.34, 0.42, 0.5), 1.2, true)
		draw_line(c + Vector2(0, -max_r), c + Vector2(0, max_r), Color(0.28, 0.34, 0.42, 0.5), 1.2, true)

		# Motion trail
		for i in range(trail.size()):
			var pt: Vector2 = trail[i]
			var alpha := float(i + 1) / float(trail.size()) * 0.38
			var p := c + Vector2(pt.x, -pt.y) / max_g * max_r
			if p.distance_to(c) > max_r:
				p = c + (p - c).normalized() * max_r
			draw_circle(p, 3.0 + alpha * 5.0, Color(0.20, 0.86, 0.78, alpha))

		# Live G dot
		var dot_p := c + Vector2(g_lat, -g_lng) / max_g * max_r
		if dot_p.distance_to(c) > max_r:
			dot_p = c + (dot_p - c).normalized() * max_r
		draw_circle(dot_p, 15.0, Color(0.18, 0.86, 0.78, 0.25))
		draw_circle(dot_p, 8.5, Color(0.24, 0.94, 0.86, 1.0))
		draw_circle(dot_p, 3.5, Color(1.0, 1.0, 1.0, 1.0))


class TireHeatmap extends Control:
	var temps: Array[float] = [45.0, 45.0, 45.0, 45.0] # FL, FR, RL, RR

	func _init() -> void:
		custom_minimum_size = Vector2(280, 210)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_temps(t_arr: Array[float]) -> void:
		var changed := false
		for i in range(min(t_arr.size(), 4)):
			if absf(temps[i] - t_arr[i]) >= 0.5:
				temps[i] = t_arr[i]
				changed = true
		if changed:
			queue_redraw()

	static func _temp_col(t: float) -> Color:
		# Matches DebugTelemetryOverlay._temp_to_color (Cold blue <55, Cyan 55-75, Optimal green 75-95, Amber 95-110, Red 110+)
		if t < 55.0:
			return Color(0.22, 0.52, 0.98).lerp(Color(0.15, 0.85, 0.95), clampf((t - 35.0) / 20.0, 0.0, 1.0))
		if t < 75.0:
			return Color(0.15, 0.85, 0.95).lerp(Color(0.18, 0.86, 0.42), clampf((t - 55.0) / 20.0, 0.0, 1.0))
		if t <= 95.0:
			return Color(0.18, 0.86, 0.42)
		if t < 110.0:
			return Color(0.18, 0.86, 0.42).lerp(Color(0.96, 0.72, 0.12), clampf((t - 95.0) / 15.0, 0.0, 1.0))
		return Color(0.96, 0.72, 0.12).lerp(Color(0.96, 0.22, 0.20), clampf((t - 110.0) / 15.0, 0.0, 1.0))

	func _draw() -> void:
		var cx := size.x * 0.5
		var cy := size.y * 0.5
		# Minimal car chassis silhouette
		draw_rect(Rect2(cx - 52, cy - 86, 104, 172), Color(0.13, 0.15, 0.20, 1.0), true)
		draw_rect(Rect2(cx - 52, cy - 86, 104, 172), Color(0.28, 0.34, 0.44, 0.8), false, 2.0)

		var labels := ["FL", "FR", "RL", "RR"]
		var positions := [
			Vector2(cx - 102, cy - 82),
			Vector2(cx + 58, cy - 82),
			Vector2(cx - 102, cy + 16),
			Vector2(cx + 58, cy + 16),
		]
		var font := ThemeDB.fallback_font
		for i in range(4):
			var col := _temp_col(temps[i])
			var r := Rect2(positions[i], Vector2(44, 66))
			draw_rect(r, col, true)
			draw_rect(r, Color(1, 1, 1, 0.25), false, 1.5)
			var txt := "%d°" % int(round(temps[i]))
			var ts := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_CENTER, -1, 16)
			draw_string(font, r.get_center() + Vector2(-ts.x * 0.5, 5.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.06, 0.08, 0.10))
			var ls := font.get_string_size(labels[i], HORIZONTAL_ALIGNMENT_CENTER, -1, 11)
			draw_string(font, Vector2(r.get_center().x - ls.x * 0.5, r.position.y - 4.0), labels[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.68, 0.74, 0.82))


# ==============================================================================
# LIFECYCLE & PUBLIC API
# ==============================================================================

func _ready() -> void:
	custom_minimum_size = Vector2.ZERO
	size = Vector2(VIEW_W, VIEW_H)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_fallback_art = _make_fallback_art_texture()
	_build_ui()
	_open_tab(TAB_HOME_APPS, false)


func _process(dt: float) -> void:
	if _status_dot and _capturing:
		_pulse_time += dt * 4.5
		_status_dot.color = Color(0.98, 0.24, 0.24, 0.55 + 0.45 * sin(_pulse_time))


func set_bridge_available(available: bool) -> void:
	_bridge_available = available
	if _win_status_label:
		if not available:
			_win_status_label.text = "carplay_bridge.dll yüklü değil (sadece Windows)"
		elif not _capturing:
			_win_status_label.text = "Pencere seçip Başlat'a tıkla (1280x720 · 30 FPS)"
	if _set_bridge_lbl:
		_set_bridge_lbl.text = "SMTC & Pencere Yakalama Köprüsü:  " + ("Bağlı (carplay_bridge.dll)" if available else "Yüklü Değil")
		_set_bridge_lbl.add_theme_color_override("font_color", Color(0.26, 0.86, 0.52) if available else Color(0.92, 0.44, 0.36))


func reset_vehicle_session() -> void:
	_peak_g = 0.0
	_swipe_active = false
	_music_seeking = false
	if _g_radar != null:
		_g_radar.reset_peak()
	if _set_curve_graph != null:
		_set_curve_graph._drag_idx = -1


func set_tuning_context(info: Dictionary) -> void:
	_tuning_supported = bool(info.get("supported", false))
	var car_name := _sanitize_text(str(info.get("vehicle_name", "Araç")), 44)
	var has_dccd := bool(info.get("has_dccd", false))
	var has_turbo := bool(info.get("has_turbo", false))

	if _tuning_icon_btn:
		_tuning_icon_btn.modulate.a = 1.0 if _tuning_supported else 0.38
	if _tuning_icon_lbl:
		_tuning_icon_lbl.text = "Tuning" if _tuning_supported else "Tuning (Yok)"
		_tuning_icon_lbl.add_theme_color_override("font_color", Color(0.90, 0.92, 0.96) if _tuning_supported else Color(0.50, 0.54, 0.60))

	if _tune_car_lbl:
		_tune_car_lbl.text = car_name
	if _tune_unsupported_lbl:
		_tune_unsupported_lbl.visible = not _tuning_supported
	if _tune_grid:
		_tune_grid.visible = _tuning_supported
	if _tune_reset_btn:
		_tune_reset_btn.visible = _tuning_supported

	if _set_speed_steer_btn:
		_tune_syncing = true
		_update_toggle_btn(_set_speed_steer_btn, "Hıza Duyarlı Direksiyon", bool(info.get("speed_steer_enabled", true)))
		_update_feel_mode_btns(int(info.get("feel_mode", 1)))
		if _set_dyn_cam_btn:
			_update_toggle_btn(_set_dyn_cam_btn, "Dinamik Kamera", bool(info.get("dynamic_camera_enabled", true)))
		if _set_vignette_btn:
			_update_toggle_btn(_set_vignette_btn, "Hız Vignette", bool(info.get("speed_vignette_enabled", true)))
		if _set_sens_slider:
			var sens: float = float(info.get("steer_sensitivity", 1.0))
			_set_sens_slider.value = sens * 100.0
			_set_sens_val.text = "%d%%" % int(round(sens * 100.0))
		var c_in = info.get("speed_steer_curve", null)
		if c_in is Array and c_in.size() == 5:
			for i: int in range(5):
				_set_curve_ys[i] = float(c_in[i])
			_refresh_steer_curve_ui()
		_tune_syncing = false

	if not _tuning_supported:
		return

	_tune_syncing = true
	_update_toggle_btn(_tune_abs_btn, "ABS  ·  Kilitlenmez Fren", bool(info.get("abs_enabled", true)))
	_update_toggle_btn(_tune_tcs_btn, "TCS  ·  Çekiş Kontrolü", bool(info.get("tcs_enabled", true)))
	_update_toggle_btn(_tune_esc_btn, "ESC  ·  Denge Kontrolü", bool(info.get("esc_enabled", false)))

	if _tune_dccd_row:
		_tune_dccd_row.visible = has_dccd
		var dccd := float(info.get("dccd_lock", 0.35))
		_tune_dccd_slider.value = dccd * 100.0
		_tune_dccd_val.text = "%d%%" % int(round(dccd * 100.0))

	if _tune_boost_row:
		_tune_boost_row.visible = has_turbo
		var boost := float(info.get("max_boost_bar", 1.2))
		_tune_boost_slider.value = boost
		_tune_boost_val.text = "%.2f bar" % boost

	var bias := float(info.get("brake_bias", 0.65))
	_tune_bias_slider.value = bias * 100.0
	_tune_bias_val.text = "%d%% Ön" % int(round(bias * 100.0))
	var tc_idx := int(info.get("tire_compound", 0))
	_update_tire_compound_btns(tc_idx)
	_update_chip_group(_tune_dp_btns, int(info.get("audio_downpipe", 0)))
	if _tune_bov_row:
		_tune_bov_row.visible = has_turbo
	_update_chip_group(_tune_bov_btns, int(info.get("audio_bov_mode", 0)))
	_update_chip_group(_tune_gb_btns, int(info.get("audio_gearbox_mode", 0)))
	if _tune_whine_slider:
		var wh := float(info.get("audio_gearbox_whine", 0.0))
		_tune_whine_slider.value = wh * 100.0
		_tune_whine_val.text = "%d%%" % int(round(wh * 100.0))
	if _tune_vol_slider:
		var vol := float(info.get("audio_volume", 0.95))
		_tune_vol_slider.value = vol * 100.0
		_tune_vol_val.text = "%d%%" % int(round(vol * 100.0))
	_tune_syncing = false


func _update_feel_mode_btns(active_idx: int) -> void:
	for i in range(_set_feel_btns.size()):
		var b := _set_feel_btns[i]
		var on := (i == active_idx)
		var sn := StyleBoxFlat.new()
		sn.bg_color = Color(0.18, 0.62, 0.94) if on else Color(0.14, 0.17, 0.22)
		sn.set_corner_radius_all(10)
		var sh := StyleBoxFlat.new()
		sh.bg_color = Color(0.24, 0.68, 0.98) if on else Color(0.19, 0.23, 0.30)
		sh.set_corner_radius_all(10)
		b.add_theme_stylebox_override("normal", sn)
		b.add_theme_stylebox_override("hover", sh)


func _update_tire_compound_btns(active_idx: int) -> void:
	_update_chip_group(_tune_tire_btns, active_idx)


func _update_chip_group(btns: Array[Button], active_idx: int) -> void:
	for i in range(btns.size()):
		var b := btns[i]
		var on := (i == active_idx)
		var sn := StyleBoxFlat.new()
		sn.bg_color = Color(0.92, 0.48, 0.14) if on else Color(0.14, 0.17, 0.22)
		sn.set_corner_radius_all(10)
		var sh := StyleBoxFlat.new()
		sh.bg_color = Color(0.98, 0.56, 0.20) if on else Color(0.19, 0.23, 0.30)
		sh.set_corner_radius_all(10)
		b.add_theme_stylebox_override("normal", sn)
		b.add_theme_stylebox_override("hover", sh)
		b.add_theme_color_override("font_color", Color.WHITE if on else Color(0.75, 0.80, 0.88))


func update_clock() -> void:
	if _clock_label:
		var t := Time.get_time_dict_from_system()
		_set_label(_clock_label, "%02d:%02d" % [int(t.get("hour", 0)), int(t.get("minute", 0))])


func update_now_playing(np: Dictionary) -> void:
	var active := bool(np.get("active", false))
	var playing := bool(np.get("is_playing", false))
	var title := _sanitize_text(str(np.get("title", "")), 64)
	var artist := _sanitize_text(str(np.get("artist", "")), 56)
	var album := _sanitize_text(str(np.get("album", "")), 56)
	var app := _sanitize_text(str(np.get("app", "")), 28)
	var pos_s := maxf(float(np.get("position_s", 0.0)), 0.0)
	var dur_s := maxf(float(np.get("duration_s", 0.0)), 0.0)

	if title.is_empty():
		title = "Medya Çalmıyor" if _bridge_available else "SMTC Bağlı Değil"
	if artist.is_empty():
		artist = "Spotify veya YouTube Music aç" if _bridge_available else "carplay_bridge.dll gerekli"

	var pct := clampf((pos_s / dur_s) * 100.0, 0.0, 100.0) if dur_s > 0.5 else 0.0
	var play_glyph := "||" if playing else ">"

	if _home_np_title:
		_set_label(_home_np_title, title)
		_set_label(_home_np_artist, artist)
		_home_play_btn.text = play_glyph
		_home_np_prog.value = pct
	if _music_title:
		_music_duration_s = dur_s
		_set_label(_music_title, title)
		_set_label(_music_artist, artist)
		_set_label(_music_album, album)
		var clean_app := app.replace(".exe", "").replace(".EXE", "").to_upper()
		_set_label(_music_app, clean_app if not clean_app.is_empty() else "SMTC")
		_music_play_btn.text = "||" if playing else ">"
		if not _music_seeking:
			_music_seek.value = pct
		_set_label(_music_time_cur, _fmt_time(pos_s) if dur_s > 0.5 else "0:00")
		_set_label(_music_time_end, _fmt_time(dur_s) if dur_s > 0.5 else "--:--")
	if _status_dot and not _capturing:
		_status_dot.color = Color(0.18, 0.86, 0.48, 1.0) if (active and playing) else Color(0.45, 0.50, 0.58, 0.6)


func update_thumbnail_bytes(bytes: PackedByteArray) -> void:
	var tex: Texture2D = _fallback_art
	if bytes.size() > 16 and bytes.size() <= MAX_THUMB_BYTES:
		var img := Image.new()
		var err := img.load_png_from_buffer(bytes)
		if err != OK:
			err = img.load_jpg_from_buffer(bytes)
		if err != OK:
			err = img.load_webp_from_buffer(bytes)
		if err == OK and img.get_width() > 0 and img.get_height() > 0:
			_apply_dynamic_music_accent(_sample_dominant_color(img))
			if img.get_width() > 512 or img.get_height() > 512:
				img.resize(320, 320, Image.INTERPOLATE_BILINEAR)
			tex = ImageTexture.create_from_image(img)
		else:
			_apply_dynamic_music_accent(Color(0.56, 0.34, 0.96))
	else:
		_apply_dynamic_music_accent(Color(0.56, 0.34, 0.96))
	if _home_np_art:
		_home_np_art.texture = tex
	if _music_art:
		_music_art.texture = tex


func populate_windows(windows: Array) -> void:
	if _win_dropdown == null:
		return
	var prev_hwnd := _get_selected_hwnd()
	_win_dropdown.clear()
	_window_hwnds.clear()
	var restore_idx := 0
	for i in range(windows.size()):
		var item: Dictionary = windows[i]
		var hwnd := int(item.get("hwnd", 0))
		var title := _sanitize_text(str(item.get("title", "Pencere")), 60)
		if hwnd == 0:
			continue
		_win_dropdown.add_item(title)
		_window_hwnds.append(hwnd)
		if hwnd == prev_hwnd:
			restore_idx = _window_hwnds.size() - 1
	if _window_hwnds.is_empty():
		_win_dropdown.add_item("(Yakalanabilir pencere yok)")
		_window_hwnds.append(0)
	else:
		_win_dropdown.select(restore_idx)


func set_capture_state(active: bool, status_msg: String = "") -> void:
	_capturing = active
	if _win_toggle_btn:
		_win_toggle_btn.text = "Durdur" if active else "Başlat"
		_style_pill_button(_win_toggle_btn, Color(0.84, 0.22, 0.24) if active else Color(0.16, 0.64, 0.38))
	if _win_status_label:
		if not status_msg.is_empty():
			_win_status_label.text = status_msg
		else:
			_win_status_label.text = "Canlı · 1280x720 @ 30 FPS" if active else "Durduruldu"
	if _video_rect and not active:
		_video_rect.texture = null


func set_video_texture(tex: Texture2D) -> void:
	if _video_rect:
		_video_rect.texture = tex


func update_vehicle_telemetry(tel: Dictionary) -> void:
	var spd := int(round(float(tel.get("speed_kmh", 0.0))))
	var gear := _sanitize_text(str(tel.get("gear", "N")), 4)
	var rpm := float(tel.get("rpm", 0.0))
	var red := maxf(float(tel.get("redline_rpm", 8000.0)), 1000.0)
	var vname := _sanitize_text(str(tel.get("vehicle_name", "Project Donatelli")), 40)
	var layout := _sanitize_text(str(tel.get("layout", "---")), 8)
	var surf := _sanitize_text(str(tel.get("surface", "asphalt")).to_upper(), 20)
	var g_lat := float(tel.get("g_lat", 0.0))
	var g_long := float(tel.get("g_long", 0.0))
	var boost := float(tel.get("boost_bar", 0.0))
	if absf(g_lat) < 0.02:
		g_lat = 0.0
	if absf(g_long) < 0.02:
		g_long = 0.0
	if absf(boost) < 0.015:
		boost = 0.0
	var abs_on := bool(tel.get("abs_enabled", true))
	var tcs_on := bool(tel.get("tcs_enabled", true))
	var esc_on := bool(tel.get("esc_enabled", false))

	if _dash_tach:
		_dash_tach.set_values(spd, gear, rpm, red)
		_set_label(_home_car_name, vname)
		_set_label(_dash_chip_layout, layout)
		_set_label(_dash_chip_surf, surf)
		_set_chip_active(_dash_chip_abs, abs_on, Color(0.95, 0.62, 0.16))
		_set_chip_active(_dash_chip_tcs, tcs_on, Color(0.24, 0.80, 0.56))
		_set_chip_active(_dash_chip_esc, esc_on, Color(0.32, 0.72, 0.98))
		_set_label(_dash_g_lbl, "G: %+.2f / %+.2f" % [g_lat, g_long])
		_set_label(_dash_boost_lbl, "BOOST: %+.2f bar" % boost)

	if _veh_title:
		_set_label(_veh_title, vname)
		_set_label(_veh_specs, "%s   ·   %s   ·   %04d / %04d RPM" % [layout, surf, int(round(rpm)), int(round(red))])
		if _g_radar:
			_g_radar.set_g(g_lat, g_long)
			_peak_g = _g_radar.peak_g
		_set_label(_veh_g_lat_lbl, "YANAL: %+.2f G" % g_lat)
		_set_label(_veh_g_lng_lbl, "BOYLAM: %+.2f G" % g_long)
		_set_label(_veh_g_peak_lbl, "PİK: %.2f G" % _peak_g)
		_veh_boost_bar.value = clampf((boost / 1.5) * 100.0, 0.0, 100.0)
		_set_label(_veh_boost_label, "Turbo Boost: %+.2f bar" % boost)
		var warr: Array = tel.get("wheels", [])
		if _tire_map and warr.size() >= 4:
			var t_vals: Array[float] = [
				float((warr[0] as Dictionary).get("temp_c", 45.0)),
				float((warr[1] as Dictionary).get("temp_c", 45.0)),
				float((warr[2] as Dictionary).get("temp_c", 45.0)),
				float((warr[3] as Dictionary).get("temp_c", 45.0)),
			]
			_tire_map.set_temps(t_vals)


# ==============================================================================
# UI CONSTRUCTION
# ==============================================================================

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.050, 0.055, 0.068, 1.0)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var root_vb := VBoxContainer.new()
	root_vb.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_vb.add_theme_constant_override("separation", 0)
	add_child(root_vb)

	# --- Top Status Bar ---
	var top_bar := PanelContainer.new()
	top_bar.custom_minimum_size = Vector2(0, 38)
	top_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tb_sb := StyleBoxFlat.new()
	tb_sb.bg_color = Color(0.032, 0.036, 0.044, 0.94)
	tb_sb.content_margin_left = 24
	tb_sb.content_margin_right = 24
	tb_sb.content_margin_top = 6
	tb_sb.content_margin_bottom = 6
	top_bar.add_theme_stylebox_override("panel", tb_sb)
	root_vb.add_child(top_bar)

	var tb_hb := HBoxContainer.new()
	tb_hb.add_theme_constant_override("separation", 12)
	top_bar.add_child(tb_hb)

	_clock_label = Label.new()
	_clock_label.text = "15:44"
	_clock_label.add_theme_font_size_override("font_size", 16)
	_clock_label.add_theme_color_override("font_color", Color(0.92, 0.94, 0.98))
	tb_hb.add_child(_clock_label)

	_status_app_label = Label.new()
	_status_app_label.text = ""
	_status_app_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_app_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_app_label.add_theme_font_size_override("font_size", 14)
	_status_app_label.add_theme_color_override("font_color", Color(0.55, 0.60, 0.68))
	tb_hb.add_child(_status_app_label)

	var dot_wrap := CenterContainer.new()
	_status_dot = ColorRect.new()
	_status_dot.custom_minimum_size = Vector2(8, 8)
	_status_dot.color = Color(0.45, 0.50, 0.58, 0.6)
	dot_wrap.add_child(_status_dot)
	tb_hb.add_child(dot_wrap)

	var sys_lbl := Label.new()
	sys_lbl.text = "5G   94%"
	sys_lbl.add_theme_font_size_override("font_size", 14)
	sys_lbl.add_theme_color_override("font_color", Color(0.75, 0.80, 0.86))
	tb_hb.add_child(sys_lbl)

	# --- Stage ---
	var stage_margin := MarginContainer.new()
	stage_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage_margin.add_theme_constant_override("margin_left", 30)
	stage_margin.add_theme_constant_override("margin_right", 30)
	stage_margin.add_theme_constant_override("margin_top", 18)
	stage_margin.add_theme_constant_override("margin_bottom", 8)
	root_vb.add_child(stage_margin)

	_content_stack = Control.new()
	_content_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage_margin.add_child(_content_stack)

	_tabs.append(_build_home_launcher(_content_stack)) # 0
	_tabs.append(_build_dash_app(_content_stack))      # 1
	_tabs.append(_build_music_app(_content_stack))     # 2
	_tabs.append(_build_video_app(_content_stack))     # 3
	_tabs.append(_build_tuning_app(_content_stack))    # 4
	_tabs.append(_build_telemetry_app(_content_stack)) # 5
	_tabs.append(_build_settings_app(_content_stack))  # 6

	# --- Bottom Interactive Swipe-Up Gesture Zone (42px) ---
	_gesture_zone = Control.new()
	_gesture_zone.custom_minimum_size = Vector2(0, 42)
	_gesture_zone.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gesture_zone.mouse_filter = Control.MOUSE_FILTER_STOP
	_gesture_zone.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_gesture_zone.gui_input.connect(_on_gesture_bar_input)
	root_vb.add_child(_gesture_zone)

	_home_pill = ColorRect.new()
	_home_pill.custom_minimum_size = Vector2(180, 6)
	_home_pill.anchor_left = 0.5
	_home_pill.anchor_right = 0.5
	_home_pill.anchor_top = 0.0
	_home_pill.anchor_bottom = 0.0
	_home_pill.offset_left = -90.0
	_home_pill.offset_right = 90.0
	_home_pill.offset_top = 18.0
	_home_pill.offset_bottom = 24.0
	_home_pill.color = Color(0.92, 0.94, 0.98, 0.48)
	_home_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_gesture_zone.add_child(_home_pill)

	_night_dim_rect = ColorRect.new()
	_night_dim_rect.color = Color(0.0, 0.0, 0.02, 0.0)
	_night_dim_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_night_dim_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_night_dim_rect)


func _on_gesture_bar_input(event: InputEvent) -> void:
	if _active_tab == TAB_HOME_APPS:
		return
	var target := _tabs[_active_tab]
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if _transition_tween and _transition_tween.is_valid():
				_transition_tween.kill()
			_swipe_active = true
			_swipe_start_global_y = event.global_position.y
			_swipe_drag_dist = 0.0
			target.pivot_offset = target.size * 0.5
			_home_pill.color = Color(1.0, 1.0, 1.0, 0.95)
		else:
			if not _swipe_active:
				return
			_swipe_active = false
			var dy := _swipe_drag_dist
			_swipe_drag_dist = 0.0
			# Release past 48px drag OR quick single tap (<6px) -> spring exit to Home!
			if dy >= 48.0 or dy < 6.0:
				_animate_exit_to_home(target)
			else:
				_animate_rubberband_back(target)
	elif event is InputEventMouseMotion and _swipe_active:
		_swipe_drag_dist = clampf(_swipe_start_global_y - event.global_position.y, 0.0, 220.0)
		var t := clampf(_swipe_drag_dist / 180.0, 0.0, 1.0)
		target.position.y = -_swipe_drag_dist * 0.55
		target.scale = Vector2.ONE * lerpf(1.0, 0.84, t)
		target.modulate.a = lerpf(1.0, 0.45, t)
		_home_pill.position.y = 18.0 - _swipe_drag_dist * 0.10


func _animate_exit_to_home(exiting: Control) -> void:
	_transition_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_transition_tween.tween_property(exiting, "position:y", -90.0, 0.18)
	_transition_tween.tween_property(exiting, "scale", Vector2(0.78, 0.78), 0.18)
	_transition_tween.tween_property(exiting, "modulate:a", 0.0, 0.16)
	_transition_tween.tween_property(_home_pill, "position:y", 18.0, 0.18)
	_transition_tween.chain().tween_callback(func():
		exiting.position.y = 0.0
		exiting.scale = Vector2.ONE
		exiting.modulate.a = 1.0
		_home_pill.color = Color(0.92, 0.94, 0.98, 0.48)
		_open_tab(TAB_HOME_APPS, true, true)
	)


func _animate_rubberband_back(target: Control) -> void:
	_transition_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_transition_tween.tween_property(target, "position:y", 0.0, 0.22)
	_transition_tween.tween_property(target, "scale", Vector2.ONE, 0.22)
	_transition_tween.tween_property(target, "modulate:a", 1.0, 0.18)
	_transition_tween.tween_property(_home_pill, "position:y", 18.0, 0.20)
	_home_pill.color = Color(0.92, 0.94, 0.98, 0.48)


func _make_card(radius: int = 18) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.075, 0.084, 0.108, 0.96)
	sb.border_color = Color(0.24, 0.28, 0.36, 0.72)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.32)
	sb.shadow_size = 10
	sb.shadow_offset = Vector2(0, 4)
	sb.content_margin_left = 24
	sb.content_margin_right = 24
	sb.content_margin_top = 18
	sb.content_margin_bottom = 18
	p.add_theme_stylebox_override("panel", sb)
	return p


func _build_home_launcher(parent: Control) -> Control:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	parent.add_child(center)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 88)
	grid.add_theme_constant_override("v_separation", 44)
	center.add_child(grid)

	grid.add_child(_make_png_app("icon_dash.png", "Sürüş", func(): _open_tab(TAB_DASH, true)))
	grid.add_child(_make_png_app("icon_music.png", "Müzik", func(): _open_tab(TAB_MUSIC, true)))
	grid.add_child(_make_png_app("icon_video.png", "Video", func(): _open_tab(TAB_VIDEO, true)))
	var tuning_tile := _make_png_app("icon_tuning.png", "Tuning", func(): _open_tab(TAB_TUNING, true))
	_tuning_icon_btn = tuning_tile.get_child(0) as Button
	_tuning_icon_lbl = tuning_tile.get_child(1) as Label
	grid.add_child(tuning_tile)
	grid.add_child(_make_png_app("icon_telemetry.png", "Telemetri", func(): _open_tab(TAB_TELEMETRY, true)))
	grid.add_child(_make_png_app("icon_settings.png", "Ayarlar", func(): _open_tab(TAB_SETTINGS, true)))

	return center


func _make_png_app(file_name: String, label_txt: String, on_press: Callable) -> VBoxContainer:
	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 12)

	var btn := Button.new()
	btn.custom_minimum_size = Vector2(148, 148)
	btn.focus_mode = Control.FOCUS_NONE
	btn.flat = true
	btn.text = ""

	var tex_path := ICON_DIR + file_name
	var tr := TextureRect.new()
	tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ResourceLoader.exists(tex_path):
		tr.texture = load(tex_path)
	btn.add_child(tr)

	_attach_hover_anim(btn)
	btn.pressed.connect(on_press)
	vb.add_child(btn)

	var lbl := Label.new()
	lbl.text = label_txt
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 18)
	lbl.add_theme_color_override("font_color", Color(0.90, 0.92, 0.96))
	vb.add_child(lbl)

	return vb


func _build_dash_app(parent: Control) -> Control:
	var hb := HBoxContainer.new()
	hb.set_anchors_preset(Control.PRESET_FULL_RECT)
	hb.add_theme_constant_override("separation", 24)
	parent.add_child(hb)

	# --- Left Card: Semicircular RPM Tachometer + Speed + Live Chips ---
	var left_card := _make_card(22)
	left_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(left_card)

	var lvb := VBoxContainer.new()
	lvb.add_theme_constant_override("separation", 12)
	left_card.add_child(lvb)

	var hdr_hb := HBoxContainer.new()
	lvb.add_child(hdr_hb)

	_home_car_name = Label.new()
	_home_car_name.text = "Project Donatelli"
	_home_car_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_home_car_name.add_theme_font_size_override("font_size", 19)
	_home_car_name.add_theme_color_override("font_color", Color(0.84, 0.88, 0.94))
	hdr_hb.add_child(_home_car_name)

	_dash_chip_layout = _make_chip_label("AWD", Color(0.24, 0.62, 0.98))
	hdr_hb.add_child(_dash_chip_layout)

	var tach_center := CenterContainer.new()
	tach_center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lvb.add_child(tach_center)

	_dash_tach = TachArcGauge.new()
	tach_center.add_child(_dash_tach)

	var metrics_hb := HBoxContainer.new()
	metrics_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	metrics_hb.add_theme_constant_override("separation", 32)
	lvb.add_child(metrics_hb)

	_dash_g_lbl = Label.new()
	_dash_g_lbl.text = "G: +0.00 / +0.00"
	_dash_g_lbl.add_theme_font_size_override("font_size", 15)
	_dash_g_lbl.add_theme_color_override("font_color", Color(0.32, 0.86, 0.80))
	metrics_hb.add_child(_dash_g_lbl)

	_dash_boost_lbl = Label.new()
	_dash_boost_lbl.text = "BOOST: +0.00 bar"
	_dash_boost_lbl.add_theme_font_size_override("font_size", 15)
	_dash_boost_lbl.add_theme_color_override("font_color", Color(0.95, 0.68, 0.24))
	metrics_hb.add_child(_dash_boost_lbl)

	var chips_hb := HBoxContainer.new()
	chips_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	chips_hb.add_theme_constant_override("separation", 10)
	lvb.add_child(chips_hb)

	_dash_chip_surf = _make_chip_label("DRY_ASPHALT", Color(0.50, 0.56, 0.66))
	_dash_chip_abs = _make_chip_label("ABS", Color(0.95, 0.62, 0.16))
	_dash_chip_tcs = _make_chip_label("TCS", Color(0.24, 0.80, 0.56))
	_dash_chip_esc = _make_chip_label("ESC", Color(0.32, 0.72, 0.98))
	chips_hb.add_child(_dash_chip_surf)
	chips_hb.add_child(_dash_chip_abs)
	chips_hb.add_child(_dash_chip_tcs)
	chips_hb.add_child(_dash_chip_esc)

	# --- Right Card: Clean Spotify Now Playing ---
	var right_card := _make_card(22)
	right_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(right_card)

	var rvb := VBoxContainer.new()
	rvb.alignment = BoxContainer.ALIGNMENT_CENTER
	rvb.add_theme_constant_override("separation", 16)
	right_card.add_child(rvb)

	var art_center := CenterContainer.new()
	rvb.add_child(art_center)

	var art_frame := PanelContainer.new()
	var af_sb := StyleBoxFlat.new()
	af_sb.bg_color = Color(0.05, 0.055, 0.07, 1.0)
	af_sb.set_corner_radius_all(18)
	af_sb.content_margin_left = 4
	af_sb.content_margin_right = 4
	af_sb.content_margin_top = 4
	af_sb.content_margin_bottom = 4
	af_sb.shadow_color = Color(0, 0, 0, 0.45)
	af_sb.shadow_size = 16
	art_frame.add_theme_stylebox_override("panel", af_sb)
	art_center.add_child(art_frame)

	_home_np_art = TextureRect.new()
	_home_np_art.texture = _fallback_art
	_home_np_art.custom_minimum_size = Vector2(270, 270)
	_home_np_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_home_np_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art_frame.add_child(_home_np_art)

	_home_np_title = Label.new()
	_home_np_title.text = "Medya Çalmıyor"
	_home_np_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_home_np_title.clip_text = true
	_home_np_title.add_theme_font_size_override("font_size", 26)
	rvb.add_child(_home_np_title)

	_home_np_artist = Label.new()
	_home_np_artist.text = "Spotify / YouTube Music"
	_home_np_artist.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_home_np_artist.clip_text = true
	_home_np_artist.add_theme_font_size_override("font_size", 18)
	_home_np_artist.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76))
	rvb.add_child(_home_np_artist)

	_home_np_prog = _make_styled_bar(Color(0.56, 0.34, 0.96), 8)
	rvb.add_child(_home_np_prog)

	var ctrl_hb := HBoxContainer.new()
	ctrl_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	ctrl_hb.add_theme_constant_override("separation", 20)
	rvb.add_child(ctrl_hb)

	var prev_b := Button.new()
	prev_b.text = "<<"
	prev_b.custom_minimum_size = Vector2(80, 56)
	_style_pill_button(prev_b, Color(0.16, 0.18, 0.24))
	_attach_hover_anim(prev_b)
	prev_b.pressed.connect(func(): prev_requested.emit())
	ctrl_hb.add_child(prev_b)

	_home_play_btn = Button.new()
	_home_play_btn.text = ">"
	_home_play_btn.custom_minimum_size = Vector2(96, 56)
	_style_pill_button(_home_play_btn, Color(0.46, 0.28, 0.88))
	_attach_hover_anim(_home_play_btn)
	_home_play_btn.pressed.connect(func(): play_pause_requested.emit())
	ctrl_hb.add_child(_home_play_btn)

	var next_b := Button.new()
	next_b.text = ">>"
	next_b.custom_minimum_size = Vector2(80, 56)
	_style_pill_button(next_b, Color(0.16, 0.18, 0.24))
	_attach_hover_anim(next_b)
	next_b.pressed.connect(func(): next_requested.emit())
	ctrl_hb.add_child(next_b)

	return hb


func _build_music_app(parent: Control) -> Control:
	_music_card = _make_card(24)
	_music_card.set_anchors_preset(Control.PRESET_FULL_RECT)
	_music_card.clip_contents = true
	parent.add_child(_music_card)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 18)
	margin.add_theme_constant_override("margin_bottom", 18)
	_music_card.add_child(margin)

	var hb := HBoxContainer.new()
	hb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hb.add_theme_constant_override("separation", 48)
	margin.add_child(hb)

	# Left: Framed Album Art with drop shadow
	var art_wrap := CenterContainer.new()
	art_wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hb.add_child(art_wrap)

	var art_frame := PanelContainer.new()
	var af_sb := StyleBoxFlat.new()
	af_sb.bg_color = Color(0.04, 0.045, 0.06, 1.0)
	af_sb.set_corner_radius_all(22)
	af_sb.content_margin_left = 6
	af_sb.content_margin_right = 6
	af_sb.content_margin_top = 6
	af_sb.content_margin_bottom = 6
	af_sb.shadow_color = Color(0.0, 0.0, 0.0, 0.58)
	af_sb.shadow_size = 24
	art_frame.add_theme_stylebox_override("panel", af_sb)
	art_wrap.add_child(art_frame)

	_music_art = TextureRect.new()
	_music_art.texture = _fallback_art
	_music_art.custom_minimum_size = Vector2(360, 360)
	_music_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_music_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art_frame.add_child(_music_art)

	# Right: Track Info + Interactive Seek Slider + Transport Controls
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 14)
	hb.add_child(vb)

	var app_row := HBoxContainer.new()
	vb.add_child(app_row)

	_music_app = _make_chip_label("SPOTIFY", _music_accent)
	app_row.add_child(_music_app)

	_music_title = Label.new()
	_music_title.text = "Medya Çalmıyor"
	_music_title.clip_text = true
	_music_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_music_title.add_theme_font_size_override("font_size", 42)
	_music_title.add_theme_color_override("font_color", Color(0.98, 0.99, 1.0))
	vb.add_child(_music_title)

	_music_artist = Label.new()
	_music_artist.text = "Spotify veya YouTube Music aç"
	_music_artist.clip_text = true
	_music_artist.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_music_artist.add_theme_font_size_override("font_size", 26)
	_music_artist.add_theme_color_override("font_color", Color(0.80, 0.84, 0.90))
	vb.add_child(_music_artist)

	_music_album = Label.new()
	_music_album.text = ""
	_music_album.clip_text = true
	_music_album.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_music_album.add_theme_font_size_override("font_size", 18)
	_music_album.add_theme_color_override("font_color", Color(0.56, 0.62, 0.72))
	vb.add_child(_music_album)

	var sp_mid := Control.new()
	sp_mid.custom_minimum_size = Vector2(0, 12)
	vb.add_child(sp_mid)

	# Interactive scrubbable Seek Bar
	_music_seek = HSlider.new()
	_music_seek.min_value = 0.0
	_music_seek.max_value = 100.0
	_music_seek.step = 0.5
	_music_seek.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_music_seek.custom_minimum_size = Vector2(0, 28)
	_style_seek_slider(_music_accent)
	_music_seek.drag_started.connect(func(): _music_seeking = true)
	_music_seek.drag_ended.connect(func(value_changed: bool):
		_music_seeking = false
		if value_changed and _music_duration_s > 0.5:
			seek_requested.emit((_music_seek.value / 100.0) * _music_duration_s)
	)
	vb.add_child(_music_seek)

	var time_hb := HBoxContainer.new()
	vb.add_child(time_hb)

	_music_time_cur = Label.new()
	_music_time_cur.text = "0:00"
	_music_time_cur.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_music_time_cur.add_theme_font_size_override("font_size", 15)
	_music_time_cur.add_theme_color_override("font_color", Color(0.66, 0.72, 0.80))
	time_hb.add_child(_music_time_cur)

	_music_time_end = Label.new()
	_music_time_end.text = "--:--"
	_music_time_end.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_music_time_end.add_theme_font_size_override("font_size", 15)
	_music_time_end.add_theme_color_override("font_color", Color(0.66, 0.72, 0.80))
	time_hb.add_child(_music_time_end)

	var btns := HBoxContainer.new()
	btns.alignment = BoxContainer.ALIGNMENT_CENTER
	btns.add_theme_constant_override("separation", 26)
	vb.add_child(btns)

	var b_prev := Button.new()
	b_prev.text = "<<"
	b_prev.custom_minimum_size = Vector2(72, 72)
	b_prev.add_theme_font_size_override("font_size", 22)
	_style_round_button(b_prev, Color(0.16, 0.18, 0.24))
	_attach_hover_anim(b_prev)
	b_prev.pressed.connect(func(): prev_requested.emit())
	btns.add_child(b_prev)

	_music_play_btn = Button.new()
	_music_play_btn.text = ">"
	_music_play_btn.custom_minimum_size = Vector2(88, 88)
	_music_play_btn.add_theme_font_size_override("font_size", 28)
	_style_round_button(_music_play_btn, _music_accent)
	_attach_hover_anim(_music_play_btn)
	_music_play_btn.pressed.connect(func(): play_pause_requested.emit())
	btns.add_child(_music_play_btn)

	var b_next := Button.new()
	b_next.text = ">>"
	b_next.custom_minimum_size = Vector2(72, 72)
	b_next.add_theme_font_size_override("font_size", 22)
	_style_round_button(b_next, Color(0.16, 0.18, 0.24))
	_attach_hover_anim(b_next)
	b_next.pressed.connect(func(): next_requested.emit())
	btns.add_child(b_next)

	return _music_card


func _sample_dominant_color(img: Image) -> Color:
	var w := img.get_width()
	var h := img.get_height()
	var r_sum := 0.0
	var g_sum := 0.0
	var b_sum := 0.0
	var cnt := 0
	for y in range(0, h, maxi(h / 8, 1)):
		for x in range(0, w, maxi(w / 8, 1)):
			var c := img.get_pixel(x, y)
			var lum := c.r * 0.3 + c.g * 0.59 + c.b * 0.11
			if lum > 0.12 and lum < 0.88:
				r_sum += c.r
				g_sum += c.g
				b_sum += c.b
				cnt += 1
	if cnt == 0:
		return Color(0.56, 0.34, 0.96)
	var avg := Color(r_sum / cnt, g_sum / cnt, b_sum / cnt)
	avg.s = clampf(avg.s * 1.25, 0.38, 0.78)
	avg.v = clampf(avg.v, 0.52, 0.82)
	return avg


func _apply_dynamic_music_accent(col: Color) -> void:
	_music_accent = col
	if _music_card:
		var sb := _music_card.get_theme_stylebox("panel") as StyleBoxFlat
		if sb:
			sb.bg_color = Color(col.r * 0.18 + 0.05, col.g * 0.18 + 0.055, col.b * 0.18 + 0.075, 0.97)
			sb.border_color = Color(col.r, col.g, col.b, 0.38)
	if _music_app:
		_set_chip_active(_music_app, true, col)
	if _music_play_btn:
		_style_round_button(_music_play_btn, col)
	if _music_seek:
		_style_seek_slider(col)


func _style_seek_slider(col: Color) -> void:
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1.0, 1.0, 1.0, 0.16)
	track.set_corner_radius_all(4)
	track.content_margin_top = 4
	track.content_margin_bottom = 4
	var fill := StyleBoxFlat.new()
	fill.bg_color = col.lightened(0.12)
	fill.set_corner_radius_all(4)
	_music_seek.add_theme_stylebox_override("slider", track)
	_music_seek.add_theme_stylebox_override("grabber_area", fill)
	_music_seek.add_theme_stylebox_override("grabber_area_highlight", fill)


func _style_round_button(btn: Button, bg_col: Color) -> void:
	var r := int(btn.custom_minimum_size.y * 0.5)
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_col
	sb.set_corner_radius_all(r)
	var hov := sb.duplicate() as StyleBoxFlat
	hov.bg_color = bg_col.lightened(0.16)
	var prs := sb.duplicate() as StyleBoxFlat
	prs.bg_color = bg_col.darkened(0.14)
	btn.add_theme_stylebox_override("normal", sb)
	btn.add_theme_stylebox_override("hover", hov)
	btn.add_theme_stylebox_override("pressed", prs)
	btn.add_theme_color_override("font_color", Color(0.98, 0.99, 1.0))


func _build_video_app(parent: Control) -> Control:
	var vb := VBoxContainer.new()
	vb.set_anchors_preset(Control.PRESET_FULL_RECT)
	vb.add_theme_constant_override("separation", 12)
	parent.add_child(vb)

	var top_bar := HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 10)
	vb.add_child(top_bar)

	var ref_btn := Button.new()
	ref_btn.text = "Yenile"
	ref_btn.custom_minimum_size = Vector2(96, 44)
	ref_btn.add_theme_font_size_override("font_size", 15)
	_style_pill_button(ref_btn, Color(0.16, 0.18, 0.24))
	_attach_hover_anim(ref_btn)
	ref_btn.pressed.connect(func(): refresh_windows_requested.emit())
	top_bar.add_child(ref_btn)

	_win_dropdown = OptionButton.new()
	_win_dropdown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_win_dropdown.custom_minimum_size = Vector2(0, 44)
	_win_dropdown.add_theme_font_size_override("font_size", 15)
	_win_dropdown.clip_text = true
	top_bar.add_child(_win_dropdown)

	_win_toggle_btn = Button.new()
	_win_toggle_btn.text = "Başlat"
	_win_toggle_btn.custom_minimum_size = Vector2(120, 44)
	_win_toggle_btn.add_theme_font_size_override("font_size", 15)
	_style_pill_button(_win_toggle_btn, Color(0.16, 0.64, 0.38))
	_attach_hover_anim(_win_toggle_btn)
	_win_toggle_btn.pressed.connect(_on_video_toggle_pressed)
	top_bar.add_child(_win_toggle_btn)

	var vid_card := _make_card(18)
	vid_card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(vid_card)

	var vid_stack := Control.new()
	vid_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vid_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vid_card.add_child(vid_stack)

	_video_rect = TextureRect.new()
	_video_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_video_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_video_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	vid_stack.add_child(_video_rect)

	_win_status_label = Label.new()
	_win_status_label.text = "Pencere seçip Başlat'a tıkla (1280x720 · 30 FPS)"
	_win_status_label.add_theme_font_size_override("font_size", 14)
	_win_status_label.add_theme_color_override("font_color", Color(0.60, 0.66, 0.74))
	vb.add_child(_win_status_label)

	return vb


func _build_tuning_app(parent: Control) -> Control:
	var outer := VBoxContainer.new()
	outer.set_anchors_preset(Control.PRESET_FULL_RECT)
	outer.add_theme_constant_override("separation", 18)
	parent.add_child(outer)

	# Header bar with car name + Factory Reset button
	var hdr_hb := HBoxContainer.new()
	hdr_hb.add_theme_constant_override("separation", 16)
	outer.add_child(hdr_hb)

	_tune_car_lbl = Label.new()
	_tune_car_lbl.text = "Canlı Tuning"
	_tune_car_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tune_car_lbl.add_theme_font_size_override("font_size", 28)
	hdr_hb.add_child(_tune_car_lbl)

	_tune_reset_btn = Button.new()
	_tune_reset_btn.text = "Varsayılana Sıfırla"
	_tune_reset_btn.custom_minimum_size = Vector2(200, 46)
	_tune_reset_btn.add_theme_font_size_override("font_size", 15)
	_style_pill_button(_tune_reset_btn, Color(0.24, 0.20, 0.18))
	_attach_hover_anim(_tune_reset_btn)
	_tune_reset_btn.pressed.connect(func(): tuning_reset_requested.emit())
	hdr_hb.add_child(_tune_reset_btn)

	_tune_unsupported_lbl = Label.new()
	_tune_unsupported_lbl.text = "Bu araçta elektronik / turbo / DCCD tuning donanımı bulunmuyor."
	_tune_unsupported_lbl.visible = false
	_tune_unsupported_lbl.add_theme_font_size_override("font_size", 20)
	_tune_unsupported_lbl.add_theme_color_override("font_color", Color(0.72, 0.62, 0.44))
	outer.add_child(_tune_unsupported_lbl)

	# 3-Column Automotive Setup Grid
	_tune_grid = HBoxContainer.new()
	_tune_grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tune_grid.add_theme_constant_override("separation", 18)
	outer.add_child(_tune_grid)

	# Column 1: Electronic Assists
	var left_card := _make_card(20)
	left_card.custom_minimum_size = Vector2(305, 0)
	_tune_grid.add_child(left_card)

	var lvb := VBoxContainer.new()
	lvb.add_theme_constant_override("separation", 16)
	left_card.add_child(lvb)

	var l_hdr := Label.new()
	l_hdr.text = "SÜRÜŞ ASİSTANLARI"
	l_hdr.add_theme_font_size_override("font_size", 14)
	l_hdr.add_theme_color_override("font_color", Color(0.95, 0.56, 0.20))
	lvb.add_child(l_hdr)

	_tune_abs_btn = _make_toggle_btn("ABS  ·  Kilitlenmez Fren", func(): _emit_toggle("abs_enabled", _tune_abs_btn, "ABS  ·  Kilitlenmez Fren"))
	_tune_tcs_btn = _make_toggle_btn("TCS  ·  Çekiş Kontrolü", func(): _emit_toggle("tcs_enabled", _tune_tcs_btn, "TCS  ·  Çekiş Kontrolü"))
	_tune_esc_btn = _make_toggle_btn("ESC  ·  Denge Kontrolü", func(): _emit_toggle("esc_enabled", _tune_esc_btn, "ESC  ·  Denge Kontrolü"))
	lvb.add_child(_tune_abs_btn)
	lvb.add_child(_tune_tcs_btn)
	lvb.add_child(_tune_esc_btn)

	var l_sp := Control.new()
	l_sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lvb.add_child(l_sp)

	var note := Label.new()
	note.text = "Değişiklikler anlık olarak araç fiziğine ve ses motoruna uygulanır."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD
	note.add_theme_font_size_override("font_size", 13)
	note.add_theme_color_override("font_color", Color(0.55, 0.60, 0.68))
	lvb.add_child(note)

	# Column 2: Drivetrain / Engine / Brake Sliders
	var right_card := _make_card(20)
	right_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tune_grid.add_child(right_card)

	var rvb := VBoxContainer.new()
	rvb.alignment = BoxContainer.ALIGNMENT_CENTER
	rvb.add_theme_constant_override("separation", 24)
	right_card.add_child(rvb)

	var r_hdr := Label.new()
	r_hdr.text = "ŞASE, DİFERANSİYEL & MOTOR"
	r_hdr.add_theme_font_size_override("font_size", 14)
	r_hdr.add_theme_color_override("font_color", Color(0.95, 0.56, 0.20))
	rvb.add_child(r_hdr)

	var dccd_pack := _make_slider_row("DCCD Merkez Kilit", 0.0, 100.0, 5.0, 35.0, "35%", Color(0.95, 0.54, 0.16))
	_tune_dccd_row = dccd_pack[0]
	_tune_dccd_slider = dccd_pack[1]
	_tune_dccd_val = dccd_pack[2]
	_tune_dccd_slider.value_changed.connect(func(v: float):
		_tune_dccd_val.text = "%d%%" % int(round(v))
		if not _tune_syncing:
			tuning_changed.emit("dccd_lock", v / 100.0)
	)
	rvb.add_child(_tune_dccd_row)

	var boost_pack := _make_slider_row("Maksimum Turbo Boost", 0.6, 1.6, 0.05, 1.2, "1.20 bar", Color(0.95, 0.54, 0.16))
	_tune_boost_row = boost_pack[0]
	_tune_boost_slider = boost_pack[1]
	_tune_boost_val = boost_pack[2]
	_tune_boost_slider.value_changed.connect(func(v: float):
		_tune_boost_val.text = "%.2f bar" % v
		if not _tune_syncing:
			tuning_changed.emit("max_boost_bar", v)
	)
	rvb.add_child(_tune_boost_row)

	var bias_pack := _make_slider_row("Fren Dengesi (Ön)", 55.0, 75.0, 1.0, 65.0, "65% Ön", Color(0.95, 0.54, 0.16))
	_tune_bias_slider = bias_pack[1]
	_tune_bias_val = bias_pack[2]
	_tune_bias_slider.value_changed.connect(func(v: float):
		_tune_bias_val.text = "%d%% Ön" % int(round(v))
		if not _tune_syncing:
			tuning_changed.emit("brake_bias", v / 100.0)
	)
	rvb.add_child(bias_pack[0])

	# Tire Compound selector (Street / Semi-Slick / Slick / Drift)
	var tc_vb := VBoxContainer.new()
	tc_vb.add_theme_constant_override("separation", 6)
	var tc_lbl := Label.new()
	tc_lbl.text = "Lastik Hamuru"
	tc_lbl.add_theme_font_size_override("font_size", 15)
	tc_lbl.add_theme_color_override("font_color", Color(0.84, 0.88, 0.94))
	tc_vb.add_child(tc_lbl)
	var tc_hb := HBoxContainer.new()
	tc_hb.add_theme_constant_override("separation", 6)
	_tune_tire_btns.clear()
	var tc_names: Array[String] = ["Street", "Semi-Slick", "Slick", "Drift"]
	for ti in range(tc_names.size()):
		var tb := Button.new()
		tb.text = tc_names[ti]
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tb.custom_minimum_size = Vector2(0, 38)
		tb.add_theme_font_size_override("font_size", 13)
		var captured_i := ti
		tb.pressed.connect(func():
			_update_tire_compound_btns(captured_i)
			if not _tune_syncing:
				tuning_changed.emit("tire_compound", float(captured_i))
		)
		tc_hb.add_child(tb)
		_tune_tire_btns.append(tb)
	_update_tire_compound_btns(0)
	tc_vb.add_child(tc_hb)
	rvb.add_child(tc_vb)

	# Column 3: Exhaust & Sound (Firing Order)
	var aud_card := _make_card(20)
	aud_card.custom_minimum_size = Vector2(360, 0)
	_tune_grid.add_child(aud_card)

	var avb := VBoxContainer.new()
	avb.add_theme_constant_override("separation", 14)
	aud_card.add_child(avb)

	var aud_hdr := Label.new()
	aud_hdr.text = "EGZOZ & SES (FIRING ORDER)"
	aud_hdr.add_theme_font_size_override("font_size", 14)
	aud_hdr.add_theme_color_override("font_color", Color(0.95, 0.56, 0.20))
	avb.add_child(aud_hdr)

	var dp_vb := VBoxContainer.new()
	dp_vb.add_theme_constant_override("separation", 5)
	var dp_lbl := Label.new()
	dp_lbl.text = "Downpipe"
	dp_lbl.add_theme_font_size_override("font_size", 13)
	dp_lbl.add_theme_color_override("font_color", Color(0.84, 0.88, 0.94))
	dp_vb.add_child(dp_lbl)
	var dp_hb := HBoxContainer.new()
	dp_hb.add_theme_constant_override("separation", 6)
	_tune_dp_btns.clear()
	var dp_names: Array[String] = ["Stock", "Hi-Flow", "Catless"]
	for di in range(dp_names.size()):
		var db := Button.new()
		db.text = dp_names[di]
		db.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		db.custom_minimum_size = Vector2(0, 34)
		db.add_theme_font_size_override("font_size", 12)
		var c_di := di
		db.pressed.connect(func():
			_update_chip_group(_tune_dp_btns, c_di)
			if not _tune_syncing:
				tuning_changed.emit("audio_downpipe", float(c_di))
		)
		dp_hb.add_child(db)
		_tune_dp_btns.append(db)
	dp_vb.add_child(dp_hb)
	avb.add_child(dp_vb)

	_tune_bov_row = VBoxContainer.new()
	_tune_bov_row.add_theme_constant_override("separation", 5)
	var bov_lbl := Label.new()
	bov_lbl.text = "Blow-Off Valve (BOV)"
	bov_lbl.add_theme_font_size_override("font_size", 13)
	bov_lbl.add_theme_color_override("font_color", Color(0.84, 0.88, 0.94))
	_tune_bov_row.add_child(bov_lbl)
	var bov_hb := HBoxContainer.new()
	bov_hb.add_theme_constant_override("separation", 5)
	_tune_bov_btns.clear()
	var bov_names: Array[String] = ["Yok", "BOV", "Flutter", "Dual"]
	for bi in range(bov_names.size()):
		var bb := Button.new()
		bb.text = bov_names[bi]
		bb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bb.custom_minimum_size = Vector2(0, 34)
		bb.add_theme_font_size_override("font_size", 12)
		var c_bi := bi
		bb.pressed.connect(func():
			_update_chip_group(_tune_bov_btns, c_bi)
			if not _tune_syncing:
				tuning_changed.emit("audio_bov_mode", float(c_bi))
		)
		bov_hb.add_child(bb)
		_tune_bov_btns.append(bb)
	_tune_bov_row.add_child(bov_hb)
	avb.add_child(_tune_bov_row)

	var gb_vb := VBoxContainer.new()
	gb_vb.add_theme_constant_override("separation", 5)
	var gb_lbl := Label.new()
	gb_lbl.text = "Şanzıman Sesi"
	gb_lbl.add_theme_font_size_override("font_size", 13)
	gb_lbl.add_theme_color_override("font_color", Color(0.84, 0.88, 0.94))
	gb_vb.add_child(gb_lbl)
	var gb_hb := HBoxContainer.new()
	gb_hb.add_theme_constant_override("separation", 6)
	_tune_gb_btns.clear()
	var gb_names: Array[String] = ["Helical", "Sport", "Dogbox"]
	for gi in range(gb_names.size()):
		var gb := Button.new()
		gb.text = gb_names[gi]
		gb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		gb.custom_minimum_size = Vector2(0, 34)
		gb.add_theme_font_size_override("font_size", 12)
		var c_gi := gi
		gb.pressed.connect(func():
			_update_chip_group(_tune_gb_btns, c_gi)
			if not _tune_syncing:
				tuning_changed.emit("audio_gearbox_mode", float(c_gi))
		)
		gb_hb.add_child(gb)
		_tune_gb_btns.append(gb)
	gb_vb.add_child(gb_hb)
	avb.add_child(gb_vb)

	var a_sp := Control.new()
	a_sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	avb.add_child(a_sp)

	var wh_pack := _make_slider_row("Şanzıman Whine", 0.0, 100.0, 5.0, 10.0, "10%", Color(0.95, 0.54, 0.16))
	_tune_whine_slider = wh_pack[1]
	_tune_whine_val = wh_pack[2]
	_tune_whine_slider.value_changed.connect(func(v: float):
		_tune_whine_val.text = "%d%%" % int(round(v))
		if not _tune_syncing:
			tuning_changed.emit("audio_gearbox_whine", v / 100.0)
	)
	avb.add_child(wh_pack[0])

	var vol_pack := _make_slider_row("Motor Sesi", 0.0, 150.0, 5.0, 95.0, "95%", Color(0.95, 0.54, 0.16))
	_tune_vol_slider = vol_pack[1]
	_tune_vol_val = vol_pack[2]
	_tune_vol_slider.value_changed.connect(func(v: float):
		_tune_vol_val.text = "%d%%" % int(round(v))
		if not _tune_syncing:
			tuning_changed.emit("audio_volume", v / 100.0)
	)
	avb.add_child(vol_pack[0])

	return outer


func _build_telemetry_app(parent: Control) -> Control:
	var outer := VBoxContainer.new()
	outer.set_anchors_preset(Control.PRESET_FULL_RECT)
	outer.add_theme_constant_override("separation", 16)
	parent.add_child(outer)

	var hdr_hb := HBoxContainer.new()
	outer.add_child(hdr_hb)

	_veh_title = Label.new()
	_veh_title.text = "Araç Telemetrisi"
	_veh_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_veh_title.add_theme_font_size_override("font_size", 26)
	hdr_hb.add_child(_veh_title)

	_veh_specs = Label.new()
	_veh_specs.text = "---"
	_veh_specs.add_theme_font_size_override("font_size", 16)
	_veh_specs.add_theme_color_override("font_color", Color(0.62, 0.70, 0.80))
	hdr_hb.add_child(_veh_specs)

	var grid := HBoxContainer.new()
	grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("separation", 22)
	outer.add_child(grid)

	# Left card: Live G-Force Friction Circle
	var g_card := _make_card(22)
	g_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(g_card)

	var g_vb := VBoxContainer.new()
	g_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	g_vb.add_theme_constant_override("separation", 12)
	g_card.add_child(g_vb)

	var g_title := Label.new()
	g_title.text = "G-FORCE RADAR"
	g_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	g_title.add_theme_font_size_override("font_size", 14)
	g_title.add_theme_color_override("font_color", Color(0.22, 0.84, 0.78))
	g_vb.add_child(g_title)

	var radar_center := CenterContainer.new()
	_g_radar = GForceRadar.new()
	radar_center.add_child(_g_radar)
	g_vb.add_child(radar_center)

	var g_vals_hb := HBoxContainer.new()
	g_vals_hb.alignment = BoxContainer.ALIGNMENT_CENTER
	g_vals_hb.add_theme_constant_override("separation", 28)
	g_vb.add_child(g_vals_hb)

	_veh_g_lat_lbl = Label.new()
	_veh_g_lat_lbl.text = "YANAL: +0.00 G"
	_veh_g_lat_lbl.add_theme_font_size_override("font_size", 17)
	_veh_g_lat_lbl.add_theme_color_override("font_color", Color(0.26, 0.90, 0.84))
	g_vals_hb.add_child(_veh_g_lat_lbl)

	_veh_g_lng_lbl = Label.new()
	_veh_g_lng_lbl.text = "BOYLAM: +0.00 G"
	_veh_g_lng_lbl.add_theme_font_size_override("font_size", 17)
	_veh_g_lng_lbl.add_theme_color_override("font_color", Color(0.26, 0.90, 0.84))
	g_vals_hb.add_child(_veh_g_lng_lbl)

	_veh_g_peak_lbl = Label.new()
	_veh_g_peak_lbl.text = "PİK: 0.00 G"
	_veh_g_peak_lbl.add_theme_font_size_override("font_size", 17)
	_veh_g_peak_lbl.add_theme_color_override("font_color", Color(0.96, 0.72, 0.24))
	g_vals_hb.add_child(_veh_g_peak_lbl)

	# Right card: 4-Wheel Visual Tire Temps + Boost Bar
	var t_card := _make_card(22)
	t_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(t_card)

	var t_vb := VBoxContainer.new()
	t_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	t_vb.add_theme_constant_override("separation", 22)
	t_card.add_child(t_vb)

	var t_title := Label.new()
	t_title.text = "LASTİK SICAKLIKLARI"
	t_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t_title.add_theme_font_size_override("font_size", 14)
	t_title.add_theme_color_override("font_color", Color(0.95, 0.76, 0.32))
	t_vb.add_child(t_title)

	var map_center := CenterContainer.new()
	_tire_map = TireHeatmap.new()
	map_center.add_child(_tire_map)
	t_vb.add_child(map_center)

	var boost_vb := VBoxContainer.new()
	boost_vb.add_theme_constant_override("separation", 8)
	t_vb.add_child(boost_vb)

	_veh_boost_label = Label.new()
	_veh_boost_label.text = "Turbo Boost: +0.00 bar"
	_veh_boost_label.add_theme_font_size_override("font_size", 17)
	_veh_boost_label.add_theme_color_override("font_color", Color(0.86, 0.90, 0.96))
	boost_vb.add_child(_veh_boost_label)

	_veh_boost_bar = _make_styled_bar(Color(0.20, 0.84, 0.76), 18)
	boost_vb.add_child(_veh_boost_bar)

	var clr_btn := Button.new()
	clr_btn.text = "Pik G Değerini Sıfırla"
	clr_btn.custom_minimum_size = Vector2(220, 42)
	clr_btn.add_theme_font_size_override("font_size", 14)
	_style_pill_button(clr_btn, Color(0.16, 0.19, 0.25))
	_attach_hover_anim(clr_btn)
	clr_btn.pressed.connect(func():
		if _g_radar:
			_g_radar.reset_peak()
			_peak_g = 0.0
			_veh_g_peak_lbl.text = "PİK: 0.00 G"
	)
	t_vb.add_child(clr_btn)

	return outer


func _build_settings_app(parent: Control) -> Control:
	var card := _make_card(22)
	card.set_anchors_preset(Control.PRESET_FULL_RECT)
	parent.add_child(card)

	var stack := Control.new()
	stack.set_anchors_preset(Control.PRESET_FULL_RECT)
	card.add_child(stack)

	# --- Main Settings Page ---
	var vb := VBoxContainer.new()
	vb.set_anchors_preset(Control.PRESET_FULL_RECT)
	vb.add_theme_constant_override("separation", 18)
	stack.add_child(vb)
	_set_main_box = vb

	var hdr := Label.new()
	hdr.text = "Tablet Ayarları"
	hdr.add_theme_font_size_override("font_size", 28)
	vb.add_child(hdr)

	var b_pack := _make_slider_row("Ekran Parlaklığı", 40.0, 100.0, 5.0, 100.0, "100%", Color(0.42, 0.56, 0.88))
	_set_bright_slider = b_pack[1]
	_set_bright_val = b_pack[2]
	_set_bright_slider.value_changed.connect(func(v: float):
		_set_bright_val.text = "%d%%" % int(round(v))
		var dim := (100.0 - v) / 100.0
		if _night_dim_rect:
			_night_dim_rect.color.a = dim * 0.78
	)
	vb.add_child(b_pack[0])

	# Steering Sensitivity Slider + Graph button row
	var sens_hbox := HBoxContainer.new()
	sens_hbox.add_theme_constant_override("separation", 16)
	vb.add_child(sens_hbox)

	var s_pack := _make_slider_row("Direksiyon Hassasiyeti", 40.0, 160.0, 5.0, 100.0, "100%", Color(0.95, 0.52, 0.15))
	var s_row: Control = s_pack[0]
	s_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_set_sens_slider = s_pack[1]
	_set_sens_val = s_pack[2]
	_set_sens_slider.value_changed.connect(func(v: float):
		_set_sens_val.text = "%d%%" % int(round(v))
		if not _tune_syncing:
			tuning_changed.emit("steer_sensitivity", v / 100.0)
	)
	sens_hbox.add_child(s_row)

	var graph_btn := Button.new()
	graph_btn.text = "Hız Eğrisi (Grafik)"
	graph_btn.custom_minimum_size = Vector2(210, 54)
	graph_btn.add_theme_font_size_override("font_size", 16)
	_style_pill_button(graph_btn, Color(0.86, 0.44, 0.12))
	_attach_hover_anim(graph_btn)
	graph_btn.pressed.connect(func():
		_set_main_box.visible = false
		_set_curve_box.visible = true
		_refresh_steer_curve_ui()
	)
	sens_hbox.add_child(graph_btn)

	_set_speed_steer_btn = _make_toggle_btn("Hıza Duyarlı Direksiyon", func():
		_emit_toggle("speed_steer_enabled", _set_speed_steer_btn, "Hıza Duyarlı Direksiyon")
	)
	_set_speed_steer_btn.custom_minimum_size = Vector2(380, 50)
	vb.add_child(_set_speed_steer_btn)

	# --- Sürüş Hissi Modu & Algısal Ayarlar (FeelMode / Dinamik Kamera / Hız Vignette) ---
	var feel_row := HBoxContainer.new()
	feel_row.add_theme_constant_override("separation", 10)
	vb.add_child(feel_row)

	var feel_lbl := Label.new()
	feel_lbl.text = "Sürüş Hissi:"
	feel_lbl.add_theme_font_size_override("font_size", 16)
	feel_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	feel_row.add_child(feel_lbl)

	_set_feel_btns.clear()
	var feel_names := ["SIM (1:1)", "PRO_FEEL", "DRIFT_FUN"]
	for fi in range(3):
		var fb := Button.new()
		fb.text = feel_names[fi]
		fb.custom_minimum_size = Vector2(138, 44)
		fb.add_theme_font_size_override("font_size", 15)
		_attach_hover_anim(fb)
		var f_idx := fi
		fb.pressed.connect(func():
			_update_feel_mode_btns(f_idx)
			tuning_changed.emit("feel_mode", float(f_idx))
		)
		feel_row.add_child(fb)
		_set_feel_btns.append(fb)
	_update_feel_mode_btns(1)

	var fx_row := HBoxContainer.new()
	fx_row.add_theme_constant_override("separation", 12)
	vb.add_child(fx_row)

	_set_dyn_cam_btn = _make_toggle_btn("Dinamik Kamera", func():
		_emit_toggle("dynamic_camera_enabled", _set_dyn_cam_btn, "Dinamik Kamera")
	)
	_set_dyn_cam_btn.custom_minimum_size = Vector2(250, 44)
	fx_row.add_child(_set_dyn_cam_btn)

	_set_vignette_btn = _make_toggle_btn("Hız Vignette", func():
		_emit_toggle("speed_vignette_enabled", _set_vignette_btn, "Hız Vignette")
	)
	_set_vignette_btn.custom_minimum_size = Vector2(240, 44)
	fx_row.add_child(_set_vignette_btn)

	var res_lbl := Label.new()
	res_lbl.text = "Çözünürlük:  1280×720 HD  ·  Video Yakalama:  30 FPS"
	res_lbl.add_theme_font_size_override("font_size", 16)
	res_lbl.add_theme_color_override("font_color", Color(0.72, 0.78, 0.86))
	vb.add_child(res_lbl)

	_set_bridge_lbl = Label.new()
	_set_bridge_lbl.text = "SMTC & Pencere Yakalama Köprüsü:  Kontrol ediliyor..."
	_set_bridge_lbl.add_theme_font_size_override("font_size", 16)
	vb.add_child(_set_bridge_lbl)

	var close_btn := Button.new()
	close_btn.text = "Floating Pencereyi Kapat (F7 / ESC)"
	close_btn.custom_minimum_size = Vector2(300, 48)
	close_btn.add_theme_font_size_override("font_size", 15)
	_style_pill_button(close_btn, Color(0.22, 0.25, 0.32))
	_attach_hover_anim(close_btn)
	close_btn.pressed.connect(func(): close_floating_requested.emit())
	vb.add_child(close_btn)

	# --- Speed-Sensitivity Curve Graph Subpage ---
	var cb := VBoxContainer.new()
	cb.set_anchors_preset(Control.PRESET_FULL_RECT)
	cb.add_theme_constant_override("separation", 14)
	cb.visible = false
	stack.add_child(cb)
	_set_curve_box = cb

	var chdr_row := HBoxContainer.new()
	chdr_row.add_theme_constant_override("separation", 12)
	cb.add_child(chdr_row)

	var chdr := Label.new()
	chdr.text = "Hıza Göre Direksiyon Hassasiyeti Eğrisi"
	chdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chdr.add_theme_font_size_override("font_size", 24)
	chdr_row.add_child(chdr)

	var creset_btn := Button.new()
	creset_btn.text = "Sıfırla"
	creset_btn.custom_minimum_size = Vector2(110, 40)
	_style_pill_button(creset_btn, Color(0.32, 0.22, 0.24))
	_attach_hover_anim(creset_btn)
	creset_btn.pressed.connect(func():
		_set_curve_ys = [1.0, 0.90, 0.72, 0.54, 0.40]
		_refresh_steer_curve_ui()
		tuning_changed.emit("curve_reset", 1.0)
	)
	chdr_row.add_child(creset_btn)

	var cback_btn := Button.new()
	cback_btn.text = "Geri"
	cback_btn.custom_minimum_size = Vector2(100, 40)
	_style_pill_button(cback_btn, Color(0.22, 0.26, 0.34))
	_attach_hover_anim(cback_btn)
	cback_btn.pressed.connect(func():
		_set_curve_box.visible = false
		_set_main_box.visible = true
	)
	chdr_row.add_child(cback_btn)

	_set_curve_graph = SteerCurveGraph.new()
	_set_curve_graph.point_changed.connect(func(idx: int, new_val: float):
		_set_curve_ys[idx] = new_val
		_refresh_steer_curve_ui()
		tuning_changed.emit("curve_pt_%d" % idx, new_val)
	)
	cb.add_child(_set_curve_graph)

	# 5 numeric speed point columns (0, 50, 100, 150, 200 km/h)
	var pts_row := HBoxContainer.new()
	pts_row.add_theme_constant_override("separation", 10)
	cb.add_child(pts_row)
	_set_curve_val_lbls.clear()
	var speeds: Array[int] = [0, 50, 100, 150, 200]
	for i: int in range(5):
		var col_vb := VBoxContainer.new()
		col_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col_vb.add_theme_constant_override("separation", 4)
		pts_row.add_child(col_vb)

		var spd_l := Label.new()
		spd_l.text = "%d km/h" % speeds[i]
		spd_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		spd_l.add_theme_font_size_override("font_size", 14)
		spd_l.add_theme_color_override("font_color", Color(0.70, 0.76, 0.86))
		col_vb.add_child(spd_l)

		var ctrl_hb := HBoxContainer.new()
		ctrl_hb.alignment = BoxContainer.ALIGNMENT_CENTER
		ctrl_hb.add_theme_constant_override("separation", 6)
		col_vb.add_child(ctrl_hb)

		var idx_copy: int = i
		var minus_b := Button.new()
		minus_b.text = "-"
		minus_b.custom_minimum_size = Vector2(36, 36)
		_style_pill_button(minus_b, Color(0.20, 0.24, 0.30))
		minus_b.pressed.connect(func():
			_set_curve_ys[idx_copy] = clampf(snappedf(_set_curve_ys[idx_copy] - 0.05, 0.01), 0.15, 1.0)
			_refresh_steer_curve_ui()
			tuning_changed.emit("curve_pt_%d" % idx_copy, _set_curve_ys[idx_copy])
		)
		ctrl_hb.add_child(minus_b)

		var val_l := Label.new()
		val_l.text = "%d%%" % int(round(_set_curve_ys[i] * 100.0))
		val_l.custom_minimum_size = Vector2(54, 0)
		val_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		val_l.add_theme_font_size_override("font_size", 16)
		val_l.add_theme_color_override("font_color", Color(0.98, 0.62, 0.24))
		ctrl_hb.add_child(val_l)
		_set_curve_val_lbls.append(val_l)

		var plus_b := Button.new()
		plus_b.text = "+"
		plus_b.custom_minimum_size = Vector2(36, 36)
		_style_pill_button(plus_b, Color(0.20, 0.24, 0.30))
		plus_b.pressed.connect(func():
			_set_curve_ys[idx_copy] = clampf(snappedf(_set_curve_ys[idx_copy] + 0.05, 0.01), 0.15, 1.0)
			_refresh_steer_curve_ui()
			tuning_changed.emit("curve_pt_%d" % idx_copy, _set_curve_ys[idx_copy])
		)
		ctrl_hb.add_child(plus_b)

	var hint_l := Label.new()
	hint_l.text = "Grafikteki noktaları sürükleyebilir veya +/- ile tam değer girebilirsin (değişiklikler otomatik kaydedilir)."
	hint_l.add_theme_font_size_override("font_size", 13)
	hint_l.add_theme_color_override("font_color", Color(0.58, 0.64, 0.74))
	cb.add_child(hint_l)

	return card


func _refresh_steer_curve_ui() -> void:
	if _set_curve_graph:
		_set_curve_graph.set_values(_set_curve_ys)
	for i: int in range(mini(_set_curve_val_lbls.size(), _set_curve_ys.size())):
		_set_curve_val_lbls[i].text = "%d%%" % int(round(_set_curve_ys[i] * 100.0))


# ==============================================================================
# HELPERS
# ==============================================================================

func _make_chip_label(txt: String, col: Color) -> Label:
	var l := Label.new()
	l.text = "  %s  " % txt
	l.add_theme_font_size_override("font_size", 13)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(col.r, col.g, col.b, 0.20)
	sb.border_color = Color(col.r, col.g, col.b, 0.55)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	l.add_theme_stylebox_override("normal", sb)
	l.add_theme_color_override("font_color", col.lightened(0.25))
	return l


func _set_chip_active(lbl: Label, active: bool, col: Color) -> void:
	if lbl == null:
		return
	var sb := lbl.get_theme_stylebox("normal") as StyleBoxFlat
	if sb:
		sb.bg_color = Color(col.r, col.g, col.b, 0.22) if active else Color(0.14, 0.16, 0.20, 0.55)
		sb.border_color = Color(col.r, col.g, col.b, 0.65) if active else Color(0.26, 0.28, 0.34, 0.45)
	lbl.add_theme_color_override("font_color", col.lightened(0.25) if active else Color(0.45, 0.48, 0.54))


func _make_slider_row(title_txt: String, min_v: float, max_v: float, step_v: float, init_v: float, val_txt: String, accent: Color) -> Array:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)

	var hdr := HBoxContainer.new()
	box.add_child(hdr)

	var t_lbl := Label.new()
	t_lbl.text = title_txt
	t_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t_lbl.add_theme_font_size_override("font_size", 19)
	t_lbl.add_theme_color_override("font_color", Color(0.88, 0.90, 0.94))
	hdr.add_child(t_lbl)

	var v_lbl := Label.new()
	v_lbl.text = val_txt
	v_lbl.add_theme_font_size_override("font_size", 20)
	v_lbl.add_theme_color_override("font_color", accent.lightened(0.12))
	hdr.add_child(v_lbl)

	var sl := HSlider.new()
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = step_v
	sl.value = init_v
	sl.custom_minimum_size = Vector2(0, 32)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.16, 0.18, 0.24, 1.0)
	track.set_corner_radius_all(6)
	track.content_margin_top = 6
	track.content_margin_bottom = 6
	var fill := StyleBoxFlat.new()
	fill.bg_color = accent
	fill.set_corner_radius_all(6)
	sl.add_theme_stylebox_override("slider", track)
	sl.add_theme_stylebox_override("grabber_area", fill)
	sl.add_theme_stylebox_override("grabber_area_highlight", fill)
	box.add_child(sl)

	return [box, sl, v_lbl]


func _make_toggle_btn(label_txt: String, on_press: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, 62)
	b.add_theme_font_size_override("font_size", 16)
	b.set_meta("is_on", true)
	_update_toggle_btn(b, label_txt, true)
	_attach_hover_anim(b)
	b.pressed.connect(on_press)
	return b


func _emit_toggle(key: String, btn: Button, label_txt: String) -> void:
	var next_on := not bool(btn.get_meta("is_on", true))
	_update_toggle_btn(btn, label_txt, next_on)
	if not _tune_syncing:
		tuning_changed.emit(key, 1.0 if next_on else 0.0)


func _update_toggle_btn(btn: Button, label_txt: String, on: bool) -> void:
	if btn == null:
		return
	btn.set_meta("is_on", on)
	btn.text = "%s   [%s]" % [label_txt, "AÇIK" if on else "KAPALI"]
	_style_pill_button(btn, Color(0.84, 0.44, 0.14) if on else Color(0.16, 0.18, 0.24))


func _open_tab(idx: int, animate: bool = true, is_exit_to_home: bool = false) -> void:
	_active_tab = clampi(idx, 0, _tabs.size() - 1)
	for i in range(_tabs.size()):
		_tabs[i].visible = (i == _active_tab)
		_tabs[i].position.y = 0.0
		_tabs[i].scale = Vector2.ONE
		_tabs[i].modulate.a = 1.0

	var names := ["", "Sürüş", "Müzik", "Video", "Tuning", "Telemetri", "Ayarlar"]
	if _status_app_label:
		_set_label(_status_app_label, names[_active_tab])
	if _home_pill:
		_home_pill.visible = (_active_tab != TAB_HOME_APPS)

	var target := _tabs[_active_tab]
	if animate and is_inside_tree():
		if _transition_tween and _transition_tween.is_valid():
			_transition_tween.kill()
		target.pivot_offset = target.size * 0.5
		target.modulate.a = 0.0
		target.scale = Vector2(0.95, 0.95) if not is_exit_to_home else Vector2(1.04, 1.04)
		target.position.y = -12.0 if is_exit_to_home else 22.0
		_transition_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_transition_tween.tween_property(target, "modulate:a", 1.0, 0.20)
		_transition_tween.tween_property(target, "scale", Vector2.ONE, 0.22)
		_transition_tween.tween_property(target, "position:y", 0.0, 0.22)

	if _active_tab == TAB_VIDEO:
		refresh_windows_requested.emit()


func _attach_hover_anim(btn: Button) -> void:
	btn.pivot_offset = btn.custom_minimum_size * 0.5
	btn.resized.connect(func(): btn.pivot_offset = btn.size * 0.5)
	btn.mouse_entered.connect(func():
		if is_inside_tree():
			create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT).tween_property(btn, "scale", Vector2(1.04, 1.04), 0.14)
	)
	btn.mouse_exited.connect(func():
		if is_inside_tree():
			create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT).tween_property(btn, "scale", Vector2.ONE, 0.14)
	)


func _style_pill_button(btn: Button, bg_col: Color) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_col
	sb.border_color = Color(1.0, 1.0, 1.0, 0.12)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(14)
	var hov := sb.duplicate() as StyleBoxFlat
	hov.bg_color = bg_col.lightened(0.14)
	hov.border_color = Color(1.0, 1.0, 1.0, 0.26)
	var prs := sb.duplicate() as StyleBoxFlat
	prs.bg_color = bg_col.darkened(0.14)
	btn.add_theme_stylebox_override("normal", sb)
	btn.add_theme_stylebox_override("hover", hov)
	btn.add_theme_stylebox_override("pressed", prs)
	btn.add_theme_stylebox_override("focus", hov)
	btn.add_theme_color_override("font_color", Color(0.98, 0.99, 1.0))


func _make_styled_bar(fill_col: Color, height_px: int) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, height_px)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.14, 0.16, 0.20, 0.95)
	bg.set_corner_radius_all(height_px / 2)
	var fill := StyleBoxFlat.new()
	fill.bg_color = fill_col
	fill.set_corner_radius_all(height_px / 2)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fill)
	return bar


func _get_selected_hwnd() -> int:
	if _win_dropdown == null or _window_hwnds.is_empty():
		return 0
	var idx := _win_dropdown.selected
	if idx < 0 or idx >= _window_hwnds.size():
		return 0
	return _window_hwnds[idx]


func _on_video_toggle_pressed() -> void:
	if _capturing:
		stop_capture_requested.emit()
	else:
		var hwnd := _get_selected_hwnd()
		if hwnd != 0:
			start_capture_requested.emit(hwnd)
		else:
			set_capture_state(false, "Önce 'Yenile' ile geçerli bir pencere seç")


static func _set_label(lbl: Label, txt: String) -> void:
	if lbl != null and lbl.text != txt:
		lbl.text = txt


static func _sanitize_text(raw: String, max_len: int) -> String:
	var cleaned := raw.replace("\r", " ").replace("\n", " ").replace("\t", " ").strip_edges()
	if cleaned.length() > max_len:
		cleaned = cleaned.substr(0, max_len - 1) + "…"
	return cleaned


static func _fmt_time(sec: float) -> String:
	var total := maxi(int(floor(sec)), 0)
	return "%d:%02d" % [total / 60, total % 60]


static func _make_fallback_art_texture() -> ImageTexture:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.10, 0.12, 0.16, 1.0))
	for y in range(18, 46):
		for x in range(18, 46):
			var d := Vector2(x - 32, y - 32).length()
			if d < 14.0 and d > 6.0:
				img.set_pixel(x, y, Color(0.56, 0.34, 0.96, 1.0))
	return ImageTexture.create_from_image(img)
