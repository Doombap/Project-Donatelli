class_name CabinRadialMenu
extends CanvasLayer

## BeamNG-style Gamepad & Keyboard Radial Cockpit Menu
## - Hold [D-Pad Up] (gamepad) or [Tab] (keyboard) while driving to open
## - Aim with Right Stick (gamepad) or mouse cursor
## - Release to execute the highlighted `cabin_cmd` via the central CabinCommand bus.

signal command_selected(cmd: String)
signal radial_state_changed(is_open: bool)

const SLICES: Array[Dictionary] = [
	{"cmd": "media_play_pause", "label": "Oynat / Dur", "short": ">/||", "color": Color(0.56, 0.34, 0.96)},
	{"cmd": "media_next",       "label": "Sonraki",     "short": ">>",   "color": Color(0.46, 0.42, 0.92)},
	{"cmd": "carplay_toggle",   "label": "CarPlay",     "short": "F7",   "color": Color(0.22, 0.62, 0.98)},
	{"cmd": "camera_cycle",     "label": "Kamera",      "short": "CAM",  "color": Color(0.24, 0.78, 0.72)},
	{"cmd": "abs_toggle",       "label": "ABS",         "short": "ABS",  "color": Color(0.95, 0.62, 0.16)},
	{"cmd": "tcs_toggle",       "label": "TCS",         "short": "TCS",  "color": Color(0.18, 0.78, 0.46)},
	{"cmd": "esc_toggle",         "label": "ESC",         "short": "ESC",  "color": Color(0.90, 0.34, 0.28)},
	{"cmd": "speed_steer_toggle", "label": "Hız Direk.",  "short": "SPD",  "color": Color(0.32, 0.72, 0.98)},
	{"cmd": "media_prev",         "label": "Önceki",      "short": "<<",   "color": Color(0.46, 0.42, 0.92)},
]

var _active: bool = false
var _in_vehicle: bool = false
var _selected_idx: int = -1
var _wheel: RadialWheelCanvas
var _hold_source: String = "" ## "pad" or "key"
var _mouse_aim_vec: Vector2 = Vector2.ZERO
var _preferred_pad_id: int = -1


class RadialWheelCanvas extends Control:
	var selected_idx: int = -1
	var fade: float = 0.0

	func _init() -> void:
		set_anchors_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if fade <= 0.01:
			return
		var c := size * 0.5
		var outer_r := 210.0
		var inner_r := 76.0
		var n := SLICES.size()
		var seg_ang := TAU / float(n)
		var font := ThemeDB.fallback_font

		# Soft dark backdrop ring
		draw_circle(c, outer_r + 12.0, Color(0.03, 0.035, 0.045, 0.58 * fade))

		for i in range(n):
			var info: Dictionary = SLICES[i]
			var is_sel := (i == selected_idx)
			# Slice 0 centered straight UP (-PI/2)
			var mid_a := -PI * 0.5 + float(i) * seg_ang
			var a0 := mid_a - seg_ang * 0.46
			var a1 := mid_a + seg_ang * 0.46
			var col: Color = info["color"]
			var r_mid := (inner_r + outer_r) * 0.5
			var arc_col := Color(col.r, col.g, col.b, (0.92 if is_sel else 0.34) * fade)
			var width := (outer_r - inner_r) + (12.0 if is_sel else 0.0)
			draw_arc(c, r_mid + (6.0 if is_sel else 0.0), a0, a1, 24, arc_col, width, true)

			var text_pos := c + Vector2(cos(mid_a), sin(mid_a)) * (r_mid + (6.0 if is_sel else 0.0))
			var short_txt: String = info["short"]
			var s_sz := font.get_string_size(short_txt, HORIZONTAL_ALIGNMENT_CENTER, -1, 18 if is_sel else 15)
			draw_string(font, text_pos + Vector2(-s_sz.x * 0.5, 6.0), short_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 18 if is_sel else 15, Color(1, 1, 1, (1.0 if is_sel else 0.85) * fade))

		# Center hub circle showing active label
		draw_circle(c, inner_r - 6.0, Color(0.06, 0.07, 0.095, 0.94 * fade))
		draw_arc(c, inner_r - 6.0, 0.0, TAU, 48, Color(0.32, 0.38, 0.48, 0.8 * fade), 2.0, true)

		var center_txt := "İPTAL"
		var center_col := Color(0.75, 0.80, 0.88, fade)
		if selected_idx >= 0 and selected_idx < n:
			center_txt = SLICES[selected_idx]["label"]
			var sc: Color = SLICES[selected_idx]["color"]
			center_col = Color(sc.lightened(0.25).r, sc.lightened(0.25).g, sc.lightened(0.25).b, fade)
		var c_sz := font.get_string_size(center_txt, HORIZONTAL_ALIGNMENT_CENTER, -1, 17)
		draw_string(font, c + Vector2(-c_sz.x * 0.5, 6.0), center_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, center_col)


