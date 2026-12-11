extends Node3D
## Text on the highway: fret number + technique on each gem, chord names, and fret numbers
## along the bottom of the strike line, and a short verdict ("late 60 ms") where you just played.
## Uses a small pool of Label3D that moves with the notes.

const POOL := 24
const NAMES := 4
const VERDICT_TIME := 0.7               # s a verdict stays up
const STREAK_STEP := 10
const INLAYS := [3, 5, 7, 9, 12, 15, 17, 19, 21, 24]

@onready var hw: Highway = get_parent()
@onready var judge: NoteJudge = $"../Judge"

var _gems: Array[Label3D] = []
var _names: Array[Label3D] = []
var _targets: Array[Label3D] = []        # on the board, for the next note or chord
var _inlays: Array[Label3D] = []
var _verdict: Label3D
var _verdict_until := 0
var _first := 0                         # first group not yet passed


func _ready() -> void:
	for i in POOL:
		_gems.append(_label(Color.WHITE))
	for i in 6:
		_targets.append(_label(Color.WHITE))
	for i in NAMES:
		_names.append(_label(Color("ffe9a8")))
	for f: int in INLAYS:
		_inlays.append(_label(Color(0.6, 0.6, 0.65)))
		_inlays[-1].text = str(f)
		_inlays[-1].outline_size = 0    # each outline is another draw call
	_verdict = _label(Color.WHITE)
	_verdict.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT       # runs on from the history squares
	_verdict.render_priority = 2        # over the gem numbers
	_verdict.outline_render_priority = 1
	judge.judged.connect(_on_judged)
	hw.layout_changed.connect(_layout)
	hw.jumped.connect(func(): _first = 0)
	_layout()


func _label(color: Color) -> Label3D:
	var l := Label3D.new()
	l.font_size = 48
	l.outline_size = 12
	l.modulate = color
	add_child(l)
	return l


func _layout() -> void:
	for l in _gems:
		l.pixel_size = hw.string_spacing * 0.6 / 48.0
	for l in _targets:
		l.pixel_size = hw.string_spacing * 0.8 / 48.0
	_verdict.pixel_size = hw.string_spacing * 0.6 / 48.0
	for l in _names:
		l.pixel_size = hw.string_spacing * 0.9 / 48.0
	for i in INLAYS.size():
		_inlays[i].pixel_size = hw.scale_length * 0.02 / 48.0
		_inlays[i].position = Vector3(hw.fret_centre_x(INLAYS[i]), -0.4 * hw.string_spacing - 0.005, 0.005)


func _on_judged(i: int, hit: bool) -> void:
	if i != judge.last_group_last:
		return
	var text := "good" if hit else "not heard"
	_verdict.modulate = NoteJudge.KIND_COLORS[judge.last_kind]
	if hit and judge.streak > 0 and judge.streak % STREAK_STEP == 0:
		text = "%d in a row!" % judge.streak
		_verdict.modulate = Color("8cffb0")
	elif judge.last_verdict != "good" and judge.last_verdict != "missed":
		text = judge.last_verdict
	_verdict.text = text
	_verdict.position = Vector3(hw.note_span(hw.notes[i]).x + 0.4 * hw.string_spacing, hw.string_count * hw.string_spacing, 0.01)
	_verdict_until = Time.get_ticks_msec() + int(VERDICT_TIME * 1000.0)


func _process(_dt: float) -> void:
	_verdict.visible = Time.get_ticks_msec() < _verdict_until
	var now := hw.song_time()
	var groups := hw.chart.groups
	while _first < groups.size() and groups[_first].t < now:
		_first += 1

	# A note keeps the same label the whole way (index modulo pool size), so its text is only
	# built once, not every time a note in front of it is passed.
	for l in _gems:
		l.visible = false
	for l in _names:
		l.visible = false
	var target := hw.target_group(_first, now)
	for k in _targets.size():
		if target < 0 or k >= groups[target].notes.size():
			_targets[k].visible = false
			continue
		var n := hw.notes[groups[target].notes[k]]
		_show(_targets[k], _gem_text(n), Vector3(hw.note_span(n).x, hw.string_y(n.string), 0.005))
	for i in range(_first, groups.size()):
		var group := groups[i]
		if group.t > now + hw.look_ahead or group.notes[-1] - groups[_first].notes[0] >= POOL:
			break
		if hw.results[group.notes[0]] != Highway.PENDING:
			continue
		var z := hw.time_to_z(group.t, now)
		for j in group.notes:
			var n := hw.notes[j]
			# On the near face of the gem.
			_show(_gems[j % POOL], _gem_text(n), Vector3(hw.note_span(n).x, hw.string_y(n.string), z + 0.023))
		if group.name != "" and i - _first < NAMES:
			var top := (hw.string_count - 0.2) * hw.string_spacing
			_show(_names[i % NAMES], group.name, Vector3(hw.note_span(hw.notes[group.notes[0]]).x, top, z))


## Fret and technique. Bends are marked by HighwayBends.
func _gem_text(n: Dictionary) -> String:
	return "%d%s" % [n.fret, n.mark if n.bend.is_empty() else ""]


func _show(l: Label3D, text: String, at: Vector3) -> void:
	l.visible = true
	l.position = at
	if l.text != text:                  # changing text rebuilds its mesh; moving it is free
		l.text = text
