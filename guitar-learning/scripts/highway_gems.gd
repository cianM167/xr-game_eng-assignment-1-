extends MultiMeshInstance3D
## Note gems. Each frame, notes inside the visible window are packed into
## instances 0..k-1 and visible_instance_count = k hides the rest.
## Hit notes vanish; missed notes go dark red and keep scrolling past.

const TARGETS := 6                       # extra instances: the next note or chord, marked on the board
const MISSED := Color(0.45, 0.06, 0.05)
const PASS_WINDOW := 0.3                # seconds a gem lingers past the strike line

@onready var hw: Highway = get_parent()

var _first := 0                         # first note not yet passed
var _first_group := 0


func _ready() -> void:
	multimesh = Highway.make_multimesh(Highway.unit_box(), hw.notes.size() + TARGETS)
	hw.chart_changed.connect(func(): multimesh.instance_count = hw.notes.size() + TARGETS)
	hw.jumped.connect(_on_jumped)


func _on_jumped() -> void:
	_first = 0
	_first_group = 0


func _process(_dt: float) -> void:
	var notes := hw.notes
	var now := hw.song_time()
	while _first < notes.size() and notes[_first].t < now - PASS_WINDOW:
		_first += 1

	var k := 0
	for i in range(_first, notes.size()):
		var n := notes[i]
		if n.t > now + hw.look_ahead:
			break
		var result := hw.results[i]
		if result == Highway.HIT or n.cont:
			continue
		var span := hw.note_span(n)
		var pos := Vector3(span.x, hw.string_y(n.string), hw.time_to_z(n.t, now))
		# Open strings are long thin bars, fretted notes are blocks.
		var size := Vector3(span.y, hw.string_spacing * (0.4 if n.fret > 0 else 0.15), 0.04)
		var c := Highway.STRING_COLORS[n.string]
		if result == Highway.MISS:
			c = MISSED
		elif result != Highway.PENDING: # outside the section being practised
			c = c.darkened(0.75)
		multimesh.set_instance_transform(k, Transform3D(Basis.from_scale(size), pos))
		multimesh.set_instance_color(k, c)
		k += 1

	var groups := hw.chart.groups
	while _first_group < groups.size() and groups[_first_group].t < now - PASS_WINDOW:
		_first_group += 1
	var target := hw.target_group(_first_group, now)
	if target >= 0:
		# Faint at first, full colour when it's time to play.
		var near := clampf(1.0 - (groups[target].t - now) / Highway.TARGET_AHEAD, 0.0, 1.0)
		for j in groups[target].notes:
			var n := hw.notes[j]
			var span := hw.note_span(n)
			var size := Vector3(span.y * 1.15, hw.string_spacing * (0.62 if n.fret > 0 else 0.22), 0.004)
			multimesh.set_instance_transform(k, Transform3D(Basis.from_scale(size), Vector3(span.x, hw.string_y(n.string), 0)))
			multimesh.set_instance_color(k, Highway.STRING_COLORS[n.string].darkened(lerpf(0.75, 0.25, near)))
			k += 1
	multimesh.visible_instance_count = k
