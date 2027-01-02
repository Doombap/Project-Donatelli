class_name VehicleAudioController
extends Node3D

## Powered by FiringOrderEngineNode (96 kHz Rust physical engine, drivetrain & tire synth GDExtension)
## - Full 1:1 API integration: turbo, supercharger, downpipe, exhaust parts, gearbox, cabin blend, mix, volume, LOD.
## - Preset resolution supports optional VehicleConfig.firing_order_preset override + built-in car mappings.
## - Uses Firing Order's built-in surface-aware dynamic tire screech via set_tire_state(...).
## - Smooth camera-aware mic + cabin_blend switching (Cockpit / Hood Engine Bay / Exterior).
## - Distance-based LOD (0=Full, 1=Eco, 2=Paused) for remote/multiplayer cars.
## - Event-driven shift clunks (120 Hz physics -> audio) so zero shifts are ever dropped at 60 FPS.

const PRESET_DIR := "res://addons/firing_order_engine/presets/cars/"
const DEFAULT_MIX := Vector3(1.15, 0.85, 1.0)
const DEFAULT_ROAD_WIND := Vector2(0.50, 0.52)

var _vehicle: VehicleController
var _config: VehicleConfig
var _fo_player: FiringOrderAudioPlayer = null
var _last_mic_mode: int = -1
var _current_cabin_blend: float = 1.0
var _was_active: bool = false
var _pending_shift_clunk: float = 0.0
var _last_throttle: float = 0.0
var _current_lod: int = 2

# Stock & live audio state (for live tuning + reset)
var _stock_state: Dictionary = {}
var _downpipe_mode: int = 0
var _gearbox_mode: int = 0
var _gearbox_whine: float = 0.0
var _master_volume: float = 0.95
var _mix_exhaust: float = 1.15
var _mix_intake: float = 0.85
var _mix_mech: float = 1.0
var _mix_road: float = 0.50
var _mix_wind: float = 0.52
var _turbo_enabled: bool = false
var _turbo_max_boost: float = 0.0
var _turbo_spool_tau: float = 1.0
var _turbo_whistle: float = 1.0
var _turbo_bov_mode: int = 0
var _sc_enabled: bool = false
var _sc_kind: int = 0
var _sc_max_boost: float = 0.0
var _sc_pulley_ratio: float = 2.15
var _sc_whine: float = 1.0
var _exhaust_parts: Array[int] = [0, 0, 0, 0, 0, 0]


func setup(vehicle: VehicleController, cfg: VehicleConfig) -> void:
	_vehicle = vehicle
	_config = cfg

	if _vehicle != null and _vehicle.has_signal("shift_clunk_triggered") and not _vehicle.is_connected("shift_clunk_triggered", on_shift_clunk):
		_vehicle.connect("shift_clunk_triggered", on_shift_clunk)

	var preset_file := _resolve_preset_path(cfg)
	var is_remote_car := (_vehicle != null and _vehicle.is_remote)

	if ClassDB.class_exists(&"FiringOrderEngineNode"):
		_fo_player = FiringOrderAudioPlayer.new()
		_fo_player.name = "FiringOrderAudioPlayer"
		_fo_player.preset_path = preset_file
		_fo_player.mic_mode = 0 if is_remote_car else 2
		_fo_player.master_volume = _master_volume
		_fo_player.mute_internal_road_and_wind = is_remote_car
		_fo_player.unit_size = 18.0 if is_remote_car else 22.0
		_fo_player.max_distance = 150.0 if is_remote_car else 160.0
		_fo_player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE if is_remote_car else AudioStreamPlayer3D.ATTENUATION_DISABLED
		_fo_player.lod_eco_distance_m = 45.0
		_fo_player.lod_pause_distance_m = 150.0

		if "impreza" in cfg.id or "subaru" in cfg.id:
			_downpipe_mode = 1
			_gearbox_mode = 1
			_gearbox_whine = 0.12
		elif "supra" in cfg.id:
			_downpipe_mode = 1
			_gearbox_mode = 1
			_gearbox_whine = 0.06
		elif "tucson" in cfg.id or "hyundai" in cfg.id:
			_downpipe_mode = 0
			_gearbox_mode = 0
			_gearbox_whine = 0.03
		else:
			_downpipe_mode = 1
			_gearbox_mode = 1
			_gearbox_whine = 0.10

		_fo_player.downpipe_mode = _downpipe_mode
		_fo_player.gearbox_sound_mode = _gearbox_mode
		_fo_player.gearbox_whine = _gearbox_whine

		add_child(_fo_player)
		_init_stock_from_preset(_fo_player._preset_data, cfg)

		if is_remote_car:
			_fo_player.set_mix_levels(1.10, 0.70, 0.85, 0.0, 0.0)
			_fo_player.set_cabin_blend(0.0)
		else:
			_fo_player.set_mix_levels(_mix_exhaust, _mix_intake, _mix_mech, _mix_road, _mix_wind)
			_fo_player.set_cabin_blend(1.0)
		_current_cabin_blend = 0.0 if is_remote_car else 1.0

		# Start parked cars paused (LOD 2 = 0% CPU) until player enters or remote car is nearby
		_current_lod = 2
		_fo_player.set_lod(2)
		_fo_player.set_drive_state(cfg.idle_rpm, 0.14, 0.0, false, false, 0.025)
		_fo_player.set_tire_state(0.0, 0.0, 0.0, 1.0, 0)
	else:
		push_warning("VehicleAudioController: FiringOrderEngineNode GDExtension not loaded!")


