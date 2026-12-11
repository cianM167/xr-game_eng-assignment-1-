extends MultiMeshInstance3D
## Beat lines scrolling across the highway floor. Measure starts are brighter and thicker.
## Thin boxes rather than PRIMITIVE_LINES so they hold up in XR.

const MEASURE_COLOR := Color(0.85, 0.85, 0.85)
const BEAT_COLOR := Color(0.3, 0.3, 0.35)

@onready var hw: Highway = get_parent()

var _first := 0                         # first beat not yet passed


func _ready() -> void:
	multimesh = Highway.make_multimesh(Highway.unit_box(), hw.chart.beats.size())
	hw.chart_changed.connect(func(): multimesh.instance_count = hw.chart.beats.size())
	hw.jumped.connect(func(): _first = 0)


func _process(_dt: float) -> void:
	var beats := hw.chart.beats
	var now := hw.song_time()
	while _first < beats.size() and beats[_first].t < now:
		_first += 1

	var x_end := hw.width()
	var k := 0
	for i in range(_first, beats.size()):
		var b: Dictionary = beats[i]
		if b.t > now + hw.look_ahead:
			break
		var measure: bool = b.get("measure", false)
		# Sits just under y=0 so it doesn't z-fight the lane lines.
		var pos := Vector3(x_end * 0.5, -0.002, hw.time_to_z(b.t, now))
		var size := Vector3(x_end, 0.002, 0.012 if measure else 0.005)
		multimesh.set_instance_transform(k, Transform3D(Basis.from_scale(size), pos))
		multimesh.set_instance_color(k, MEASURE_COLOR if measure else BEAT_COLOR)
		k += 1
	multimesh.visible_instance_count = k
