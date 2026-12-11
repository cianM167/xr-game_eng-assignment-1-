extends MultiMeshInstance3D
## Tails behind held notes. A slide's tail slants towards the fret it ends on, a bend's climbs.

const MIN_LENGTH := 0.15                # s; shorter notes don't get a tail

@onready var hw: Highway = get_parent()

var _first := 0                         # first note whose tail could still be visible


func _ready() -> void:
	multimesh = Highway.make_multimesh(Highway.unit_box(), _pieces())
	hw.chart_changed.connect(func(): multimesh.instance_count = _pieces())
	hw.jumped.connect(func(): _first = 0)


## A straight tail is one box, a bent one takes one more per point of the bend.
func _pieces() -> int:
	var count := 0
	for n in hw.notes:
		count += 1 + n.bend.size()
	return count


func _process(_dt: float) -> void:
	var notes := hw.notes
	var now := hw.song_time()
	while _first < notes.size() and notes[_first].t + hw.chart.longest < now:
		_first += 1

	var k := 0
	for i in range(_first, notes.size()):
		var n := notes[i]
		if n.t > now + hw.look_ahead:
			break
		if (n.len < MIN_LENGTH and n.bend.is_empty()) or n.t + n.len < now:
			continue
		# Clip to the strike line and the far end.
		var from := maxf(n.t, now)
		var to := minf(n.t + n.len, now + hw.look_ahead)
		var c := Highway.STRING_COLORS[n.string].darkened(0.35)
		if not n.bend.is_empty():
			c = Highway.STRING_COLORS[n.string].lightened(0.15)
		if hw.results[i] == Highway.MISS or (hw.results[i] == Highway.SKIPPED and not n.cont):
			c = c.darkened(0.6)
		var w := minf(hw.fret_width(n.fret) * 0.25, 0.012) * (1.0 if n.bend.is_empty() else 1.8)
		var thick := hw.string_spacing * (0.08 if n.bend.is_empty() else 0.14)
		var start := from
		for p: Vector2 in n.bend:
			if p.x > start and p.x < to:
				_piece(k, n, start, p.x, now, w, thick, c)
				k += 1
				start = p.x
		if to > start:
			_piece(k, n, start, to, now, w, thick, c)
			k += 1
	multimesh.visible_instance_count = k


func _piece(k: int, n: Dictionary, from: float, to: float, now: float, width: float, thick: float, c: Color) -> void:
	var a := Vector3(_x_at(n, from), _y_at(n, from), hw.time_to_z(from, now))
	var b := Vector3(_x_at(n, to), _y_at(n, to), hw.time_to_z(to, now))
	# The box's Z axis is the line from a to b, so slides and bends come out sheared, not rotated.
	multimesh.set_instance_transform(k, Transform3D(Basis(Vector3(width, 0, 0), Vector3(0, thick, 0), a - b), (a + b) * 0.5))
	multimesh.set_instance_color(k, c)


func _y_at(n: Dictionary, t: float) -> float:
	var y := hw.string_y(n.string)
	return y if n.bend.is_empty() else y + HighwayBends.lift(hw, Chart.bend_at(n, t))


func _x_at(n: Dictionary, t: float) -> float:
	var x := hw.note_span(n).x
	if n.slide <= 0:
		return x
	return lerpf(x, hw.fret_centre_x(n.slide), (t - n.t) / n.len)
