class_name VehicleCameraRig
extends Node3D

## Phase 2 Speed Sensation Camera Rig (no motion blur):
## - Dynamic non-linear FOV (65 deg -> 80 deg + acceleration kick)
## - Spring-damper G-force head movement
## - 5 Camera Modes ([C] / Xbox View / R3):
##   1. COCKPIT (First-Person Interior)
##   2. CHASE_NEAR (Exterior Close Follow)
##   3. CHASE_FAR (Exterior Wide Follow)
##   4. HOOD (Bonnet View)
##   5. EXTERIOR_ORBIT (360° Free Orbit with Mouse or Xbox Right Stick)

enum CamMode { FIRST_PERSON, CHASE_NEAR, CHASE_FAR, HOOD, EXTERIOR_ORBIT }

const MODE_NAMES := ["COCKPIT", "CHASE NEAR", "CHASE FAR", "HOOD", "360 ORBIT"]

@export var horizon_lock: float = 0.48

var mode: CamMode = CamMode.FIRST_PERSON
var camera: Camera3D
var camera_locked: bool = false

var _vehicle: VehicleController
var _config: VehicleConfig
var _active: bool = false

# Spring-damper head offset state
var _head_offset: Vector3 = Vector3.ZERO
var _head_vel: Vector3 = Vector3.ZERO
var _head_roll: float = 0.0
var _vib_phase: float = 0.0
var _look_yaw: float = 0.0
var _look_pitch: float = 0.0
var _orbit_yaw: float = 0.55
var _orbit_pitch: float = 0.24
var _chase_yaw_offset: float = 0.0
var _zoomed: bool = false
var _chase_world_yaw: float = 0.0
var _chase_initialized: bool = false

const BASE_FOV := 65.0
const MAX_FOV := 80.5

# Per-car saved cockpit seat calibration
var seat_forward_mm: float = 0.0
var seat_up_mm: float = 0.0
var seat_pitch_deg: float = 0.0
var seat_fov_deg: float = BASE_FOV


func set_seat_calibration(fwd_mm: float, up_mm: float, pitch_deg: float, fov_deg: float) -> void:
	seat_forward_mm = fwd_mm
	seat_up_mm = up_mm
	seat_pitch_deg = pitch_deg
	seat_fov_deg = fov_deg


func setup(vehicle: VehicleController, cfg: VehicleConfig) -> void:
	_vehicle = vehicle
	_config = cfg

	camera = Camera3D.new()
	camera.name = "VehicleCamera"
	camera.fov = BASE_FOV
	camera.near = 0.06
	camera.far = 2200.0
	# Critical Godot 4 rule: a Camera3D updated in _process() via get_global_transform_interpolated()
	# MUST disable its own physics interpolation to prevent double-interpolation jitter/tearing!
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(camera)
	_update_cull_mask()
	set_active(false)


func sync_config(cfg: VehicleConfig) -> void:
	if cfg != null:
		_config = cfg


func set_active(active: bool) -> void:
	_active = active
	if not active:
		_zoomed = false
		camera_locked = false
		_head_offset = Vector3.ZERO
		_head_vel = Vector3.ZERO
		_head_roll = 0.0
		_chase_yaw_offset = 0.0
		_chase_initialized = false
	if camera:
		camera.current = active
		_update_cull_mask()


func cycle_mode() -> void:
	mode = ((mode + 1) % 5) as CamMode
	_look_yaw = 0.0
	_look_pitch = 0.0
	_head_offset = Vector3.ZERO
	_head_vel = Vector3.ZERO
	_head_roll = 0.0
	_chase_yaw_offset = 0.0
	_chase_initialized = false
	_update_cull_mask()


