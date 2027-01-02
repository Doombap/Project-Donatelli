extends Node
class_name VehicleInputManager

## Configurable vehicle input manager for Godot 4 supporting:
## - Analog gamepad triggers (throttle/brake) + Left Stick X steering
## - Keyboard + gamepad coexistence without fighting/cancellation
## - Deadzone rescaling, non-linear steering gamma, sensitivity, speed-sensitive attenuation, smoothing
## - Controller auto-detection (Xbox / PlayStation / Nintendo / Generic) & hot-plug connect/disconnect
## - Haptic/rumble feedback (tire slip, road roughness, rev limiter, impacts, shift pulses)
## - Runtime rebinding with ConfigFile persistence (user://vehicle_controls.cfg)

signal controller_changed(connected: bool, device_id: int, controller_name: String, controller_type: String)
signal bindings_changed()
signal rebind_started(action: String, for_gamepad: bool)
signal rebind_completed(action: String, event: InputEvent)
signal rebind_cancelled(action: String)

const ALL_ACTIONS: Array[String] = [
	"throttle",
	"brake",
	"steer_left",
	"steer_right",
	"handbrake",
	"shift_up",
	"shift_down",
	"clutch",
	"camera_toggle",
	"camera_zoom",
	"reset_vehicle",
	"interact",
	"toggle_transmission",
	"toggle_abs",
	"toggle_tcs",
	"toggle_esc",
	"headlights_toggle",
	"hud_toggle",
	"radial_menu",
]

# --- Configurable Tuning (saved/loaded via ConfigFile) ---
@export var config_path: String = "user://vehicle_controls.cfg"
@export var auto_load_config: bool = true
@export var enabled: bool = true

@export_range(0.0, 0.45, 0.01) var stick_deadzone: float = 0.12
@export_range(0.0, 0.35, 0.01) var trigger_deadzone: float = 0.05
@export_range(0.25, 2.0, 0.05) var steer_sensitivity: float = 1.0
@export_range(1.0, 3.0, 0.05) var steer_gamma: float = 1.6
@export_range(0.1, 1.0, 0.02) var speed_steer_min_scale: float = 0.32
@export_range(40.0, 350.0, 5.0) var speed_steer_max_kmh: float = 180.0
@export var use_custom_speed_curve: bool = false
var speed_steer_curve: PackedVector2Array = PackedVector2Array([
	Vector2(0.0, 1.00),
	Vector2(50.0, 0.90),
	Vector2(100.0, 0.72),
	Vector2(150.0, 0.54),
	Vector2(200.0, 0.40),
])
@export_range(1.0, 30.0, 0.5) var steer_smoothing: float = 8.0
@export_range(1.0, 40.0, 0.5) var steer_return_smoothing: float = 14.0
@export_range(1.0, 12.0, 0.25) var keyboard_steer_rate: float = 3.5
@export var initial_bite_boost: float = 1.85 ## Extra turn-in speed in the first ~45% of steering throw
@export var invert_steering: bool = false

# Assetto Corsa-style Mouse Steering (Ctrl+M)
var mouse_steering_enabled: bool = false
@export_range(0.0005, 0.01, 0.0001) var mouse_steer_sensitivity: float = 0.0022
@export var mouse_steer_pedals_enabled: bool = true
var _mouse_steer_accum: float = 0.0
var _mouse_throttle: float = 0.0
var _mouse_brake: float = 0.0

@export var vibration_enabled: bool = true
@export_range(0.0, 1.5, 0.05) var vibration_strength: float = 1.0
@export_range(0.0, 2.0, 0.05) var vib_road_scale: float = 1.0
@export_range(0.0, 2.0, 0.05) var vib_slip_scale: float = 1.0
@export_range(0.0, 2.0, 0.05) var vib_rev_limiter_scale: float = 1.0
@export_range(0.0, 2.0, 0.05) var vib_collision_scale: float = 1.0
@export var preferred_device_id: int = -1

# --- Public Live State ---
var steering: float = 0.0
var raw_steering: float = 0.0
var throttle: float = 0.0
var brake: float = 0.0
var clutch: float = 0.0
var handbrake: bool = false

var active_device_id: int = -1
var controller_connected: bool = false
var controller_name: String = ""
var controller_type: String = "None" # "Xbox", "PlayStation", "Nintendo", "Generic", "None"
var active_input_source: String = "Keyboard" # "Gamepad" or "Keyboard"

var last_rumble_weak: float = 0.0
var last_rumble_strong: float = 0.0

# --- Internal State ---
var _is_rebinding: bool = false
var _rebind_action: String = ""
var _rebind_for_gamepad: bool = true
var _pulse_weak: float = 0.0
var _pulse_strong: float = 0.0
var _pulse_timer: float = 0.0
var _was_vibrating: bool = false
var _sim_axes: Dictionary = {} # axis_index -> float (populated via inject_simulated_axis or tests)
var _sim_device_override: bool = false


func _ready() -> void:
	ensure_default_actions()
	if not Input.joy_connection_changed.is_connected(_on_joy_connection_changed):
		Input.joy_connection_changed.connect(_on_joy_connection_changed)
	if auto_load_config and FileAccess.file_exists(config_path):
		load_config(config_path)
	_refresh_connected_controllers()


