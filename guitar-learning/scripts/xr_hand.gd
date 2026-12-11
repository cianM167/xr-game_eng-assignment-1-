class_name XRHand
extends MultiMeshInstance3D
## One tracked hand, or the controller in it. Reads the 26 OpenXR joints every frame, draws them as
## dots and detects pinches. With a controller, its front end is the "fingertip" and the trigger the pinch. Must be a child of XROrigin3D: joint poses are in tracking space.

@export var tracker_name: StringName = &"/user/hand_tracker/left"
@export var controller_name: StringName = &"left_hand"

const THUMB_TIP := XRHandTracker.HAND_JOINT_THUMB_TIP
const INDEX_TIP := XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP
## Fingertip joint -> colour (thumb, index, middle, ring, pinky).
const TIP_COLORS := {
	XRHandTracker.HAND_JOINT_THUMB_TIP: Color("f2f2f2"),
	XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP: Color("3ad16a"),
	XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP: Color("3a9ef2"),
	XRHandTracker.HAND_JOINT_RING_FINGER_TIP: Color("f2d434"),
	XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP: Color("e8343a"),
}
const JOINT_COLOR := Color(0.45, 0.45, 0.5)
const PINCH_COLOR := Color(1.0, 0.5, 0.0)
# Two thresholds (hysteresis) so a pinch doesn't flicker on and off around one distance.
const PINCH_START := 0.02
const PINCH_END := 0.035

var tips_only := false                  # passthrough: you can see your real hand, so just mark fingertips
var tracked := false
var pinching := false
var controller_tracked := false
var controller_pose := Transform3D.IDENTITY     # world space
var on_guitar := false                  # this controller is strapped to the guitar: not a hand any more
var joints := PackedVector3Array()      # joint positions, local to this node; valid while `tracked`


var _reported := ""
var _next_report := 0


func _ready() -> void:
	process_priority = -2               # before anything that reads the hand this frame
	joints.resize(XRHandTracker.HAND_JOINT_MAX)

	var ball := SphereMesh.new()        # unit sphere, scaled per instance
	ball.radius = 1.0
	ball.height = 2.0
	ball.radial_segments = 8
	ball.rings = 4
	ball.material = Highway.unshaded_material()

	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = ball
	multimesh.instance_count = XRHandTracker.HAND_JOINT_MAX
	multimesh.visible_instance_count = 0


func _process(_dt: float) -> void:
	# Look the tracker up every frame: the runtime adds and removes it as it likes.
	var t := XRServer.get_tracker(tracker_name) as XRHandTracker
	# While you hold a controller the headset may invent a hand around it: that doesn't count.
	var real := t != null and t.has_tracking_data and t.hand_tracking_source != XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER
	_read_controller(real)
	if controller_tracked and not on_guitar:
		_use_controller()
		return
	tracked = real and not on_guitar and _valid(t, THUMB_TIP) and _valid(t, INDEX_TIP)
	if not tracked:
		pinching = false
		multimesh.visible_instance_count = 0
		return

	var frame := XRServer.get_reference_frame()
	for j in XRHandTracker.HAND_JOINT_MAX:
		joints[j] = frame * t.get_hand_joint_transform(j).origin

	var gap := joints[THUMB_TIP].distance_to(joints[INDEX_TIP])
	pinching = gap < (PINCH_END if pinching else PINCH_START)
	_draw_joints(t)


func _read_controller(hand_seen: bool) -> void:
	controller_tracked = false
	var c := XRServer.get_tracker(controller_name) as XRPositionalTracker
	_report(c, hand_seen)
	# Bare hands can show up as a pretend controller too.
	if c == null or hand_seen or c.profile.contains("hand"):
		return
	var pose: XRPose = null
	for pose_name: StringName in [&"aim", &"aim_pose", &"default", &"default_pose"]:
		if c.has_pose(pose_name):
			pose = c.get_pose(pose_name)
			break
	# Low confidence = out of the cameras' sight, position is only a guess.
	if pose and pose.has_tracking_data and pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_HIGH:
		controller_tracked = true
		controller_pose = get_parent().global_transform * pose.get_adjusted_transform()


func _use_controller() -> void:
	tracked = true
	var tip := to_local(controller_pose.origin)
	joints.fill(tip)
	var c := XRServer.get_tracker(controller_name) as XRPositionalTracker
	var trigger = c.get_input(&"trigger")
	var pull: float = trigger if trigger is float else 0.0
	pinching = pull > (0.4 if pinching else 0.6)
	multimesh.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ONE * 0.006), tip))
	multimesh.set_instance_color(0, PINCH_COLOR if pinching else TIP_COLORS[INDEX_TIP])
	multimesh.visible_instance_count = 1


## Log changes: what the headset reports decides whether a strapped controller can work.
func _report(c: XRPositionalTracker, hand_seen: bool) -> void:
	var now := "%s controller %s" % ["hand" if hand_seen else "no hand,", c.profile.get_file() if c else "none"]
	if now != _reported and Time.get_ticks_msec() > _next_report:
		_next_report = Time.get_ticks_msec() + 2000
		_reported = now
		print("%s: %s" % [name, now])


## Fingertip used for poking buttons, in world space.
func poke_point() -> Vector3:
	return to_global(joints[INDEX_TIP])


## Midpoint between thumb and index tips, in world space.
func pinch_point() -> Vector3:
	return to_global((joints[THUMB_TIP] + joints[INDEX_TIP]) * 0.5)


## Index finger stretched out and the middle finger clearly more curled.
func pointing() -> bool:
	return tracked and _straightness(XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL) > 0.9 \
		and _straightness(XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL) < 0.8


## All fingers stretched out: not holding anything.
func open() -> bool:
	return tracked and [XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL,
		XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_PROXIMAL].all(func(j): return _straightness(j) > 0.96)


## Knuckle to tip, as a fraction of the finger's length: 1 = straight.
func _straightness(knuckle: int) -> float:
	var length := 0.0
	for j in range(knuckle, knuckle + 3):       # proximal, intermediate, distal, tip
		length += joints[j].distance_to(joints[j + 1])
	return joints[knuckle].distance_to(joints[knuckle + 3]) / maxf(length, 0.001)


func _valid(t: XRHandTracker, joint: int) -> bool:
	return t.get_hand_joint_flags(joint) & XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID != 0


func _draw_joints(t: XRHandTracker) -> void:
	var k := 0
	for j in XRHandTracker.HAND_JOINT_MAX:
		var is_tip: bool = j in TIP_COLORS
		if (tips_only and not is_tip) or not _valid(t, j):
			continue
		var c: Color = TIP_COLORS[j] if is_tip else JOINT_COLOR
		if pinching and (j == THUMB_TIP or j == INDEX_TIP):
			c = PINCH_COLOR
		var r := 0.006 if is_tip else 0.004
		multimesh.set_instance_transform(k, Transform3D(Basis.from_scale(Vector3.ONE * r), joints[j]))
		multimesh.set_instance_color(k, c)
		k += 1
	multimesh.visible_instance_count = k
