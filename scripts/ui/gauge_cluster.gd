class_name GaugeCluster
extends Control

## GT-Style Layered Analog Motorsport Gauge Cluster (powered by assets/ui/gt_analog/).
## Renders both inside the 3D cabin SubViewport (compact_mode = true)
## and as a toggleable 2D HUD overlay (compact_mode = false).

@export var compact_mode: bool = false

const GT_DIR := "res://assets/ui/gt_analog/"
const ICON_DIR := "res://assets/ui/processed/"

const TACH_MIN_DEG := -120.0
const TACH_MAX_DEG := 120.0
const SPEEDO_MIN_DEG := -130.0
const SPEEDO_MAX_DEG := 130.0
const MINI_MIN_DEG := -120.0
const MINI_MAX_DEG := 120.0

var _tach_needle: TextureRect
var _tach_warning: TextureRect
var _speedo_needle: TextureRect
var _speedo_warning: TextureRect
var _turbo_needle: TextureRect
var _turbo_warning: TextureRect
var _fuel_needle: TextureRect
var _fuel_warning: TextureRect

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
var _disp_boost: float = -0.5
var _disp_fuel: float = 0.70


func _ready() -> void:
	var dial_size: float = 230.0 if compact_mode else 206.0
	var mini_size: float = 104.0 if compact_mode else 96.0
	var center_w: float = 122.0 if compact_mode else 118.0
	var cluster_w: float = dial_size * 2.0 + center_w + 36.0
	var cluster_h: float = dial_size + 24.0
	custom_minimum_size = Vector2(cluster_w, cluster_h)
	size = custom_minimum_size

	# Sleek floating dark-glass backing (minimal bezel so GT dials pop)
	var bg := Panel.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.035, 0.048, 0.86 if compact_mode else 0.56)
	style.set_corner_radius_all(22)
	style.border_color = Color(1.0, 1.0, 1.0, 0.12)
	style.set_border_width_all(1)
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.35)
	style.shadow_size = 12
	bg.add_theme_stylebox_override("panel", style)
	add_child(bg)

	# Left Main Dial: GT Analog Tachometer (0–8k RPM)
	var tach_pack := _build_gt_dial("tach", Vector2(12.0, 12.0), dial_size)
	add_child(tach_pack["root"])
	_tach_warning = tach_pack["warning"]
	_tach_needle = tach_pack["needle"]
	_tach_needle.rotation_degrees = TACH_MIN_DEG

	# Right Main Dial: GT Analog Speedometer (0–260 km/h)
	var speedo_pack := _build_gt_dial("speedo", Vector2(cluster_w - dial_size - 12.0, 12.0), dial_size)
	add_child(speedo_pack["root"])
	_speedo_warning = speedo_pack["warning"]
	_speedo_needle = speedo_pack["needle"]
	_speedo_needle.rotation_degrees = SPEEDO_MIN_DEG

	# Center Column: Gear + Speed + Sub-info + Warning Icons
	var center_box := VBoxContainer.new()
	center_box.position = Vector2(dial_size + 18.0, 16.0)
	center_box.size = Vector2(center_w, cluster_h - 32.0)
	center_box.alignment = BoxContainer.ALIGNMENT_CENTER
	center_box.add_theme_constant_override("separation", 2)
	add_child(center_box)

	_gear_label = Label.new()
	_gear_label.text = "1"
	_gear_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gear_label.add_theme_font_size_override("font_size", 58 if compact_mode else 52)
	_gear_label.add_theme_color_override("font_color", Color(0.98, 0.99, 1.0))
	center_box.add_child(_gear_label)

	_speed_label = Label.new()
	_speed_label.text = "000"
	_speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_speed_label.add_theme_font_size_override("font_size", 28 if compact_mode else 26)
	_speed_label.add_theme_color_override("font_color", Color(0.86, 0.91, 0.98))
	center_box.add_child(_speed_label)

	_sub_label = Label.new()
	_sub_label.text = "KM/H · AUTO"
	_sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub_label.add_theme_font_size_override("font_size", 11)
	_sub_label.add_theme_color_override("font_color", Color(0.62, 0.70, 0.80))
	center_box.add_child(_sub_label)

	# Row of 5 assist / warning icons
	var icons_row := HBoxContainer.new()
	icons_row.alignment = BoxContainer.ALIGNMENT_CENTER
	icons_row.add_theme_constant_override("separation", 5)
	center_box.add_child(icons_row)

	var icon_sz := 20.0
	_icon_abs = _build_icon(ICON_DIR + "icon_abs.png", icon_sz)
	_icon_tcs = _build_icon(ICON_DIR + "icon_tcs.png", icon_sz)
	_icon_handbrake = _build_icon(ICON_DIR + "icon_handbrake.png", icon_sz)
	_icon_headlights = _build_icon(ICON_DIR + "icon_headlights.png", icon_sz)
	_icon_engine = _build_icon(ICON_DIR + "icon_engine.png", icon_sz)
	for ic in [_icon_abs, _icon_tcs, _icon_handbrake, _icon_headlights, _icon_engine]:
		icons_row.add_child(ic)

	# Compact Aux GT Dials (Turbo Boost + Fuel) tucked cleanly along the bottom-left edge of HUD
	if not compact_mode:
		var mini_y := -mini_size - 8.0
		var turbo_pack := _build_gt_dial("turbo", Vector2(cluster_w - mini_size * 2.0 - 18.0, mini_y), mini_size)
		add_child(turbo_pack["root"])
		_turbo_warning = turbo_pack["warning"]
		_turbo_needle = turbo_pack["needle"]
		_turbo_needle.rotation_degrees = MINI_MIN_DEG

		var fuel_pack := _build_gt_dial("fuel", Vector2(cluster_w - mini_size - 8.0, mini_y), mini_size)
		add_child(fuel_pack["root"])
		_fuel_warning = fuel_pack["warning"]
		_fuel_needle = fuel_pack["needle"]
		_fuel_needle.rotation_degrees = MINI_MAX_DEG


