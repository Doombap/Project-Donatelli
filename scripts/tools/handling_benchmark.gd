extends SceneTree

## Deterministic headless handling benchmark for Project Donatelli.
## Measures BEFORE and AFTER telemetry on Civic EK9 (FWD), GR Supra (RWD), Impreza 22B (AWD).

var phase: String = "before"

func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--phase="):
			phase = arg.substr(8)
	call_deferred("_run")

func _step(n: int) -> void:
	for _i in range(n):
		await physics_frame

func _reset(car: Node, speed_ms: float, pos: Vector3) -> void:
	car.global_transform = Transform3D(Basis.IDENTITY, pos)
	car.linear_velocity = Vector3(0.0, 0.0, -speed_ms)
	car.angular_velocity = Vector3.ZERO
	car.drivetrain.gear = 3 if speed_ms > 18.0 else (2 if speed_ms > 10.0 else 1)
	car.drivetrain.is_shifting = false
	car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
	car.input_mgr.inject_simulated_axis(JOY_AXIS_LEFT_X, 0.0)

func _pitch_deg(car: Node) -> float:
	# Nose up (squat) = positive; Nose down (dive) = negative
	return rad_to_deg(asin(clampf((-car.global_transform.basis.z).y, -1.0, 1.0)))

func _roll_deg(car: Node) -> float:
	return rad_to_deg(asin(clampf(car.global_transform.basis.x.y, -1.0, 1.0)))

