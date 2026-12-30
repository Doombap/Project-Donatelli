class_name SeatPositionPanel
extends PanelContainer

## Minimalist dark per-car Seat Position UI ([F2] while inside a vehicle).
## Saves & loads (fwd_mm, up_mm, pitch_deg, fov_deg) per vehicle preset ID to user://seat_positions.cfg.

const CFG_PATH := "user://seat_positions.cfg"

const PRESETS := {
	"GT3": {"fwd": 35.0, "up": -25.0, "pitch": 2.0, "fov": 52.0},
	"Sokak": {"fwd": 0.0, "up": 0.0, "pitch": 0.0, "fov": 65.0},
	"Ralli": {"fwd": 20.0, "up": 18.0, "pitch": -2.0, "fov": 70.0},
}

var _vehicle: VehicleController = null
var _active_preset: String = "Sokak"

var _fwd_mm: float = 0.0
var _up_mm: float = 0.0
var _pitch_deg: float = 0.0
var _fov_deg: float = 65.0

var _preset_btns: Dictionary = {}
var _diagram: Control
var _fwd_val: Label
var _up_val: Label
var _pitch_val: Label
var _fov_val: Label
var _fwd_slider: HSlider
var _up_slider: HSlider
var _pitch_slider: HSlider
var _fov_slider: HSlider
var _save_btn: Button


func _ready() -> void:
	visible = false
	set_anchors_preset(Control.PRESET_CENTER_LEFT)
	offset_left = 28
	offset_right = 388
	offset_top = -275
	offset_bottom = 275

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.055, 0.058, 0.065, 0.94)
	sb.border_color = Color(0.20, 0.22, 0.25, 0.90)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 24
	sb.content_margin_right = 24
	sb.content_margin_top = 20
	sb.content_margin_bottom = 20
	add_theme_stylebox_override("panel", sb)

	_build_ui()


func set_vehicle(vehicle: VehicleController) -> void:
	_vehicle = vehicle
	if _vehicle != null and is_instance_valid(_vehicle) and _vehicle.config != null:
		_load_for_vehicle(_vehicle.config.id)
		_apply_to_camera()
	else:
		if visible:
			set_panel_visible(false)


func toggle_panel() -> void:
	if _vehicle == null or not is_instance_valid(_vehicle):
		return
	set_panel_visible(not visible)


func set_panel_visible(show_panel: bool) -> void:
	visible = show_panel
	var main_node := get_parent().get_parent() if get_parent() != null else null
	if main_node != null and main_node.has_method("sync_mouse_mode"):
		main_node.sync_mouse_mode()
	elif DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if show_panel else Input.MOUSE_MODE_CAPTURED)


func _unhandled_input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and not event.echo:
		var kc := (event as InputEventKey).physical_keycode if (event as InputEventKey).physical_keycode != 0 else (event as InputEventKey).keycode
		if kc == KEY_ESCAPE:
			set_panel_visible(false)
			get_viewport().set_input_as_handled()