func _build_gt_dial(prefix: String, pos: Vector2, sz: float) -> Dictionary:
	var holder := Control.new()
	holder.position = pos
	holder.size = Vector2(sz, sz)

	var bg_tex := _make_layer(GT_DIR + prefix + "_bg.png", sz)
	holder.add_child(bg_tex)

	var ticks_tex := _make_layer(GT_DIR + prefix + "_ticks.png", sz)
	holder.add_child(ticks_tex)

	var warn_tex := _make_layer(GT_DIR + prefix + "_warning.png", sz)
	warn_tex.modulate = Color(1.0, 1.0, 1.0, 0.14)
	holder.add_child(warn_tex)

	var needle_tex := _make_layer(GT_DIR + prefix + "_needle.png", sz)
	needle_tex.pivot_offset = Vector2(sz * 0.5, sz * 0.5)
	holder.add_child(needle_tex)

	var overlay_tex := _make_layer(GT_DIR + prefix + "_overlay.png", sz)
	holder.add_child(overlay_tex)

	return {
		"root": holder,
		"warning": warn_tex,
		"needle": needle_tex,
	}


func _make_layer(tex_path: String, sz: float) -> TextureRect:
	var tr := TextureRect.new()
	tr.size = Vector2(sz, sz)
	tr.position = Vector2.ZERO
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ResourceLoader.exists(tex_path):
		tr.texture = load(tex_path)
	else:
		var abs_path: String = ProjectSettings.globalize_path(tex_path)
		if FileAccess.file_exists(abs_path):
			var img: Image = Image.load_from_file(abs_path)
			if img != null and not img.is_empty():
				img.generate_mipmaps()
				tr.texture = ImageTexture.create_from_image(img)
	return tr


func _build_icon(tex_path: String, sz: float) -> TextureRect:
	var ic := TextureRect.new()
	ic.custom_minimum_size = Vector2(sz, sz)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ResourceLoader.exists(tex_path):
		ic.texture = load(tex_path)
	ic.modulate = Color(1, 1, 1, 0.18)
	return ic


