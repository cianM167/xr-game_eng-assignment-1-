class_name NoteJudge
extends Node
## Listens to the guitar (owns the Rust AudioInput) and marks notes HIT / MISS in hw.results.
##
## To hit a note or chord, around the right time:
## - the right thing has to be sounding: pitch for single notes, chord_match for chords;
## - and it has to have been struck: a pluck, or at least the pitch changing. Otherwise letting
##   a note ring would score the next one too. Hammer-ons and pull-offs don't need a pluck.

signal judged(index: int, hit: bool)    # per note (a chord emits one per string)

@export var early := 0.15               # s before the note it can be hit
@export var late := 0.15                # s after the note it becomes a miss
@export var chord_late := 0.28          # chords take longer to recognise (170 ms window)
@export var cents_tolerance := 50.0
@export var octave_tolerant := true     # accept right note, wrong octave (pitch detectors often jump octaves)
@export var autoplay := false           # pretend every note is played on time (test visuals without a guitar)

const CHORD_PASS := 0.8                 # chord_match needed; checked against real chord shapes in analysis.rs
const CHORD_WAIT := 0.06                # s after the strum before checking: until then it's mostly the old sound
const SINGLE_PASS := 0.93               # same, for a single note the pitch detector can't make out
const ON_TIME := 0.05                   # s off the beat that still counts as "on time"
const TIMING_SAMPLES := 24
const MIC_PERMISSION := "android.permission.RECORD_AUDIO"
const NEVER := -1.0e9
const KIND_COLORS := {
	"good": Color("4fe07a"), "early": Color("ffd23a"), "late": Color("ffd23a"),
	"wrong": Color("ff3b30"), "silent": Color("8a8a94"),
}

@onready var hw: Highway = get_parent()

var input = null                        # AudioInput (Rust); untyped so this parses without the extension
var input_latency := 0.04               # s from pluck to us hearing about it
var hits := 0                           # counted per note or chord, not per string
var misses := 0
var streak := 0
var best_streak := 0

var verdicts: Array[Dictionary] = []    # this attempt, see _judge()
var last_kind := "good"                 # key of KIND_COLORS; these are set before `judged` is emitted
var last_group_size := 1                # strings in that note or chord ...
var last_group_last := -1               # ... and the last index `judged` is emitted for
var last_verdict := ""                  # e.g. "late 60 ms", "heard F3"

var _first := 0                         # first group not yet judged
var _onsets := 0
var _struck := NEVER                    # song time of the last pluck or pitch change
var _used := NEVER                      # ...and of the one that scored the last hit
var _plucked := false                   # _struck was a real pluck, so its timing is exact
var _last_pitch := -1
var _heard := -1                        # pitch that followed the last pluck, -1 = none yet
var _offsets: Array[float] = []         # recent timing errors, real seconds, + = late


func _ready() -> void:
	# Lower priority runs first: judge before Gems/Flash read results this frame.
	process_priority = -1
	input_latency = Settings.read("input_latency", input_latency)
	hw.restarted.connect(_reset)
	hw.jumped.connect(_on_jumped)
	hw.chart_changed.connect(_on_chart_changed)
	if not ClassDB.class_exists("AudioInput"):
		push_warning("AudioInput extension not loaded: run rust/build.sh")
		return
	if OS.get_name() == "Android" and not MIC_PERMISSION in OS.get_granted_permissions():
		# The headset shows its own dialog; the answer arrives later.
		get_tree().on_request_permissions_result.connect(_on_permission)
		OS.request_permission(MIC_PERMISSION)
		return
	_open_input()


func _on_permission(permission: String, granted: bool) -> void:
	if permission != MIC_PERMISSION or input:
		return
	if granted:
		_open_input()
	else:
		push_warning("No microphone permission: notes can't be checked")


func _open_input() -> void:
	input = ClassDB.instantiate("AudioInput")
	add_child(input)
	input.low_range = hw.chart.is_bass
	# The saved device may be unplugged: fall back to the system default.
	var saved: String = Settings.read("input_device", "")
	if not ((saved != "" and input.start(saved)) or input.start("")):
		input.queue_free()
		input = null


