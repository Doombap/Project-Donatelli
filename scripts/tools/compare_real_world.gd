extends SceneTree

## Real-World vs In-Game Physics Comparator.
## Runs 0-100 km/h, 100-0 km/h braking, and Skidpad on Civic, Supra & Impreza,
## then compares directly against data/vehicles/real_world_benchmarks.json.

func _init() -> void:
	call_deferred("_run")

func _step(n: int) -> void:
	for _i in range(n):
		await physics_frame

func _reset(car: Node, speed_ms: float, pos: Vector3) -> void:
	car.global_transform = Transform3D(Basis.IDENTITY, pos)
	car.linear_velocity = Vector3(0.0, 0.0, -speed_ms)
	car.angular_velocity = Vector3.ZERO
	car.drivetrain.gear = 3 if speed_ms > 18.0 else 1
	car.drivetrain.is_shifting = false
	car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
	car.input_mgr.inject_simulated_axis(JOY_AXIS_LEFT_X, 0.0)

func _verdict(val: float, rng: Array, unit: String) -> String:
	var lo := float(rng[0])
	var hi := float(rng[1])
	if val >= lo and val <= hi:
		return "%.2f%s [OK: %.2f..%.2f]" % [val, unit, lo, hi]
	var mid := (lo + hi) * 0.5
	var pct := ((val - mid) / maxf(absf(mid), 0.001)) * 100.0
	return "%.2f%s [DELTA %+.0f%% vs %.2f..%.2f]" % [val, unit, pct, lo, hi]

func _run() -> void:
	var btxt := FileAccess.get_file_as_string("res://data/vehicles/real_world_benchmarks.json")
	var benchmarks: Dictionary = JSON.parse_string(btxt)

	var packed := load("res://scenes/main.tscn") as PackedScene
	var main := packed.instantiate()
	root.add_child(main)
	await process_frame
	await process_frame

	var hz := int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 120))
	print("=== REAL-WORLD COMPARISON REPORT (Jolt @ %d Hz) ===" % hz)

	for pkey in ["civic", "supra", "impreza", "tucson"]:
		var car := main.get_node_or_null("Vehicle_" + pkey)
		if car == null or not benchmarks.has(pkey):
			continue
		var bm: Dictionary = benchmarks[pkey]
		car.set_controlled(true)
		var x_map := {"civic": -60.0, "supra": -20.0, "impreza": 20.0, "tucson": 60.0}
		var base_pos := Vector3(float(x_map.get(pkey, 0.0)), 0.35, 0.0)

		# 1. 0-100 km/h Launch (max 9.0s)
		_reset(car, 0.0, base_pos)
		await _step(int(hz * 0.3))
		car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
		var t_100 := -1.0
		var max_squat := -99.0
		for i in range(int(hz * 9.0)):
			await physics_frame
			var pitch := rad_to_deg(asin(clampf((-car.global_transform.basis.z).y, -1.0, 1.0)))
			max_squat = maxf(max_squat, pitch)
			if car.linear_velocity.length() * 3.6 >= 100.0:
				t_100 = float(i) / float(hz)
				break

		# 2. 100-0 km/h Hard Braking (max 5.0s)
		_reset(car, 27.78, base_pos)
		await _step(int(hz * 0.12))
		var b_start: Vector3 = car.global_position
		car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_LEFT, 1.0)
		var stop_m := 0.0
		var max_dive := 99.0
		for _i in range(int(hz * 5.0)):
			await physics_frame
			var pitch := rad_to_deg(asin(clampf((-car.global_transform.basis.z).y, -1.0, 1.0)))
			max_dive = minf(max_dive, pitch)
			if car.linear_velocity.length() < 0.45:
				stop_m = car.global_position.distance_to(b_start)
				break
		if stop_m == 0.0:
			stop_m = car.global_position.distance_to(b_start)

		# 3. Skidpad (65 km/h steady left turn, 3.0s)
		_reset(car, 18.06, base_pos)
		await _step(int(hz * 0.15))
		car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_RIGHT, 0.35)
		car.input_mgr.inject_simulated_axis(JOY_AXIS_LEFT_X, -0.80)
		var peak_lat_g := 0.0
		var max_roll := 0.0
		for i in range(int(hz * 3.0)):
			await physics_frame
			if i > int(hz * 0.4):
				var spd: float = car.linear_velocity.length()
				var lat_g: float = absf(spd * car.angular_velocity.y) / 9.81
				peak_lat_g = maxf(peak_lat_g, lat_g)
				var roll := absf(rad_to_deg(asin(clampf(car.global_transform.basis.x.y, -1.0, 1.0))))
				max_roll = maxf(max_roll, roll)

		print("\n[%s]" % str(bm["name"]))
		print("  0-100 km/h : %s" % (_verdict(t_100, bm["zero_to_100_s"], "s") if t_100 > 0.0 else "NOT REACHED in 9s"))
		print("  100-0 Brake: %s" % _verdict(stop_m, bm["brake_100_to_0_m"], "m"))
		print("  Skidpad G  : %s" % _verdict(peak_lat_g, bm["skidpad_lat_g"], "G"))
		print("  Corner Roll: %s" % _verdict(max_roll, bm["corner_roll_deg"], "d"))
		print("  Dive/Squat : dive=%s | squat=%s" % [
			_verdict(max_dive, bm["brake_dive_deg"], "d"),
			_verdict(max_squat, bm["launch_squat_deg"], "d")
		])

		car.input_mgr.clear_simulated_axes()
		car.set_controlled(false)

	main.queue_free()
	await process_frame
	quit(0)
