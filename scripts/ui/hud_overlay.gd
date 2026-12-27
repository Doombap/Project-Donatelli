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
	_controls_label.text = "[WASD] Drive  [Space] Handbrake  [E/Q] Shift  [M] Auto/Man  [C] Cam  [H] HUD  [F3] Telemetry  [Z/X/V] ABS/TCS/ESC  [R] Reset  [ESC] Online"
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


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("hud_toggle"):
		hud_visible = not hud_visible
		if gauge_cluster:
			gauge_cluster.visible = hud_visible and _in_vehicle
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F3:
		if debug_telemetry:
			debug_telemetry.visible = not debug_telemetry.visible
			if debug_telemetry.visible:
				debug_telemetry.reset_peaks()


var _in_vehicle: bool = false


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