## Try the next input device (wraps round to the system default).
func next_device() -> void:
	if input == null:
		return
	var names: PackedStringArray = [""]
	names.append_array(input.list_devices())
	var at := names.find(Settings.read("input_device", ""))
	for i in names.size():
		var device := names[(at + 1 + i) % names.size()]
		if input.start(device):
			Settings.write("input_device", device)
			_onsets = 0
			return


func set_latency(seconds: float) -> void:
	input_latency = clampf(seconds, 0.0, 0.5)
	_offsets.clear()
	Settings.write("input_latency", input_latency)


## Median timing error in seconds (+ = you're late), or NAN until there are enough plucks.
func timing_error() -> float:
	if _offsets.size() < 8:
		return NAN
	var sorted := _offsets.duplicate()
	sorted.sort()
	return sorted[sorted.size() / 2]


## Assume you were on time and the difference is latency.
func auto_latency() -> void:
	var e := timing_error()
	if not is_nan(e):
		set_latency(input_latency + e)


## Detected pitch as fractional MIDI (relative to the song's tuning), or -1 when nothing confident.
func detected_midi() -> float:
	if input == null:
		return -1.0
	return _to_midi(input.pitch_hz())


## Same, accurate to about a cent but slower to settle: for the tuner.
func precise_midi() -> float:
	return _to_midi(input.precise_hz()) if input else -1.0


func _to_midi(hz: float) -> float:
	return 69.0 + 12.0 * log(hz / 440.0) / log(2.0) - hw.chart.cents / 100.0 if hz > 0.0 else -1.0


## Next thing to play as a chart group, or {} when there's nothing left.
func next_group() -> Dictionary:
	for g in range(_first, hw.chart.groups.size()):
		if hw.results[hw.chart.groups[g].notes[0]] == Highway.PENDING:
			return hw.chart.groups[g]
	return {}


func accuracy() -> float:
	var total := hits + misses
	return 100.0 * hits / total if total > 0 else 0.0


## The section with the most misses: {name, accuracy, index}, or {} if nothing was missed.
func weakest_section() -> Dictionary:
	var worst := {}
	for s in hw.chart.sections.size():
		var total := 0
		var hit := 0
		for g in hw.chart.groups:
			var r := hw.results[g.notes[0]]
			if g.t >= hw.chart.sections[s].from and g.t < hw.chart.sections[s].to and (r == Highway.HIT or r == Highway.MISS):
				total += 1
				hit += int(r == Highway.HIT)
		if hit < total and (worst.is_empty() or 100.0 * hit / total < worst.accuracy):
			worst = {"name": hw.chart.sections[s].name, "accuracy": 100.0 * hit / total, "index": s}
	return worst


func _reset() -> void:
	hits = 0
	misses = 0
	streak = 0
	best_streak = 0
	verdicts.clear()
	last_verdict = ""


func _on_jumped() -> void:
	_first = 0
	_struck = NEVER
	_used = NEVER


func _on_chart_changed() -> void:
	_reset()
	_offsets.clear()
	if input:
		input.low_range = hw.chart.is_bass


func _process(_dt: float) -> void:
	if input:
		input.update()
	if not hw.running or hw.paused or (input == null and not autoplay):
		return

	# Latency and timing windows are real time; the chart runs at `tempo`.
	var now := hw.song_time() - input_latency * hw.tempo
	if input:
		_listen(now)

	var groups := hw.chart.groups
	while _first < groups.size() and hw.results[groups[_first].notes[0]] != Highway.PENDING:
		_first += 1
	for i in range(_first, groups.size()):
		var g := groups[i]
		if g.t > now + early * hw.tempo:
			break                       # sorted: everything after is too far ahead
		if hw.results[g.notes[0]] != Highway.PENDING:
			continue
		if autoplay:
			if hw.song_time() >= g.t:
				_judge(g, true)
			continue
		if now > g.t + (chord_late if g.midi.size() > 1 else late) * hw.tempo:
			_judge(g, false)
			continue
		if g.midi.size() > 1 and now - _struck < CHORD_WAIT * hw.tempo:
			continue
		if _was_struck(g) and _sounds_like(g):
			var offset := NAN
			if _plucked and not g.legato:
				offset = (_struck - g.t) / hw.tempo
				_offsets.append(offset)
				if _offsets.size() > TIMING_SAMPLES:
					_offsets.pop_front()
			_used = _struck
			_judge(g, true, offset)
			break                       # one pluck hits one note (or chord)