func _exit_tree() -> void:
	if Input.joy_connection_changed.is_connected(_on_joy_connection_changed):
		Input.joy_connection_changed.disconnect(_on_joy_connection_changed)
	if enabled and _was_vibrating and controller_connected and active_device_id >= 0:
		Input.stop_joy_vibration(active_device_id)


func _input(event: InputEvent) -> void:
	if not enabled:
		return
	if _is_rebinding:
		_handle_rebind_input(event)
		return

	# Assetto Corsa-style mouse steering accumulation (only while mouse is captured so UI clicks never steer)
	if mouse_steering_enabled and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		if event is InputEventMouseMotion:
			var mm := event as InputEventMouseMotion
			var sens := mouse_steer_sensitivity * clampf(steer_sensitivity, 0.25, 2.0)
			# Godot steering convention: +1 = LEFT, -1 = RIGHT
			_mouse_steer_accum = clampf(_mouse_steer_accum - mm.relative.x * sens, -1.0, 1.0)
			active_input_source = "Mouse"
		elif event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.pressed and mb.button_index == MOUSE_BUTTON_MIDDLE:
				_mouse_steer_accum = 0.0

	# Track last active input source cleanly without conflicting axes.
	if event is InputEventJoypadMotion:
		var jm := event as InputEventJoypadMotion
		if jm.axis == JOY_AXIS_LEFT_X and absf(jm.axis_value) > stick_deadzone:
			active_input_source = "Gamepad"
		elif (jm.axis == JOY_AXIS_TRIGGER_RIGHT or jm.axis == JOY_AXIS_TRIGGER_LEFT) and jm.axis_value > trigger_deadzone:
			active_input_source = "Gamepad"
	elif event is InputEventJoypadButton and event.pressed:
		active_input_source = "Gamepad"
	elif event is InputEventKey and event.pressed and not event.echo:
		if _is_key_bound_to_vehicle(event as InputEventKey):
			active_input_source = "Keyboard"


func _is_key_bound_to_vehicle(key_event: InputEventKey) -> bool:
	for action_name in ALL_ACTIONS:
		if not InputMap.has_action(action_name):
			continue
		for ev in InputMap.action_get_events(action_name):
			if ev is InputEventKey:
				var ke := ev as InputEventKey
				var code_a := key_event.physical_keycode if key_event.physical_keycode != 0 else key_event.keycode
				var code_b := ke.physical_keycode if ke.physical_keycode != 0 else ke.keycode
				if code_a != 0 and code_a == code_b:
					return true
	return false


# --- Action Registration & Defaults ---

func ensure_default_actions() -> void:
	var defaults := _get_default_bindings()
	for action_name in defaults.keys():
		if not InputMap.has_action(action_name):
			var dz := 0.12 if action_name in ["steer_left", "steer_right"] else (0.05 if action_name in ["throttle", "brake"] else 0.5)
			InputMap.add_action(action_name, dz)
		var existing := InputMap.action_get_events(action_name)
		if existing.is_empty():
			for ev in defaults[action_name]:
				InputMap.action_add_event(action_name, ev)


func _get_default_bindings() -> Dictionary:
	return {
		"throttle": [
			_make_key(KEY_W), _make_key(KEY_UP),
			_make_joy_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0),
		],
		"brake": [
			_make_key(KEY_S), _make_key(KEY_DOWN),
			_make_joy_axis(JOY_AXIS_TRIGGER_LEFT, 1.0),
		],
		"steer_left": [
			_make_key(KEY_A), _make_key(KEY_LEFT),
			_make_joy_axis(JOY_AXIS_LEFT_X, -1.0),
		],
		"steer_right": [
			_make_key(KEY_D), _make_key(KEY_RIGHT),
			_make_joy_axis(JOY_AXIS_LEFT_X, 1.0),
		],
		"handbrake": [
			_make_key(KEY_SPACE),
			_make_joy_btn(JOY_BUTTON_B),
		],
		"shift_up": [
			_make_key(KEY_E),
			_make_joy_btn(JOY_BUTTON_RIGHT_SHOULDER),
		],
		"shift_down": [
			_make_key(KEY_Q),
			_make_joy_btn(JOY_BUTTON_LEFT_SHOULDER),
		],
		"clutch": [
			_make_key(KEY_SHIFT),
			_make_joy_btn(JOY_BUTTON_X),
		],
		"camera_toggle": [
			_make_key(KEY_C),
			_make_joy_btn(JOY_BUTTON_BACK),
			_make_joy_btn(JOY_BUTTON_RIGHT_STICK),
		],
		"camera_zoom": [
			_make_key(KEY_Z),
			_make_joy_btn(JOY_BUTTON_DPAD_DOWN),
		],
		"reset_vehicle": [
			_make_key(KEY_R),
		],
		"interact": [
			_make_key(KEY_F),
			_make_joy_btn(JOY_BUTTON_Y),
		],
		"toggle_transmission": [
			_make_key(KEY_M),
		],
		"toggle_abs": [
			_make_key(KEY_B),
		],
		"toggle_tcs": [
			_make_key(KEY_X),
		],
		"toggle_esc": [
			_make_key(KEY_V),
		],
		"headlights_toggle": [
			_make_key(KEY_L),
		],
		"hud_toggle": [
			_make_key(KEY_H),
		],
		"radial_menu": [
			_make_key(KEY_TAB),
			_make_joy_btn(JOY_BUTTON_DPAD_UP),
		],
	}


