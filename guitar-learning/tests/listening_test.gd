extends SceneTree
## Plays an exercise with a synthetic guitar, through the real Rust analysis and the judge.
##   godot --headless --xr-mode off --path guitar-learning -s res://tests/listening_test.gd -- <exercise 0-4> <how>
## how: right   every note, 20 ms late, at 48 kHz
##      held    only strikes every second group, letting it ring: the rest must miss
##      wrong   everything a semitone sharp: nothing may score
##      mic     right notes through a microphone: 10x quieter, room noise and echo
##      micheld like held, through the microphone
##      slow    right notes at 60% tempo
##      late    right notes, 115 ms late: still in time, so they must count
##      gaps    every third group left out: exactly those must miss, not the ones after them
##      delay   right notes heard 180 ms late, as with a slow sound system: best_latency() must tell
## Takes as long as the exercise (30-45 s).

const RATE := 48000

var _player_late := 0.02

var _mic := false
var _bent := {}                         # time of a bent note -> its samples
var _voices := {}                       # midi -> one pluck as samples
var _active: Array[Dictionary] = []     # [{wave, start (sample index), midi}]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var which := int(args[0])
	var how := args[1]
	if how == "late":
		_player_late = 0.115
	elif how == "delay":
		_player_late = 0.18
	_mic = how.begins_with("mic")
	Settings.path = "user://test_listen_%d_%s.cfg" % [which, how]
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var hw: Highway = main.get_node("Highway")
	var judge: NoteJudge = main.get_node("Highway/Judge")
	hw.load_chart(Chart.exercise(which))
	judge.input.start_manual(RATE)
	judge.set_latency(0.0)              # saved, so a finished run doesn't set it by itself

	var shift := 1 if how == "wrong" else 0
	for g in hw.chart.groups:
		var bend: PackedVector2Array = hw.notes[g.notes[0]].bend
		for m in g.midi:
			if not _voices.has(m + shift) and bend.is_empty():
				_voices[m + shift] = _pluck(m + shift)
		if not bend.is_empty():
			_bent[g.t] = _bend_pluck(hw.notes[g.notes[0]])
	hw.set_tempo(0.6 if how == "slow" else 1.0)
	hw.start()

	var begin := hw.song_time()
	var next := 0
	var sent := 0
	while hw.running:
		await process_frame
		# Real seconds since the start decide how many samples a sound card would have delivered.
		var target := int((hw.song_time() - begin) / hw.tempo * RATE)
		while next < hw.chart.groups.size():
			var g: Dictionary = hw.chart.groups[next]
			var at := int(((g.t - begin) / hw.tempo + _player_late) * RATE)
			if at > target:
				break
			if not (how.ends_with("held") and next % 2 == 1) and not (how == "gaps" and next % 3 == 1):
				_strike(g, at, shift)
			next += 1
		if target > sent:
			judge.input.push_samples(_mix(sent, target))
			sent = target

	var n := hw.chart.groups.size()
	var late := judge.timing_error() * 1000.0
	var ok := false
	match how:
		"right", "slow", "mic", "late":
			ok = judge.hits >= n * 0.97 and absf(late - _player_late * 1000.0) < 15.0
		"gaps":
			ok = absi(judge.hits - (n - ceili((n - 1) / 3.0))) <= 1
			for i in n:
				ok = ok and (hw.results[hw.chart.groups[i].notes[0]] == Highway.HIT) == (i % 3 != 1)
		"delay":
			ok = absf(judge.best_latency() - _player_late) < 0.015
			print("   best latency %s" % judge.best_latency())
		"held", "micheld":
			ok = absi(judge.hits - ceili(n / 2.0)) <= 1
		"wrong":
			ok = judge.hits <= n * 0.03
	print("RESULT %s  %-26s %-6s hits %d/%d  timing %+.0f ms" % ["PASS" if ok else "FAIL", hw.chart.title, how, judge.hits, n, late])
	print("   " + judge.review().replace("\n", " |"))
	DirAccess.remove_absolute(Settings.path)
	quit(0 if ok else 1)


func _strike(g: Dictionary, at: int, shift: int) -> void:
	# A new strike on a string stops what it was playing; strum = 6 ms per string.
	var strings := Array(g.midi).size()
	if strings > 1:
		_active.clear()
	for i in strings:
		var midi: int = g.midi[i] + shift
		_active = _active.filter(func(v): return v.midi != midi)
		_active.append({"wave": _bent.get(g.t, _voices.get(midi)), "start": at + i * int(0.006 * RATE), "midi": midi})


func _mix(from: int, to: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(to - from)
	if _mic:
		for i in out.size():
			out[i] = randf_range(-0.0021, 0.0021)
	for v in _active:
		var wave: PackedFloat32Array = v.wave
		for i in range(maxi(from, v.start), mini(to, v.start + wave.size())):
			out[i - from] += wave[i - v.start]
	return out


## A string being bent as the chart says: the same harmonics with a moving frequency.
func _bend_pluck(n: Dictionary) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RATE * 2)
	var turns := 0.0
	for i in out.size():
		turns += 440.0 * pow(2.0, (n.midi - 69 + Chart.bend_at(n, n.t + float(i) / RATE) / 100.0) / 12.0) / RATE
		for h in range(1, 6):
			out[i] += 0.1 / h * exp(-(1.5 + 0.8 * h) * i / RATE) * sin(TAU * h * turns)
	return out


## 2 s of a plucked string: fading harmonics after a short noisy attack.
func _pluck(midi: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RATE * 2)
	var f0 := 440.0 * pow(2.0, (midi - 69) / 12.0)
	for h in range(1, 8):
		var step := TAU * f0 * h / RATE
		var decay := exp(-(1.5 + 0.8 * h) / RATE)
		var amp := 0.1 / h
		for i in out.size():
			out[i] += amp * sin(step * i)
			amp *= decay
			if amp < 0.0002:
				break
	for i in int(0.005 * RATE):
		out[i] += randf_range(-0.025, 0.025)
	if _mic:
		var dry := out.duplicate()
		for echo: Array in [[0.013, 0.35], [0.029, 0.25], [0.047, 0.18], [0.083, 0.1]]:
			var lag := int(echo[0] * RATE)
			for i in range(lag, out.size()):
				out[i] += dry[i - lag] * echo[1]
		for i in out.size():
			out[i] *= 0.1
	return out
