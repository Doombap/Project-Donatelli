class_name VirtualTestBenchUI
extends Node3D

## Interactive Motorsport DIL Virtual Test-Driving Workbench UI
## - Select any car preset & maneuver (or full 8-test suite)
## - Configure live A/B setup parameter overrides & compare side-by-side
## - Real-time rolling telemetry graphs (steering, slip angles, Fz loads, susp, speed, G/yaw)
## - Live 3D viewport tracking the virtual driver + results & benchmark table

const VirtualTestRunnerScript := preload("res://scripts/tools/virtual_test_runner.gd")
const MAX_GRAPH_SAMPLES := 300

var runner: Node3D
var bench_cam: Camera3D
var _cam_mode: int = 0 # 0=Chase, 1=TopDown, 2=Side

var _baseline_report: Dictionary = {}
var _latest_report: Dictionary = {}
var _history: Array[Dictionary] = []

# UI controls
var _car_opt: OptionButton
var _test_opt: OptionButton
var _speed_opt: OptionButton
var _run_btn: Button
var _ab_btn: Button
var _stop_btn: Button
var _status_lbl: Label
var _log_lbl: Label
var _results_text: RichTextLabel
var _graph_panel: Control

# Override controls
var _ov_grip: SpinBox
var _ov_f_grip: SpinBox
var _ov_r_grip: SpinBox
var _ov_arb_f: SpinBox
var _ov_arb_r: SpinBox
var _ov_freq_f: SpinBox
var _ov_freq_r: SpinBox
var _ov_hs_steer: SpinBox
var _ov_speed_steer: CheckButton
var _ov_tcs: CheckButton
var _ov_abs: CheckButton
var _ov_esc: CheckButton
var _ov_use_overrides: CheckButton


func _ready() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_setup_scene_env()

	runner = VirtualTestRunnerScript.new()
	runner.name = "VirtualTestRunner"
	add_child(runner)
	runner.sample_recorded.connect(_on_sample_recorded)
	runner.maneuver_started.connect(_on_maneuver_started)
	runner.maneuver_completed.connect(_on_maneuver_completed)
	runner.suite_completed.connect(_on_suite_completed)

	_build_ui()
	_load_defaults_for_preset("impreza")


func _setup_scene_env() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	var sky := Sky.new()
	var smat := ProceduralSkyMaterial.new()
	smat.sky_top_color = Color(0.18, 0.32, 0.54)
	smat.sky_horizon_color = Color(0.62, 0.72, 0.82)
	sky.sky_material = smat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 32.0, 0.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	add_child(sun)

	bench_cam = Camera3D.new()
	bench_cam.name = "BenchCamera"
	bench_cam.position = Vector3(5.0, 3.2, 7.0)
	bench_cam.current = true
	add_child(bench_cam)


func _process(dt: float) -> void:
	if runner and runner.get("active_car") != null and is_instance_valid(runner.get("active_car")) and bench_cam:
		var car: Node3D = runner.get("active_car") as Node3D
		var p: Vector3 = car.global_position
		var fwd: Vector3 = -car.global_transform.basis.z
		var right: Vector3 = car.global_transform.basis.x
		var target_cam_pos: Vector3
		if _cam_mode == 0:
			target_cam_pos = p - fwd * 6.8 + Vector3(0.0, 2.5, 0.0)
		elif _cam_mode == 1:
			target_cam_pos = p + Vector3(0.0, 26.0, 0.1)
		else:
			target_cam_pos = p + right * 7.5 + Vector3(0.0, 1.8, 0.0)
		bench_cam.global_position = bench_cam.global_position.lerp(target_cam_pos, clampf(dt * 8.0, 0.0, 1.0))
		bench_cam.look_at(p + Vector3(0.0, 0.7, 0.0), Vector3.UP)

	if _graph_panel and not _history.is_empty():
		_graph_panel.queue_redraw()


