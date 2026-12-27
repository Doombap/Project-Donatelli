extends RefCounted
class_name JoltVehiclePresetLoader

## Loads Firing Order real-world JSON car presets (55 cars) into clean Dictionaries
## and Godot Curve resources ready for a custom 120 Hz Jolt RigidBody3D + ShapeCast3D controller.

static func load_preset(json_path: String) -> Dictionary:
	var txt := FileAccess.get_file_as_string(json_path)
	if txt.is_empty():
		push_error("JoltVehiclePresetLoader: Could not read preset: " + json_path)
		return {}
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("JoltVehiclePresetLoader: Invalid JSON in: " + json_path)
		return {}
	return parsed

## Converts `powertrain.torque_curve` into a Godot Curve where X is RPM (0..redline) and Y is torque (Nm).
static func build_torque_curve(preset: Dictionary) -> Curve:
	var curve := Curve.new()
	var pt: Dictionary = preset.get("powertrain", {})
	var redline := float(pt.get("redline_rpm", 7000.0))
	var peak_tq := float(pt.get("peak_torque_nm", 300.0))
	curve.min_domain = 0.0
	curve.max_domain = redline
	curve.min_value = 0.0
	curve.max_value = maxf(peak_tq * 1.15, 100.0)

	var points: Array = pt.get("torque_curve", [])
	if points.is_empty():
		curve.add_point(Vector2(0.0, peak_tq * 0.45))
		curve.add_point(Vector2(redline * 0.55, peak_tq))
		curve.add_point(Vector2(redline, peak_tq * 0.78))
		return curve

	for p in points:
		if typeof(p) == TYPE_DICTIONARY:
			var r := float(p.get("rpm", 0.0))
			var tq := float(p.get("torque_nm", 0.0))
			curve.add_point(Vector2(r, tq))
	curve.bake()
	return curve

## Extracts flat physics parameters ready to apply to a custom Jolt RigidBody3D vehicle.
static func extract_jolt_config(preset: Dictionary) -> Dictionary:
	var pt: Dictionary = preset.get("powertrain", {})
	var tires: Dictionary = preset.get("tires", {})
	var aero: Dictionary = preset.get("aero", {})
	var brakes: Dictionary = preset.get("brakes", {})
	var susp: Dictionary = preset.get("suspension", {})

	var wb := float(preset.get("wheelbase_m", 2.7))
	var wt_f := float(preset.get("weight_distribution_front", 0.52))
	var tf := float(preset.get("track_front_m", 1.55)) * 0.5
	var tr := float(preset.get("track_rear_m", 1.55)) * 0.5
	var half_wb := wb * 0.5
	# Shift Center of Mass Z forward/back according to weight distribution (Godot -Z or +Z depends on your car forward axis).
	var com_offset_z := (wt_f - 0.5) * wb

	return {
		"id": str(preset.get("id", "")),
		"name": "%s %s (%s)" % [preset.get("make", ""), preset.get("model", ""), str(preset.get("year", ""))],
		"class": str(preset.get("class", "")),
		"mass_kg": float(preset.get("curb_mass_kg", 1500.0)),
		"com_offset_z": com_offset_z,
		"cg_height_m": float(preset.get("cg_height_m", 0.50)),
		"wheelbase_m": wb,
		"wheel_positions": {
			"fl": Vector3(-tf, 0.0, half_wb),
			"fr": Vector3(tf, 0.0, half_wb),
			"rl": Vector3(-tr, 0.0, -half_wb),
			"rr": Vector3(tr, 0.0, -half_wb),
		},
		"wheel_radius_m": float(tires.get("rolling_radius_m", 0.33)),
		"peak_grip_g": float(tires.get("peak_grip_g", 0.95)),
		"front_spring_n_m": float(susp.get("front_spring_n_mm", 45.0)) * 1000.0,
		"rear_spring_n_m": float(susp.get("rear_spring_n_mm", 45.0)) * 1000.0,
		"front_damper_ratio": float(susp.get("front_damper_ratio", 0.38)),
		"rear_damper_ratio": float(susp.get("rear_damper_ratio", 0.40)),
		"ride_height_m": float(susp.get("ride_height_mm", 130.0)) / 1000.0,
		"suspension_travel_m": float(susp.get("travel_mm", 145.0)) / 1000.0,
		"gear_ratios": pt.get("gear_ratios", [3.5, 2.1, 1.4, 1.0, 0.8]),
		"final_drive": float(pt.get("final_drive", 3.55)),
		"drivetrain": str(pt.get("drivetrain", "RWD")),
		"idle_rpm": float(pt.get("idle_rpm", 800.0)),
		"redline_rpm": float(pt.get("redline_rpm", 7000.0)),
		"peak_torque_nm": float(pt.get("peak_torque_nm", 350.0)),
		"drag_coeff": float(aero.get("drag_coeff", 0.32)),
		"frontal_area_m2": float(aero.get("frontal_area_m2", 2.2)),
		"downforce_coeff": float(aero.get("downforce_coeff", 0.0)),
		"brake_bias_front": float(brakes.get("brake_bias_front", 0.65)),
		"max_brake_decel_g": float(brakes.get("max_decel_g", 1.05)),
		"torque_curve": build_torque_curve(preset),
	}