static func _make_key(physical_code: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = physical_code
	ev.device = -1
	return ev


static func _make_joy_btn(btn: JoyButton) -> InputEventJoypadButton:
	var ev := InputEventJoypadButton.new()
	ev.button_index = btn
	ev.device = -1
	return ev


static func _make_joy_axis(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var ev := InputEventJoypadMotion.new()
	ev.axis = axis
	ev.axis_value = value
	ev.device = -1
	return ev


# --- Controller Detection & Hot-Plug ---

static func detect_controller_type(joy_name: String) -> String:
	var n := joy_name.to_lower()
	if "xbox" in n or "xinput" in n or "microsoft" in n:
		return "Xbox"
	if "playstation" in n or "dualshock" in n or "dualsense" in n or "sony" in n or "ps4" in n or "ps5" in n or "ps3" in n:
		return "PlayStation"
	if "nintendo" in n or "switch" in n or "pro controller" in n or "joy-con" in n:
		return "Nintendo"
	if n.is_empty():
		return "None"
	return "Generic"


func _refresh_connected_controllers() -> void:
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		_set_disconnected()
		return
	var target_id: int = pads[0]
	if preferred_device_id >= 0 and preferred_device_id in pads:
		target_id = preferred_device_id
	_set_connected(target_id, Input.get_joy_name(target_id))


func _set_connected(device_id: int, joy_name: String) -> void:
	active_device_id = device_id
	controller_connected = true
	controller_name = joy_name if not joy_name.is_empty() else ("Controller #%d" % device_id)
	controller_type = detect_controller_type(controller_name)
	controller_changed.emit(true, active_device_id, controller_name, controller_type)


func _set_disconnected() -> void:
	if active_device_id >= 0:
		Input.stop_joy_vibration(active_device_id)
	active_device_id = -1
	controller_connected = false
	controller_name = ""
	controller_type = "None"
	_sim_device_override = false
	_sim_axes.clear()
	steering = 0.0
	raw_steering = 0.0
	throttle = 0.0
	brake = 0.0
	clutch = 0.0
	handbrake = false
	last_rumble_weak = 0.0
	last_rumble_strong = 0.0
	_was_vibrating = false
	active_input_source = "Keyboard"
	controller_changed.emit(false, -1, "", "None")


func _on_joy_connection_changed(device: int, connected: bool) -> void:
	if connected:
		if not controller_connected or device == preferred_device_id:
			_set_connected(device, Input.get_joy_name(device))
	else:
		if device == active_device_id:
			Input.stop_joy_vibration(device)
			_sim_axes.clear()
			steering = 0.0
			raw_steering = 0.0
			throttle = 0.0
			brake = 0.0
			clutch = 0.0
			handbrake = false
			last_rumble_weak = 0.0
			last_rumble_strong = 0.0
			_was_vibrating = false
			var remaining := Input.get_connected_joypads()
			remaining.erase(device)
			if remaining.is_empty():
				_set_disconnected()
			else:
				var next_id: int = remaining[0]
				if preferred_device_id >= 0 and preferred_device_id in remaining:
					next_id = preferred_device_id
				_set_connected(next_id, Input.get_joy_name(next_id))


# --- Analog Reading, Deadzone, Curve, Speed-Sensitive Steering ---

func apply_deadzone(value: float, dz: float) -> float:
	var mag := absf(value)
	if mag <= dz:
		return 0.0
	return signf(value) * clampf((mag - dz) / maxf(1.0 - dz, 0.001), 0.0, 1.0)


func sample_speed_steer_curve(speed_kmh: float) -> float:
	var n := speed_steer_curve.size()
	if n == 0:
		return 1.0
	var s := maxf(speed_kmh, 0.0)
	if s <= speed_steer_curve[0].x:
		return clampf(speed_steer_curve[0].y, 0.15, 1.0)
	if s >= speed_steer_curve[n - 1].x:
		return clampf(speed_steer_curve[n - 1].y, 0.15, 1.0)
	for i in range(n - 1):
		var a := speed_steer_curve[i]
		var b := speed_steer_curve[i + 1]
		if s >= a.x and s <= b.x:
			var t := (s - a.x) / maxf(b.x - a.x, 0.001)
			return clampf(lerpf(a.y, b.y, t), 0.15, 1.0)
	return 1.0


func set_speed_steer_curve_point(index: int, scale_val: float) -> void:
	if index < 0 or index >= speed_steer_curve.size():
		return
	var pt := speed_steer_curve[index]
	speed_steer_curve[index] = Vector2(pt.x, clampf(scale_val, 0.15, 1.0))
	use_custom_speed_curve = true


func reset_speed_steer_curve() -> void:
	speed_steer_curve = PackedVector2Array([
		Vector2(0.0, 1.00),
		Vector2(50.0, 0.90),
		Vector2(100.0, 0.72),
		Vector2(150.0, 0.54),
		Vector2(200.0, 0.40),
	])
	use_custom_speed_curve = false


func get_effective_speed_scale(speed_kmh: float) -> float:
	if use_custom_speed_curve and speed_kmh > 0.01:
		return sample_speed_steer_curve(speed_kmh)
	var ref_kmh := maxf(speed_steer_max_kmh * 0.30, 35.0)
	return clampf(1.0 / (1.0 + pow(maxf(speed_kmh, 0.0) / ref_kmh, 1.30)), speed_steer_min_scale, 1.0)


func shape_steering(norm_val: float, _speed_kmh: float) -> float:
	# Sensitivity & speed curve control TURN RATE (speed), NOT max steering lock!
	# Full stick input (1.0) always reaches full steering angle (1.0).
	var v := -norm_val if invert_steering else norm_val
	var curved := signf(v) * pow(absf(v), maxf(steer_gamma, 1.0))
	return clampf(curved, -1.0, 1.0)


func inject_simulated_axis(axis: int, value: float) -> void:
	_sim_axes[axis] = value
	_sim_device_override = true
	if not controller_connected:
		controller_connected = true
		active_device_id = 0
		controller_name = "Simulated Gamepad"
		controller_type = "Xbox"


func clear_simulated_axes() -> void:
	_sim_axes.clear()
	_sim_device_override = false


func _read_joy_axis(axis: int) -> float:
	if _sim_axes.has(axis):
		return float(_sim_axes[axis])
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		return 0.0
	if not controller_connected or active_device_id not in pads:
		_refresh_connected_controllers()
	if preferred_device_id >= 0 and preferred_device_id in pads:
		return Input.get_joy_axis(preferred_device_id, axis)
	# Pick the strongest active reading across all connected pads (handles Steam Input / DS4Windows virtual slots)
	var best_val := 0.0
	for id in pads:
		var v := Input.get_joy_axis(id, axis)
		if absf(v) > absf(best_val):
			best_val = v
			if active_device_id != id and absf(v) > 0.20:
				_set_connected(id, Input.get_joy_name(id))
	return best_val


func _get_action_keyboard_strength(action_name: String) -> float:
	if not InputMap.has_action(action_name):
		return 0.0
	for ev in InputMap.action_get_events(action_name):
		if ev is InputEventKey:
			var ke := ev as InputEventKey
			if ke.physical_keycode != 0:
				if Input.is_physical_key_pressed(ke.physical_keycode):
					return 1.0
			elif ke.keycode != 0:
				if Input.is_key_pressed(ke.keycode):
					return 1.0
	return 0.0


func _get_bound_joy_axis_strength(action_name: String) -> float:
	if not InputMap.has_action(action_name):
		return 0.0
	var pads := Input.get_connected_joypads()
	if pads.is_empty() and not _sim_device_override:
		return 0.0
	var best := 0.0
	for ev in InputMap.action_get_events(action_name):
		if ev is InputEventJoypadMotion:
			var jm := ev as InputEventJoypadMotion
			var raw := _read_joy_axis(jm.axis)
			# Circular thumbstick gate compensation on horizontal steering: prevents ~15-20% steering drop
			# when pushing stick against the rim at a slight diagonal (e.g. LX=0.88, LY=0.45).
			if jm.axis == JOY_AXIS_LEFT_X and not _sim_device_override and absf(raw) > 0.20:
				var ly := _read_joy_axis(JOY_AXIS_LEFT_Y)
				var radial_mag := sqrt(raw * raw + ly * ly)
				# Smooth circular-rim compensation (continuous smoothstep — zero step-cliff discontinuity!)
				var rim_blend := smoothstep(0.55, 0.92, radial_mag)
				var horiz_ratio := absf(raw) / maxf(absf(ly), 0.001)
				var horiz_blend := smoothstep(0.65, 1.15, horiz_ratio)
				var boost_w := rim_blend * horiz_blend
				if boost_w > 0.001:
					var target_mag := minf(absf(raw) / maxf(absf(raw) / maxf(radial_mag, 0.001), 0.78), 1.0)
					raw = signf(raw) * lerpf(absf(raw), target_mag, boost_w)
			var directional := raw * signf(jm.axis_value) if absf(jm.axis_value) > 0.001 else raw
			if directional > 0.0:
				var dz := stick_deadzone if jm.axis in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y, JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y] else trigger_deadzone
				best = maxf(best, apply_deadzone(directional, dz))
		elif ev is InputEventJoypadButton:
			var jb := ev as InputEventJoypadButton
			for id in pads:
				if Input.is_joy_button_pressed(id, jb.button_index):
					best = 1.0
					break
	return clampf(best, 0.0, 1.0)


func set_mouse_steering(enabled: bool) -> void:
	mouse_steering_enabled = enabled
	_mouse_steer_accum = 0.0
	_mouse_throttle = 0.0
	_mouse_brake = 0.0
	if enabled:
		active_input_source = "Mouse"
	else:
		active_input_source = "Gamepad" if controller_connected else "Keyboard"


func center_mouse_steering() -> void:
	_mouse_steer_accum = 0.0


func update_input(delta: float, speed_kmh: float) -> void:
	# Steering: keep mouse, keyboard, and gamepad separate so they never cancel or fight.
	var kb_steer := _get_action_keyboard_strength("steer_left") - _get_action_keyboard_strength("steer_right")
	var joy_left := _get_bound_joy_axis_strength("steer_left")
	var joy_right := _get_bound_joy_axis_strength("steer_right")
	var joy_steer := joy_left - joy_right

	var sens_mult := clampf(steer_sensitivity * get_effective_speed_scale(speed_kmh), 0.15, 2.0)
	var return_mult := lerpf(1.0, sens_mult, 0.35)

	if mouse_steering_enabled:
		active_input_source = "Mouse"
		var mv := -_mouse_steer_accum if invert_steering else _mouse_steer_accum
		raw_steering = mv
		# Subtle non-linearity around center for high-speed precision while preserving 1:1 full lock
		var mouse_gamma := lerpf(1.0, maxf(steer_gamma, 1.0), 0.30)
		var target_mouse := signf(mv) * pow(absf(mv), mouse_gamma)
		steering = move_toward(steering, clampf(target_mouse, -1.0, 1.0), delta * 28.0)
	elif absf(kb_steer) > 0.01:
		active_input_source = "Keyboard"
		raw_steering = -kb_steer if invert_steering else kb_steer
		var target_kb := shape_steering(kb_steer, speed_kmh)
		var bite_kb := lerpf(initial_bite_boost, 1.0, smoothstep(0.10, 0.48, absf(steering))) if absf(target_kb) >= absf(steering) else 1.0
		var kb_rate := keyboard_steer_rate * (sens_mult * bite_kb if absf(target_kb) >= absf(steering) else return_mult)
		steering = move_toward(steering, target_kb, delta * kb_rate)
	elif absf(joy_steer) > 0.001:
		active_input_source = "Gamepad"
		raw_steering = -joy_steer if invert_steering else joy_steer
		var target_joy := shape_steering(joy_steer, speed_kmh)
		var bite_joy := lerpf(initial_bite_boost, 1.0, smoothstep(0.10, 0.48, absf(steering))) if absf(target_joy) >= absf(steering) else 1.0
		var rate := (steer_smoothing * sens_mult * bite_joy) if absf(target_joy) >= absf(steering) else (steer_return_smoothing * return_mult)
		steering = move_toward(steering, target_joy, delta * rate)
	else:
		raw_steering = 0.0
		steering = move_toward(steering, 0.0, delta * steer_return_smoothing * return_mult)

	# Optional Assetto Corsa mouse pedals (LMB = Throttle, RMB = Brake) when mouse is captured
	if mouse_steering_enabled and mouse_steer_pedals_enabled and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		var lmb := 1.0 if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) else 0.0
		var rmb := 1.0 if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT) else 0.0
		_mouse_throttle = move_toward(_mouse_throttle, lmb, delta * (4.8 if lmb > _mouse_throttle else 8.5))
		_mouse_brake = move_toward(_mouse_brake, rmb, delta * (5.2 if rmb > _mouse_brake else 9.0))
	else:
		_mouse_throttle = move_toward(_mouse_throttle, 0.0, delta * 10.0)
		_mouse_brake = move_toward(_mouse_brake, 0.0, delta * 10.0)

	# Analog triggers + keyboard + mouse pedals coexistence via max()
	var joy_throttle := _get_bound_joy_axis_strength("throttle")
	var kb_throttle := _get_action_keyboard_strength("throttle")
	throttle = maxf(maxf(joy_throttle, kb_throttle), _mouse_throttle)

	var joy_brake := _get_bound_joy_axis_strength("brake")
	var kb_brake := _get_action_keyboard_strength("brake")
	brake = maxf(maxf(joy_brake, kb_brake), _mouse_brake)

	var joy_clutch := _get_bound_joy_axis_strength("clutch")
	var kb_clutch := _get_action_keyboard_strength("clutch")
	clutch = maxf(joy_clutch, kb_clutch)

	handbrake = Input.is_action_pressed("handbrake")


