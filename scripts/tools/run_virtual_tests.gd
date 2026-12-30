extends SceneTree

## Headless CLI Entrypoint for the Virtual Test-Driving & Debug Suite.
## Usage:
##   Godot --headless --path <project> -s res://scripts/tools/run_virtual_tests.gd -- \
##     --car=all|civic|supra|impreza|tucson \
##     --test=all|skidpad|step_steer|sine_sweep|slalom|lane_change|braking|acceleration|straight_stability \
##     --tag=baseline \
##     --override="tire_base_grip=0.92,arb_rear_ratio=0.42" \
##     --ab-override="arb_rear_ratio=0.46,rear_lat_grip_mult=0.98"

var _car_arg: String = "all"
var _test_arg: String = "all"
var _tag_arg: String = ""
var _override_a: Dictionary = {}
var _override_b: Dictionary = {}
var _visual_arg: bool = false


func _init() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--car="):
			_car_arg = arg.substr(6).strip_edges()
		elif arg.begins_with("--test="):
			_test_arg = arg.substr(7).strip_edges()
		elif arg.begins_with("--tag="):
			_tag_arg = arg.substr(6).strip_edges()
		elif arg.begins_with("--override="):
			_override_a = _parse_kv(arg.substr(11))
		elif arg.begins_with("--ab-override="):
			_override_b = _parse_kv(arg.substr(14))
		elif arg == "--visual":
			_visual_arg = true
	call_deferred("_run")


func _parse_kv(raw: String) -> Dictionary:
	var out: Dictionary = {}
	for part in raw.split(",", false):
		var kv := part.split("=", false, 1)
		if kv.size() != 2:
			continue
		var k := kv[0].strip_edges()
		var v_str := kv[1].strip_edges()
		if v_str.to_lower() == "true":
			out[k] = true
		elif v_str.to_lower() == "false":
			out[k] = false
		elif v_str.is_valid_float():
			out[k] = float(v_str)
		else:
			out[k] = v_str
	return out


func _run() -> void:
	await process_frame
	var runner_script: GDScript = load("res://scripts/tools/virtual_test_runner.gd") as GDScript
	if runner_script == null or not runner_script.can_instantiate():
		push_error("Failed to load virtual_test_runner.gd")
		quit(1)
		return
	var runner: Node3D = runner_script.new()
	runner.name = "VirtualTestRunner"
	root.add_child(runner)
	await process_frame

	var cars: Array[String] = []
	if _car_arg == "all":
		cars = ["civic", "supra", "impreza", "tucson"]
	else:
		for c in _car_arg.split(",", false):
			cars.append(c.strip_edges())

	var tests: Array[String] = []
	if _test_arg == "all":
		tests = runner_script.ALL_MANEUVERS.duplicate()
	else:
		for t in _test_arg.split(",", false):
			tests.append(t.strip_edges())

	var hz := int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 120))
	print("========================================================================")
	print("  PROJECT DONATELLI — AUTOMATED VIRTUAL TEST SUITE (Jolt @ %d Hz)" % hz)
	print("  Cars: %s | Maneuvers: %d | Tag: %s" % [", ".join(cars), tests.size(), _tag_arg if not _tag_arg.is_empty() else "run"])
	print("========================================================================")

	for preset in cars:
		var tag_a := _tag_arg if _override_b.is_empty() else ((_tag_arg + "_A") if not _tag_arg.is_empty() else "A")
		var rep_a: Dictionary = await runner.run_suite(preset, tests, _override_a, tag_a, _visual_arg)
		_print_report(rep_a)

		if not _override_b.is_empty():
			var merged_b := _override_a.duplicate(true)
			for k in _override_b.keys():
				merged_b[k] = _override_b[k]
			var tag_b := (_tag_arg + "_B") if not _tag_arg.is_empty() else "B"
			var rep_b: Dictionary = await runner.run_suite(preset, tests, merged_b, tag_b, _visual_arg)
			_print_report(rep_b)
			var ab: Dictionary = runner_script.compare_reports(rep_a, rep_b)
			print("\n  [A/B COMPARISON: %s | Overrides B: %s]" % [preset.to_upper(), str(_override_b)])
			for mk in ab.keys():
				var row: Dictionary = ab[mk]
				if row.has("delta"):
					print("    %-30s A=%8.2f | B=%8.2f | delta=%+7.2f (%+5.1f%%)" % [
						mk, float(row["a"]), float(row["b"]), float(row["delta"]), float(row["pct"])
					])
				else:
					print("    %-30s A=%s | B=%s" % [mk, str(row["a"]), str(row["b"])])

	runner.queue_free()
	await process_frame
	quit(0)


func _print_report(rep: Dictionary) -> void:
	print("\n------------------------------------------------------------------------")
	print("CAR: %s (%s) | Log: %s" % [str(rep["vehicle_name"]), str(rep["preset"]), str(rep["log_dir"])])
	var mans: Dictionary = rep.get("maneuvers", {})
	for m_id in mans.keys():
		var m: Dictionary = mans[m_id]
		var pairs: PackedStringArray = []
		for k in m.keys():
			pairs.append("%s=%s" % [str(k), str(m[k])])
		print("  [%-18s] %s" % [str(m_id), " | ".join(pairs)])

	var bms: Dictionary = rep.get("benchmarks", {})
	if not bms.is_empty():
		var pass_c := 0
		var warn_c := 0
		var fail_c := 0
		print("  --- BENCHMARK EVALUATION ---")
		for bk in bms.keys():
			var b: Dictionary = bms[bk]
			var st := str(b["status"])
			if st == "PASS":
				pass_c += 1
			elif st == "WARN":
				warn_c += 1
			else:
				fail_c += 1
			print("    %-30s %7.2f  [%7.2f .. %7.2f]  %-4s (%+5.1f%%)" % [
				str(bk), float(b["value"]), float(b["min"]), float(b["max"]), st, float(b["delta_pct"])
			])
		print("  SCORE: PASS=%d | WARN=%d | FAIL=%d" % [pass_c, warn_c, fail_c])
