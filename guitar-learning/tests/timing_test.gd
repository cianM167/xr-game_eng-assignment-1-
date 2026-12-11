extends SceneTree
## Calibration with a simulated microphone that hears the clicks late, and the bend maths.
##   godot --headless --xr-mode off --path guitar-learning -s res://tests/timing_test.gd

const RATE := 48000
var failures := 0


func _initialize() -> void:
	Settings.path = "user://test_timing.cfg"
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var judge: NoteJudge = main.get_node("Highway/Judge")
	var cal: Calibrator = main.get_node("Calibrator")
	judge.input.start_manual(RATE)

	for delay: float in [0.06, 0.21]:
		await _calibrate(judge, cal, delay, true)
		check("measures a delay of %d ms (got %d)" % [delay * 1000, roundi(judge.input_latency * 1000)],
			absf(judge.input_latency - delay) < 0.015)
	judge.set_latency(0.05)
	await _calibrate(judge, cal, 0.0, false)
	check("silence changes nothing", judge.input_latency == 0.05 and cal.result.begins_with("Heard only"))
	check("stray sounds ignored", absf(Calibrator.agreed_delay(PackedFloat64Array(
		[0.1, 0.101, 0.3, 0.099, 0.1, 0.02, 0.102, 0.1, 0.098, 0.25])) - 0.1) < 0.002)
	check("disagreement rejected", is_nan(Calibrator.agreed_delay(PackedFloat64Array(
		[0.1, 0.15, 0.2, 0.25, 0.3, 0.35, 0.05, 0.02]))))

	var n := {"t": 10.0, "bend": PackedVector2Array([Vector2(10.5, 200), Vector2(11, 200), Vector2(11.5, 0)])}
	check("bend shape", [10.0, 10.25, 10.7, 11.25, 12.0].map(func(t): return Chart.bend_at(n, t)) == [0.0, 100.0, 200.0, 100.0, 0.0])
	check("pre-bend starts bent", Chart.bend_at({"t": 10.0, "bend": PackedVector2Array([Vector2(10, 150)])}, 10.0) == 150.0)
	check("bend names", [50, 100, 150, 200, 300].map(func(c): return Chart.bend_name(c)) == ["¼", "½", "¾", "full", "1½"])

	DirAccess.remove_absolute(Settings.path)
	print("RESULT %s (%d failed)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(failures)


func _calibrate(judge: NoteJudge, cal: Calibrator, delay: float, audible: bool) -> void:
	var quiet := PackedFloat32Array()
	quiet.resize(RATE)
	judge.input.push_samples(quiet)
	await process_frame
	cal.start()
	await process_frame
	var sent := cal._now()
	while cal.running:
		await process_frame
		var now := cal._now()
		var chunk := PackedFloat32Array()
		chunk.resize(maxi(0, int((now - sent) * RATE)))
		for i in chunk.size():
			for at in cal._at:
				var t: float = sent + float(i) / RATE - at - delay
				if audible and t >= 0.0 and t < 0.04:
					chunk[i] = 0.05 * sin(TAU * 1500.0 * t) * pow(1.0 - t / 0.04, 2.0)
		sent += chunk.size() / float(RATE)
		judge.input.push_samples(chunk)


func check(what: String, ok: bool) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1
