extends SceneTree
## Plays an exercise with a synthetic guitar, through the real Rust analysis and the judge.
##   godot --headless --xr-mode off --path guitar-learning -s res://tests/listening_test.gd -- <exercise 0-3> <how>
## how: right   every note, 20 ms late, at 48 kHz
##      held    only strikes every second group, letting it ring: the rest must miss
##      wrong   everything a semitone sharp: nothing may score
##      mic     right notes through a microphone: 10x quieter, room noise and echo
##      micheld like held, through the microphone
##      slow    right notes at 60% tempo
## Takes as long as the exercise (30-45 s).

const RATE := 48000
const PLAYER_LATE := 0.02

var _mic := false
var _voices := {}                       # midi -> one pluck as samples
var _active: Array[Dictionary] = []     # [{wave, start (sample index), midi}]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var which := int(args[0])
	var how := args[1]
	_mic = how.begins_with("mic")
	Settings.path = "user://test_listen_%d_%s.cfg" % [which, how]
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var hw: Highway = main.get_node("Highway")
	var judge: NoteJudge = main.get_node("Highway/Judge")
	hw.load_chart(Chart.exercise(which))
	judge.input.start_manual(RATE)
	judge.input_latency = 0.0

	var shift := 1 if how == "wrong" else 0
	for g in hw.chart.groups:
		for m in g.midi:
			if not _voices.has(m + shift):
				_voices[m + shift] = _pluck(m + shift)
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
			var at := int(((g.t - begin) / hw.tempo + PLAYER_LATE) * RATE)
			if at > target:
				break
			if not how.ends_with("held") or next % 2 == 0:
				_strike(g, at, shift)
			next += 1
		if target > sent:
			judge.input.push_samples(_mix(sent, target))
			sent = target

	var n := hw.chart.groups.size()
	var late := judge.timing_error() * 1000.0
	var ok := false
	match how:
		"right", "slow", "mic":
			ok = judge.hits >= n * 0.97 and absf(late - PLAYER_LATE * 1000.0) < 15.0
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
		_active.append({"wave": _voices[midi], "start": at + i * int(0.006 * RATE), "midi": midi})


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