func _update_cull_mask() -> void:
	if camera == null:
		return
	var is_exterior := (mode == CamMode.CHASE_NEAR or mode == CamMode.CHASE_FAR or mode == CamMode.EXTERIOR_ORBIT)
	camera.top_level = is_exterior
	# Interior/Hood cameras stay children of VehicleController and MUST inherit physics interpolation
	# to match the interpolated cockpit dashboard; exterior top_level cameras sample get_global_transform_interpolated().
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF if is_exterior else Node.PHYSICS_INTERPOLATION_MODE_INHERIT
	# Exclude Visual Layer 2 (tire smoke) in interior cockpit camera so smoke never clips inside the cabin
	if mode == CamMode.FIRST_PERSON:
		camera.cull_mask = 0xFFFFF & ~(1 << 1)
	else:
		camera.cull_mask = 0xFFFFF


func get_mode_name() -> String:
	return MODE_NAMES[clampi(int(mode), 0, MODE_NAMES.size() - 1)]


func _unhandled_input(event: InputEvent) -> void:
	if not _active:
		return
	if event.is_action_pressed("camera_zoom"):
		_zoomed = not _zoomed
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED and not camera_locked:
		if _vehicle != null and _vehicle.has_method("is_mouse_steering_active") and _vehicle.is_mouse_steering_active():
			return
		if mode == CamMode.EXTERIOR_ORBIT:
			_orbit_yaw -= event.relative.x * 0.004
			_orbit_pitch = clampf(_orbit_pitch + event.relative.y * 0.003, 0.06, 1.15)
		else:
			_look_yaw = clampf(_look_yaw - event.relative.x * 0.0025, -1.35, 1.35)
			_look_pitch = clampf(_look_pitch - event.relative.y * 0.0020, -0.45, 0.55)