func _build_ui() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "WorkbenchUI"
	add_child(canvas)

	var root_ctrl := Control.new()
	root_ctrl.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(root_ctrl)

	# --- Top Toolbar ---
	var top_bar := PanelContainer.new()
	top_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top_bar.offset_bottom = 48.0
	top_bar.add_theme_stylebox_override("panel", _panel_style(Color(0.07, 0.09, 0.12, 0.92)))
	root_ctrl.add_child(top_bar)

	var top_hb := HBoxContainer.new()
	top_hb.add_theme_constant_override("separation", 10)
	top_bar.add_child(top_hb)

	var title := Label.new()
	title.text = "  DIL VIRTUAL TEST BENCH  "
	title.add_theme_color_override("font_color", Color(0.28, 0.78, 1.0))
	top_hb.add_child(title)

	_car_opt = OptionButton.new()
	_car_opt.add_item("Subaru Impreza 22B (AWD)", 0)
	_car_opt.add_item("Toyota GR Supra 3.0 (RWD)", 1)
	_car_opt.add_item("Honda Civic EK9 (FWD)", 2)
	_car_opt.add_item("Hyundai Tucson PHEV (AWD)", 3)
	_car_opt.item_selected.connect(_on_car_selected)
	top_hb.add_child(_car_opt)

	_test_opt = OptionButton.new()
	_test_opt.add_item("Full Suite (All %d Tests)" % VirtualTestRunnerScript.ALL_MANEUVERS.size(), 0)
	for i in range(VirtualTestRunnerScript.ALL_MANEUVERS.size()):
		var mid: String = VirtualTestRunnerScript.ALL_MANEUVERS[i]
		_test_opt.add_item(str(VirtualTestRunnerScript.MANEUVER_LABELS.get(mid, mid)), i + 1)
	top_hb.add_child(_test_opt)

	_speed_opt = OptionButton.new()
	_speed_opt.add_item("1x Live", 0)
	_speed_opt.add_item("2x Fast", 1)
	_speed_opt.add_item("4x Sim", 2)
	_speed_opt.item_selected.connect(_on_speed_selected)
	top_hb.add_child(_speed_opt)

	_run_btn = Button.new()
	_run_btn.text = "Run Test"
	_run_btn.pressed.connect(_on_run_pressed)
	top_hb.add_child(_run_btn)

	_ab_btn = Button.new()
	_ab_btn.text = "Run A/B Compare"
	_ab_btn.pressed.connect(_on_ab_pressed)
	top_hb.add_child(_ab_btn)

	_stop_btn = Button.new()
	_stop_btn.text = "Stop"
	_stop_btn.disabled = true
	_stop_btn.pressed.connect(func(): runner.cancel())
	top_hb.add_child(_stop_btn)

	var cam_btn := Button.new()
	cam_btn.text = "Cam"
	cam_btn.pressed.connect(func(): _cam_mode = (_cam_mode + 1) % 3)
	top_hb.add_child(cam_btn)

	_status_lbl = Label.new()
	_status_lbl.text = "Idle"
	_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top_hb.add_child(_status_lbl)

	# --- Left Panel: Setup & A/B Overrides ---
	var left_panel := PanelContainer.new()
	left_panel.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	left_panel.offset_top = 52.0
	left_panel.offset_bottom = -236.0
	left_panel.offset_right = 290.0
	left_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.07, 0.09, 0.12, 0.86)))
	root_ctrl.add_child(left_panel)

	var l_scroll := ScrollContainer.new()
	left_panel.add_child(l_scroll)

	var l_vb := VBoxContainer.new()
	l_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l_vb.add_theme_constant_override("separation", 5)
	l_scroll.add_child(l_vb)

	var ov_title := Label.new()
	ov_title.text = "SETUP B / OVERRIDES"
	ov_title.add_theme_color_override("font_color", Color(1.0, 0.72, 0.28))
	l_vb.add_child(ov_title)

	_ov_use_overrides = CheckButton.new()
	_ov_use_overrides.text = "Apply Overrides on Run"
	_ov_use_overrides.button_pressed = false
	l_vb.add_child(_ov_use_overrides)

	_ov_grip = _add_spin(l_vb, "Tire Base Grip", 0.50, 1.40, 0.01, 0.90)
	_ov_f_grip = _add_spin(l_vb, "Front Lat Grip Mult", 0.80, 1.25, 0.01, 1.02)
	_ov_r_grip = _add_spin(l_vb, "Rear Lat Grip Mult", 0.80, 1.25, 0.01, 1.00)
	_ov_arb_f = _add_spin(l_vb, "Front ARB Ratio", 0.10, 0.80, 0.02, 0.28)
	_ov_arb_r = _add_spin(l_vb, "Rear ARB Ratio", 0.10, 0.80, 0.02, 0.42)
	_ov_freq_f = _add_spin(l_vb, "Front Spring Hz", 1.10, 2.80, 0.05, 1.68)
	_ov_freq_r = _add_spin(l_vb, "Rear Spring Hz", 1.10, 2.80, 0.05, 1.64)
	_ov_hs_steer = _add_spin(l_vb, "High-Spd Steer Deg", 8.0, 34.0, 0.5, 14.0)

	_ov_speed_steer = CheckButton.new()
	_ov_speed_steer.text = "Speed-Aware Steer"
	_ov_speed_steer.button_pressed = true
	l_vb.add_child(_ov_speed_steer)

	_ov_tcs = CheckButton.new()
	_ov_tcs.text = "TCS Enabled"
	_ov_tcs.button_pressed = true
	l_vb.add_child(_ov_tcs)

	_ov_abs = CheckButton.new()
	_ov_abs.text = "ABS Enabled"
	_ov_abs.button_pressed = true
	l_vb.add_child(_ov_abs)

	_ov_esc = CheckButton.new()
	_ov_esc.text = "ESC Enabled"
	_ov_esc.button_pressed = false
	l_vb.add_child(_ov_esc)

	# --- Right Panel: Results & Benchmark Table ---
	var right_panel := PanelContainer.new()
	right_panel.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	right_panel.offset_top = 52.0
	right_panel.offset_bottom = -236.0
	right_panel.offset_left = -430.0
	right_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.07, 0.09, 0.12, 0.88)))
	root_ctrl.add_child(right_panel)

	var r_vb := VBoxContainer.new()
	right_panel.add_child(r_vb)

	var res_title := Label.new()
	res_title.text = "METRICS & BENCHMARK COMPARISON"
	res_title.add_theme_color_override("font_color", Color(0.45, 0.92, 0.62))
	r_vb.add_child(res_title)

	_results_text = RichTextLabel.new()
	_results_text.bbcode_enabled = true
	_results_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_results_text.text = "[color=#9aa8b8]Select a car and press Run Test or Run A/B Compare.[/color]"
	r_vb.add_child(_results_text)

	_log_lbl = Label.new()
	_log_lbl.text = "Logs: user://virtual_test_logs/"
	_log_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_log_lbl.add_theme_font_size_override("font_size", 11)
	_log_lbl.add_theme_color_override("font_color", Color(0.65, 0.72, 0.80))
	r_vb.add_child(_log_lbl)

	# --- Bottom Panel: 6 Real-Time Telemetry Graphs ---
	var bot_panel := PanelContainer.new()
	bot_panel.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bot_panel.offset_top = -232.0
	bot_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.05, 0.07, 0.10, 0.93)))
	root_ctrl.add_child(bot_panel)

	_graph_panel = _TelemetryGraphCanvas.new()
	_graph_panel.set_meta("history_ref", _history)
	_graph_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_graph_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bot_panel.add_child(_graph_panel)


