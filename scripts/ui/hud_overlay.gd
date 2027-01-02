class_name HudOverlay
extends CanvasLayer

## Toggleable 2D HUD overlay ([H]) with Nano Banana GaugeCluster,
## interact prompt, live surface/vehicle telemetry pill, and control hints.

var gauge_cluster: GaugeCluster
var debug_telemetry: DebugTelemetryOverlay
var hud_visible: bool = true

var _top_panel: PanelContainer
var _prompt_label: Label
var _info_label: Label
var _controls_label: Label
var _net_badge: Label
var _pad_panel: PanelContainer
var _pad_status_label: Label
var _pad_steer_bar_l: ProgressBar
var _pad_steer_bar_r: ProgressBar
var _pad_throttle_bar: ProgressBar
var _pad_brake_bar: ProgressBar
var _pad_clutch_bar: ProgressBar
var _pad_values_label: Label
const VehicleDebugGizmoScript := preload("res://scripts/tools/vehicle_debug_gizmo.gd")
const VehicleAnalyzerClientScript := preload("res://scripts/tools/vehicle_analyzer_client.gd")

var _rec_badge: Label
var _telemetry_logger: TelemetryLogger
var _analyzer_client: Node
var _debug_gizmo: Node3D
var _seat_panel: SeatPositionPanel
var _mini_pill: PanelContainer
var _mini_gear: Label
var _mini_speed: Label
var _mini_rpm_label: Label
var _mini_rpm_bar: ProgressBar
var _tire_hud_panel: PanelContainer
var _tire_strips: Array = [] ## Array of [outer_or_inner, mid, inner_or_outer, core_bar] ColorRects
var _tire_labels: Array[Label] = []
var _active_vehicle: VehicleController = null
var _speed_vignette: TextureRect = null
var speed_vignette_enabled: bool = true


