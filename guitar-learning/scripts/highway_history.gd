extends MultiMeshInstance3D
## Row of small squares just above the board, ending at the note you last played: how the last
## notes went, newest on the right.
## Green = on time, yellow = early or late, red = wrong note, grey = not heard.

const SHOWN := 10
const GLIDE_TIME := 0.15                # s to move along to the next note

@onready var hw: Highway = get_parent()
@onready var judge: NoteJudge = $"../Judge"

var _goal := 0.0


func _ready() -> void:
	multimesh = Highway.make_multimesh(Highway.unit_box(), SHOWN)
	judge.judged.connect(_on_judged)
	hw.restarted.connect(_clear)
	hw.chart_changed.connect(_clear)
	hw.layout_changed.connect(_redraw)


func _on_judged(i: int, _hit: bool) -> void:
	if i == judge.last_group_last:
		_goal = hw.note_span(hw.notes[i]).x
		_redraw()


func _process(dt: float) -> void:
	position.x = lerpf(position.x, _goal, 1.0 - exp(-dt / GLIDE_TIME))


func _clear() -> void:
	multimesh.visible_instance_count = 0


func _redraw() -> void:
	var recent := judge.verdicts.slice(-SHOWN)
	var size := hw.string_spacing * 0.28
	for k in recent.size():
		var newest := k == recent.size() - 1
		var at := Vector3((k + 1 - recent.size()) * size * 1.4, hw.string_count * hw.string_spacing, 0)
		multimesh.set_instance_transform(k, Transform3D(Basis.from_scale(Vector3(1, 1, 0.1) * size * (1.35 if newest else 1.0)), at))
		multimesh.set_instance_color(k, NoteJudge.KIND_COLORS[recent[k].kind])
	multimesh.visible_instance_count = recent.size()
