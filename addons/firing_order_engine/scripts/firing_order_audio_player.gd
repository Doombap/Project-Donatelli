extends AudioStreamPlayer3D
class_name FiringOrderAudioPlayer

## Drag-and-drop 3D audio player powered by the Rust `FiringOrderEngineNode` GDExtension.
## Automatically configures a 48 kHz AudioStreamGenerator and drains frames produced on
## a dedicated Rust DSP worker thread (zero DSP stalls on Godot's main/physics thread).

@export_file("*.json") var preset_path: String = "res://addons/firing_order_engine/presets/cars/ford_mustang_gt_s650_2024.json"
@export_enum("Outside", "Engine Bay", "Cabin") var mic_mode: int = 0
@export_enum("Stock", "High-Flow Catted", "Catless") var downpipe_mode: int = 0
@export_enum("Street Helical", "Sport", "Straight-Cut Dogbox") var gearbox_sound_mode: int = 0
@export_range(0.0, 2.0, 0.05) var gearbox_whine: float = 0.0
@export_range(0.0, 2.0, 0.05) var master_volume: float = 0.85
@export var mute_internal_road_and_wind: bool = false
@export var lod_eco_distance_m: float = 45.0
@export var lod_pause_distance_m: float = 150.0

var engine_node: Node = null
var _playback: AudioStreamGeneratorPlayback = null
var _preset_data: Dictionary = {}

func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = 48000.0
	gen.buffer_length = 0.06
	stream = gen

	if ClassDB.class_exists(&"FiringOrderEngineNode"):
		engine_node = ClassDB.instantiate(&"FiringOrderEngineNode")
		add_child(engine_node)
		engine_node.set_mic(mic_mode)
		engine_node.set_volume(master_volume)
		if mute_internal_road_and_wind:
			engine_node.set_mix_levels(1.0, 1.0, 1.0, 0.0, 0.0)
		if preset_path != "":
			load_preset(preset_path)
		if downpipe_mode != 0:
			engine_node.set_downpipe(downpipe_mode)
		if gearbox_sound_mode != 0 or gearbox_whine > 0.0:
			engine_node.set_gearbox(gearbox_sound_mode, gearbox_whine)
	else:
		push_error("FiringOrderEngineNode GDExtension is not loaded! Check addons/firing_order_engine/bin/godot_firing_order.dll")

	play()
	_playback = get_stream_playback() as AudioStreamGeneratorPlayback


func ensure_playing() -> void:
	if not playing:
		play()
		_playback = get_stream_playback() as AudioStreamGeneratorPlayback
	elif _playback == null:
		_playback = get_stream_playback() as AudioStreamGeneratorPlayback

func load_preset(path: String) -> Dictionary:
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		push_error("FiringOrderAudioPlayer: Could not read preset " + path)
		return {}
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("FiringOrderAudioPlayer: Invalid JSON in " + path)
		return {}
	_preset_data = parsed
	if engine_node != null:
		engine_node.load_preset_json(txt)
	return _preset_data

func set_drive_state(rpm: float, throttle: float, speed_kmh: float, limiter: bool, ignition: bool = true, glide_s: float = 0.025) -> void:
	if engine_node != null:
		engine_node.set_external_drive(rpm, throttle, speed_kmh, limiter, ignition, glide_s)

func set_volume(volume: float) -> void:
	master_volume = clampf(volume, 0.0, 2.0)
	if engine_node != null:
		engine_node.set_volume(master_volume)

func set_exhaust_parts(cat: int, mid: int, muffler: int, exit_mode: int, metal: int, intake: int) -> void:
	if engine_node != null:
		engine_node.set_exhaust_parts(cat, mid, muffler, exit_mode, metal, intake)

func get_preset_name() -> String:
	return String(engine_node.get_preset_name()) if engine_node != null else ""

func get_rpm() -> float:
	return engine_node.get_rpm() if engine_node != null else 0.0

func get_redline() -> float:
	return engine_node.get_redline() if engine_node != null else 0.0

