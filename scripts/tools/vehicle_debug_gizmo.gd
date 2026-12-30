class_name VehicleDebugGizmo
extends Node3D

## Lightweight 3D Force Vector & Velocity Debug Gizmo (Single ImmediateMesh).
## Toggle live with [F4] or enable automatically during `--visual` test runs.
## Draws per wheel at contact patch:
##   - Green: Fz (vertical normal load, 1m per 4000 N)
##   - Red:   Fx (longitudinal force, 1m per 2500 N)
##   - Cyan:  Fy (lateral force, 1m per 2500 N)
## Draws at roof height:
##   - Yellow: chassis velocity vector
##   - White:  chassis forward heading vector

@export var enabled: bool = false

var _vehicle: VehicleController = null
var _mesh_inst: MeshInstance3D = null
var _mesh: ImmediateMesh = null
var _mat: StandardMaterial3D = null


func _ready() -> void:
	_mesh = ImmediateMesh.new()
	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.vertex_color_use_as_albedo = true
	_mat.no_depth_test = true
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

	_mesh_inst = MeshInstance3D.new()
	_mesh_inst.name = "ForceVectorsMesh"
	_mesh_inst.mesh = _mesh
	_mesh_inst.material_override = _mat
	_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_inst.top_level = true
	add_child(_mesh_inst)
	set_process(enabled)


func set_vehicle(vehicle: VehicleController) -> void:
	_vehicle = vehicle
	if _mesh != null and not enabled:
		_mesh.clear_surfaces()


func set_enabled(on: bool) -> void:
	enabled = on
	set_process(enabled)
	if not enabled and _mesh != null:
		_mesh.clear_surfaces()


func toggle() -> bool:
	set_enabled(not enabled)
	return enabled


func _process(_dt: float) -> void:
	if not enabled or _mesh == null:
		return
	_mesh.clear_surfaces()
	if _vehicle == null or not is_instance_valid(_vehicle):
		return

	_mesh.surface_begin(Mesh.PRIMITIVE_LINES)

	for w in _vehicle.wheels:
		if not is_instance_valid(w):
			continue
		var w_xf := w.get_global_transform_interpolated()
		var origin := w.contact_point if w.is_grounded else w_xf.origin
		if w.is_grounded and w.normal_load > 5.0:
			var fz_len := clampf(w.normal_load / 4000.0, 0.05, 2.8)
			var fz_col := Color(0.95, 0.25, 0.25, 0.95) if (w.compression / maxf(w.max_travel, 0.01)) >= 0.96 else Color(0.25, 0.95, 0.42, 0.95)
			_draw_arrow(origin, origin + w.contact_normal * fz_len, fz_col)

			var wb := w_xf.basis.rotated(w_xf.basis.y, w.steer_angle)
			var fwd := (-wb.z - w.contact_normal * (-wb.z).dot(w.contact_normal)).normalized()
			var right := (wb.x - w.contact_normal * wb.x.dot(w.contact_normal)).normalized()

			var fx := w.last_tire_output.force_long
			if absf(fx) > 25.0:
				var fx_len := clampf(fx / 2500.0, -2.5, 2.5)
				_draw_arrow(origin + Vector3(0.0, 0.04, 0.0), origin + Vector3(0.0, 0.04, 0.0) + fwd * fx_len, Color(0.98, 0.25, 0.25, 0.95))

			var fy := w.last_tire_output.force_lat
			if absf(fy) > 25.0:
				var fy_len := clampf(fy / 2500.0, -2.5, 2.5)
				_draw_arrow(origin + Vector3(0.0, 0.08, 0.0), origin + Vector3(0.0, 0.08, 0.0) + right * fy_len, Color(0.15, 0.88, 0.98, 0.95))

	# Roof-level velocity vs heading vectors
	var v_xf := _vehicle.get_global_transform_interpolated()
	var roof := v_xf.origin + v_xf.basis.y * 1.65
	var heading := -v_xf.basis.z
	_draw_arrow(roof, roof + heading * 2.2, Color(0.98, 0.98, 0.98, 0.90))
	if _vehicle.linear_velocity.length() > 1.0:
		var vel_len := clampf(_vehicle.linear_velocity.length() * 0.14, 0.6, 5.0)
		_draw_arrow(roof, roof + _vehicle.linear_velocity.normalized() * vel_len, Color(0.99, 0.82, 0.18, 0.95))

	_mesh.surface_end()


func _draw_arrow(a: Vector3, b: Vector3, col: Color) -> void:
	_mesh.surface_set_color(col)
	_mesh.surface_add_vertex(a)
	_mesh.surface_add_vertex(b)

	var d := b - a
	var length := d.length()
	if length < 0.12:
		return
	var dir := d / length
	var ref_up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT
	var side := dir.cross(ref_up).normalized()
	var head := clampf(length * 0.2, 0.08, 0.24)
	_mesh.surface_add_vertex(b)
	_mesh.surface_add_vertex(b - dir * head + side * (head * 0.45))
	_mesh.surface_add_vertex(b)
	_mesh.surface_add_vertex(b - dir * head - side * (head * 0.45))