func _build_ui() -> void:
	var root_vb := VBoxContainer.new()
	root_vb.add_theme_constant_override("separation", 12)
	add_child(root_vb)

	# Header
	var hdr_row := HBoxContainer.new()
	root_vb.add_child(hdr_row)

	var title_vb := VBoxContainer.new()
	title_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_vb.add_theme_constant_override("separation", 2)
	hdr_row.add_child(title_vb)

	var sub := Label.new()
	sub.text = "GÖRÜNÜM"
	sub.add_theme_font_size_override("font_size", 10)
	sub.add_theme_color_override("font_color", Color(0.55, 0.58, 0.62))
	title_vb.add_child(sub)

	var ttl := Label.new()
	ttl.text = "Koltuk Pozisyonu"
	ttl.add_theme_font_size_override("font_size", 18)
	ttl.add_theme_color_override("font_color", Color(0.95, 0.96, 0.98))
	title_vb.add_child(ttl)

	var p_row := HBoxContainer.new()
	p_row.add_theme_constant_override("separation", 10)
	p_row.alignment = BoxContainer.ALIGNMENT_END
	hdr_row.add_child(p_row)

	for pname in ["GT3", "Sokak", "Ralli"]:
		var pb := Button.new()
		pb.text = pname
		pb.flat = true
		pb.add_theme_font_size_override("font_size", 12)
		var key: String = pname
		pb.pressed.connect(func(): _apply_preset(key))
		_preset_btns[key] = pb
		p_row.add_child(pb)

	root_vb.add_child(_make_divider())

	# Live seat + FOV vector diagram
	_diagram = _SeatDiagram.new(self)
	_diagram.custom_minimum_size = Vector2(0, 96)
	root_vb.add_child(_diagram)

	# 4 Sliders
	var s1 := _add_slider_row(root_vb, "İleri / Geri", -150.0, 150.0, 1.0, _fwd_mm, func(v: float):
		_fwd_mm = v
		_fwd_val.text = "%+d mm" % int(round(v))
		_active_preset = "Özel"
		_refresh_preset_styles()
		_on_slider_changed()
	)
	_fwd_slider = s1["slider"]
	_fwd_val = s1["val"]

	var s2 := _add_slider_row(root_vb, "Yukarı / Aşağı", -100.0, 100.0, 1.0, _up_mm, func(v: float):
		_up_mm = v
		_up_val.text = "%+d mm" % int(round(v))
		_active_preset = "Özel"
		_refresh_preset_styles()
		_on_slider_changed()
	)
	_up_slider = s2["slider"]
	_up_val = s2["val"]

	var s3 := _add_slider_row(root_vb, "Sırt Açısı", -15.0, 20.0, 0.5, _pitch_deg, func(v: float):
		_pitch_deg = v
		_pitch_val.text = "%+.1f°" % v
		_active_preset = "Özel"
		_refresh_preset_styles()
		_on_slider_changed()
	)
	_pitch_slider = s3["slider"]
	_pitch_val = s3["val"]

	var s4 := _add_slider_row(root_vb, "Görüş Açısı", 40.0, 85.0, 1.0, _fov_deg, func(v: float):
		_fov_deg = v
		_fov_val.text = "%d°" % int(round(v))
		_active_preset = "Özel"
		_refresh_preset_styles()
		_on_slider_changed()
	)
	_fov_slider = s4["slider"]
	_fov_val = s4["val"]

	root_vb.add_child(_make_divider())

	# Footer: SIFIRLA | KAYDET
	var foot := HBoxContainer.new()
	root_vb.add_child(foot)

	var reset_btn := Button.new()
	reset_btn.text = "SIFIRLA"
	reset_btn.flat = true
	reset_btn.add_theme_font_size_override("font_size", 12)
	reset_btn.add_theme_color_override("font_color", Color(0.62, 0.64, 0.68))
	reset_btn.pressed.connect(func(): _apply_preset("Sokak"))
	foot.add_child(reset_btn)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(spacer)

	_save_btn = Button.new()
	_save_btn.text = "KAYDET"
	_save_btn.custom_minimum_size = Vector2(106, 34)
	_save_btn.add_theme_font_size_override("font_size", 12)
	var btn_sb := StyleBoxFlat.new()
	btn_sb.bg_color = Color(0.08, 0.08, 0.09, 1.0)
	btn_sb.border_color = Color(0.75, 0.77, 0.80, 0.90)
	btn_sb.set_border_width_all(1)
	_save_btn.add_theme_stylebox_override("normal", btn_sb)
	_save_btn.pressed.connect(_save_for_current_vehicle)
	foot.add_child(_save_btn)

	_set_values(_fwd_mm, _up_mm, _pitch_deg, _fov_deg)
	_refresh_preset_styles()


func _make_divider() -> ColorRect:
	var line := ColorRect.new()
	line.custom_minimum_size = Vector2(0, 1)
	line.color = Color(0.18, 0.20, 0.23, 0.9)
	return line


func _add_slider_row(parent: VBoxContainer, label_txt: String, min_v: float, max_v: float, step_v: float, init_v: float, cb: Callable) -> Dictionary:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 5)
	parent.add_child(vb)

	var top := HBoxContainer.new()
	vb.add_child(top)

	var lbl := Label.new()
	lbl.text = label_txt
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", Color(0.84, 0.86, 0.89))
	top.add_child(lbl)

	var val_lbl := Label.new()
	val_lbl.add_theme_font_size_override("font_size", 13)
	val_lbl.add_theme_color_override("font_color", Color(0.95, 0.96, 0.98))
	top.add_child(val_lbl)

	var sl := HSlider.new()
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = step_v
	sl.value = init_v
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.22, 0.24, 0.27, 1.0)
	track.content_margin_top = 1
	track.content_margin_bottom = 1
	sl.add_theme_stylebox_override("slider", track)
	sl.value_changed.connect(cb)
	vb.add_child(sl)

	return {"slider": sl, "val": val_lbl}


func _apply_preset(pname: String) -> void:
	if not PRESETS.has(pname):
		return
	_active_preset = pname
	var p: Dictionary = PRESETS[pname]
	_set_values(float(p["fwd"]), float(p["up"]), float(p["pitch"]), float(p["fov"]))
	_refresh_preset_styles()


func _set_values(fwd: float, up: float, pitch: float, fov: float) -> void:
	_fwd_mm = fwd
	_up_mm = up
	_pitch_deg = pitch
	_fov_deg = fov
	_fwd_slider.set_value_no_signal(fwd)
	_up_slider.set_value_no_signal(up)
	_pitch_slider.set_value_no_signal(pitch)
	_fov_slider.set_value_no_signal(fov)
	_fwd_val.text = "%+d mm" % int(round(fwd))
	_up_val.text = "%+d mm" % int(round(up))
	_pitch_val.text = "%+.1f°" % pitch
	_fov_val.text = "%d°" % int(round(fov))
	_on_slider_changed()


