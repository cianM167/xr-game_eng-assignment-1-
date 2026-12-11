class_name HighwayBends
extends MultiMeshInstance3D
## Bends. The tail (HighwaySustains) climbs as the bend does; this adds
##   - an arrow over the note that says how far: "full" = two frets, "½" = one, ...
##   - an arrowhead on the tail where it gets there
##   - and at the strike line, while you play it, a gauge: the white bar is how far to bend right
##     now, the dot is how far you are. Green = in tune.
## Afterwards a word on how it went.

const LABELS := 4
const ARROWS := 24
const IN_TUNE := 35.0                   # cents
const SHOW_TIME := 1.0                  # s the result stays up
const LEAD := 0.4                       # s before the note that its gauge appears
const GREEN := Color("4fe07a")
const YELLOW := Color("ffd23a")

@onready var hw: Highway = get_parent()
@onready var judge: NoteJudge = $"../Judge"

var _bends: Array[Dictionary] = []      # notes with a bend, by time
var _first := 0
var _labels: Array[Label3D] = []
var _gauge := MultiMeshInstance3D.new()
var _result: Label3D
var _result_until := 0
var _playing := {}                      # bend being measured
var _best := INF                        # cents off target at its closest
var _highest := -INF


func _ready() -> void:
	var arrow := PrismMesh.new()
	arrow.size = Vector3.ONE
	multimesh = Highway.make_multimesh(arrow, ARROWS)
	_gauge.multimesh = Highway.make_multimesh(Highway.unit_box(), 4)
	add_child(_gauge)
	for i in LABELS:
		_labels.append(_label())
	_result = _label()
	hw.chart_changed.connect(_collect)
	hw.layout_changed.connect(_layout)
	hw.jumped.connect(_rewind)
	_collect()
	_layout()


## Height a string is drawn pushed up by. Well over a row for a full bend, or you'd never see it coming.
static func lift(hw_: Highway, cents: float) -> float:
	return cents / 200.0 * 1.4 * hw_.string_spacing


func _label() -> Label3D:
	var l := Label3D.new()
	l.font_size = 48
	l.outline_size = 12
	l.render_priority = 1
	add_child(l)
	return l


func _layout() -> void:
	for l in _labels:
		l.pixel_size = hw.string_spacing * 0.75 / 48.0
	_result.pixel_size = hw.string_spacing * 0.6 / 48.0


func _collect() -> void:
	_bends.assign(hw.notes.filter(func(n): return not n.bend.is_empty()))
	_rewind()


func _rewind() -> void:
	_first = 0
	_playing = {}
	_result_until = 0


func _process(_dt: float) -> void:
	var now := hw.song_time()
	while _first < _bends.size() and _end(_bends[_first]) < now:
		_first += 1

	var arrows := 0
	var shown := 0
	for i in range(_first, _bends.size()):
		var n := _bends[i]
		if n.t > now + hw.look_ahead:
			break
		var x := hw.note_span(n).x
		var y := hw.string_y(n.string)
		# On the note itself, then waiting at the strike line until the bend is done.
		if not n.cont and arrows < ARROWS and shown < LABELS and now < n.bend[-1].x:
			var over := Vector3(x, y + hw.string_spacing * 0.65, hw.time_to_z(maxf(n.t, now), now) + 0.024)
			_arrow(arrows, over, 0.6)
			arrows += 1
			_put(_labels[shown], Chart.bend_name(Chart.bend_peak(n)), over - Vector3(hw.string_spacing * 0.95, 0, -0.002))
			shown += 1
		var previous := 0.0
		for p: Vector2 in n.bend:
			if arrows < ARROWS and p.y > previous and p.x >= now and p.x < now + hw.look_ahead:
				_arrow(arrows, Vector3(x, y + lift(hw, p.y), hw.time_to_z(p.x, now)), 0.4)
				arrows += 1
			previous = p.y
	multimesh.visible_instance_count = arrows
	for k in range(shown, LABELS):
		_labels[k].visible = false

	_draw_gauge(now)
	_result.visible = Time.get_ticks_msec() < _result_until


func _arrow(i: int, at: Vector3, size: float) -> void:
	var s := hw.string_spacing * size
	multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(s, s, 0.004)), at))
	multimesh.set_instance_color(i, Color.WHITE)


func _draw_gauge(now: float) -> void:
	var n := {}
	if hw.running and _first < _bends.size() and _bends[_first].t - LEAD * hw.tempo < now:
		n = _bends[_first]
	if n != _playing:
		_finish()
		_playing = n
		_best = INF
		_highest = -INF
	if n.is_empty():
		_gauge.multimesh.visible_instance_count = 0
		return

	var unit := hw.string_spacing
	var x := hw.note_span(n).x + hw.fret_width(n.fret) * 0.35 + unit * 0.9
	var y := hw.string_y(n.string)
	var peak := Chart.bend_peak(n)
	_bar(0, Vector3(x, y + lift(hw, peak) * 0.5, 0.01), Vector3(unit * 0.12, lift(hw, peak), 0.002), Color(0.35, 0.35, 0.4))
	_bar(1, Vector3(x, y + lift(hw, Chart.bend_at(n, now)), 0.012), Vector3(unit * 1.1, unit * 0.14, 0.004), Color.WHITE)
	var k := 2
	# What we hear is a little old: compare it with the target of that moment.
	var then := now - judge.input_latency * hw.tempo
	var cents := _heard_cents(n)
	if then >= n.t and not is_nan(cents):
		var off := cents - Chart.bend_at(n, then)
		# Close to the top is what matters, not the way up.
		if Chart.bend_at(n, then) > peak - 10.0:
			_best = off if absf(off) < absf(_best) else _best
			_highest = maxf(_highest, off)
		_bar(2, Vector3(x, y + lift(hw, clampf(cents, -60.0, peak + 100.0)), 0.015), Vector3(unit * 0.42, unit * 0.42, 0.004),
			GREEN if absf(off) < IN_TUNE else YELLOW)
		k = 3
	_gauge.multimesh.visible_instance_count = k


## Cents above the unbent note, or NAN if it isn't this note that's sounding.
func _heard_cents(n: Dictionary) -> float:
	var midi := judge.detected_midi()
	if midi < 0.0:
		return NAN
	var d := fposmod(midi - n.midi + 2.0, 12.0) - 2.0
	return d * 100.0 if d < Chart.bend_peak(n) / 100.0 + 2.0 else NAN


func _finish() -> void:
	if _playing.is_empty() or judge.autoplay or is_inf(_best):
		return
	var text := "bend in tune"
	_result.modulate = GREEN
	if absf(_best) >= IN_TUNE:
		text = "bend %d cents %s" % [roundi(absf(_best)), "flat" if _best < 0.0 else "sharp"]
		_result.modulate = YELLOW
	elif _highest > 2.0 * IN_TUNE:
		text = "bent too far"
		_result.modulate = YELLOW
	_put(_result, text, Vector3(hw.note_span(_playing).x, (hw.string_count + 0.7) * hw.string_spacing, 0.01))
	_result_until = Time.get_ticks_msec() + int(SHOW_TIME * 1000.0)


## Short bends get a moment longer, or there'd be nothing left to measure.
func _end(n: Dictionary) -> float:
	return maxf(n.t + n.len, n.bend[-1].x) + 0.05


func _bar(i: int, at: Vector3, size: Vector3, color: Color) -> void:
	_gauge.multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(size), at))
	_gauge.multimesh.set_instance_color(i, color)


func _put(l: Label3D, text: String, at: Vector3) -> void:
	l.visible = true
	l.position = at
	if l.text != text:
		l.text = text
