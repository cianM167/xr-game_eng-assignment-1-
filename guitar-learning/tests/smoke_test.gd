extends SceneTree
## Headless smoke test: plays the built-in test chart through and prints the judge's score.
##   godot --headless --path guitar-learning -s res://tests/smoke_test.gd -- [autoplay]
## Runs in real time (~28 s) because the song clock is wall/audio time.

func _initialize() -> void:
	Settings.path = "user://test_smoke_settings.cfg"
	var autoplay := "autoplay" in OS.get_cmdline_user_args()
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame                 # let the scene enter the tree (chart loads in _enter_tree)
	var judge: NoteJudge = main.get_node("Highway/Judge")
	judge.autoplay = autoplay
	var hw: Highway = main.get_node("Highway")
	hw.load_chart(Chart.exercise(0))
	hw.start()
	var end_t: float = hw.notes[-1].t + 1.0
	while hw.song_time() < end_t:
		await process_frame
	print("RESULT autoplay=%s notes=%d hits=%d misses=%d best_streak=%d" % [
		autoplay, hw.notes.size(), judge.hits, judge.misses, judge.best_streak])
	quit(0 if judge.hits + judge.misses == hw.notes.size() else 1)