func _panel_style(bg: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = Color(0.20, 0.27, 0.36, 0.85)
	sb.set_border_width_all(1)
	sb.set_content_margin_all(8)
	return sb


func _add_spin(parent: Control, label_txt: String, mn: float, mx: float, stp: float, def_val: float) -> SpinBox:
	var hb := HBoxContainer.new()
	var lbl := Label.new()
	lbl.text = label_txt
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 12)
	hb.add_child(lbl)
	var sp := SpinBox.new()
	sp.min_value = mn
	sp.max_value = mx
	sp.step = stp
	sp.value = def_val
	sp.custom_minimum_size = Vector2(88, 0)
	hb.add_child(sp)
	parent.add_child(hb)
	return sp


func _get_selected_preset() -> String:
	match _car_opt.selected:
		1:
			return "supra"
		2:
			return "civic"
		3:
			return "tucson"
		_:
			return "impreza"


func _get_selected_maneuvers() -> Array[String]:
	if _test_opt.selected <= 0:
		return VirtualTestRunnerScript.ALL_MANEUVERS.duplicate()
	return [VirtualTestRunnerScript.ALL_MANEUVERS[_test_opt.selected - 1]]


func _gather_overrides() -> Dictionary:
	return {
		"tire_base_grip": _ov_grip.value,
		"front_lat_grip_mult": _ov_f_grip.value,
		"rear_lat_grip_mult": _ov_r_grip.value,
		"arb_front_ratio": _ov_arb_f.value,
		"arb_rear_ratio": _ov_arb_r.value,
		"freq_front_hz": _ov_freq_f.value,
		"freq_rear_hz": _ov_freq_r.value,
		"steer_high_speed_deg": _ov_hs_steer.value,
		"speed_steer_enabled": _ov_speed_steer.button_pressed,
		"tcs_enabled": _ov_tcs.button_pressed,
		"abs_enabled": _ov_abs.button_pressed,
		"esc_enabled": _ov_esc.button_pressed,
	}