func _on_slider_changed() -> void:
	_apply_to_camera()
	if _diagram != null:
		_diagram.queue_redraw()
	if _save_btn != null:
		_save_btn.text = "KAYDET"


func _apply_to_camera() -> void:
	if _vehicle == null or not is_instance_valid(_vehicle):
		return
	if _vehicle.camera_rig != null and _vehicle.camera_rig.has_method("set_seat_calibration"):
		_vehicle.camera_rig.set_seat_calibration(_fwd_mm, _up_mm, _pitch_deg, _fov_deg)


func _refresh_preset_styles() -> void:
	for k in _preset_btns:
		var b: Button = _preset_btns[k]
		var col := Color(0.96, 0.97, 0.99) if k == _active_preset else Color(0.45, 0.48, 0.52)
		b.add_theme_color_override("font_color", col)


func _save_for_current_vehicle() -> void:
	if _vehicle == null or not is_instance_valid(_vehicle) or _vehicle.config == null:
		return
	var cfg := ConfigFile.new()
	cfg.load(CFG_PATH)
	var sec := _vehicle.config.id
	cfg.set_value(sec, "fwd_mm", _fwd_mm)
	cfg.set_value(sec, "up_mm", _up_mm)
	cfg.set_value(sec, "pitch_deg", _pitch_deg)
	cfg.set_value(sec, "fov_deg", _fov_deg)
	cfg.set_value(sec, "preset", _active_preset)
	cfg.save(CFG_PATH)
	if _save_btn != null:
		_save_btn.text = "KAYDEDİLDİ"


func _load_for_vehicle(car_id: String) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CFG_PATH) == OK and cfg.has_section(car_id):
		_active_preset = str(cfg.get_value(car_id, "preset", "Sokak"))
		_set_values(
			float(cfg.get_value(car_id, "fwd_mm", 0.0)),
			float(cfg.get_value(car_id, "up_mm", 0.0)),
			float(cfg.get_value(car_id, "pitch_deg", 0.0)),
			float(cfg.get_value(car_id, "fov_deg", 65.0))
		)
		_refresh_preset_styles()
	else:
		_apply_preset("Sokak")


class _SeatDiagram extends Control:
	var _owner_panel: SeatPositionPanel

	func _init(owner_p: SeatPositionPanel) -> void:
		_owner_panel = owner_p

	func _draw() -> void:
		var cx := size.x * 0.44
		var floor_y := size.y * 0.86
		var line_col := Color(0.85, 0.87, 0.90, 0.90)
		var dim_col := Color(0.32, 0.35, 0.40, 0.85)

		# Floor rail & steering wheel silhouette
		draw_line(Vector2(cx - 85, floor_y), Vector2(cx + 85, floor_y), dim_col, 1.5)
		draw_line(Vector2(cx + 68, floor_y), Vector2(cx + 68, floor_y - 28), dim_col, 2.0)
		draw_line(Vector2(cx + 68, floor_y - 28), Vector2(cx + 52, floor_y - 48), dim_col, 2.0)
		draw_line(Vector2(cx + 44, floor_y - 42), Vector2(cx + 60, floor_y - 54), dim_col, 2.5)

		# Seat offset from sliders
		var sx := cx + (_owner_panel._fwd_mm / 150.0) * 24.0
		var sy := floor_y - 6.0 - (_owner_panel._up_mm / 100.0) * 16.0
		var lean := deg_to_rad(-12.0 + _owner_panel._pitch_deg * 0.5)

		# Seat base
		draw_line(Vector2(sx - 24, sy), Vector2(sx + 20, sy - 4), line_col, 2.0)
		# Seat backrest
		var top_back := Vector2(sx - 24, sy) + Vector2(sin(lean), -cos(lean)) * 46.0
		draw_line(Vector2(sx - 24, sy), top_back, line_col, 2.5)
		# Headrest
		draw_rect(Rect2(top_back + Vector2(-7, -13), Vector2(12, 12)), line_col, false, 1.6)

		# Eye point + FOV cone
		var eye := top_back + Vector2(12, -6)
		draw_circle(eye, 2.8, Color.WHITE)
		var half_fov := deg_to_rad(_owner_panel._fov_deg * 0.35)
		var aim := deg_to_rad(-_owner_panel._pitch_deg * 0.5)
		draw_dashed_line(eye, eye + Vector2(cos(aim - half_fov), sin(aim - half_fov)) * 70.0, dim_col, 1.2, 4.0)
		draw_dashed_line(eye, eye + Vector2(cos(aim + half_fov), sin(aim + half_fov)) * 70.0, dim_col, 1.2, 4.0)