func _run() -> void:
	var packed := load("res://scenes/main.tscn") as PackedScene
	var main := packed.instantiate()
	root.add_child(main)
	await process_frame
	await process_frame

	var hz := int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 120))
	var presets := ["civic", "supra", "impreza", "tucson"]

	print("=== HANDLING BENCHMARK phase=%s hz=%d engine=%s ===" % [
		phase, hz, str(ProjectSettings.get_setting("physics/3d/physics_engine", "DEFAULT"))
	])

	var x_map := {"civic": -60.0, "supra": -20.0, "impreza": 20.0, "tucson": 60.0}
	for pkey in presets:
		var car := main.get_node_or_null("Vehicle_" + pkey)
		if car == null:
			continue
		car.set_controlled(true)
		var base_pos := Vector3(float(x_map.get(pkey, 0.0)), 0.35, 0.0)
		# Keep benchmark cars on flat dry asphalt away from kerbs
		print("--- CAR=%s (%s) mass=%.0f com=%s ang_damp=%.2f esc=%s ---" % [
			pkey, car.config.drivetrain_layout, car.mass, str(car.center_of_mass), car.angular_damp, str(car.esc_enabled)
		])

		# 1. Rest (1.5s)
		_reset(car, 0.0, base_pos)
		await _step(int(hz * 0.5))
		var p0: Vector3 = car.global_position
		var max_drift := 0.0
		for _i in range(int(hz * 1.5)):
			await physics_frame
			max_drift = maxf(max_drift, car.global_position.distance_to(p0))
		var ws: Array = car.wheels
		print("[%s_REST] comp_pct=[%.0f,%.0f,%.0f,%.0f] fz_kn=[%.2f,%.2f,%.2f,%.2f] drift_m=%.4f" % [
			pkey,
			(ws[0].compression / maxf(ws[0].max_travel, 0.01)) * 100.0,
			(ws[1].compression / maxf(ws[1].max_travel, 0.01)) * 100.0,
			(ws[2].compression / maxf(ws[2].max_travel, 0.01)) * 100.0,
			(ws[3].compression / maxf(ws[3].max_travel, 0.01)) * 100.0,
			ws[0].normal_load / 1000.0, ws[1].normal_load / 1000.0, ws[2].normal_load / 1000.0, ws[3].normal_load / 1000.0,
			max_drift
		])

		# 2. Launch (4.0s full throttle)
		_reset(car, 0.0, base_pos)
		await _step(int(hz * 0.3))
		car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
		var max_squat := -99.0
		var gear_15 := ""
		for i in range(int(hz * 4.0)):
			await physics_frame
			max_squat = maxf(max_squat, _pitch_deg(car))
			if i == int(hz * 1.5):
				gear_15 = car.drivetrain.get_gear_label()
		print("[%s_LAUNCH] speed_4s_kmh=%.1f max_squat_deg=%.2f gear_1.5s=%s gear_4s=%s" % [
			pkey, car.linear_velocity.length() * 3.6, max_squat, gear_15, car.drivetrain.get_gear_label()
		])

		# 3. Hard Braking (100 km/h -> 0, 3.0s)
		_reset(car, 27.78, base_pos)
		await _step(int(hz * 0.15))
		var b_start: Vector3 = car.global_position
		var prev_s: float = car.linear_velocity.length()
		car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_LEFT, 1.0)
		var peak_dec := 0.0
		var max_dive := 99.0
		var stop_d := 0.0
		for i in range(int(hz * 3.0)):
			await physics_frame
			var s: float = car.linear_velocity.length()
			var d_g: float = ((prev_s - s) * float(hz)) / 9.81
			prev_s = s
			if i > 6 and d_g < 4.0:
				peak_dec = maxf(peak_dec, d_g)
			max_dive = minf(max_dive, _pitch_deg(car))
			if s < 0.5 and stop_d == 0.0:
				stop_d = car.global_position.distance_to(b_start)
		if stop_d == 0.0:
			stop_d = car.global_position.distance_to(b_start)
		print("[%s_BRAKE] stop_dist_m=%.1f end_kmh=%.1f peak_decel_g=%.2f max_dive_deg=%.2f" % [
			pkey, stop_d, car.linear_velocity.length() * 3.6, peak_dec, max_dive
		])

		# 4. Skidpad (70 km/h = 19.44 m/s, 0.65 left steer, 3.0s)
		_reset(car, 19.44, base_pos)
		await _step(int(hz * 0.15))
		car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_RIGHT, 0.35)
		car.input_mgr.inject_simulated_axis(JOY_AXIS_LEFT_X, -0.65)
		var max_lat_g := 0.0
		var max_roll := 0.0
		var max_slip_d := 0.0
		var flipped := false
		for _i in range(int(hz * 3.0)):
			await physics_frame
			max_lat_g = maxf(max_lat_g, absf(car.local_accel.x / 9.81))
			max_roll = maxf(max_roll, absf(_roll_deg(car)))
			for w in car.wheels:
				max_slip_d = maxf(max_slip_d, absf(rad_to_deg(w.last_tire_output.slip_angle)))
			if car.global_transform.basis.y.y < 0.35:
				flipped = true
		print("[%s_SKIDPAD] peak_lat_g=%.2f max_roll_deg=%.2f max_slip_deg=%.1f flipped=%s" % [
			pkey, max_lat_g, max_roll, max_slip_d, str(flipped)
		])

		# 5. Slalom (75 km/h = 20.83 m/s, 0.55 Hz sine, 4.0s)
		_reset(car, 20.83, base_pos)
		await _step(int(hz * 0.15))
		car.input_mgr.inject_simulated_axis(JOY_AXIS_TRIGGER_RIGHT, 0.30)
		var r_min := 0.0
		var r_max := 0.0
		flipped = false
		for i in range(int(hz * 4.0)):
			var t := float(i) / float(hz)
			car.input_mgr.inject_simulated_axis(JOY_AXIS_LEFT_X, sin(t * TAU * 0.55) * 0.65)
			await physics_frame
			var r := _roll_deg(car)
			r_min = minf(r_min, r)
			r_max = maxf(r_max, r)
			if car.global_transform.basis.y.y < 0.35:
				flipped = true
		print("[%s_SLALOM] roll_range_deg=[%.2f, %.2f] flipped=%s end_kmh=%.1f" % [
			pkey, r_min, r_max, str(flipped), car.linear_velocity.length() * 3.6
		])

		car.input_mgr.clear_simulated_axes()
		car.set_controlled(false)

	main.queue_free()
	await process_frame
	quit(0)