func _load_defaults_for_preset(preset_key: String) -> void:
	var cfg := VehicleConfig.load_preset(preset_key)
	_ov_grip.value = cfg.tire_base_grip
	if "front_lat_grip_mult" in cfg:
		_ov_f_grip.value = float(cfg.get("front_lat_grip_mult"))
	if "rear_lat_grip_mult" in cfg:
		_ov_r_grip.value = float(cfg.get("rear_lat_grip_mult"))
	if "steer_high_speed_deg" in cfg:
		_ov_hs_steer.value = float(cfg.get("steer_high_speed_deg"))
	_ov_arb_f.value = cfg.anti_roll_front / maxf(cfg.spring_stiffness_front, 1.0)
	_ov_arb_r.value = cfg.anti_roll_rear / maxf(cfg.spring_stiffness_rear, 1.0)


func _on_car_selected(_idx: int) -> void:
	_load_defaults_for_preset(_get_selected_preset())


func _on_speed_selected(idx: int) -> void:
	Engine.time_scale = 1.0 if idx == 0 else (2.0 if idx == 1 else 4.0)


func _set_buttons_running(running: bool) -> void:
	_run_btn.disabled = running
	_ab_btn.disabled = running
	_stop_btn.disabled = not running


func _on_run_pressed() -> void:
	if runner.is_running():
		return
	_set_buttons_running(true)
	_history.clear()
	var preset := _get_selected_preset()
	var mans := _get_selected_maneuvers()
	var ovs := _gather_overrides() if _ov_use_overrides.button_pressed else {}
	var rep: Dictionary = await runner.run_suite(preset, mans, ovs, "ui")
	_latest_report = rep
	_render_results(rep, {})
	_set_buttons_running(false)
	Engine.time_scale = 1.0
	_speed_opt.selected = 0