## Work out when the last new sound started, in song time.
func _listen(now: float) -> void:
	var n: int = input.onsets()
	var midi := detected_midi()
	if n != _onsets:
		_onsets = n
		_struck = now - input.onset_age() * hw.tempo
		_plucked = true
		_last_pitch = roundi(midi) if midi >= 0.0 else -1
		_heard = -1
	elif midi >= 0.0 and roundi(midi) != _last_pitch:
		# Soft attack with no clear pluck. Right after a pluck it's just the pitch settling.
		if _last_pitch >= 0 and now - _struck > 0.1 * hw.tempo:
			_struck = now
			_plucked = false
		_last_pitch = roundi(midi)


	# The pitch right at the pluck is still the old note; believe it a moment later.
	if _heard < 0 and midi >= 0.0 and now - _struck > 0.06 * hw.tempo:
		_heard = roundi(midi)


func _was_struck(g: Dictionary) -> bool:
	if g.legato:
		return true
	return _struck > _used and _struck >= g.t - early * hw.tempo and _struck <= g.t + late * hw.tempo


func _sounds_like(g: Dictionary) -> bool:
	if g.muted:
		return true                     # a percussive "chk" has no pitch: the strike is enough
	if g.midi.size() > 1:
		return input.chord_match(g.midi, hw.chart.cents) >= CHORD_PASS
	var midi := detected_midi()
	if midi >= 0.0 and _matches(midi, g.midi[0]):
		return true
	# Another string still ringing confuses the pitch detector; the spectrum can still tell.
	return input.chord_match(g.midi, hw.chart.cents) >= SINGLE_PASS


func _matches(midi: float, expected: int) -> bool:
	var d := midi - expected
	if octave_tolerant:
		d = fposmod(d + 6.0, 12.0) - 6.0
	return absf(d) * 100.0 <= cents_tolerance


## `offset` = how late the pluck was in real seconds, NAN if not known (slides, hammer-ons).
func _judge(g: Dictionary, hit: bool, offset := NAN) -> void:
	var kind := "good"
	if hit:
		hits += 1
		streak += 1
		best_streak = maxi(best_streak, streak)
		if absf(offset) > ON_TIME:      # false for NAN
			kind = "late" if offset > 0.0 else "early"
		last_verdict = kind if kind == "good" else "%s %d ms" % [kind, roundi(absf(offset) * 1000.0)]
	else:
		misses += 1
		streak = 0
		# Something was plucked around that time, so it was the wrong thing. Otherwise: nothing.
		kind = "wrong" if _struck > _used and _struck >= g.t - early * hw.tempo else "silent"
		last_verdict = "missed"
		if kind == "wrong":
			_used = _struck             # that pluck is spent, don't blame it for the next miss too
			last_verdict = "wrong chord" if g.midi.size() > 1 else \
				("heard " + Chart.midi_name(_heard) if _heard >= 0 else "wrong note")
	last_kind = kind
	last_group_size = g.notes.size()
	last_group_last = g.notes[-1]
	verdicts.append({"group": g, "kind": kind})
	for i in g.notes:
		hw.results[i] = Highway.HIT if hit else Highway.MISS
		judged.emit(i, hit)


## What went wrong in this attempt, a few lines of text.
func review() -> String:
	var count := {"good": 0, "early": 0, "late": 0, "wrong": 0, "silent": 0}
	var trouble := {}                   # what -> times missed
	for v in verdicts:
		count[v.kind] += 1
		if v.kind == "wrong" or v.kind == "silent":
			var what := hw.describe(v.group)
			trouble[what] = trouble.get(what, 0) + 1
	var text := "on time %d   early %d   late %d   wrong note %d   not heard %d" % [
		count.good, count.early, count.late, count.wrong, count.silent]
	var worst := trouble.keys()
	worst.sort_custom(func(a, b): return trouble[a] > trouble[b])
	for what: String in worst.slice(0, 3):
		text += "\n  missed %dx: %s" % [trouble[what], what]
	return text
