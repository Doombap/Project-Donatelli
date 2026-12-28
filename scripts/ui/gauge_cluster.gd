class_name GaugeCluster
extends Control

## Phase 4 Nano Banana Modern Motorsport Gauge Cluster
## Renders both inside the 3D cabin SubViewport (compact_mode = true)
## and as a toggleable 2D HUD overlay (compact_mode = false).

@export var compact_mode: bool = false

const UI_DIR := "res://assets/ui/processed/"
const DIAL_MIN_DEG := -135.0
const DIAL_MAX_DEG := 135.0

var _tach_needle: TextureRect
var _speedo_needle: TextureRect
var _gear_label: Label
var _speed_label: Label
var _sub_label: Label
var _icon_abs: TextureRect
var _icon_tcs: TextureRect
var _icon_handbrake: TextureRect
var _icon_headlights: TextureRect
var _icon_engine: TextureRect

var _disp_rpm: float = 850.0
var _disp_speed: float = 0.0


func _ready() -> void:
	var dial_size := 250.0 if compact_mode else 210.0
	var cluster_w := dial_size * 2.0 + 140.0
	var cluster_h := dial_size + 36.0
	custom_minimum_size = Vector2(cluster_w, cluster_h)
	size = custom_minimum_size

	# Subtle dark motorsport cluster backing
	var bg := Panel.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.07, 0.90 if compact_mode else 0.72)
	style.corner_radius_top_left = 24
	style.corner_radius_top_right = 24
	style.corner_radius_bottom_left = 24
	style.corner_radius_bottom_right = 24
	style.border_color = Color(0.18, 0.75, 0.95, 0.35)
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_width_top = 2
	style.border_width_bottom = 2
	bg.add_theme_stylebox_override("panel", style)
	add_child(bg)

	# Left dial: Tachometer (0–8k RPM)
	var tach_root := _build_dial(UI_DIR + "tachometer_dial.png", Vector2(16.0, 14.0), dial_size)
	add_child(tach_root)
	_tach_needle = _build_needle(dial_size)
	tach_root.add_child(_tach_needle)

	# Right dial: Speedometer (0–260 km/h)
	var speedo_root := _build_dial(UI_DIR + "speedometer_dial.png", Vector2(cluster_w - dial_size - 16.0, 14.0), dial_size)
	add_child(speedo_root)
	_speedo_needle = _build_needle(dial_size)
	speedo_root.add_child(_speedo_needle)

	# Center digital readout + warning icons
	var center_box := VBoxContainer.new()
	center_box.position = Vector2(dial_size + 24.0, 22.0)
	center_box.size = Vector2(cluster_w - dial_size * 2.0 - 48.0, cluster_h - 32.0)
	center_box.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(center_box)

	_gear_label = Label.new()
	_gear_label.text = "1"
	_gear_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gear_label.add_theme_font_size_override("font_size", 54 if compact_mode else 46)
	_gear_label.add_theme_color_override("font_color", Color(0.22, 0.88, 1.0))
	center_box.add_child(_gear_label)

	_speed_label = Label.new()
	_speed_label.text = "000"
	_speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_speed_label.add_theme_font_size_override("font_size", 32 if compact_mode else 28)
	_speed_label.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0))
	center_box.add_child(_speed_label)

	_sub_label = Label.new()
	_sub_label.text = "KM/H | AUTO"
	_sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub_label.add_theme_font_size_override("font_size", 13)
	_sub_label.add_theme_color_override("font_color", Color(0.68, 0.76, 0.84))
	center_box.add_child(_sub_label)

	# Row of 5 Nano Banana warning / assist icons
	var icons_row := HBoxContainer.new()
	icons_row.alignment = BoxContainer.ALIGNMENT_CENTER
	icons_row.add_theme_constant_override("separation", 6)
	center_box.add_child(icons_row)

	var icon_sz := 24.0 if compact_mode else 22.0
	_icon_abs = _build_icon(UI_DIR + "icon_abs.png", icon_sz)
	_icon_tcs = _build_icon(UI_DIR + "icon_tcs.png", icon_sz)
	_icon_handbrake = _build_icon(UI_DIR + "icon_handbrake.png", icon_sz)
	_icon_headlights = _build_icon(UI_DIR + "icon_headlights.png", icon_sz)
	_icon_engine = _build_icon(UI_DIR + "icon_engine.png", icon_sz)
	for ic in [_icon_abs, _icon_tcs, _icon_handbrake, _icon_headlights, _icon_engine]:
		icons_row.add_child(ic)