func _on_ab_pressed() -> void:
	if runner.is_running():
		return
	_set_buttons_running(true)
	_history.clear()
	var preset := _get_selected_preset()
	var mans := _get_selected_maneuvers()
	_status_lbl.text = "Running Baseline A..."
	_baseline_report = await runner.run_suite(preset, mans, {}, "ui_A")
	if not bool(_baseline_report.get("cancelled", false)):
		_status_lbl.text = "Running Setup B (Overrides)..."
		_latest_report = await runner.run_suite(preset, mans, _gather_overrides(), "ui_B")
		var ab: Dictionary = VirtualTestRunnerScript.compare_reports(_baseline_report, _latest_report)
		_render_results(_latest_report, ab)
	_set_buttons_running(false)
	Engine.time_scale = 1.0
	_speed_opt.selected = 0


func _on_sample_recorded(sample: Dictionary) -> void:
	_history.append(sample)
	while _history.size() > MAX_GRAPH_SAMPLES:
		_history.pop_front()


func _on_maneuver_started(maneuver_id: String, preset_key: String) -> void:
	_history.clear()
	_status_lbl.text = "Running: %s (%s)" % [maneuver_id.to_upper(), preset_key.to_upper()]


func _on_maneuver_completed(maneuver_id: String, _res: Dictionary) -> void:
	_status_lbl.text = "Finished: %s" % maneuver_id.to_upper()


func _on_suite_completed(report: Dictionary) -> void:
	_status_lbl.text = "Done (%s)" % str(report.get("preset", ""))
	_log_lbl.text = "Saved: " + str(report.get("log_dir", ""))


func _render_results(rep: Dictionary, ab_diff: Dictionary) -> void:
	var out: PackedStringArray = []
	out.append("[b]%s[/b]" % str(rep.get("vehicle_name", "")))
	var bms: Dictionary = rep.get("benchmarks", {})
	if not bms.is_empty():
		out.append("\n[color=#68d391][b]BENCHMARKS[/b][/color]")
		for k in bms.keys():
			var b: Dictionary = bms[k]
			var st := str(b["status"])
			var col := "#48bb78" if st == "PASS" else ("#ecc94b" if st == "WARN" else "#f56565")
			var delta_str := ""
			if ab_diff.has(k) and ab_diff[k].has("delta"):
				delta_str = " | d=%+.2f" % float(ab_diff[k]["delta"])
			out.append("[color=%s][%s][/color] %s: [b]%.2f[/b] (%.2f..%.2f)%s" % [
				col, st, str(k), float(b["value"]), float(b["min"]), float(b["max"]), delta_str
			])

	var mans: Dictionary = rep.get("maneuvers", {})
	for m_id in mans.keys():
		out.append("\n[color=#63b3ed][b]%s[/b][/color]" % str(m_id).to_upper())
		var m: Dictionary = mans[m_id]
		for k in m.keys():
			out.append("  %s: %s" % [str(k), str(m[k])])

	_results_text.text = "\n".join(out)


