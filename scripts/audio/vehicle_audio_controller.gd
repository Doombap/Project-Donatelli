class_name VehicleAudioController
extends Node3D

## Powered by FiringOrderEngineNode (96 kHz Rust physical engine, drivetrain & tire synth GDExtension)
## - Exact real-world presets for Subaru 22B STi (EJ22G), GR Supra (B58), Civic EK9 (B16 VTEC), Tucson PHEV (1.6T).
## - Uses Firing Order's built-in surface-aware dynamic tire screech via set_tire_state(...).
## - Smooth idle/off-throttle floor so the engine stays audibly alive when coasting or idling.
## - Automatic Cabin/Outside mic switching & LOD 2 pause when parked.
## - Event-driven shift clunks (120 Hz physics -> audio) so zero shifts are ever dropped at 60 FPS.

const PRESET_DIR := "res://addons/firing_order_engine/presets/cars/"

var _vehicle: VehicleController
var _config: VehicleConfig
var _fo_player: FiringOrderAudioPlayer = null
var _last_mic_mode: int = -1
var _was_active: bool = false
var _pending_shift_clunk: float = 0.0


func setup(vehicle: VehicleController, cfg: VehicleConfig) -> void:
	_vehicle = vehicle
	_config = cfg

	# Remote cars do not spin a dedicated Rust DSP stream while muted
	if _vehicle != null and _vehicle.is_remote:
		return

	if _vehicle != null and _vehicle.has_signal("shift_clunk_triggered") and not _vehicle.is_connected("shift_clunk_triggered", on_shift_clunk):
		_vehicle.connect("shift_clunk_triggered", on_shift_clunk)

	var preset_file := _resolve_preset_path(cfg.id)

	if ClassDB.class_exists(&"FiringOrderEngineNode"):
		_fo_player = FiringOrderAudioPlayer.new()
		_fo_player.name = "FiringOrderAudioPlayer"
		_fo_player.preset_path = preset_file
		_fo_player.mic_mode = 2 # Cabin default
		_fo_player.master_volume = 0.95
		_fo_player.mute_internal_road_and_wind = false
		_fo_player.unit_size = 22.0
		_fo_player.max_distance = 160.0
		_fo_player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED

		if "impreza" in cfg.id or "subaru" in cfg.id:
			_fo_player.downpipe_mode = 1
			_fo_player.gearbox_sound_mode = 1
			_fo_player.gearbox_whine = 0.12
		elif "supra" in cfg.id:
			_fo_player.downpipe_mode = 1
			_fo_player.gearbox_sound_mode = 1
			_fo_player.gearbox_whine = 0.06
		elif "tucson" in cfg.id or "hyundai" in cfg.id:
			_fo_player.downpipe_mode = 0
			_fo_player.gearbox_sound_mode = 0
			_fo_player.gearbox_whine = 0.03
		else:
			_fo_player.downpipe_mode = 1
			_fo_player.gearbox_sound_mode = 1
			_fo_player.gearbox_whine = 0.10

		add_child(_fo_player)
		# Balanced mix: crisp exhaust/engine + clear acoustic tire/road/wind grip & speed cues
		_fo_player.set_mix_levels(1.15, 0.85, 1.0, 0.50, 0.52)

		# Start parked cars paused (LOD 2 = 0% CPU) until player enters
		_fo_player.set_lod(2)
		_fo_player.set_drive_state(cfg.idle_rpm, 0.14, 0.0, false, false)
		_fo_player.set_tire_state(0.0, 0.0, 0.0, 1.0, 0)
	else:
		push_warning("VehicleAudioController: FiringOrderEngineNode GDExtension not loaded!")


func _resolve_preset_path(id_str: String) -> String:
	if "impreza" in id_str or "subaru" in id_str:
		return PRESET_DIR + "subaru_impreza_22b_sti_1998.json"
	if "supra" in id_str:
		return PRESET_DIR + "toyota_gr_supra_mk5_2023.json"
	if "tucson" in id_str or "hyundai" in id_str:
		return PRESET_DIR + "hyundai_tucson_16t_2025.json"
	return PRESET_DIR + "honda_civic_eg6_sir2_1992.json"


func _surface_to_fo_type(surface_id: String) -> int:
	# 0=DryAsphalt, 1=WetAsphalt, 2=Gravel, 3=Dirt, 4=Ice
	match surface_id:
		"wet_asphalt":
			return 1
		"gravel", "kerb":
			return 2
		"dirt":
			return 3
		"ice":
			return 4
		_:
			return 0


func sync_config(cfg: VehicleConfig) -> void:
	if cfg != null:
		_config = cfg


func on_shift_clunk(strength: float = 7.5) -> void:
	_pending_shift_clunk = maxf(_pending_shift_clunk, strength)


