class_name SurfaceData
extends Resource

## Physics, visual, and audio properties of a drivable surface.

@export var surface_id: String = "dry_asphalt"
@export var display_name: String = "Dry Asphalt"
@export var grip_multiplier: float = 1.05
@export var sliding_grip_ratio: float = 0.82
@export var slip_stiffness_multiplier: float = 1.0
@export var rolling_resistance: float = 0.015
@export var roughness_amplitude: float = 0.004
@export var roughness_frequency: float = 14.0
@export var particle_color: Color = Color(0.85, 0.85, 0.88, 0.45)
@export var particle_slip_threshold: float = 0.22
@export var audio_profile: String = "asphalt" ## asphalt, wet, dirt, gravel, ice, kerb

static var _cache: Dictionary = {}


static func get_preset(id: String) -> SurfaceData:
	if _cache.has(id):
		return _cache[id]

	var tres_path := "res://data/surfaces/%s.tres" % id
	if ResourceLoader.exists(tres_path):
		var loaded := load(tres_path) as SurfaceData
		if loaded:
			_cache[id] = loaded
			return loaded

	var s := SurfaceData.new()
	s.surface_id = id
	match id:
		"dry_asphalt":
			s.display_name = "Dry Asphalt"
			s.grip_multiplier = 1.00
			s.sliding_grip_ratio = 0.81
			s.slip_stiffness_multiplier = 1.05
			s.rolling_resistance = 0.013
			s.roughness_amplitude = 0.003
			s.roughness_frequency = 16.0
			s.particle_color = Color(0.88, 0.88, 0.90, 0.42)
			s.particle_slip_threshold = 0.24
			s.audio_profile = "asphalt"
		"wet_asphalt":
			s.display_name = "Wet Asphalt"
			s.grip_multiplier = 0.72
			s.sliding_grip_ratio = 0.70
			s.slip_stiffness_multiplier = 0.80
			s.rolling_resistance = 0.018
			s.roughness_amplitude = 0.003
			s.roughness_frequency = 14.0
			s.particle_color = Color(0.75, 0.85, 0.95, 0.35)
			s.particle_slip_threshold = 0.14
			s.audio_profile = "wet"
		"dirt":
			s.display_name = "Dirt"
			s.grip_multiplier = 0.62
			s.sliding_grip_ratio = 0.85
			s.slip_stiffness_multiplier = 0.58
			s.rolling_resistance = 0.032
			s.roughness_amplitude = 0.014
			s.roughness_frequency = 11.0
			s.particle_color = Color(0.54, 0.40, 0.26, 0.55)
			s.particle_slip_threshold = 0.08
			s.audio_profile = "dirt"
		"gravel":
			s.display_name = "Gravel"
			s.grip_multiplier = 0.68
			s.sliding_grip_ratio = 0.88
			s.slip_stiffness_multiplier = 0.62
			s.rolling_resistance = 0.028
			s.roughness_amplitude = 0.020
			s.roughness_frequency = 22.0
			s.particle_color = Color(0.62, 0.58, 0.52, 0.60)
			s.particle_slip_threshold = 0.06
			s.audio_profile = "gravel"
		"ice":
			s.display_name = "Ice"
			s.grip_multiplier = 0.22
			s.sliding_grip_ratio = 0.65
			s.slip_stiffness_multiplier = 0.30
			s.rolling_resistance = 0.010
			s.roughness_amplitude = 0.001
			s.roughness_frequency = 8.0
			s.particle_color = Color(0.90, 0.96, 1.0, 0.25)
			s.particle_slip_threshold = 0.20
			s.audio_profile = "ice"
		"kerb":
			s.display_name = "Kerb"
			s.grip_multiplier = 0.88
			s.sliding_grip_ratio = 0.78
			s.slip_stiffness_multiplier = 0.90
			s.rolling_resistance = 0.020
			s.roughness_amplitude = 0.032
			s.roughness_frequency = 28.0
			s.particle_color = Color(0.85, 0.85, 0.85, 0.35)
			s.particle_slip_threshold = 0.22
			s.audio_profile = "kerb"
		_:
			return get_preset("dry_asphalt")

	_cache[id] = s
	return s
