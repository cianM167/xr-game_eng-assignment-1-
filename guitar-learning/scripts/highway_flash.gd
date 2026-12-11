extends MultiMeshInstance3D
## Hit/miss feedback at the strike line, driven by NoteJudge.judged.
## Hit: bright burst in the string colour that grows and fades. Miss: short blip, red for a wrong
## note, grey for one that wasn't heard.

const FLASH_TIME := 0.2
const MAX_FLASHES := 24                 # fixed pool; oldest is dropped when full

@onready var hw: Highway = get_parent()
@onready var judge: NoteJudge = $"../Judge"

var _active: Array[Dictionary] = []     # [{i, hit, t0}], t0 in wall-clock seconds


func _ready() -> void:
	var quad := QuadMesh.new()          # faces +Z, i.e. toward the camera
	quad.size = Vector2.ONE
	multimesh = Highway.make_multimesh(quad, MAX_FLASHES, true)

	judge.judged.connect(_on_judged)
	hw.chart_changed.connect(func(): _active.clear())


func _on_judged(i: int, hit: bool) -> void:
	if _active.size() >= MAX_FLASHES:
		_active.pop_front()
	_active.append({"i": i, "hit": hit, "t0": _wall(), "miss_color": NoteJudge.KIND_COLORS[judge.last_kind]})


func _process(_dt: float) -> void:
	var now := _wall()
	_active = _active.filter(func(a): return now - a.t0 < FLASH_TIME)

	var k := 0
	for a in _active:
		var p: float = (now - a.t0) / FLASH_TIME    # 0 -> 1 over the flash
		var n: Dictionary = hw.notes[a.i]
		var s: int = n.string
		var span := hw.note_span(n)
		var pos := Vector3(span.x, hw.string_y(s), 0.001)
		var size: Vector3
		var c: Color
		if a.hit:
			size = (Vector3(span.y * 1.4, hw.string_spacing, 1.0) * (1.0 + 1.5 * p) if n.fret > 0
				else Vector3(span.y, hw.string_spacing * (0.2 + 0.4 * p), 1.0))   # open string: thin bar
			c = Highway.STRING_COLORS[s].lerp(Color.WHITE, 0.6)
		else:
			size = Vector3(span.y * 1.1, hw.string_spacing * 0.6, 1.0)
			c = a.miss_color
		c.a = 1.0 - p
		multimesh.set_instance_transform(k, Transform3D(Basis.from_scale(size), pos))
		multimesh.set_instance_color(k, c)
		k += 1
	multimesh.visible_instance_count = k


func _wall() -> float:
	return Time.get_ticks_usec() / 1_000_000.0
