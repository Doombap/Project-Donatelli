class_name VehicleAudioController
extends Node3D

## Powered by FiringOrderEngineNode (96 kHz Rust physical engine & drivetrain synth GDExtension)
## - Exact real-world presets for Subaru 22B STi (EJ22G), GR Supra (B58), Civic EK9 (B16 VTEC).
## - Smooth idle/off-throttle floor so the engine always stays audibly alive when coasting or idling.
## - Automatic Cabin/Outside mic switching & LOD 2 pause when parked.

const PRESET_DIR := "res://addons/firing_order_engine/presets/cars/"

var _vehicle: VehicleController
var _config: VehicleConfig
var _fo_player: FiringOrderAudioPlayer = null
var _last_mic_mode: int = -1
var _was_active: bool = false


func setup(vehicle: VehicleController, cfg: VehicleConfig) -> void:
	_vehicle = vehicle
	_config = cfg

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
			_fo_player.gearbox_whine = 0.22
		elif "supra" in cfg.id:
			_fo_player.downpipe_mode = 1
			_fo_player.gearbox_sound_mode = 1
			_fo_player.gearbox_whine = 0.12
		else:
			_fo_player.downpipe_mode = 1
			_fo_player.gearbox_sound_mode = 1
			_fo_player.gearbox_whine = 0.18

		add_child(_fo_player)
		# Emphasize exhaust & intake so idle and off-throttle overrun stay rich and audible
		_fo_player.set_mix_levels(1.20, 1.05, 1.0, 0.35, 0.35)

		# Start parked cars paused (LOD 2 = 0% CPU) until player enters
		_fo_player.set_lod(2)
		_fo_player.set_drive_state(cfg.idle_rpm, 0.14, 0.0, false, false)
	else:
		push_warning("VehicleAudioController: FiringOrderEngineNode GDExtension not loaded!")


func _resolve_preset_path(id_str: String) -> String:
	if "impreza" in id_str or "subaru" in id_str:
		return PRESET_DIR + "subaru_impreza_22b_sti_1998.json"
	if "supra" in id_str:
		return PRESET_DIR + "toyota_gr_supra_mk5_2023.json"
	return PRESET_DIR + "honda_civic_eg6_sir2_1992.json"


func _process(_dt: float) -> void:
	if _vehicle == null or _fo_player == null or DisplayServer.get_name() == "headless":
		return

	var active := _vehicle.is_player_controlled
	if not active:
		if _was_active:
			_fo_player.set_drive_state(_config.idle_rpm, 0.14, 0.0, false, false)
			_fo_player.set_lod(2) # Paused (0% CPU)
			_was_active = false
		return

	if not _was_active:
		_fo_player.set_lod(0) # Full 96 kHz + FIR + reverb
		if not _fo_player.playing:
			_fo_player.play()
		_was_active = true

	var tel := _vehicle.get_telemetry()
	var rpm: float = clampf(float(tel["rpm"]), _config.idle_rpm * 0.92, _config.redline_rpm + 200.0)
	var raw_throttle: float = clampf(float(tel["throttle"]), 0.0, 1.0)
	# Keep a subtle idle/overrun floor (0.16 at idle -> 0.10 at high-RPM coast) so the engine
	# never sounds turned off when lifting off the gas pedal!
	var idle_floor := lerpf(0.18, 0.10, clampf((rpm - _config.idle_rpm) / 4000.0, 0.0, 1.0))
	var audio_throttle := lerpf(idle_floor, 1.0, raw_throttle)
	var speed_kmh: float = float(tel["speed_kmh"])
	var limiter: bool = (_vehicle.drivetrain.rev_limiter_cut > 0.0)

	# Switch Mic Mode automatically: Cabin (2) in Cockpit, Outside (0) in exterior views
	var cam_mode := str(tel.get("camera_mode", "COCKPIT"))
	var desired_mic := 2 if cam_mode == "COCKPIT" else 0
	if desired_mic != _last_mic_mode:
		_last_mic_mode = desired_mic
		_fo_player.set_mic(desired_mic)

	_fo_player.set_drive_state(rpm, audio_throttle, speed_kmh, limiter, true)

	if bool(tel.get("shift_clunk", false)):
		_fo_player.trigger_shift_clunk(7.5)