func _ready() -> void:
	layer = 10

	# High-speed radial vignette (Layer back-of-HUD, mouse-ignored, ramps > 135 km/h)
	_build_speed_vignette()

	# Bottom-right 2D Gauge Cluster
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	margin.offset_left = -600
	margin.offset_top = -275
	margin.offset_right = -20
	margin.offset_bottom = -20
	add_child(margin)

	gauge_cluster = GaugeCluster.new()
	gauge_cluster.compact_mode = false
	gauge_cluster.visible = false # Shown when driving
	margin.add_child(gauge_cluster)

	# Top-right Developer Physics Telemetry Overlay ([F3])
	debug_telemetry = DebugTelemetryOverlay.new()
	debug_telemetry.name = "DebugTelemetryOverlay"
	add_child(debug_telemetry)

	# Top-left live vehicle / surface info pill
	_top_panel = PanelContainer.new()
	_top_panel.position = Vector2(20, 20)
	var st := StyleBoxFlat.new()
	st.bg_color = Color(0.05, 0.07, 0.10, 0.74)
	st.corner_radius_top_left = 10
	st.corner_radius_top_right = 10
	st.corner_radius_bottom_left = 10
	st.corner_radius_bottom_right = 10
	st.content_margin_left = 14
	st.content_margin_right = 14
	st.content_margin_top = 8
	st.content_margin_bottom = 8
	_top_panel.add_theme_stylebox_override("panel", st)
	add_child(_top_panel)

	var vb := VBoxContainer.new()
	_top_panel.add_child(vb)

	_info_label = Label.new()
	_info_label.text = "ON FOOT — Walk up to any car and press [F] to drive"
	_info_label.add_theme_font_size_override("font_size", 15)
	_info_label.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0))
	vb.add_child(_info_label)

	_controls_label = Label.new()
	_controls_label.text = "[WASD/Pad] Drive  [Ctrl+M] Mouse  [Ctrl+F] Feel  [Shift/X] Clutch  [Space/B] HB  [E/Q or RB/LB] Shift  [M] Auto/Man  [B/X/V] ABS/TCS/ESC  [C] Cam  [Z] Zoom  [H] HUD  [F2] Koltuk  [F3] Tel  [F4] Vec  [F7] CarPlay  [F9] Log  [F10] Ekran  [ESC] Online"
	_controls_label.add_theme_font_size_override("font_size", 12)
	_controls_label.add_theme_color_override("font_color", Color(0.68, 0.76, 0.84))
	vb.add_child(_controls_label)

	_net_badge = Label.new()
	_net_badge.text = "OFFLINE SOLO  |  Press [ESC] for Steam / LAN Multiplayer"
	_net_badge.add_theme_font_size_override("font_size", 12)
	_net_badge.add_theme_color_override("font_color", Color(0.35, 0.88, 0.58))
	vb.add_child(_net_badge)

	_rec_badge = Label.new()
	_rec_badge.text = "[F9] Telemetry Log: IDLE"
	_rec_badge.add_theme_font_size_override("font_size", 11)
	_rec_badge.add_theme_color_override("font_color", Color(0.72, 0.78, 0.86))
	vb.add_child(_rec_badge)

	_telemetry_logger = TelemetryLogger.new()
	_telemetry_logger.name = "TelemetryLogger"
	_telemetry_logger.recording_changed.connect(_on_recording_changed)
	add_child(_telemetry_logger)

	_debug_gizmo = VehicleDebugGizmoScript.new()
	_debug_gizmo.name = "VehicleDebugGizmo"
	add_child(_debug_gizmo)

	_analyzer_client = VehicleAnalyzerClientScript.new()
	_analyzer_client.name = "VehicleAnalyzerClient"
	_analyzer_client.gizmo = _debug_gizmo
	add_child(_analyzer_client)

	_seat_panel = SeatPositionPanel.new()
	_seat_panel.name = "SeatPositionPanel"
	add_child(_seat_panel)

	# Minimal Cockpit HUD Pill (shown in COCKPIT mode so player reads the car's own 3D gauges)
	_mini_pill = PanelContainer.new()
	_mini_pill.visible = false
	_mini_pill.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_mini_pill.offset_left = -220
	_mini_pill.offset_right = -20
	_mini_pill.offset_top = -114
	_mini_pill.offset_bottom = -20
	var mp_sb := StyleBoxFlat.new()
	mp_sb.bg_color = Color(0.05, 0.06, 0.08, 0.80)
	mp_sb.border_color = Color(0.22, 0.78, 0.96, 0.35)
	mp_sb.set_border_width_all(1)
	mp_sb.set_corner_radius_all(8)
	mp_sb.set_content_margin_all(10)
	_mini_pill.add_theme_stylebox_override("panel", mp_sb)
	add_child(_mini_pill)

	var mvb := VBoxContainer.new()
	mvb.add_theme_constant_override("separation", 4)
	_mini_pill.add_child(mvb)

	var mtop := HBoxContainer.new()
	mtop.add_theme_constant_override("separation", 10)
	mvb.add_child(mtop)

	_mini_gear = Label.new()
	_mini_gear.text = "1"
	_mini_gear.add_theme_font_size_override("font_size", 28)
	_mini_gear.add_theme_color_override("font_color", Color(0.28, 0.88, 1.0))
	mtop.add_child(_mini_gear)

	_mini_speed = Label.new()
	_mini_speed.text = "000 km/h"
	_mini_speed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mini_speed.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_mini_speed.add_theme_font_size_override("font_size", 22)
	_mini_speed.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0))
	mtop.add_child(_mini_speed)

	_mini_rpm_bar = _make_input_bar(Color(0.28, 0.82, 1.0), 6.0, false)
	mvb.add_child(_mini_rpm_bar)

	_mini_rpm_label = Label.new()
	_mini_rpm_label.text = "0850 RPM"
	_mini_rpm_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_mini_rpm_label.add_theme_font_size_override("font_size", 12)
	_mini_rpm_label.add_theme_color_override("font_color", Color(0.70, 0.84, 0.96))
	mvb.add_child(_mini_rpm_label)

	# Center-bottom interact prompt
	_prompt_label = Label.new()
	_prompt_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_prompt_label.offset_left = -280
	_prompt_label.offset_right = 280
	_prompt_label.offset_top = -110
	_prompt_label.offset_bottom = -70
	_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt_label.add_theme_font_size_override("font_size", 22)
	_prompt_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.45))
	add_child(_prompt_label)

	# Bottom-left Controller Status & Live Input Visualizer
	_pad_panel = PanelContainer.new()
	_pad_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_pad_panel.offset_left = 20
	_pad_panel.offset_right = 290
	_pad_panel.offset_top = -182
	_pad_panel.offset_bottom = -20
	var pst := StyleBoxFlat.new()
	pst.bg_color = Color(0.05, 0.07, 0.10, 0.78)
	pst.border_color = Color(0.28, 0.34, 0.42, 0.75)
	pst.set_border_width_all(1)
	pst.set_corner_radius_all(8)
	pst.set_content_margin_all(10)
	_pad_panel.add_theme_stylebox_override("panel", pst)
	add_child(_pad_panel)

	var pvb := VBoxContainer.new()
	pvb.add_theme_constant_override("separation", 4)
	_pad_panel.add_child(pvb)

	_pad_status_label = Label.new()
	_pad_status_label.text = "Controller: Detecting..."
	_pad_status_label.add_theme_font_size_override("font_size", 12)
	pvb.add_child(_pad_status_label)

	_pad_values_label = Label.new()
	_pad_values_label.text = "Steer: 0.00  Thr: 0%  Brk: 0%"
	_pad_values_label.add_theme_font_size_override("font_size", 11)
	_pad_values_label.add_theme_color_override("font_color", Color(0.80, 0.86, 0.94))
	pvb.add_child(_pad_values_label)

	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 2)
	_pad_steer_bar_l = _make_input_bar(Color(0.28, 0.72, 1.0), 8.0, true)
	_pad_steer_bar_r = _make_input_bar(Color(0.28, 0.72, 1.0), 8.0, false)
	srow.add_child(_pad_steer_bar_l)
	srow.add_child(_pad_steer_bar_r)
	pvb.add_child(srow)

	_pad_throttle_bar = _make_input_bar(Color(0.22, 0.88, 0.42), 8.0, false)
	pvb.add_child(_pad_throttle_bar)

	_pad_brake_bar = _make_input_bar(Color(0.95, 0.28, 0.26), 8.0, false)
	pvb.add_child(_pad_brake_bar)

	_pad_clutch_bar = _make_input_bar(Color(0.96, 0.68, 0.20), 6.0, false)
	pvb.add_child(_pad_clutch_bar)

	# Compact 4-Tire Multi-Zone (I|M|O + Core) Temperature Widget (bottom-left above controller panel)
	_tire_hud_panel = PanelContainer.new()
	_tire_hud_panel.visible = false
	_tire_hud_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_tire_hud_panel.offset_left = 20
	_tire_hud_panel.offset_right = 196
	_tire_hud_panel.offset_top = -270
	_tire_hud_panel.offset_bottom = -190
	_tire_hud_panel.add_theme_stylebox_override("panel", pst)
	add_child(_tire_hud_panel)

	var tgrid := GridContainer.new()
	tgrid.columns = 2
	tgrid.add_theme_constant_override("h_separation", 10)
	tgrid.add_theme_constant_override("v_separation", 6)
	_tire_hud_panel.add_child(tgrid)

	var wnames := ["FL", "FR", "RL", "RR"]
	for i in range(4):
		var cell := HBoxContainer.new()
		cell.add_theme_constant_override("separation", 6)

		var tire_vb := VBoxContainer.new()
		tire_vb.add_theme_constant_override("separation", 1)
		var tread_hb := HBoxContainer.new()
		tread_hb.add_theme_constant_override("separation", 1)
		var strips: Array[ColorRect] = []
		for _z in range(3):
			var st_rect := ColorRect.new()
			st_rect.custom_minimum_size = Vector2(5, 20)
			st_rect.color = Color(0.15, 0.85, 0.95)
			tread_hb.add_child(st_rect)
			strips.append(st_rect)
		tire_vb.add_child(tread_hb)

		var core_bar := ColorRect.new()
		core_bar.custom_minimum_size = Vector2(17, 3)
		core_bar.color = Color(0.15, 0.85, 0.95)
		tire_vb.add_child(core_bar)
		strips.append(core_bar)

		cell.add_child(tire_vb)
		var lbl := Label.new()
		lbl.text = "%s 55°\nC:52°" % wnames[i]
		lbl.add_theme_font_size_override("font_size", 10)
		lbl.add_theme_color_override("font_color", Color(0.90, 0.94, 0.98))
		cell.add_child(lbl)
		tgrid.add_child(cell)
		_tire_strips.append(strips)
		_tire_labels.append(lbl)