func _resolve_preset_path(cfg: VehicleConfig) -> String:
	if cfg != null and cfg.firing_order_preset != "":
		var candidate := cfg.firing_order_preset
		if not candidate.ends_with(".json"):
			candidate = PRESET_DIR + candidate + ".json"
		if FileAccess.file_exists(candidate):
			return candidate
	var id_str := cfg.id if cfg != null else ""
	if "impreza" in id_str or "subaru" in id_str:
		return PRESET_DIR + "subaru_impreza_22b_sti_1998.json"
	if "supra" in id_str:
		return PRESET_DIR + "toyota_gr_supra_mk5_2023.json"
	if "tucson" in id_str or "hyundai" in id_str:
		return PRESET_DIR + "hyundai_tucson_16t_2025.json"
	return PRESET_DIR + "honda_civic_eg6_sir2_1992.json"


func _bov_str_to_mode(bov_str: String) -> int:
	match bov_str.to_lower():
		"blow_off", "bov":
			return 1
		"flutter":
			return 2
		"dual", "dual_port":
			return 3
		_:
			return 0


func _init_stock_from_preset(preset: Dictionary, cfg: VehicleConfig) -> void:
	var eng: Dictionary = preset.get("engine", {}) if typeof(preset) == TYPE_DICTIONARY else {}
	var blown := str(eng.get("blown", "none")).to_lower()
	_turbo_enabled = (blown == "turbo") or (cfg != null and "turbo" in cfg.aspiration.to_lower())
	_turbo_max_boost = float(eng.get("boost_bar", cfg.turbo_max_boost_bar if cfg != null and _turbo_enabled else 0.0))
	_turbo_spool_tau = float(eng.get("spool", 1.0))
	_turbo_whistle = float(eng.get("whistle", 1.0))
	_turbo_bov_mode = _bov_str_to_mode(str(eng.get("bov", "blow_off" if _turbo_enabled else "none")))
	_sc_enabled = (blown == "supercharger")
	_sc_max_boost = float(eng.get("boost_bar", 0.0)) if _sc_enabled else 0.0
	_sc_whine = float(eng.get("whistle", 1.0)) if _sc_enabled else 1.0

	_stock_state = {
		"downpipe_mode": _downpipe_mode,
		"gearbox_mode": _gearbox_mode,
		"gearbox_whine": _gearbox_whine,
		"master_volume": _master_volume,
		"mix_exhaust": _mix_exhaust,
		"mix_intake": _mix_intake,
		"mix_mech": _mix_mech,
		"mix_road": _mix_road,
		"mix_wind": _mix_wind,
		"turbo_enabled": _turbo_enabled,
		"turbo_max_boost": _turbo_max_boost,
		"turbo_spool_tau": _turbo_spool_tau,
		"turbo_whistle": _turbo_whistle,
		"turbo_bov_mode": _turbo_bov_mode,
		"sc_enabled": _sc_enabled,
		"sc_kind": _sc_kind,
		"sc_max_boost": _sc_max_boost,
		"sc_pulley_ratio": _sc_pulley_ratio,
		"sc_whine": _sc_whine,
		"exhaust_parts": _exhaust_parts.duplicate(),
	}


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


# --- Live Tuning & Reset API ---

func set_downpipe_mode(mode: int) -> void:
	_downpipe_mode = clampi(mode, 0, 2)
	if _fo_player != null:
		_fo_player.set_downpipe(_downpipe_mode)


func set_gearbox_sound(kind: int, whine: float) -> void:
	_gearbox_mode = clampi(kind, 0, 2)
	_gearbox_whine = clampf(whine, 0.0, 2.0)
	if _fo_player != null:
		_fo_player.set_gearbox(_gearbox_mode, _gearbox_whine)