# --- Haptic / Rumble Feedback ---

func trigger_rumble_pulse(weak: float, strong: float, duration: float = 0.1) -> void:
	_pulse_weak = maxf(_pulse_weak, clampf(weak, 0.0, 1.0))
	_pulse_strong = maxf(_pulse_strong, clampf(strong, 0.0, 1.0))
	_pulse_timer = maxf(_pulse_timer, duration)


func update_haptics(delta: float, speed_kmh: float, tire_slip: float, rev_limiter: bool, impact_g: float = 0.0, road_roughness: float = 0.3) -> void:
	if _pulse_timer > 0.0:
		_pulse_timer -= delta
		if _pulse_timer <= 0.0:
			_pulse_weak = 0.0
			_pulse_strong = 0.0

	if not vibration_enabled or not controller_connected or active_device_id < 0:
		last_rumble_weak = 0.0
		last_rumble_strong = 0.0
		if _was_vibrating and active_device_id >= 0:
			Input.stop_joy_vibration(active_device_id)
		_was_vibrating = false
		return

	var speed_factor := clampf(speed_kmh / 180.0, 0.0, 1.0)
	var road_weak := speed_factor * 0.28 * clampf(road_roughness, 0.0, 2.0) * vib_road_scale
	var rev_weak := (0.62 * vib_rev_limiter_scale) if rev_limiter else 0.0
	var slip_weak := clampf(tire_slip, 0.0, 1.0) * 0.35 * vib_slip_scale
	var slip_strong := clampf(tire_slip, 0.0, 1.0) * 0.82 * vib_slip_scale
	var col_strong := clampf(impact_g / 4.5, 0.0, 1.0) * 1.0 * vib_collision_scale

	var weak := clampf(rev_weak + road_weak + slip_weak + _pulse_weak, 0.0, 1.0) * vibration_strength
	var strong := clampf(maxf(slip_strong, col_strong) + _pulse_strong, 0.0, 1.0) * vibration_strength
	last_rumble_weak = clampf(weak, 0.0, 1.0)
	last_rumble_strong = clampf(strong, 0.0, 1.0)

	if weak > 0.02 or strong > 0.02:
		if not _sim_device_override:
			Input.start_joy_vibration(active_device_id, weak, strong, 0.12)
		_was_vibrating = true
	elif _was_vibrating:
		if not _sim_device_override:
			Input.stop_joy_vibration(active_device_id)
		_was_vibrating = false