func _process(dt: float) -> void:
	if not _active or not _vehicle or not camera:
		return
	var cfg := _vehicle.config if _vehicle.config != null else _config
	if cfg == null:
		return
	var safe_dt := minf(dt, 0.05)

	# Gamepad Right Stick look / orbit support (radial deadzone + smooth response curve)
	var pads := Input.get_connected_joypads()
	if not pads.is_empty() and not camera_locked:
		var pid: int = pads[0]
		if _vehicle.input_mgr != null and _vehicle.input_mgr.active_device_id in pads:
			pid = _vehicle.input_mgr.active_device_id
		var rv := Vector2(
			Input.get_joy_axis(pid, JOY_AXIS_RIGHT_X),
			Input.get_joy_axis(pid, JOY_AXIS_RIGHT_Y)
		)
		var mag := rv.length()
		if mag > 0.14:
			var scaled := pow(clampf((mag - 0.14) / 0.86, 0.0, 1.0), 1.45)
			var dir := rv / mag * scaled
			if mode == CamMode.EXTERIOR_ORBIT:
				_orbit_yaw -= dir.x * safe_dt * 2.6
				_orbit_pitch = clampf(_orbit_pitch + dir.y * safe_dt * 1.8, 0.06, 1.15)
			else:
				_look_yaw = clampf(_look_yaw - dir.x * safe_dt * 2.4, -1.45, 1.45)
				_look_pitch = clampf(_look_pitch - dir.y * safe_dt * 1.5, -0.40, 0.45)

	var speed_mps := _vehicle.linear_velocity.length()
	var speed_kmh := speed_mps * 3.6
	var g_long := clampf(_vehicle.local_accel.z / 9.81, -2.5, 2.5)
	var g_lat := clampf(_vehicle.local_accel.x / 9.81, -2.5, 2.5)

	# 1. Dynamic non-linear FOV (disable abrupt shift accel_kick in exterior chase cameras to eliminate shift jolt)
	var base_fov := seat_fov_deg if mode == CamMode.FIRST_PERSON else BASE_FOV
	var speed_t := clampf(speed_kmh / 240.0, 0.0, 1.0)
	var non_linear_t := pow(speed_t, 1.35)
	var is_ext := (mode == CamMode.CHASE_NEAR or mode == CamMode.CHASE_FAR or mode == CamMode.EXTERIOR_ORBIT)
	var accel_kick := 0.0 if is_ext else clampf(-g_long * 2.0, -1.5, 3.2)
	var target_fov := clampf(lerpf(base_fov, base_fov + 15.5, non_linear_t) + accel_kick, 38.0, 96.0)
	if _zoomed:
		target_fov = clampf(target_fov * 0.55, 24.0, 42.0)
	var fov_rate := 10.5 if _zoomed else 6.5
	camera.fov = lerpf(camera.fov, target_fov, clampf(safe_dt * fov_rate, 0.0, 1.0))

	# 2. Spring-damper head physics (bounded dt + clamp so frame hitches never explode camera offset)
	var target_offset := Vector3(
		clampf(-g_lat * 0.075, -0.12, 0.12),
		clampf(-absf(g_long) * 0.022, -0.05, 0.02),
		clampf(-g_long * 0.105, -0.16, 0.16)
	)
	var spring_acc := (target_offset - _head_offset) * 44.0 - _head_vel * 8.5
	_head_vel = (_head_vel + spring_acc * safe_dt).clamp(Vector3(-1.5, -1.0, -1.5), Vector3(1.5, 1.0, 1.5))
	_head_offset = (_head_offset + _head_vel * safe_dt).clamp(Vector3(-0.18, -0.10, -0.20), Vector3(0.18, 0.10, 0.20))

	# 3. Subtle surface & suspension-impact micro-vibration (alive asphalt texture)
	var max_rough := 0.0
	var max_susp_vel := 0.0
	var any_grounded := false
	for w in _vehicle.wheels:
		if w.is_grounded:
			any_grounded = true
			if w.current_surface.surface_id != "dry_asphalt":
				max_rough = maxf(max_rough, w.current_surface.roughness_amplitude)
			max_susp_vel = maxf(max_susp_vel, absf(w.compression_vel))
	if any_grounded and speed_kmh > 8.0:
		max_rough = maxf(max_rough, 0.0005)

	_vib_phase += safe_dt * (18.0 + speed_kmh * 0.25)
	var vib_amp := clampf((max_rough * 0.18 + maxf(max_susp_vel - 0.50, 0.0) * 0.0014) * clampf(speed_kmh / 35.0, 0.0, 1.2), 0.0, 0.004)
	var vib := Vector3(
		sin(_vib_phase * 1.37) * vib_amp * 0.5,
		cos(_vib_phase * 2.13) * vib_amp,
		0.0
	)

	# Auto-center cockpit glance slowly when driving
	if mode != CamMode.EXTERIOR_ORBIT and speed_kmh > 12.0:
		_look_yaw = lerpf(_look_yaw, 0.0, clampf(safe_dt * 1.6, 0.0, 1.0))
		_look_pitch = lerpf(_look_pitch, 0.0, clampf(safe_dt * 1.6, 0.0, 1.0))

	var target_roll := clampf(-g_lat * 0.022, -0.045, 0.045)
	_head_roll = lerpf(_head_roll, target_roll, clampf(safe_dt * 7.5, 0.0, 1.0))

	match mode:
		CamMode.FIRST_PERSON:
			# Apply per-car seat calibration (Godot -Z is forward, +Y is up)
			var seat_offset := Vector3(0.0, seat_up_mm * 0.001, -seat_forward_mm * 0.001)
			camera.position = cfg.driver_seat_offset + seat_offset + _head_offset * 0.72 + vib
			# AMS2-style cockpit horizon lock: counter-rotate camera against chassis pitch & roll
			# Godot (-Z forward, +X right): nose-up => (-b.z).y > 0; right-roll => b.x.y < 0 (positive rot.z rolls left)
			var b := _vehicle.get_global_transform_interpolated().basis
			var chassis_pitch := asin(clampf(-b.z.y, -0.95, 0.95))
			var chassis_roll := asin(clampf(b.x.y, -0.95, 0.95))
			var hl_pitch := clampf(-chassis_pitch * horizon_lock, -0.12, 0.12)
			var hl_roll := clampf(-chassis_roll * horizon_lock, -0.10, 0.10)
			camera.rotation = Vector3(_look_pitch - 0.05 + deg_to_rad(seat_pitch_deg) + hl_pitch, _look_yaw, _head_roll + hl_roll)
		CamMode.CHASE_NEAR:
			_apply_chase_cam(safe_dt, 1.22, 1.32, speed_kmh, cfg)
		CamMode.CHASE_FAR:
			_apply_chase_cam(safe_dt, 1.72, 1.78, speed_kmh, cfg)
		CamMode.HOOD:
			var hood_pos := Vector3(0.0, cfg.height_m * 0.86 - 0.12, -cfg.length_m * 0.14)
			camera.position = hood_pos + _head_offset * 0.35 + vib * 0.6
			camera.rotation = Vector3(-0.05, _look_yaw * 0.5, _head_roll * 0.5)
		CamMode.EXTERIOR_ORBIT:
			var dist := cfg.length_m * 1.45
			var car_xf := _vehicle.get_global_transform_interpolated()
			var car_pos := car_xf.origin
			var target_center := car_pos + Vector3(0.0, cfg.height_m * 0.52, 0.0)
			var car_yaw := atan2(-car_xf.basis.z.x, -car_xf.basis.z.z)
			var orb_yaw := car_yaw + _orbit_yaw
			var cam_world := target_center + Vector3(
				sin(orb_yaw) * cos(_orbit_pitch) * dist,
				sin(_orbit_pitch) * dist,
				cos(orb_yaw) * cos(_orbit_pitch) * dist
			)
			camera.global_position = cam_world
			camera.look_at(target_center, Vector3.UP)