func _build_dial(tex_path: String, pos: Vector2, sz: float) -> Control:
	var holder := Control.new()
	holder.position = pos
	holder.size = Vector2(sz, sz)

	var dial := TextureRect.new()
	dial.set_anchors_preset(Control.PRESET_FULL_RECT)
	dial.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	dial.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if ResourceLoader.exists(tex_path):
		dial.texture = load(tex_path)
	holder.add_child(dial)
	return holder


func _build_needle(dial_sz: float) -> TextureRect:
	var needle := TextureRect.new()
	var nw := dial_sz * 0.16
	var nh := dial_sz * 0.50
	needle.size = Vector2(nw, nh)
	# Pivot sits at the circular needle cap (~83% down from tip)
	needle.pivot_offset = Vector2(nw * 0.5, nh * 0.83)
	needle.position = Vector2(dial_sz * 0.5 - needle.pivot_offset.x, dial_sz * 0.5 - needle.pivot_offset.y)
	needle.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	needle.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var path := UI_DIR + "needle.png"
	if ResourceLoader.exists(path):
		needle.texture = load(path)
	needle.rotation_degrees = DIAL_MIN_DEG
	return needle


func _build_icon(tex_path: String, sz: float) -> TextureRect:
	var ic := TextureRect.new()
	ic.custom_minimum_size = Vector2(sz, sz)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if ResourceLoader.exists(tex_path):
		ic.texture = load(tex_path)
	ic.modulate = Color(1, 1, 1, 0.18)
	return ic


func update_telemetry(tel: Dictionary) -> void:
	var rpm: float = float(tel.get("rpm", 850.0))
	var speed_kmh: float = float(tel.get("speed_kmh", 0.0))
	var redline: float = float(tel.get("redline_rpm", 8000.0))

	_disp_rpm = lerpf(_disp_rpm, rpm, 0.35)
	_disp_speed = lerpf(_disp_speed, speed_kmh, 0.35)

	# Dial sweeps: 0..8000 RPM and 0..260 km/h across -135°..+135°
	var rpm_t := clampf(_disp_rpm / 8000.0, 0.0, 1.05)
	var spd_t := clampf(_disp_speed / 260.0, 0.0, 1.05)
	if _tach_needle:
		_tach_needle.rotation_degrees = lerpf(DIAL_MIN_DEG, DIAL_MAX_DEG, rpm_t)
	if _speedo_needle:
		_speedo_needle.rotation_degrees = lerpf(DIAL_MIN_DEG, DIAL_MAX_DEG, spd_t)

	if _gear_label:
		_gear_label.text = str(tel.get("gear", "1"))
		var near_redline := rpm >= redline * 0.92
		_gear_label.add_theme_color_override("font_color", Color(1.0, 0.25, 0.20) if near_redline else Color(0.22, 0.88, 1.0))

	if _speed_label:
		_speed_label.text = "%03d" % int(round(_disp_speed))

	if _sub_label:
		var mode_str := "AUTO" if bool(tel.get("auto_shift", true)) else "MAN"
		var extra := ""
		if bool(tel.get("vtec", false)):
			extra = " | VTEC"
		elif float(tel.get("boost_bar", 0.0)) > 0.15:
			extra = " | %.1fB" % float(tel.get("boost_bar", 0.0))
		_sub_label.text = "KM/H | %s%s" % [mode_str, extra]

	# Warning & assist icons (ABS/TCS blink at 8 Hz when actively intervening)
	_set_icon_state(_icon_abs, bool(tel.get("abs_active", false)), bool(tel.get("abs_enabled", true)), true)
	_set_icon_state(_icon_tcs, bool(tel.get("tcs_active", false)), bool(tel.get("tcs_enabled", true)), true)
	_set_icon_state(_icon_handbrake, bool(tel.get("handbrake", false)), false, false)
	_set_icon_state(_icon_headlights, bool(tel.get("headlights", false)), false, false)
	_set_icon_state(_icon_engine, rpm >= redline * 0.96, false, false)


func _set_icon_state(ic: TextureRect, active: bool, standby: bool, blink_when_active: bool = false) -> void:
	if ic == null:
		return
	if active:
		var a := (1.0 if fmod(Time.get_ticks_msec() * 0.001 * 8.0, 1.0) > 0.42 else 0.28) if blink_when_active else 1.0
		ic.modulate = Color(1.0, 1.0, 1.0, a)
	elif standby:
		ic.modulate = Color(1.0, 1.0, 1.0, 0.35)
	else:
		ic.modulate = Color(1.0, 1.0, 1.0, 0.10)