# --- Runtime Rebinding ---

func is_rebinding() -> bool:
	return _is_rebinding


func get_rebind_action() -> String:
	return _rebind_action


func start_rebind(action_name: String, for_gamepad: bool = true) -> void:
	if not InputMap.has_action(action_name):
		push_warning("VehicleInputManager: Cannot rebind unknown action '%s'" % action_name)
		return
	_is_rebinding = true
	_rebind_action = action_name
	_rebind_for_gamepad = for_gamepad
	rebind_started.emit(action_name, for_gamepad)


func cancel_rebind() -> void:
	if not _is_rebinding:
		return
	var act := _rebind_action
	_is_rebinding = false
	_rebind_action = ""
	rebind_cancelled.emit(act)


func _handle_rebind_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and (event as InputEventKey).physical_keycode == KEY_ESCAPE:
		cancel_rebind()
		if get_viewport() != null:
			get_viewport().set_input_as_handled()
		return

	var accepted: InputEvent = null
	if _rebind_for_gamepad:
		if event is InputEventJoypadButton and event.pressed:
			var jb := InputEventJoypadButton.new()
			jb.button_index = (event as InputEventJoypadButton).button_index
			jb.device = -1
			accepted = jb
		elif event is InputEventJoypadMotion and absf((event as InputEventJoypadMotion).axis_value) > 0.55:
			var jm := InputEventJoypadMotion.new()
			jm.axis = (event as InputEventJoypadMotion).axis
			jm.axis_value = signf((event as InputEventJoypadMotion).axis_value)
			jm.device = -1
			accepted = jm
	else:
		if event is InputEventKey and event.pressed and not event.echo:
			var ke := InputEventKey.new()
			var src := event as InputEventKey
			ke.physical_keycode = src.physical_keycode if src.physical_keycode != 0 else src.keycode
			ke.device = -1
			accepted = ke

	if accepted == null:
		return

	_replace_action_binding(_rebind_action, accepted, _rebind_for_gamepad)
	var done_action := _rebind_action
	_is_rebinding = false
	_rebind_action = ""
	save_config(config_path)
	rebind_completed.emit(done_action, accepted)
	bindings_changed.emit()
	if get_viewport() != null:
		get_viewport().set_input_as_handled()


