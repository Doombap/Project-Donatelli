class_name ExhaustBackfireFX
extends Node3D

## Brief exhaust flame burst + warm OmniLight3D flash on high-RPM upshifts
## and rev-limiter cuts (zero physics cost, skips work in headless mode).

var _flames: Array[MeshInstance3D] = []
var _light: OmniLight3D = null
var _timer: float = 0.0
var _duration: float = 0.075
var _rng := RandomNumberGenerator.new()


func setup(cfg: VehicleConfig) -> void:
	if DisplayServer.get_name() == "headless":
		return
	_rng.randomize()

	var is_dual := (cfg != null and ("supra" in cfg.id or "tucson" in cfg.id))
	var z_pos := (cfg.length_m * 0.48) if cfg != null else 2.15
	var y_pos := 0.28
	var xs: Array[float] = []
	if is_dual:
		xs = [-0.52, 0.52]
	else:
		xs = [-0.46]

	var f_mat := StandardMaterial3D.new()
	f_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	f_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	f_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	f_mat.albedo_color = Color(1.0, 0.55, 0.14, 0.92)
	f_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var cone := CylinderMesh.new()
	cone.top_radius = 0.005
	cone.bottom_radius = 0.055
	cone.height = 0.36
	cone.radial_segments = 8
	cone.material = f_mat

	for x_off in xs:
		var mi := MeshInstance3D.new()
		mi.mesh = cone
		mi.position = Vector3(x_off, y_pos, z_pos + 0.16)
		mi.rotation_degrees = Vector3(90.0, 0.0, 0.0) # Tip pointing backward (+Z)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		add_child(mi)
		_flames.append(mi)

	_light = OmniLight3D.new()
	_light.position = Vector3(0.0, y_pos + 0.08, z_pos + 0.35)
	_light.light_color = Color(1.0, 0.55, 0.18)
	_light.light_energy = 2.4
	_light.omni_range = 3.2
	_light.shadow_enabled = false
	_light.visible = false
	add_child(_light)


func trigger(intensity: float = 1.0) -> void:
	if DisplayServer.get_name() == "headless" or _flames.is_empty():
		return
	_duration = lerpf(0.055, 0.092, clampf(intensity, 0.0, 1.2))
	_timer = _duration
	for f in _flames:
		f.visible = true
		var s := _rng.randf_range(0.75, 1.28) * clampf(intensity, 0.7, 1.35)
		f.scale = Vector3(s, s * _rng.randf_range(0.85, 1.35), s)
		f.rotation_degrees.z = _rng.randf_range(-12.0, 12.0)
	if _light != null:
		_light.visible = true
		_light.light_energy = 2.6 * clampf(intensity, 0.6, 1.4)


func _process(dt: float) -> void:
	if _timer <= 0.0:
		return
	_timer -= dt
	if _timer <= 0.0:
		for f in _flames:
			f.visible = false
		if _light != null:
			_light.visible = false
	else:
		var t := clampf(_timer / maxf(_duration, 0.01), 0.0, 1.0)
		if _light != null:
			_light.light_energy = 2.8 * t