class _TelemetryGraphCanvas extends Control:
	func _draw() -> void:
		var hist: Array = get_meta("history_ref", [])
		var w := size.x
		var h := size.y
		if w < 100.0 or h < 60.0:
			return

		var cols := 3
		var rows := 2
		var pad := 8.0
		var cell_w := (w - pad * float(cols + 1)) / float(cols)
		var cell_h := (h - pad * float(rows + 1)) / float(rows)

		var specs: Array[Dictionary] = [
			{"title": "Steer Input vs Wheel Angle (deg)", "min": -40.0, "max": 40.0, "series": [
				{"k": "steer_cmd", "scale": 34.0, "c": Color(0.95, 0.78, 0.20)},
				{"k": "steer_avg_deg", "scale": 1.0, "c": Color(0.25, 0.85, 1.0)},
			]},
			{"title": "Slip Angles: FL/FR (cyan) vs RL/RR (orange)", "min": -25.0, "max": 25.0, "series": [
				{"k": "sa_fl", "scale": 1.0, "c": Color(0.25, 0.85, 1.0)},
				{"k": "sa_fr", "scale": 1.0, "c": Color(0.45, 0.65, 1.0)},
				{"k": "sa_rl", "scale": 1.0, "c": Color(1.0, 0.55, 0.20)},
				{"k": "sa_rr", "scale": 1.0, "c": Color(1.0, 0.30, 0.30)},
			]},
			{"title": "Wheel Loads Fz (kN) FL/FR/RL/RR", "min": 0.0, "max": 9.0, "series": [
				{"k": "fz_fl", "scale": 0.001, "c": Color(0.30, 0.90, 0.55)},
				{"k": "fz_fr", "scale": 0.001, "c": Color(0.20, 0.75, 1.0)},
				{"k": "fz_rl", "scale": 0.001, "c": Color(1.0, 0.75, 0.25)},
				{"k": "fz_rr", "scale": 0.001, "c": Color(1.0, 0.40, 0.40)},
			]},
			{"title": "Suspension Travel (%) FL/FR/RL/RR", "min": 0.0, "max": 100.0, "series": [
				{"k": "comp_fl", "scale": 100.0, "c": Color(0.30, 0.90, 0.55)},
				{"k": "comp_fr", "scale": 100.0, "c": Color(0.20, 0.75, 1.0)},
				{"k": "comp_rl", "scale": 100.0, "c": Color(1.0, 0.75, 0.25)},
				{"k": "comp_rr", "scale": 100.0, "c": Color(1.0, 0.40, 0.40)},
			]},
			{"title": "Speed (km/h) & Long G (x50)", "min": -60.0, "max": 160.0, "series": [
				{"k": "speed_kmh", "scale": 1.0, "c": Color(0.95, 0.95, 0.98)},
				{"k": "g_long", "scale": 50.0, "c": Color(0.35, 0.95, 0.45)},
			]},
			{"title": "Lat G (cyan) & Yaw Rate rad/s (magenta)", "min": -1.6, "max": 1.6, "series": [
				{"k": "g_lat_kin", "scale": 1.0, "c": Color(0.25, 0.85, 1.0)},
				{"k": "yaw_rate", "scale": 1.0, "c": Color(0.95, 0.40, 0.90)},
			]},
		]

		var font := ThemeDB.fallback_font
		for idx in range(specs.size()):
			var r := idx / cols
			var c := idx % cols
			var rect := Rect2(pad + float(c) * (cell_w + pad), pad + float(r) * (cell_h + pad), cell_w, cell_h)
			draw_rect(rect, Color(0.08, 0.10, 0.14, 0.95), true)
			draw_rect(rect, Color(0.22, 0.28, 0.36, 0.90), false, 1.0)

			var spec: Dictionary = specs[idx]
			var vmin: float = float(spec["min"])
			var vmax: float = float(spec["max"])
			if vmin < 0.0 and vmax > 0.0:
				var zy := rect.position.y + rect.size.y * (vmax / (vmax - vmin))
				draw_line(Vector2(rect.position.x, zy), Vector2(rect.end.x, zy), Color(0.30, 0.36, 0.45, 0.6), 1.0)

			draw_string(font, rect.position + Vector2(6.0, 14.0), str(spec["title"]), HORIZONTAL_ALIGNMENT_LEFT, rect.size.x - 10.0, 11, Color(0.78, 0.85, 0.92))

			if hist.size() >= 2:
				var plot_top := rect.position.y + 18.0
				var plot_h := maxf(rect.size.y - 22.0, 10.0)
				for ser: Dictionary in spec["series"]:
					var sk := str(ser["k"])
					var sc := float(ser["scale"])
					var col: Color = ser["c"]
					var pts := PackedVector2Array()
					pts.resize(hist.size())
					var inv_n := 1.0 / float(maxi(hist.size() - 1, 1))
					for i in range(hist.size()):
						var val := float(hist[i].get(sk, 0.0)) * sc
						var ny := clampf((val - vmin) / maxf(vmax - vmin, 0.001), 0.0, 1.0)
						pts[i] = Vector2(rect.position.x + 3.0 + float(i) * inv_n * (rect.size.x - 6.0), plot_top + (1.0 - ny) * plot_h)
					draw_polyline(pts, col, 1.6, true)
