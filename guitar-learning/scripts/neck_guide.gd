extends Node3D
## Shows neck matching where the player is looking: at their fingertip, not up at the readout.

@export var matcher: NeckMatcher

const WAITING := Color("f2d434")
const DONE := Color("3ad16a")
const RESULT_TIME := 4.0                # s the outcome stays up

var _tip := _ball()
var _nut := _ball()
var _line := MeshInstance3D.new()
var _label := Label3D.new()
var _result_left := 0.0
var _was := NeckMatcher.Step.IDLE


func _ready() -> void:
	var box := BoxMesh.new()
	box.size = Vector3(0.002, 0.002, 1.0)
	box.material = Highway.unshaded_material()
	box.material.albedo_color = DONE
	_line.mesh = box
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.pixel_size = 0.0005
	_label.font_size = 36
	_label.outline_size = 12
	for n in [_tip, _nut, _line, _label]:
		add_child(n)
	visible = false


func _process(dt: float) -> void:
	var step := matcher.step
	if step == NeckMatcher.Step.IDLE:
		if _was == NeckMatcher.Step.TWELFTH:        # finished or cancelled
			_result_left = RESULT_TIME
		_was = step
		_result_left -= dt
		visible = _result_left > 0.0 and matcher.error != ""
		_tip.visible = false
		_nut.visible = false
		_line.visible = false
		_label.text = matcher.error
		return
	_was = step
	visible = true

	var at_twelfth := step == NeckMatcher.Step.TWELFTH
	var seen := matcher.pointer != null and matcher.pointer.tracked
	if seen:
		_tip.global_position = matcher.pointer.poke_point()
		_label.global_position = _tip.global_position + Vector3.UP * 0.09
	_tip.visible = seen
	_tip.scale = Vector3.ONE * lerpf(0.005, 0.012, matcher.progress)
	_tip.mesh.material.albedo_color = WAITING.lerp(DONE, matcher.progress)

	_nut.visible = at_twelfth
	_line.visible = at_twelfth and seen
	if at_twelfth:
		_nut.global_position = matcher.nut
		_nut.scale = Vector3.ONE * 0.008
		_nut.mesh.material.albedo_color = DONE
		var d := _tip.global_position - matcher.nut
		if seen and d.length() > 0.01:
			var up := Vector3.UP if absf(d.normalized().y) < 0.95 else Vector3.RIGHT
			_line.global_transform = Transform3D(Basis.looking_at(d, up) * Basis.from_scale(Vector3(1, 1, d.length())),
				matcher.nut + d * 0.5)

	var what := "Nut set. Now the 12th fret" if at_twelfth else "Touch the nut"
	if matcher.hint:
		_label.text = "%s\n%s" % [what, matcher.hint]
	elif matcher.progress > 0.15:
		_label.text = "%s\nHold still  %d%%" % [what, matcher.progress * 100.0]
	else:
		_label.text = what


static func _ball() -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 1.0
	s.height = 2.0
	s.radial_segments = 12
	s.rings = 6
	s.material = Highway.unshaded_material()
	m.mesh = s
	return m
