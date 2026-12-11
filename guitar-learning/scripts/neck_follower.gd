class_name NeckFollower
extends Node
## Keeps a matched highway on the guitar as it moves, using only hand tracking.
##
## Nothing tracks the guitar itself, so this infers it: the fretting hand rides on the neck and
## steers that end; the strumming hand hovers near the bridge and steers the other, loosely.
## How the hand sits on the neck (`_grip`) is measured while matching, when the neck's position
## is known exactly. After that, sideways movement of the hand is read as the neck moving.
##
## A hand that really lets go drags the highway a little before that's noticed, so it then jumps
## back to the last pose from when the hand was calm.
##
## What it can't see: rolling about the neck, or small slides along the guitar's own length.
## Sliding a hand ALONG the neck is normal playing and is ignored on purpose.

@export var hw: Highway
@export var placer: HighwayPlacer
@export var matcher: NeckMatcher
@export var fretting: XRHand
@export var strumming: XRHand
@export var controller: GuitarController

const BODY := 0.85                      # strumming point / pivot, as a fraction of the scale length
const MAX_FRETTING := 0.7               # further up than this the hand is too close to the pivot to steer
const REACH := 0.2                      # a hand this close to where it should be takes hold ...
const TAKE_HOLD := 0.2                  # ... after this many seconds
const FAR_REACH := 0.45                 # the guitar moved while the hand was off it: take hold from here ...
const FAR_TAKE_HOLD := 0.8              # ... if it stays calm this long and is clearly gripping along the neck
const CALM := 0.15                      # m/s
const BOLTING := 1.3                    # m/s: quicker than a neck moves, so the hand has left
const BOLTING_TIME := 0.06              # s, so one bad frame doesn't count
const MAX_SWING := deg_to_rad(40.0)     # swung this far since it was last calm: following a stray hand
const LOST_TIME := 0.5                  # s without tracking before the hand has to take hold again
const BODY_REACH := 0.25
const LOG_EVERY := 3.0

## Where the grip point normally is relative to the highway (across the neck: y, z), and how
## far from that a measurement is believed.
const USUAL_GRIP := Vector2(-HighwayPlacer.NECK_CLEARANCE - 0.025, 0.01)
const GRIP_SPREAD := 0.045

var enabled := true
var holding := false                    # fretting hand is steering

var _grip := USUAL_GRIP
var _body_base := Vector2.ZERO
var _body_samples := 0
var _body_on := 0.0                     # s the strumming hand has been in reach

var _near := 0.0                        # s the free fretting hand has qualified for taking hold
var _calm_for := 0.0
var _bolting := 0.0
var _unseen := 0.0
var _last := Vector3.INF
var _velocity := Vector3.ZERO
var _calm_pose := Transform3D.IDENTITY
var _why := ""                          # why the hand isn't steering
var _clock := 0.0
var _next_log := 0.0


func _ready() -> void:
	process_priority = -1               # after the hands, before anything that draws the highway
	placer.placed.connect(relearn)
	relearn()


## Call after the highway is moved by anything other than this node.
func relearn() -> void:
	holding = false
	_near = 0.0
	_calm_for = 0.0
	_unseen = 0.0
	_last = Vector3.INF
	_velocity = Vector3.ZERO
	_body_samples = 0
	_body_on = 0.0
	_calm_pose = hw.global_transform
	_grip = USUAL_GRIP
	# Just matched: if the fretting hand is on the neck right now, this is exactly how it sits.
	if placer.matched and fretting.tracked and not fretting.pointing():
		var p := hw.to_local(_grip_point())
		var across := Vector2(p.y, p.z)
		if _on_fretboard(p) and across.distance_to(USUAL_GRIP) < 0.1:
			_grip = USUAL_GRIP + (across - USUAL_GRIP).limit_length(GRIP_SPREAD)
			holding = true


func status() -> String:
	if not placer.matched:
		return "not matched"
	if not enabled:
		return "fixed"
	if controller.active():
		return controller.status()
	return "following" if holding else "holding (%s)" % _why


func _process(dt: float) -> void:
	if not enabled or controller.active() or not placer.matched or placer.moving or matcher.step != NeckMatcher.Step.IDLE:
		return
	_clock += dt
	_log()
	var at_body := _body_error(dt)
	if not holding and at_body != Vector2.ZERO:
		# The neck end is unknown, but the guitar did move: take all of it along.
		_shift_neck(0.0, at_body, hw.scale_length * BODY, at_body)
		_calm_pose = hw.global_transform
	if not fretting.tracked:
		_why = "can't see fretting hand"
		_unseen += dt
		_last = Vector3.INF
		if _unseen > LOST_TIME:
			holding = false
			_near = 0.0
		return
	_unseen = 0.0

	var point := _grip_point()
	if _last != Vector3.INF and dt > 0.0:
		# Smoothed, or 3 mm of jitter at 72 Hz would read as 0.2 m/s.
		_velocity = _velocity.lerp((point - _last) / dt, 1.0 - exp(-dt / 0.1))
	_last = point
	var local := hw.to_local(point)
	var error := Vector2(local.y, local.z) - _grip
	# Speed across the neck only: sliding along it is just playing.
	var along := hw.global_basis.x.normalized()
	var speed := (_velocity - along * _velocity.dot(along)).length()
	_calm_for = _calm_for + dt if speed < CALM else 0.0

	if holding:
		_why = _let_go(local, speed, dt)
		if _why:
			holding = false
			_near = 0.0
			hw.global_transform = _calm_pose
			return
	elif not _take_hold(local, error, dt):
		return

	# Dead zones absorb grip changes and strumming; time constants smooth what's left.
	_shift_neck(local.x, _ease(error, 0.008, 0.08, dt), hw.scale_length * BODY, at_body)
	if _calm_for > 0.1:
		_calm_pose = hw.global_transform