func get_idle_rpm() -> float:
	return engine_node.get_idle_rpm() if engine_node != null else 0.0

func trigger_shift_clunk(strength: float = 8.0) -> void:
	if engine_node != null:
		engine_node.trigger_shift_clunk(strength)

func set_mic(mode: int) -> void:
	mic_mode = mode % 3
	if engine_node != null:
		engine_node.set_mic(mic_mode)

func set_cabin_blend(blend: float) -> void:
	if engine_node != null:
		engine_node.set_cabin_blend(blend)

func set_mix_levels(exhaust: float, intake: float, mech: float, road: float, wind: float) -> void:
	if engine_node != null:
		engine_node.set_mix_levels(exhaust, intake, mech, road, wind)

func set_lod(lod_level: int) -> void:
	if engine_node != null:
		engine_node.set_lod(lod_level)

func update_lod_from_camera(cam: Camera3D) -> void:
	if cam == null or engine_node == null:
		return
	var dist := global_position.distance_to(cam.global_position)
	if dist >= lod_pause_distance_m:
		engine_node.set_lod(2) # Paused (0% CPU)
	elif dist >= lod_eco_distance_m:
		engine_node.set_lod(1) # Eco (~45% less CPU)
	else:
		engine_node.set_lod(0) # Full 96 kHz + FIR + reverb

func get_boost_bar() -> float:
	if engine_node != null:
		return engine_node.get_boost_bar()
	return 0.0

func get_turbo_boost_bar() -> float:
	if engine_node != null:
		return engine_node.get_turbo_boost_bar()
	return 0.0

func get_supercharger_boost_bar() -> float:
	if engine_node != null:
		return engine_node.get_supercharger_boost_bar()
	return 0.0

## Live-configure independent Turbocharger (`bov_mode`: 0=None, 1=BlowOff, 2=Flutter, 3=DualPort).
func configure_turbo(enabled: bool, max_boost_bar: float, spool_tau: float = 1.0, whistle: float = 1.0, bov_mode: int = 1) -> void:
	if engine_node != null:
		engine_node.configure_turbo(enabled, max_boost_bar, spool_tau, whistle, bov_mode)

## Drive surface-aware dynamic tire screech (`surface_type`: 0=DryAsphalt, 1=WetAsphalt, 2=Gravel, 3=Dirt, 4=Ice).
func set_tire_state(slip_long: float, slip_lat: float, slide_speed_ms: float, load_norm: float = 1.0, surface_type: int = 0) -> void:
	if engine_node != null:
		engine_node.set_tire_state(slip_long, slip_lat, slide_speed_ms, load_norm, surface_type)

## Set live gearbox sound (`kind`: 0=StreetHelical, 1=Sport, 2=StraightCutDogbox, `whine`: 0..2).
func set_gearbox(kind: int, whine: float = 0.0) -> void:
	gearbox_sound_mode = clampi(kind, 0, 2)
	gearbox_whine = clampf(whine, 0.0, 2.0)
	if engine_node != null:
		engine_node.set_gearbox(gearbox_sound_mode, gearbox_whine)

## Set optional downpipe mode (`0`=Stock, `1`=High-Flow Catted, `2`=Catless).
func set_downpipe(mode: int) -> void:
	downpipe_mode = clampi(mode, 0, 2)
	if engine_node != null:
		engine_node.set_downpipe(downpipe_mode)

## Live-configure independent Supercharger (`kind`: 0=Roots, 1=TwinScrew, 2=Centrifugal).
func configure_supercharger(enabled: bool, kind: int, max_boost_bar: float, pulley_ratio: float = 2.15, whine: float = 1.2) -> void:
	if engine_node != null:
		engine_node.configure_supercharger(enabled, kind, max_boost_bar, pulley_ratio, whine)

func _process(_delta: float) -> void:
	if engine_node == null:
		return
	if playing and _playback == null:
		_playback = get_stream_playback() as AudioStreamGeneratorPlayback
	if _playback != null:
		engine_node.fill_playback(_playback)