func _make_input_bar(fill_color: Color, height: float, fill_from_right: bool) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.custom_minimum_size = Vector2(100, height)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if fill_from_right:
		bar.fill_mode = ProgressBar.FILL_END_TO_BEGIN
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.14, 0.16, 0.20, 0.95)
	bg.set_corner_radius_all(3)
	var fg := StyleBoxFlat.new()
	fg.bg_color = fill_color
	fg.set_corner_radius_all(3)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fg)
	return bar


func _process(_delta: float) -> void:
	if _pad_status_label == null or _pad_panel == null or not _pad_panel.visible:
		return
	var mouse_steer_on := (_active_vehicle != null and is_instance_valid(_active_vehicle) and _in_vehicle and _active_vehicle.has_method("is_mouse_steering_active") and _active_vehicle.is_mouse_steering_active())
	var pads := Input.get_connected_joypads()
	var active_pad_id := -1
	if not pads.is_empty():
		active_pad_id = pads[0]
		if _active_vehicle != null and is_instance_valid(_active_vehicle) and _active_vehicle.input_mgr != null and _active_vehicle.input_mgr.active_device_id in pads:
			active_pad_id = _active_vehicle.input_mgr.active_device_id
	if mouse_steer_on:
		_pad_status_label.text = "Mouse Steering [Ctrl+M] · LMB/W: Gaz · RMB/S: Fren · MMB: Ortala"
		_pad_status_label.modulate = Color(0.35, 0.92, 1.0)
	elif active_pad_id < 0:
		_pad_status_label.text = "Controller: Disconnected (Keyboard)"
		_pad_status_label.modulate = Color(1.0, 0.78, 0.42)
	else:
		var jname := Input.get_joy_name(active_pad_id)
		var jtype := VehicleInputManager.detect_controller_type(jname)
		_pad_status_label.text = "Pad [%s #%d]: %s" % [jtype, active_pad_id, jname]
		_pad_status_label.modulate = Color(0.45, 1.0, 0.55)

	var st := 0.0
	var th := 0.0
	var br := 0.0
	var cl := 0.0
	if _active_vehicle != null and is_instance_valid(_active_vehicle) and _in_vehicle:
		st = _active_vehicle.input_steer
		th = _active_vehicle.input_throttle
		br = _active_vehicle.input_brake
		cl = _active_vehicle.input_clutch
	else:
		st = Input.get_action_strength("steer_left") - Input.get_action_strength("steer_right")
		th = Input.get_action_strength("throttle")
		br = Input.get_action_strength("brake")
		cl = 0.0

	_pad_steer_bar_l.value = maxf(0.0, st) * 100.0
	_pad_steer_bar_r.value = maxf(0.0, -st) * 100.0
	_pad_throttle_bar.value = th * 100.0
	_pad_brake_bar.value = br * 100.0
	if _pad_clutch_bar:
		_pad_clutch_bar.value = cl * 100.0
	_pad_values_label.text = "Steer: %+.2f  Thr: %3d%%  Brk: %3d%%  Clt: %3d%%" % [st, int(round(th * 100.0)), int(round(br * 100.0)), int(round(cl * 100.0))]
	if active_pad_id >= 0:
		_pad_values_label.text += "\nLX:%+.2f LY:%+.2f LT:%.2f RT:%.2f" % [
			Input.get_joy_axis(active_pad_id, JOY_AXIS_LEFT_X),
			Input.get_joy_axis(active_pad_id, JOY_AXIS_LEFT_Y),
			Input.get_joy_axis(active_pad_id, JOY_AXIS_TRIGGER_LEFT),
			Input.get_joy_axis(active_pad_id, JOY_AXIS_TRIGGER_RIGHT),
		]