func set_turbo_tuning(enabled: bool, max_boost_bar: float, spool_tau: float = -1.0, whistle: float = -1.0, bov_mode: int = -1) -> void:
	_turbo_enabled = enabled
	_turbo_max_boost = clampf(max_boost_bar, 0.0, 3.5)
	if spool_tau >= 0.0:
		_turbo_spool_tau = clampf(spool_tau, 0.1, 3.0)
	if whistle >= 0.0:
		_turbo_whistle = clampf(whistle, 0.0, 3.0)
	if bov_mode >= 0:
		_turbo_bov_mode = clampi(bov_mode, 0, 3)
	if _fo_player != null:
		_fo_player.configure_turbo(_turbo_enabled, _turbo_max_boost, _turbo_spool_tau, _turbo_whistle, _turbo_bov_mode)


func set_supercharger_tuning(enabled: bool, kind: int, max_boost_bar: float, pulley_ratio: float = 2.15, whine: float = 1.2) -> void:
	_sc_enabled = enabled
	_sc_kind = clampi(kind, 0, 2)
	_sc_max_boost = clampf(max_boost_bar, 0.0, 3.0)
	_sc_pulley_ratio = clampf(pulley_ratio, 0.8, 4.0)
	_sc_whine = clampf(whine, 0.0, 3.0)
	if _fo_player != null:
		_fo_player.configure_supercharger(_sc_enabled, _sc_kind, _sc_max_boost, _sc_pulley_ratio, _sc_whine)


func set_exhaust_parts(cat: int, mid: int, muffler: int, exit_mode: int, metal: int, intake: int) -> void:
	_exhaust_parts = [cat, mid, muffler, exit_mode, metal, intake]
	if _fo_player != null:
		_fo_player.set_exhaust_parts(cat, mid, muffler, exit_mode, metal, intake)


func set_mix_levels(exhaust: float, intake: float, mech: float, road: float, wind: float) -> void:
	_mix_exhaust = clampf(exhaust, 0.0, 2.5)
	_mix_intake = clampf(intake, 0.0, 2.5)
	_mix_mech = clampf(mech, 0.0, 2.5)
	_mix_road = clampf(road, 0.0, 2.5)
	_mix_wind = clampf(wind, 0.0, 2.5)
	if _fo_player != null:
		_fo_player.set_mix_levels(_mix_exhaust, _mix_intake, _mix_mech, _mix_road, _mix_wind)


func set_master_volume(volume: float) -> void:
	_master_volume = clampf(volume, 0.0, 2.0)
	if _fo_player != null:
		_fo_player.set_volume(_master_volume)


func reset_audio_tuning() -> void:
	if _stock_state.is_empty():
		return
	set_downpipe_mode(int(_stock_state["downpipe_mode"]))
	set_gearbox_sound(int(_stock_state["gearbox_mode"]), float(_stock_state["gearbox_whine"]))
	set_master_volume(float(_stock_state["master_volume"]))
	set_mix_levels(
		float(_stock_state["mix_exhaust"]),
		float(_stock_state["mix_intake"]),
		float(_stock_state["mix_mech"]),
		float(_stock_state["mix_road"]),
		float(_stock_state["mix_wind"])
	)
	set_turbo_tuning(
		bool(_stock_state["turbo_enabled"]),
		float(_stock_state["turbo_max_boost"]),
		float(_stock_state["turbo_spool_tau"]),
		float(_stock_state["turbo_whistle"]),
		int(_stock_state["turbo_bov_mode"])
	)
	set_supercharger_tuning(
		bool(_stock_state["sc_enabled"]),
		int(_stock_state["sc_kind"]),
		float(_stock_state["sc_max_boost"]),
		float(_stock_state["sc_pulley_ratio"]),
		float(_stock_state["sc_whine"])
	)
	var ep: Array = _stock_state["exhaust_parts"]
	if ep.size() == 6:
		set_exhaust_parts(int(ep[0]), int(ep[1]), int(ep[2]), int(ep[3]), int(ep[4]), int(ep[5]))


func get_audio_state() -> Dictionary:
	return {
		"downpipe_mode": _downpipe_mode,
		"gearbox_mode": _gearbox_mode,
		"gearbox_whine": _gearbox_whine,
		"master_volume": _master_volume,
		"turbo_enabled": _turbo_enabled,
		"turbo_max_boost": _turbo_max_boost,
		"turbo_bov_mode": _turbo_bov_mode,
		"sc_enabled": _sc_enabled,
		"sc_kind": _sc_kind,
		"sc_max_boost": _sc_max_boost,
		"exhaust_parts": _exhaust_parts.duplicate(),
		"mix_exhaust": _mix_exhaust,
		"mix_intake": _mix_intake,
		"mix_mech": _mix_mech,
		"mix_road": _mix_road,
		"mix_wind": _mix_wind,
	}


