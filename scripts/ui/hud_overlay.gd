class_name HudOverlay
extends CanvasLayer

## Toggleable 2D HUD overlay ([H]) with Nano Banana GaugeCluster,
## interact prompt, live surface/vehicle telemetry pill, and control hints.

var gauge_cluster: GaugeCluster
var debug_telemetry: DebugTelemetryOverlay
var hud_visible: bool = true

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
var _pad_values_label: Label
var _active_vehicle: VehicleController = null


func _ready() -> void:
	layer = 10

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
	var top_panel := PanelContainer.new()
	top_panel.position = Vector2(20, 20)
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
	top_panel.add_theme_stylebox_override("panel", st)
	add_child(top_panel)

	var vb := VBoxContainer.new()
	top_panel.add_child(vb)

	_info_label = Label.new()
	_info_label.text = "ON FOOT — Walk up to any car and press [F] to drive"
	_info_label.add_theme_font_size_override("font_size", 15)
	_info_label.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0))
	vb.add_child(_info_label)

	_controls_label = Label.new()
	_controls_label.text = "[WASD/Pad] Drive  [Space/B] HB  [E/Q or RB/LB] Shift  [M] Auto/Man  [C] Cam  [H] HUD  [F3] Telemetry  [F11] Fullscreen  [Z/X/V] ABS/TCS/ESC  [R] Reset  [ESC] Online"
	_controls_label.add_theme_font_size_override("font_size", 12)
	_controls_label.add_theme_color_override("font_color", Color(0.68, 0.76, 0.84))
	vb.add_child(_controls_label)

	_net_badge = Label.new()
	_net_badge.text = "OFFLINE SOLO  |  Press [ESC] for Steam / LAN Multiplayer"
	_net_badge.add_theme_font_size_override("font_size", 12)
	_net_badge.add_theme_color_override("font_color", Color(0.35, 0.88, 0.58))
	vb.add_child(_net_badge)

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
	_pad_panel.offset_top = -164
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
	if _pad_status_label == null:
		return
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		_pad_status_label.text = "Controller: Disconnected (Keyboard)"
		_pad_status_label.modulate = Color(1.0, 0.78, 0.42)
	else:
		var id := pads[0]
		var jname := Input.get_joy_name(id)
		var jtype := VehicleInputManager.detect_controller_type(jname)
		_pad_status_label.text = "Pad [%s #%d]: %s" % [jtype, id, jname]
		_pad_status_label.modulate = Color(0.45, 1.0, 0.55)

	var st := 0.0
	var th := 0.0
	var br := 0.0
	if _active_vehicle != null and is_instance_valid(_active_vehicle) and _in_vehicle:
		st = _active_vehicle.input_steer
		th = _active_vehicle.input_throttle
		br = _active_vehicle.input_brake
	else:
		st = Input.get_action_strength("steer_left") - Input.get_action_strength("steer_right")
		th = Input.get_action_strength("throttle")
		br = Input.get_action_strength("brake")

	_pad_steer_bar_l.value = maxf(0.0, st) * 100.0
	_pad_steer_bar_r.value = maxf(0.0, -st) * 100.0
	_pad_throttle_bar.value = th * 100.0
	_pad_brake_bar.value = br * 100.0
	_pad_values_label.text = "Steer: %+.2f  Thr: %3d%%  Brk: %3d%%" % [st, int(round(th * 100.0)), int(round(br * 100.0))]
	if not pads.is_empty():
		var id0 := pads[0]
		_pad_values_label.text += "\nLX:%+.2f LY:%+.2f LT:%.2f RT:%.2f" % [
			Input.get_joy_axis(id0, JOY_AXIS_LEFT_X),
			Input.get_joy_axis(id0, JOY_AXIS_LEFT_Y),
			Input.get_joy_axis(id0, JOY_AXIS_TRIGGER_LEFT),
			Input.get_joy_axis(id0, JOY_AXIS_TRIGGER_RIGHT),
		]


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("hud_toggle"):
		hud_visible = not hud_visible
		if gauge_cluster:
			gauge_cluster.visible = hud_visible and _in_vehicle
		if _pad_panel:
			_pad_panel.visible = hud_visible
	elif event is InputEventKey and event.pressed and not event.echo:
		var kc := (event as InputEventKey).physical_keycode if (event as InputEventKey).physical_keycode != 0 else (event as InputEventKey).keycode
		if kc == KEY_F3:
			if debug_telemetry:
				debug_telemetry.visible = not debug_telemetry.visible
				if debug_telemetry.visible:
					debug_telemetry.reset_peaks()
		elif kc == KEY_F11:
			var mode := DisplayServer.window_get_mode()
			if mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			else:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


var _in_vehicle: bool = false


func set_active_vehicle(vehicle: VehicleController) -> void:
	_active_vehicle = vehicle


func set_in_vehicle(in_car: bool) -> void:
	_in_vehicle = in_car
	if gauge_cluster:
		gauge_cluster.visible = in_car and hud_visible
	if not in_car:
		_info_label.text = "ON FOOT — Walk up to any car and press [F] to drive"


func set_interact_prompt(text: String) -> void:
	if _prompt_label:
		_prompt_label.text = text


func set_network_status(text: String) -> void:
	if _net_badge:
		_net_badge.text = text


func update_vehicle_telemetry(tel: Dictionary) -> void:
	if gauge_cluster and _in_vehicle:
		gauge_cluster.update_telemetry(tel)
	if debug_telemetry and _in_vehicle:
		debug_telemetry.update_telemetry(tel)
	if _info_label and _in_vehicle:
		_info_label.text = "%s (%s)  |  Cam: %s  |  Surface: %s  |  ABS:%s TCS:%s ESC:%s" % [
			str(tel.get("vehicle_name", "")),
			str(tel.get("layout", "")),
			str(tel.get("camera_mode", "COCKPIT")),
			str(tel.get("surface", "dry_asphalt")).to_upper(),
			"ON" if bool(tel.get("abs_enabled", true)) else "OFF",
			"ON" if bool(tel.get("tcs_enabled", true)) else "OFF",
			"ON" if bool(tel.get("esc_enabled", true)) else "OFF",
		]