func is_seat_panel_open() -> bool:
	return _seat_panel != null and _seat_panel.visible


func _is_cockpit_cam() -> bool:
	if _active_vehicle != null and is_instance_valid(_active_vehicle) and _active_vehicle.camera_rig != null:
		return _active_vehicle.camera_rig.get_mode_name() == "COCKPIT"
	return true


func _sync_hud_visibility() -> void:
	var is_cockpit := _is_cockpit_cam()
	if _top_panel:
		_top_panel.visible = hud_visible
	if gauge_cluster:
		gauge_cluster.visible = hud_visible and _in_vehicle and not is_cockpit
	if _mini_pill:
		_mini_pill.visible = hud_visible and _in_vehicle and is_cockpit
	if _pad_panel:
		_pad_panel.visible = hud_visible
	if _tire_hud_panel:
		_tire_hud_panel.visible = hud_visible and _in_vehicle


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("hud_toggle"):
		hud_visible = not hud_visible
		_sync_hud_visibility()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		var kc := (event as InputEventKey).physical_keycode if (event as InputEventKey).physical_keycode != 0 else (event as InputEventKey).keycode
		if kc == KEY_F2:
			if _seat_panel != null:
				_seat_panel.toggle_panel()
				get_viewport().set_input_as_handled()
		elif kc == KEY_F3:
			if debug_telemetry:
				debug_telemetry.visible = not debug_telemetry.visible
				if debug_telemetry.visible:
					debug_telemetry.reset_peaks()
				get_viewport().set_input_as_handled()
		elif kc == KEY_F4:
			if _debug_gizmo != null:
				_debug_gizmo.toggle()
				get_viewport().set_input_as_handled()
		elif kc == KEY_F9:
			if _telemetry_logger != null:
				_telemetry_logger.toggle_recording()
				get_viewport().set_input_as_handled()
		elif kc == KEY_F11:
			var mode := DisplayServer.window_get_mode()
			if mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			else:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
			get_viewport().set_input_as_handled()