func _apply_chase_cam(dt: float, dist_mult: float, height_mult: float, speed_kmh: float, cfg: VehicleConfig) -> void:
	# World-space decoupled chase camera locked to interpolated physics transform:
	# - Zero chassis pitch/roll/shift jolt
	# - Zero physics-vs-render frame jitter / rear-bumper tearing!
	var car_xf := _vehicle.get_global_transform_interpolated()
	var car_pos := car_xf.origin
	var fwd_flat := -car_xf.basis.z
	fwd_flat.y = 0.0
	if fwd_flat.length_squared() < 0.001:
		fwd_flat = Vector3.FORWARD
	else:
		fwd_flat = fwd_flat.normalized()
	var car_yaw := atan2(fwd_flat.x, fwd_flat.z)

	var target_slip_yaw := 0.0
	if speed_kmh > 10.0 and _vehicle != null:
		var lv := car_xf.basis.inverse() * _vehicle.linear_velocity
		if -lv.z > 2.0:
			var slip := atan2(lv.x, maxf(-lv.z, 2.0))
			target_slip_yaw = -clampf(slip * 0.55, -0.42, 0.42)
	_chase_yaw_offset = lerpf(_chase_yaw_offset, target_slip_yaw, 1.0 - exp(-6.0 * dt))

	var target_yaw := car_yaw + _look_yaw + _chase_yaw_offset
	if not _chase_initialized:
		_chase_world_yaw = target_yaw
		_chase_initialized = true
	else:
		_chase_world_yaw = lerp_angle(_chase_world_yaw, target_yaw, 1.0 - exp(-10.0 * dt))

	var back_dist := cfg.length_m * dist_mult + clampf(speed_kmh / 220.0, 0.0, 0.65)
	var cam_height := cfg.height_m * height_mult
	var flat_dir := Vector3(sin(_chase_world_yaw), 0.0, cos(_chase_world_yaw))
	# Anchor camera directly to interpolated car_pos (no trailing position lag = zero tearing!)
	camera.global_position = car_pos - flat_dir * back_dist + Vector3(0.0, cam_height, 0.0)
	var look_target := car_pos + flat_dir * 2.2 + Vector3(0.0, cfg.height_m * 0.52, 0.0)
	camera.look_at(look_target, Vector3.UP)