func get_audio_telemetry() -> Dictionary:
	if _fo_player == null:
		return {}
	return {
		"preset_name": _fo_player.get_preset_name(),
		"rpm": _fo_player.get_rpm(),
		"redline": _fo_player.get_redline(),
		"idle_rpm": _fo_player.get_idle_rpm(),
		"boost_bar": _fo_player.get_boost_bar(),
		"turbo_boost_bar": _fo_player.get_turbo_boost_bar(),
		"supercharger_boost_bar": _fo_player.get_supercharger_boost_bar(),
		"mic_mode": _last_mic_mode,
		"cabin_blend": _current_cabin_blend,
		"lod": _current_lod,
	}


func _process(dt: float) -> void:
	if _vehicle == null or _fo_player == null or DisplayServer.get_name() == "headless":
		return
	var cfg := _vehicle.config if _vehicle.config != null else _config
	if cfg == null:
		return

	# Remote/multiplayer cars use distance-based LOD (0=Full, 1=Eco, 2=Pause)
	if _vehicle.is_remote:
		var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
		if cam == null:
			if _current_lod != 2:
				_current_lod = 2
				_fo_player.set_lod(2)
			return
		var dist := global_position.distance_to(cam.global_position)
		var next_lod := 2 if dist >= _fo_player.lod_pause_distance_m else (1 if dist >= _fo_player.lod_eco_distance_m else 0)
		if next_lod != _current_lod:
			_current_lod = next_lod
			_fo_player.set_lod(next_lod)
			if next_lod < 2:
				_fo_player.ensure_playing()
		if next_lod == 2:
			return
		var r_rpm: float = clampf(_vehicle.drivetrain.rpm if _vehicle.drivetrain != null else cfg.idle_rpm, cfg.idle_rpm * 0.9, cfg.redline_rpm + 200.0)
		var r_thr: float = clampf(_vehicle.input_throttle, 0.12, 1.0)
		var r_spd: float = _vehicle.linear_velocity.length() * 3.6
		var r_lim: bool = (_vehicle.drivetrain != null and _vehicle.drivetrain.rev_limiter_cut > 0.0)
		_fo_player.set_drive_state(r_rpm, r_thr, r_spd, r_lim, true, 0.032)
		if _pending_shift_clunk > 0.0:
			_fo_player.trigger_shift_clunk(_pending_shift_clunk)
			_pending_shift_clunk = 0.0
		return

	var active := _vehicle.is_player_controlled
	if not active:
		if _was_active:
			_fo_player.set_drive_state(cfg.idle_rpm, 0.14, 0.0, false, false, 0.025)
			_fo_player.set_tire_state(0.0, 0.0, 0.0, 1.0, 0)
			_current_lod = 2
			_fo_player.set_lod(2) # Paused (0% CPU)
			_pending_shift_clunk = 0.0
			_was_active = false
		return

	if not _was_active:
		_current_lod = 0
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

	# Adaptive glide_s: snappier on sudden throttle lift/snap or shift, smoother during cruise
	var thr_delta := absf(raw_throttle - _last_throttle)
	_last_throttle = raw_throttle
	var glide_s := 0.014 if (thr_delta > 0.25 or _pending_shift_clunk > 0.0 or limiter) else 0.026

	# Camera-aware Mic Mode + smooth Cabin Blend (COCKPIT=2/1.0, HOOD=1/0.25, Exterior=0/0.0)
	var cam_mode: String = str(_vehicle.camera_rig.call("get_mode_name")) if (_vehicle.camera_rig != null and _vehicle.camera_rig.has_method("get_mode_name")) else "COCKPIT"
	var desired_mic := 0
	var target_blend := 0.0
	if cam_mode == "COCKPIT":
		desired_mic = 2
		target_blend = 1.0
	elif cam_mode == "HOOD":
		desired_mic = 1
		target_blend = 0.25
	if desired_mic != _last_mic_mode:
		_last_mic_mode = desired_mic
		_fo_player.set_mic(desired_mic)
	if absf(_current_cabin_blend - target_blend) > 0.005:
		_current_cabin_blend = move_toward(_current_cabin_blend, target_blend, dt * 6.5)
		_fo_player.set_cabin_blend(_current_cabin_blend)

	_fo_player.set_drive_state(rpm, audio_throttle, speed_kmh, limiter, true, glide_s)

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
