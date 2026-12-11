class_name PlacementHandles
extends MultiMeshInstance3D
## While placing the highway: grab handles on its corners, and how it works in a few words.

@export var placer: HighwayPlacer

const IDLE := Color("f2d434")
const NEAR := Color("ffffff")           # a pinch here would grab it
const HELD := Color("ff8000")
const SIZE := 0.03
const ARM := 0.09                       # length of the L along the board's edges
const THIN := 0.012

const HELP := "Pinch and drag: move it\nPinch a yellow corner: stretch it\nPinch with both hands, pull apart: bigger"
const HELP_MATCHED := "Pinch and drag: nudge it into place"

var _label := Label3D.new()

@onready var hw: Highway = get_parent()


func _ready() -> void:
	multimesh = Highway.make_multimesh(Highway.unit_box(), 12)
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.pixel_size = 0.0006
	_label.font_size = 40
	_label.outline_size = 12
	_label.render_priority = 3
	_label.outline_render_priority = 2
	add_child(_label)


func _process(_dt: float) -> void:
	visible = placer.moving
	if not visible:
		return
	# Two-hand scaling scales the whole node: keep the handles and text their own size.
	var unscale := 1.0 / hw.global_basis.get_scale().x
	_label.scale = Vector3.ONE * unscale
	_label.position = Vector3(hw.width() * 0.5, (hw.string_count - 1) * hw.string_spacing + 0.1 * unscale, 0.02)
	_label.text = HELP_MATCHED if placer.matched else HELP
	if placer.matched:
		multimesh.visible_instance_count = 0
		return

	var near := []
	for hand: XRHand in [placer.left, placer.right]:
		if hand.tracked and not hand.pinching:
			near.append(placer.corner_near(hand.pinch_point()))
	for i in 4:
		var color := HELD if i == placer.corner else (NEAR if i in near else IDLE)
		var grow := unscale * (1.4 if color != IDLE else 1.0)
		var at := placer.corner_at(i)
		var inward := Vector2(-1 if i & 1 else 1, -1 if i >> 1 else 1)
		_box(i * 3, at, Vector3.ONE * SIZE * grow, color)
		_box(i * 3 + 1, at + Vector3(inward.x * ARM * 0.5 * grow, 0, 0), Vector3(ARM, THIN, THIN) * grow, color)
		_box(i * 3 + 2, at + Vector3(0, inward.y * ARM * 0.5 * grow, 0), Vector3(THIN, ARM, THIN) * grow, color)
	multimesh.visible_instance_count = 12


func _box(i: int, at: Vector3, size: Vector3, color: Color) -> void:
	multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(size), at))
	multimesh.set_instance_color(i, color)