func _process(_dt: float) -> void:
	if _vehicle == null or _fo_player == null or DisplayServer.get_name() == "headless":
		return
	var cfg := _vehicle.config if _vehicle.config != null else _config
	if cfg == null:
		return

	var active := _vehicle.is_player_controlled
	if not active:
		if _was_active:
			_fo_player.set_drive_state(cfg.idle_rpm, 0.14, 0.0, false, false)
			_fo_player.set_tire_state(0.0, 0.0, 0.0, 1.0, 0)
			_fo_player.set_lod(2) # Paused (0% CPU)
			_pending_shift_clunk = 0.0
			_was_active = false
		return

	if not _was_active:
		_fo_player.set_lod(0) # Full 96 kHz + FIR + reverb
		_fo_player.ensure_playing()
		_was_active = true

	var raw_rpm := _vehicle.drivetrain.rpm if _vehicle.drivetrain != null else cfg.idle_rpm
	var rpm: float = clampf(raw_rpm, cfg.idle_rpm * 0.92, cfg.redline_rpm + 200.0)
	var raw_throttle: float = clampf(_vehicle.input_throttle, 0.0, 1.0)
	var idle_floor := lerpf(0.18, 0.10, clampf((rpm - cfg.idle_rpm) / 4000.0, 0.0, 1.0))
	var audio_throttle := lerpf(idle_floor, 1.0, raw_throttle)
	var speed_ms := _vehicle.linear_velocity.length()
	var speed_kmh: float = speed_ms * 3.6
	var limiter: bool = (_vehicle.drivetrain != null and _vehicle.drivetrain.rev_limiter_cut > 0.0)

	# Switch Mic Mode automatically: Cabin (2) in Cockpit, Outside (0) in exterior views
	var cam_mode: String = str(_vehicle.camera_rig.call("get_mode_name")) if (_vehicle.camera_rig != null and _vehicle.camera_rig.has_method("get_mode_name")) else "COCKPIT"
	var desired_mic := 2 if cam_mode == "COCKPIT" else 0
	if desired_mic != _last_mic_mode:
		_last_mic_mode = desired_mic
		_fo_player.set_mic(desired_mic)

	_fo_player.set_drive_state(rpm, audio_throttle, speed_kmh, limiter, true)

	# Drive Firing Order's built-in Rust tire screech directly from Jolt wheel telemetry
	var max_slip_long := 0.0
	var max_slip_lat := 0.0
	var total_load := 0.0
	var grounded_count := 0
	var surf_id := "dry_asphalt"
	var best_slip_for_surf := -1.0

	for w in _vehicle.wheels:
		if w.is_grounded:
			grounded_count += 1
			total_load += w.normal_load
			var sl := absf(w.last_tire_output.slip_ratio)
			var sa := absf(sin(w.last_tire_output.slip_angle))
			# Early acoustic scrub whisper starting at 62% grip utilization so driver HEARS the limit coming
			var util := w.last_tire_output.grip_utilization
			var scrub_cue := clampf((util - 0.62) / 0.38, 0.0, 1.0) * 0.32 if speed_kmh > 20.0 else 0.0
			max_slip_long = maxf(max_slip_long, maxf(sl, scrub_cue * 0.6))
			max_slip_lat = maxf(max_slip_lat, maxf(sa, scrub_cue))
			var combined := sl + sa + (0.35 if w.current_surface.surface_id != "dry_asphalt" else 0.0)
			if combined > best_slip_for_surf:
				best_slip_for_surf = combined
				surf_id = w.current_surface.surface_id

	if _vehicle.handbrake_active and speed_ms > 2.0:
		max_slip_long = maxf(max_slip_long, 0.75)

	var slip_long := clampf(max_slip_long, 0.0, 1.0)
	var slip_lat := clampf(max_slip_lat, 0.0, 1.0)
	var lat_vel := absf(_vehicle.linear_velocity.dot(_vehicle.global_transform.basis.x))
	var slide_ms := sqrt(lat_vel * lat_vel + (slip_long * speed_ms) * (slip_long * speed_ms)) if grounded_count > 0 else 0.0
	var nom_total := maxf(cfg.curb_weight_kg * 9.81, 1000.0)
	var load_norm := clampf(total_load / nom_total, 0.0, 2.0)

	_fo_player.set_tire_state(slip_long, slip_lat, slide_ms, load_norm, _surface_to_fo_type(surf_id))

	if _pending_shift_clunk > 0.0:
		_fo_player.trigger_shift_clunk(_pending_shift_clunk)
		_pending_shift_clunk = 0.0
	elif _vehicle.drivetrain != null and _vehicle.drivetrain.shift_clunk_event:
		_fo_player.trigger_shift_clunk(7.5)
