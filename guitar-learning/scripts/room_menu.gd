class_name RoomMenu
extends Node3D
## Holds the panels and the readout at a fixed spot in the room, apart from the highway, so they
## stay still while the highway follows the guitar. Comes to you if you end up elsewhere.

@export var camera: XRCamera3D
@export var matcher: NeckMatcher
@export var session: Session

const LAYOUT_WIDTH := 0.486              # gap between the panels: a real neck, however big the board is
const TOO_FAR := 0.6                    # head this far from where it was when the menu was placed ...
const TURNED_AWAY := deg_to_rad(100.0)  # ... or looking this far from it ...
const PATIENCE := 2.0                   # ... for this many seconds

var _head := Vector3.ZERO
var _away := 0.0


func place(head: Transform3D) -> void:
	global_transform = HighwayPlacer.in_front_of(head, LAYOUT_WIDTH)
	_head = head.origin
	_away = 0.0


func _process(dt: float) -> void:
	if not visible or session.is_playing() or matcher.step != NeckMatcher.Step.IDLE:
		_away = 0.0
		return
	var head := camera.global_transform
	var gaze := -head.basis.z
	var facing := -global_basis.z
	var turned := Vector2(gaze.x, gaze.z).angle_to(Vector2(facing.x, facing.z)) if absf(gaze.y) < 0.9 else 0.0
	if head.origin.distance_to(_head) > TOO_FAR or absf(turned) > TURNED_AWAY:
		_away += dt
		if _away > PATIENCE:
			place(head)
	else:
		_away = 0.0