## Why the steering hand can't be on the neck any more, or "".
func _let_go(local: Vector3, speed: float, dt: float) -> String:
	_bolting = _bolting + dt if speed > BOLTING else 0.0
	if _bolting > BOLTING_TIME:
		return "hand left the neck"
	if fretting.pointing() or fretting.open():
		return "hand is open"
	if not _on_fretboard(local):
		return "hand is past the neck"
	if hw.global_basis.x.angle_to(_calm_pose.basis.x) > MAX_SWING:
		return "hand left the neck"
	return ""


func _take_hold(local: Vector3, error: Vector2, dt: float) -> bool:
	var distance := error.length()
	_why = ""
	if fretting.pointing() or fretting.open():
		_why = "hand is open"
	elif not _on_fretboard(local):
		_why = "hand is past the neck"
	elif distance > FAR_REACH or (distance > REACH and not _along_neck()):
		_why = "put your fretting hand on the neck"
	elif distance > REACH and _calm_for == 0.0:
		_why = "keep your hand still"
	if _why:
		_near = 0.0
		return false
	_near += dt
	_why = "taking hold"
	if _near < (TAKE_HOLD if distance < REACH else FAR_TAKE_HOLD):
		return false
	holding = true
	_bolting = 0.0
	_calm_pose = hw.global_transform
	if distance > REACH:
		# Deliberately far: start the swing limit from where the hand says the neck is.
		_shift_neck(local.x, error, hw.scale_length * BODY, Vector2.ZERO)
		_calm_pose = hw.global_transform
		return false
	return true


func _on_fretboard(local: Vector3) -> bool:
	return local.x > -0.25 * hw.scale_length and local.x < MAX_FRETTING * hw.scale_length


## Knuckles from index to little finger run along the neck, towards the body.
func _along_neck() -> bool:
	var knuckles := fretting.joints[XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL] \
		- fretting.joints[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL]
	return (fretting.global_basis * knuckles).angle_to(hw.global_basis.x) < deg_to_rad(60.0)


## How far the bridge end should move now, from where the strumming hand hovers on average.
func _body_error(dt: float) -> Vector2:
	var p := hw.to_local(strumming.to_global(strumming.joints[XRHandTracker.HAND_JOINT_PALM])) if strumming.tracked else Vector3.INF
	var across := Vector2(p.y, p.z)
	var s := hw.scale_length
	if not strumming.tracked or p.x < 0.55 * s or p.x > 1.3 * s or across.distance_to(_body_base) > BODY_REACH:
		_body_on = 0.0
		return Vector2.ZERO
	_body_on += dt
	if _body_samples < 144:             # about two seconds: learn where it hovers ...
		if _body_on < 0.7:              # ... but not while it's still on its way there
			return Vector2.ZERO
		_body_samples += 1
		_body_base += (across - _body_base) / _body_samples
		return Vector2.ZERO
	return _ease(across - _body_base, 0.035, 0.5, dt) if _body_on > 0.3 else Vector2.ZERO


## Tilt the neck so it moves by `a` at `xa` and by `b` at `xb` (both across the neck), keeping
## it the same length and keeping the point at xb from sliding lengthwise.
func _shift_neck(xa: float, a: Vector2, xb: float, b: Vector2) -> void:
	var pa := hw.to_global(Vector3(xa, a.x, a.y))
	var pb := hw.to_global(Vector3(xb, b.x, b.y))
	var along := (pb - pa).normalized()
	if absf(along.y) > 0.97:            # upright: "strings face level" no longer means anything
		return
	hw.global_transform = Transform3D(HighwayPlacer.neck_basis(along), pb - along * xb)


func _ease(error: Vector2, dead_zone: float, time_constant: float, dt: float) -> Vector2:
	var excess := maxf(0.0, error.length() - dead_zone)
	return error.normalized() * excess * (1.0 - exp(-dt / time_constant))


## The web between thumb and index cradles the neck whatever the fingers are doing, and it's
## on the player's side, so the headset can see it. Fingertips are hidden behind the neck.
func _grip_point() -> Vector3:
	return fretting.to_global((fretting.joints[XRHandTracker.HAND_JOINT_THUMB_PHALANX_DISTAL]
		+ fretting.joints[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL]) * 0.5)


## For `adb logcat -s godot`: what the headset really sees of a hand on a neck.
func _log() -> void:
	if _clock < _next_log:
		return
	_next_log = _clock + LOG_EVERY
	var p := hw.to_local(_grip_point())
	print("NeckFollower: %s, hands %d%d, at %.0f cm, off by (%.0f, %.0f) cm, grip (%.1f, %.1f), along %s, strum %s" % [
		status(), int(fretting.tracked), int(strumming.tracked), p.x * 100.0,
		(p.y - _grip.x) * 100.0, (p.z - _grip.y) * 100.0, _grip.x * 100.0, _grip.y * 100.0,
		_along_neck(), _body_on > 0.3])
