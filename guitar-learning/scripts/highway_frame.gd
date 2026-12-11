extends MultiMeshInstance3D
## Static wireframe, rebuilt only when the layout changes: fret lanes into the distance, fret wires + strings at the
## strike plane. Thin boxes, not PRIMITIVE_LINES: those are always 1px and shimmer in a headset.

const MARKERS := [0, 3, 5, 7, 9, 12, 15, 17, 19, 21, 24]
const THICKNESS := 0.0015               # metres

@onready var hw: Highway = get_parent()


func _ready() -> void:
	multimesh = Highway.make_multimesh(Highway.unit_box(), 0)
	hw.layout_changed.connect(_build)
	_build()


func _build() -> void:
	var depth := hw.look_ahead * hw.speed
	var height := (hw.string_count - 1) * hw.string_spacing
	var width := hw.width()
	multimesh.instance_count = (hw.fret_count + 1) * 2 + hw.string_count
	multimesh.visible_instance_count = -1   # all of them

	var k := 0
	for f in hw.fret_count + 1:
		var x := hw.fret_x(f)
		var c: Color = Color(0.8, 0.8, 0.8) if f in MARKERS else Color(0.25, 0.25, 0.25)
		# lane floor line, then fret wire at the strike plane
		_bar(k, Vector3(x, 0, -depth * 0.5), Vector3(THICKNESS, THICKNESS, depth), c)
		_bar(k + 1, Vector3(x, height * 0.5, 0), Vector3(THICKNESS, height, THICKNESS), c)
		k += 2
	for s in hw.string_count:
		_bar(k, Vector3(width * 0.5, hw.string_y(s), 0),
			Vector3(width, THICKNESS, THICKNESS), Highway.STRING_COLORS[s])
		k += 1


func _bar(i: int, centre: Vector3, size: Vector3, c: Color) -> void:
	multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(size), centre))
	multimesh.set_instance_color(i, c)