var _in_vehicle: bool = false


func set_active_vehicle(vehicle: VehicleController) -> void:
	_active_vehicle = vehicle
	if _telemetry_logger != null:
		_telemetry_logger.set_vehicle(vehicle)
	if _analyzer_client != null:
		_analyzer_client.set_vehicle(vehicle)
	if _debug_gizmo != null:
		_debug_gizmo.set_vehicle(vehicle)
	if _seat_panel != null:
		_seat_panel.set_vehicle(vehicle)
	if debug_telemetry != null:
		debug_telemetry.reset_for_vehicle(vehicle != null and is_instance_valid(vehicle))
	if gauge_cluster != null:
		gauge_cluster.reset_for_vehicle(vehicle)


func _on_recording_changed(recording: bool, path: String) -> void:
	if _analyzer_client != null:
		if recording:
			_analyzer_client.start_recording("%s/telemetry.vtel" % path)
		else:
			_analyzer_client.stop_recording()
	if _rec_badge == null:
		return
	if recording:
		_rec_badge.text = "● REC (CSV + SS) [F9 to Stop] -> %s" % path.get_file()
		_rec_badge.add_theme_color_override("font_color", Color(1.0, 0.30, 0.25))
	else:
		var frames := _telemetry_logger.frame_count if _telemetry_logger != null else 0
		_rec_badge.text = "Saved %s (%d SS)  ([F9] New Log)" % [path.get_file(), frames]
		_rec_badge.add_theme_color_override("font_color", Color(0.45, 0.92, 0.60))


func set_in_vehicle(in_car: bool) -> void:
	_in_vehicle = in_car
	_sync_hud_visibility()
	if not in_car:
		_info_label.text = "ON FOOT — Walk up to any car and press [F] to drive"


func set_interact_prompt(text: String) -> void:
	if _prompt_label:
		_prompt_label.text = text


func set_network_status(text: String) -> void:
	if _net_badge:
		_net_badge.text = text


