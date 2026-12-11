extends MultiMeshInstance3D
## Particles at the strike line, so you can tell how a note went without reading:
##   on time      a burst in the string's colour, flying up
##   early / late a smaller yellow one
##   wrong note   red, falling
##   not heard    a few grey ones that just drop
## and a big one in every colour for each STREAK_STEP in a row.
##
## Simulated here rather than with GPUParticles3D: one draw call for all bursts, from a fixed pool.

const POOL := 200
const STREAK_STEP := 10
## kind -> [count per note or chord, speed, life in s, size]; distances in string spacings
const BURSTS := {
	"good": [30, 13.0, 0.6, 0.24],
	"early": [12, 7.0, 0.4, 0.17],
	"late": [12, 7.0, 0.4, 0.17],
	"wrong": [14, 5.0, 0.5, 0.2],
	"silent": [5, 2.0, 0.45, 0.14],
}
const GRAVITY := 18.0

@onready var hw: Highway = get_parent()
@onready var judge: NoteJudge = $"../Judge"

var _at := PackedVector3Array()         # metres, highway space
var _velocity := PackedVector3Array()
var _color := PackedColorArray()
var _size := PackedFloat32Array()
var _left := PackedFloat32Array()       # seconds to live
var _life := PackedFloat32Array()
var _next := 0                          # pool slot to reuse next, oldest first
var _alive := 0


func _ready() -> void:
	var quad := QuadMesh.new()          # faces +Z, towards the player
	quad.size = Vector2.ONE
	multimesh = Highway.make_multimesh(quad, POOL, true)
	_at.resize(POOL)
	_velocity.resize(POOL)
	_color.resize(POOL)
	_size.resize(POOL)
	_left.resize(POOL)
	_life.resize(POOL)
	judge.judged.connect(_on_judged)
	hw.chart_changed.connect(_left.fill.bind(0.0))


func _on_judged(i: int, _hit: bool) -> void:
	var n := hw.notes[i]
	var kind := judge.last_kind
	var burst: Array = BURSTS[kind]
	var strings: int = maxi(judge.last_group_size, 1)
	var span := hw.note_span(n)
	var from := Vector3(span.x, hw.string_y(n.string), 0.012)
	var color: Color = NoteJudge.KIND_COLORS[kind]
	for k in ceili(float(burst[0]) / strings):
		var c := color
		if kind == "good":
			c = Highway.STRING_COLORS[n.string].lerp(Color.WHITE, randf() * 0.6)
		var angle := randf_range(0.15, 0.85) * PI       # upwards
		if not (kind == "good" or kind == "early" or kind == "late"):
			angle = randf() * TAU
		_emit(from + Vector3(randf_range(-0.5, 0.5) * span.y, 0, 0), angle, burst, c)
	if judge.streak > 0 and judge.streak % STREAK_STEP == 0 and i == judge.last_group_last:
		for k in 60:
			_emit(Vector3(randf() * hw.width(), hw.string_count * hw.string_spacing * 0.5, 0.015),
				randf_range(0.2, 0.8) * PI, [0, 16.0, 0.9, 0.26], Highway.STRING_COLORS[k % Highway.STRING_COLORS.size()])


func _emit(at: Vector3, angle: float, burst: Array, color: Color) -> void:
	var unit := hw.string_spacing
	_at[_next] = at
	_velocity[_next] = Vector3(cos(angle), sin(angle), randf_range(0.0, 0.4)) * burst[1] * unit * randf_range(0.4, 1.0)
	_color[_next] = color
	_size[_next] = burst[3] * unit * randf_range(0.6, 1.2)
	_life[_next] = burst[2] * randf_range(0.7, 1.2)
	_left[_next] = _life[_next]
	_next = (_next + 1) % POOL
	_alive = 1


func _process(dt: float) -> void:
	if _alive == 0:
		return
	var fall := Vector3(0, -GRAVITY * hw.string_spacing * dt, 0)
	var k := 0
	for i in POOL:
		if _left[i] <= 0.0:
			continue
		_left[i] -= dt
		_velocity[i] += fall
		_at[i] += _velocity[i] * dt
		var fade := clampf(_left[i] / _life[i], 0.0, 1.0)
		var c := _color[i]
		c.a = fade
		multimesh.set_instance_transform(k, Transform3D(Basis.from_scale(Vector3.ONE * _size[i] * (0.4 + 0.6 * fade)), _at[i]))
		multimesh.set_instance_color(k, c)
		k += 1
	_alive = k
	multimesh.visible_instance_count = k