func _ready() -> void:
	layer = 20
	_wheel = RadialWheelCanvas.new()
	_wheel.visible = false
	add_child(_wheel)


func set_in_vehicle(in_car: bool) -> void:
	_in_vehicle = in_car
	if not in_car and _active:
		_close(false)


func set_preferred_pad_id(device_id: int) -> void:
	_preferred_pad_id = device_id


func _unhandled_input(event: InputEvent) -> void:
	if not _in_vehicle:
		return
	if event.is_action_pressed("radial_menu"):
		if not _active:
			var src := "pad" if (event is InputEventJoypadButton or event is InputEventJoypadMotion) else "key"
			_open(src)
		get_viewport().set_input_as_handled()
		return
	elif event.is_action_released("radial_menu"):
		if _active:
			_close(true)
			get_viewport().set_input_as_handled()
		return
	if _active and _hold_source == "key" and event is InputEventMouseMotion:
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			_mouse_aim_vec = (_mouse_aim_vec + (event as InputEventMouseMotion).relative).limit_length(180.0)
			get_viewport().set_input_as_handled()


func _process(dt: float) -> void:
	if not _active:
		return

	var aim := Vector2.ZERO
	if _hold_source == "pad":
		var pads := Input.get_connected_joypads()
		if not pads.is_empty():
			var pid: int = _preferred_pad_id if (_preferred_pad_id >= 0 and _preferred_pad_id in pads) else pads[0]
			var rv := Vector2(
				Input.get_joy_axis(pid, JOY_AXIS_RIGHT_X),
				Input.get_joy_axis(pid, JOY_AXIS_RIGHT_Y)
			)
			if rv.length() > 0.30:
				aim = rv
	else:
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			if _mouse_aim_vec.length() > 26.0:
				aim = _mouse_aim_vec
		else:
			var vp := get_viewport()
			var center := vp.get_visible_rect().size * 0.5
			var d := vp.get_mouse_position() - center
			if d.length() > 38.0:
				aim = d

	if aim.length_squared() > 0.0:
		# Angle 0 straight up (-PI/2), clockwise
		var ang := fposmod(atan2(aim.y, aim.x) + PI * 0.5 + TAU / float(SLICES.size()) * 0.5, TAU)
		_selected_idx = int(floor(ang / (TAU / float(SLICES.size())))) % SLICES.size()
	else:
		_selected_idx = -1

	_wheel.selected_idx = _selected_idx
	_wheel.fade = minf(_wheel.fade + dt * 10.0, 1.0)
	_wheel.queue_redraw()


func _open(source: String) -> void:
	_active = true
	_hold_source = source
	_selected_idx = -1
	_mouse_aim_vec = Vector2.ZERO
	_wheel.visible = true
	_wheel.fade = 0.05
	_wheel.selected_idx = -1
	_wheel.queue_redraw()
	radial_state_changed.emit(true)


func _close(execute: bool) -> void:
	var chosen := _selected_idx
	_active = false
	_hold_source = ""
	_selected_idx = -1
	_mouse_aim_vec = Vector2.ZERO
	_wheel.visible = false
	_wheel.fade = 0.0
	radial_state_changed.emit(false)
	if execute and chosen >= 0 and chosen < SLICES.size():
		command_selected.emit(str(SLICES[chosen]["cmd"]))
