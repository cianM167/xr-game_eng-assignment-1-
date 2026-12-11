extends MultiMeshInstance3D
## Tails behind held notes. A slide's tail slants towards the fret it ends on.

const MIN_LENGTH := 0.15                # s; shorter notes don't get a tail

@onready var hw: Highway = get_parent()

var _first := 0                         # first note whose tail could still be visible


func _ready() -> void:
	multimesh = Highway.make_multimesh(Highway.unit_box(), hw.notes.size())
	hw.chart_changed.connect(func(): multimesh.instance_count = hw.notes.size())
	hw.jumped.connect(func(): _first = 0)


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
		if n.len < MIN_LENGTH or n.t + n.len < now:
			continue
		# Clip to the strike line and the far end.
		var from := maxf(n.t, now)
		var to := minf(n.t + n.len, now + hw.look_ahead)
		var a := Vector3(_x_at(n, from), hw.string_y(n.string), hw.time_to_z(from, now))
		var b := Vector3(_x_at(n, to), a.y, hw.time_to_z(to, now))
		var c := Highway.STRING_COLORS[n.string].darkened(0.35)
		if hw.results[i] == Highway.MISS or (hw.results[i] == Highway.SKIPPED and not n.cont):
			c = c.darkened(0.6)
		# The box's Z axis is the line from a to b, so slides come out sheared, not rotated.
		var w := minf(hw.fret_width(n.fret) * 0.25, 0.012)
		var basis_ := Basis(Vector3(w, 0, 0), Vector3(0, hw.string_spacing * 0.08, 0), a - b)
		multimesh.set_instance_transform(k, Transform3D(basis_, (a + b) * 0.5))
		multimesh.set_instance_color(k, c)
		k += 1
	multimesh.visible_instance_count = k


func _x_at(n: Dictionary, t: float) -> float:
	var x := hw.note_span(n).x
	if n.slide <= 0:
		return x
	return lerpf(x, hw.fret_centre_x(n.slide), (t - n.t) / n.len)