func reset_for_vehicle(vehicle: VehicleController) -> void:
	if vehicle != null and is_instance_valid(vehicle) and vehicle.config != null:
		_disp_rpm = vehicle.drivetrain.rpm if vehicle.drivetrain != null else vehicle.config.idle_rpm
		_disp_speed = vehicle.linear_velocity.length() * 3.6
		_disp_boost = vehicle.drivetrain.turbo_boost_bar if vehicle.drivetrain != null else -0.5
		_disp_fuel = clampf(vehicle.drivetrain.fuel_l / maxf(vehicle.config.fuel_capacity_l, 1.0), 0.0, 1.0) if vehicle.drivetrain != null else 0.70
	else:
		_disp_rpm = 850.0
		_disp_speed = 0.0
		_disp_boost = -0.5
		_disp_fuel = 0.70


func update_telemetry(tel: Dictionary) -> void:
	var rpm: float = float(tel.get("rpm", 850.0))
	var speed_kmh: float = float(tel.get("speed_kmh", 0.0))
	var redline: float = float(tel.get("redline_rpm", 8000.0))
	var boost_bar: float = float(tel.get("boost_bar", 0.0))
	var fuel_frac: float = clampf(float(tel.get("fuel_l", 35.0)) / maxf(float(tel.get("fuel_max_l", 50.0)), 1.0), 0.0, 1.0)

	_disp_rpm = lerpf(_disp_rpm, rpm, 0.36)
	_disp_speed = lerpf(_disp_speed, speed_kmh, 0.36)
	_disp_boost = lerpf(_disp_boost, clampf(boost_bar, -1.0, 2.0), 0.30)
	_disp_fuel = lerpf(_disp_fuel, fuel_frac, 0.20)

	# GT Analog Needles (exact degree sweeps matching gt_analog tick textures)
	if _tach_needle:
		var rpm_t := clampf(_disp_rpm / 8000.0, 0.0, 1.04)
		var redline_jitter := sin(Time.get_ticks_msec() * 0.055) * 1.4 if rpm >= redline * 0.955 else 0.0
		_tach_needle.rotation_degrees = lerpf(TACH_MIN_DEG, TACH_MAX_DEG, rpm_t) + redline_jitter
	if _tach_warning:
		var in_red := rpm >= redline * 0.88
		var blink := (1.0 if fmod(Time.get_ticks_msec() * 0.001 * 10.0, 1.0) > 0.4 else 0.35) if rpm >= redline * 0.96 else 0.90
		_tach_warning.modulate = Color(1.0, 1.0, 1.0, blink if in_red else 0.12)

	if _speedo_needle:
		var spd_t := clampf(_disp_speed / 260.0, 0.0, 1.04)
		_speedo_needle.rotation_degrees = lerpf(SPEEDO_MIN_DEG, SPEEDO_MAX_DEG, spd_t)
	if _speedo_warning:
		_speedo_warning.modulate = Color(1.0, 1.0, 1.0, 0.92 if _disp_speed > 210.0 else 0.08)

	if _turbo_needle:
		var b_t := clampf((_disp_boost + 1.0) / 3.0, 0.0, 1.0)
		_turbo_needle.rotation_degrees = lerpf(MINI_MIN_DEG, MINI_MAX_DEG, b_t)
	if _turbo_warning:
		_turbo_warning.modulate = Color(1.0, 1.0, 1.0, 0.95 if boost_bar > 1.35 else 0.10)

	if _fuel_needle:
		_fuel_needle.rotation_degrees = lerpf(MINI_MIN_DEG, MINI_MAX_DEG, _disp_fuel)
	if _fuel_warning:
		_fuel_warning.modulate = Color(1.0, 1.0, 1.0, 0.95 if fuel_frac < 0.16 else 0.10)

	if _gear_label:
		_gear_label.text = str(tel.get("gear", "1"))
		var near_redline := rpm >= redline * 0.92
		_gear_label.add_theme_color_override("font_color", Color(1.0, 0.24, 0.18) if near_redline else Color(0.98, 0.99, 1.0))

	if _speed_label:
		_speed_label.text = "%03d" % int(round(_disp_speed))

	if _sub_label:
		var mode_str := "AUTO" if bool(tel.get("auto_shift", true)) else "MAN"
		var extra := ""
		if bool(tel.get("vtec", false)):
			extra = " · VTEC"
		elif boost_bar > 0.15:
			extra = " · %.1fB" % boost_bar
		_sub_label.text = "KM/H · %s%s" % [mode_str, extra]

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