func _replace_action_binding(action_name: String, new_event: InputEvent, for_gamepad: bool) -> void:
	var kept: Array[InputEvent] = []
	for ev in InputMap.action_get_events(action_name):
		var is_pad := ev is InputEventJoypadButton or ev is InputEventJoypadMotion
		if for_gamepad and not is_pad:
			kept.append(ev)
		elif not for_gamepad and is_pad:
			kept.append(ev)
	InputMap.action_erase_events(action_name)
	for ev in kept:
		InputMap.action_add_event(action_name, ev)
	InputMap.action_add_event(action_name, new_event)


# --- ConfigFile Persistence ---

func save_config(path: String = config_path) -> Error:
	var cfg := ConfigFile.new()
	cfg.set_value("tuning", "stick_deadzone", stick_deadzone)
	cfg.set_value("tuning", "trigger_deadzone", trigger_deadzone)
	cfg.set_value("tuning", "steer_sensitivity", steer_sensitivity)
	cfg.set_value("tuning", "use_custom_speed_curve", use_custom_speed_curve)
	var curve_ys: Array = []
	for pt in speed_steer_curve:
		curve_ys.append(pt.y)
	cfg.set_value("tuning", "speed_steer_curve_ys", curve_ys)
	cfg.set_value("tuning", "steer_gamma", steer_gamma)
	cfg.set_value("tuning", "speed_steer_min_scale", speed_steer_min_scale)
	cfg.set_value("tuning", "speed_steer_max_kmh", speed_steer_max_kmh)
	cfg.set_value("tuning", "steer_smoothing", steer_smoothing)
	cfg.set_value("tuning", "steer_return_smoothing", steer_return_smoothing)
	cfg.set_value("tuning", "keyboard_steer_rate", keyboard_steer_rate)
	cfg.set_value("tuning", "invert_steering", invert_steering)
	cfg.set_value("tuning", "vibration_enabled", vibration_enabled)
	cfg.set_value("tuning", "vibration_strength", vibration_strength)
	cfg.set_value("tuning", "vib_road_scale", vib_road_scale)
	cfg.set_value("tuning", "vib_slip_scale", vib_slip_scale)
	cfg.set_value("tuning", "vib_rev_limiter_scale", vib_rev_limiter_scale)
	cfg.set_value("tuning", "vib_collision_scale", vib_collision_scale)
	cfg.set_value("tuning", "preferred_device_id", preferred_device_id)

	for action_name in ALL_ACTIONS:
		if not InputMap.has_action(action_name):
			continue
		var serialized: Array = []
		for ev in InputMap.action_get_events(action_name):
			var d := _serialize_event(ev)
			if not d.is_empty():
				serialized.append(d)
		cfg.set_value("bindings", action_name, serialized)

	return cfg.save(path)