func update_vehicle_telemetry(tel: Dictionary) -> void:
	var cam_mode := str(tel.get("camera_mode", "COCKPIT"))
	var is_cockpit := (cam_mode == "COCKPIT")
	if gauge_cluster:
		gauge_cluster.visible = _in_vehicle and hud_visible and not is_cockpit
		if gauge_cluster.visible:
			gauge_cluster.update_telemetry(tel)
	if _mini_pill:
		_mini_pill.visible = _in_vehicle and hud_visible and is_cockpit
		if _mini_pill.visible:
			var q_str := str(tel.get("shift_quality", ""))
			if q_str == "PERFECT":
				_mini_gear.add_theme_color_override("font_color", Color(0.28, 0.96, 0.62))
			elif q_str == "GRIND" or q_str == "ROUGH":
				_mini_gear.add_theme_color_override("font_color", Color(1.0, 0.35, 0.22))
			else:
				_mini_gear.add_theme_color_override("font_color", Color(0.28, 0.88, 1.0))
			_mini_gear.text = str(tel.get("gear", "1"))
			_mini_speed.text = "%03d km/h" % int(round(float(tel.get("speed_kmh", 0.0))))
			var rpm_v := float(tel.get("rpm", 0.0))
			var red_v := maxf(float(tel.get("redline_rpm", 8000.0)), 1000.0)
			_mini_rpm_bar.value = clampf((rpm_v / red_v) * 100.0, 0.0, 100.0)
			if _mini_rpm_label:
				var shift_mode := "AUTO" if bool(tel.get("auto_shift", true)) else "MAN"
				_mini_rpm_label.text = "%04d RPM · %s" % [int(round(rpm_v)), shift_mode]
				_mini_rpm_label.add_theme_color_override("font_color", Color(1.0, 0.32, 0.24) if rpm_v >= red_v * 0.90 else Color(0.70, 0.84, 0.96))
	if debug_telemetry and _in_vehicle:
		debug_telemetry.update_telemetry(tel)
	if _tire_hud_panel and _in_vehicle:
		_tire_hud_panel.visible = hud_visible
		var warr: Array = tel.get("wheels", [])
		var wnames := ["FL", "FR", "RL", "RR"]
		for i in range(min(warr.size(), 4)):
			var wd: Dictionary = warr[i]
			var tc := float(wd.get("temp_c", 55.0))
			var ti := float(wd.get("temp_i", tc))
			var tm := float(wd.get("temp_m", tc))
			var to := float(wd.get("temp_o", tc))
			var tcore := float(wd.get("temp_core", tc))
			# Left wheels: Outer|Mid|Inner; Right wheels: Inner|Mid|Outer
			var zones := [to, tm, ti] if (i % 2 == 0) else [ti, tm, to]
			var strips: Array = _tire_strips[i]
			for z in range(3):
				(strips[z] as ColorRect).color = DebugTelemetryOverlay._temp_to_color(zones[z])
			(strips[3] as ColorRect).color = DebugTelemetryOverlay._temp_to_color(tcore)
			var col := DebugTelemetryOverlay._temp_to_color(tc)
			_tire_labels[i].text = "%s %d°\nC:%d°" % [wnames[i], int(round(tc)), int(round(tcore))]
			_tire_labels[i].add_theme_color_override("font_color", col.lightened(0.25))
	if _info_label and _in_vehicle:
		var tx_mode := "AUTO" if bool(tel.get("auto_shift", true)) else "MAN"
		_info_label.text = "%s (%s · %s)  |  Feel: %s  |  Cam: %s  |  Surface: %s  |  ABS:%s TCS:%s ESC:%s" % [
			str(tel.get("vehicle_name", "")),
			str(tel.get("layout", "")),
			tx_mode,
			str(tel.get("feel_mode", "PRO_FEEL")),
			str(tel.get("camera_mode", "COCKPIT")),
			str(tel.get("surface", "dry_asphalt")).to_upper(),
			"ON" if bool(tel.get("abs_enabled", true)) else "OFF",
			"ON" if bool(tel.get("tcs_enabled", true)) else "OFF",
			"ON" if bool(tel.get("esc_enabled", false)) else "OFF",
		]
	if _speed_vignette != null:
		var vig_on := speed_vignette_enabled and bool(tel.get("speed_vignette_enabled", true)) and _in_vehicle and hud_visible
		if vig_on:
			var spd := float(tel.get("speed_kmh", 0.0))
			var vig_a := clampf((spd - 135.0) / 105.0, 0.0, 1.0) * 0.42
			_speed_vignette.modulate.a = lerpf(_speed_vignette.modulate.a, vig_a, 0.14)
			_speed_vignette.visible = _speed_vignette.modulate.a > 0.01
		else:
			_speed_vignette.visible = false


func _build_speed_vignette() -> void:
	_speed_vignette = TextureRect.new()
	_speed_vignette.name = "SpeedVignette"
	_speed_vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	_speed_vignette.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_speed_vignette.stretch_mode = TextureRect.STRETCH_SCALE
	_speed_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_speed_vignette.visible = false
	_speed_vignette.modulate = Color(1.0, 1.0, 1.0, 0.0)
	var grad := Gradient.new()
	grad.colors = PackedColorArray([Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), Color(0.01, 0.02, 0.04, 0.92)])
	grad.offsets = PackedFloat32Array([0.0, 0.52, 1.0])
	var gtex := GradientTexture2D.new()
	gtex.gradient = grad
	gtex.fill = GradientTexture2D.FILL_RADIAL
	gtex.fill_from = Vector2(0.5, 0.5)
	gtex.fill_to = Vector2(1.0, 0.5)
	gtex.width = 256
	gtex.height = 256
	_speed_vignette.texture = gtex
	add_child(_speed_vignette)