func load_config(path: String = config_path) -> Error:
	var cfg := ConfigFile.new()
	var err := cfg.load(path)
	if err != OK:
		return err

	stick_deadzone = float(cfg.get_value("tuning", "stick_deadzone", stick_deadzone))
	trigger_deadzone = float(cfg.get_value("tuning", "trigger_deadzone", trigger_deadzone))
	steer_sensitivity = float(cfg.get_value("tuning", "steer_sensitivity", steer_sensitivity))
	use_custom_speed_curve = bool(cfg.get_value("tuning", "use_custom_speed_curve", use_custom_speed_curve))
	var saved_ys = cfg.get_value("tuning", "speed_steer_curve_ys", [])
	if saved_ys is Array and saved_ys.size() == speed_steer_curve.size():
		for i in range(speed_steer_curve.size()):
			var pt := speed_steer_curve[i]
			speed_steer_curve[i] = Vector2(pt.x, clampf(float(saved_ys[i]), 0.15, 1.0))
	steer_gamma = float(cfg.get_value("tuning", "steer_gamma", steer_gamma))
	speed_steer_min_scale = float(cfg.get_value("tuning", "speed_steer_min_scale", speed_steer_min_scale))
	speed_steer_max_kmh = float(cfg.get_value("tuning", "speed_steer_max_kmh", speed_steer_max_kmh))
	steer_smoothing = float(cfg.get_value("tuning", "steer_smoothing", steer_smoothing))
	steer_return_smoothing = float(cfg.get_value("tuning", "steer_return_smoothing", steer_return_smoothing))
	keyboard_steer_rate = float(cfg.get_value("tuning", "keyboard_steer_rate", keyboard_steer_rate))
	invert_steering = bool(cfg.get_value("tuning", "invert_steering", invert_steering))
	vibration_enabled = bool(cfg.get_value("tuning", "vibration_enabled", vibration_enabled))
	vibration_strength = float(cfg.get_value("tuning", "vibration_strength", vibration_strength))
	vib_road_scale = float(cfg.get_value("tuning", "vib_road_scale", vib_road_scale))
	vib_slip_scale = float(cfg.get_value("tuning", "vib_slip_scale", vib_slip_scale))
	vib_rev_limiter_scale = float(cfg.get_value("tuning", "vib_rev_limiter_scale", vib_rev_limiter_scale))
	vib_collision_scale = float(cfg.get_value("tuning", "vib_collision_scale", vib_collision_scale))
	preferred_device_id = int(cfg.get_value("tuning", "preferred_device_id", preferred_device_id))

	if cfg.has_section("bindings"):
		for action_name in ALL_ACTIONS:
			if not cfg.has_section_key("bindings", action_name):
				continue
			var arr: Array = cfg.get_value("bindings", action_name, [])
			if arr.is_empty():
				continue
			if not InputMap.has_action(action_name):
				InputMap.add_action(action_name)
			InputMap.action_erase_events(action_name)
			for item in arr:
				if typeof(item) == TYPE_DICTIONARY:
					var ev := _deserialize_event(item as Dictionary)
					if ev != null:
						InputMap.action_add_event(action_name, ev)

	bindings_changed.emit()
	return OK


func load_user_preferences(path: String = config_path) -> Error:
	# Reload user-level preferences (sensitivity, deadzones, custom speed curve, haptics)
	# without clobbering per-vehicle rack tuning or re-mutating InputMap.
	var cfg := ConfigFile.new()
	var err := cfg.load(path)
	if err != OK:
		return err
	stick_deadzone = float(cfg.get_value("tuning", "stick_deadzone", stick_deadzone))
	trigger_deadzone = float(cfg.get_value("tuning", "trigger_deadzone", trigger_deadzone))
	steer_sensitivity = float(cfg.get_value("tuning", "steer_sensitivity", steer_sensitivity))
	use_custom_speed_curve = bool(cfg.get_value("tuning", "use_custom_speed_curve", use_custom_speed_curve))
	var saved_ys = cfg.get_value("tuning", "speed_steer_curve_ys", [])
	if saved_ys is Array and saved_ys.size() == speed_steer_curve.size():
		for i in range(speed_steer_curve.size()):
			var pt := speed_steer_curve[i]
			speed_steer_curve[i] = Vector2(pt.x, clampf(float(saved_ys[i]), 0.15, 1.0))
	invert_steering = bool(cfg.get_value("tuning", "invert_steering", invert_steering))
	vibration_enabled = bool(cfg.get_value("tuning", "vibration_enabled", vibration_enabled))
	vibration_strength = float(cfg.get_value("tuning", "vibration_strength", vibration_strength))
	vib_road_scale = float(cfg.get_value("tuning", "vib_road_scale", vib_road_scale))
	vib_slip_scale = float(cfg.get_value("tuning", "vib_slip_scale", vib_slip_scale))
	vib_rev_limiter_scale = float(cfg.get_value("tuning", "vib_rev_limiter_scale", vib_rev_limiter_scale))
	vib_collision_scale = float(cfg.get_value("tuning", "vib_collision_scale", vib_collision_scale))
	preferred_device_id = int(cfg.get_value("tuning", "preferred_device_id", preferred_device_id))
	return OK


func reset_to_defaults() -> void:
	stick_deadzone = 0.12
	trigger_deadzone = 0.05
	steer_sensitivity = 1.0
	reset_speed_steer_curve()
	steer_gamma = 1.6
	speed_steer_min_scale = 0.32
	speed_steer_max_kmh = 180.0
	steer_smoothing = 8.0
	steer_return_smoothing = 14.0
	keyboard_steer_rate = 3.5
	invert_steering = false
	vibration_enabled = true
	vibration_strength = 1.0
	vib_road_scale = 1.0
	vib_slip_scale = 1.0
	vib_rev_limiter_scale = 1.0
	vib_collision_scale = 1.0
	preferred_device_id = -1

	var defaults := _get_default_bindings()
	for action_name in defaults.keys():
		if not InputMap.has_action(action_name):
			InputMap.add_action(action_name)
		InputMap.action_erase_events(action_name)
		for ev in defaults[action_name]:
			InputMap.action_add_event(action_name, ev)

	save_config(config_path)
	bindings_changed.emit()


static func _serialize_event(ev: InputEvent) -> Dictionary:
	if ev is InputEventKey:
		var ke := ev as InputEventKey
		var code := ke.physical_keycode if ke.physical_keycode != 0 else ke.keycode
		return {"type": "key", "code": int(code)}
	if ev is InputEventJoypadButton:
		return {"type": "joy_btn", "button": int((ev as InputEventJoypadButton).button_index)}
	if ev is InputEventJoypadMotion:
		var jm := ev as InputEventJoypadMotion
		return {"type": "joy_axis", "axis": int(jm.axis), "value": float(jm.axis_value)}
	return {}


static func _deserialize_event(d: Dictionary) -> InputEvent:
	var t := str(d.get("type", ""))
	if t == "key":
		return _make_key(int(d.get("code", 0)) as Key)
	if t == "joy_btn":
		return _make_joy_btn(int(d.get("button", 0)) as JoyButton)
	if t == "joy_axis":
		return _make_joy_axis(int(d.get("axis", 0)) as JoyAxis, float(d.get("value", 1.0)))
	return null


# --- Human-Readable Binding Labels ---

func get_binding_label(action_name: String, for_gamepad: bool) -> String:
	if not InputMap.has_action(action_name):
		return "-"
	var labels: Array[String] = []
	for ev in InputMap.action_get_events(action_name):
		if for_gamepad:
			if ev is InputEventJoypadButton:
				labels.append(_format_joy_button((ev as InputEventJoypadButton).button_index))
			elif ev is InputEventJoypadMotion:
				var jm := ev as InputEventJoypadMotion
				labels.append(_format_joy_axis(jm.axis, jm.axis_value))
		else:
			if ev is InputEventKey:
				var ke := ev as InputEventKey
				var code := ke.physical_keycode if ke.physical_keycode != 0 else ke.keycode
				labels.append(OS.get_keycode_string(code as Key))
	return ", ".join(labels) if not labels.is_empty() else "-"


func _format_joy_button(btn: JoyButton) -> String:
	var is_ps := controller_type == "PlayStation"
	var is_nin := controller_type == "Nintendo"
	match btn:
		JOY_BUTTON_A:
			return "Cross" if is_ps else ("B" if is_nin else "A")
		JOY_BUTTON_B:
			return "Circle" if is_ps else ("A" if is_nin else "B")
		JOY_BUTTON_X:
			return "Square" if is_ps else ("Y" if is_nin else "X")
		JOY_BUTTON_Y:
			return "Triangle" if is_ps else ("X" if is_nin else "Y")
		JOY_BUTTON_LEFT_SHOULDER:
			return "L1" if is_ps else ("L" if is_nin else "LB")
		JOY_BUTTON_RIGHT_SHOULDER:
			return "R1" if is_ps else ("R" if is_nin else "RB")
		JOY_BUTTON_BACK:
			return "Share" if is_ps else ("-" if is_nin else "View")
		JOY_BUTTON_START:
			return "Options" if is_ps else ("+" if is_nin else "Menu")
		JOY_BUTTON_LEFT_STICK:
			return "L3" if is_ps else "LS"
		JOY_BUTTON_RIGHT_STICK:
			return "R3" if is_ps else "RS"
		JOY_BUTTON_DPAD_UP:
			return "D-Up"
		JOY_BUTTON_DPAD_DOWN:
			return "D-Down"
		JOY_BUTTON_DPAD_LEFT:
			return "D-Left"
		JOY_BUTTON_DPAD_RIGHT:
			return "D-Right"
		_:
			return "Btn %d" % int(btn)


func _format_joy_axis(axis: JoyAxis, value: float) -> String:
	var is_ps := controller_type == "PlayStation"
	match axis:
		JOY_AXIS_TRIGGER_RIGHT:
			return "R2" if is_ps else "RT"
		JOY_AXIS_TRIGGER_LEFT:
			return "L2" if is_ps else "LT"
		JOY_AXIS_LEFT_X:
			return "LS Left" if value < 0.0 else "LS Right"
		JOY_AXIS_LEFT_Y:
			return "LS Up" if value < 0.0 else "LS Down"
		JOY_AXIS_RIGHT_X:
			return "RS Left" if value < 0.0 else "RS Right"
		JOY_AXIS_RIGHT_Y:
			return "RS Up" if value < 0.0 else "RS Down"
		_:
			return "Axis %d%s" % [int(axis), "-" if value < 0.0 else "+"]
