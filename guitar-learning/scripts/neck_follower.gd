class_name NeckFollower
extends Node
## Keeps a matched highway on the guitar as it moves, using only hand tracking.
##
## Nothing tracks the guitar itself, so this infers it: while you play, the fretting hand
## rides on the neck and the strumming hand hovers near the bridge. Each hand first gets a
## baseline (how it sits relative to the neck). After that, sideways movement away from the
## baseline is read as the guitar moving.
##
## What it can't see: the guitar sliding along its own length, or rolling about the neck.
## Sliding a hand ALONG the neck is normal playing and is ignored on purpose.

@export var hw: Highway
@export var placer: HighwayPlacer
@export var matcher: NeckMatcher
@export var fretting: XRHand
@export var strumming: XRHand

const LEARN_TIME := 1.0                 # seconds on the neck before a hand is trusted
const BODY := 0.85                      # strumming point / pivot, as a fraction of the scale length
const MAX_FRETTING := 0.65              # further up than this the hand is too close to the pivot to steer
const REACH := 0.12                     # a hand within this of where it should be may be on the guitar
# Because following lags slightly, a faster hand gets further ahead of the highway. 6 cm works
# out at ~0.4 m/s: quicker than a neck normally moves, so the hand must have let go.
const LET_GO := 0.06
const SETTLE_TIME := 0.3                # s a returning hand must stay in reach before it steers again
const CATCH_UP_TIME := 0.5              # s after that in which LET_GO is relaxed to REACH
const LET_GO_REWIND := 0.4              # s: undo the drag caused by the hand leaving the neck
const MAX_TILT := deg_to_rad(40.0)      # turned further than this from the match: it's following a stray hand


## Per-hand state. `base` and `error` are (y, z) in the highway's frame: across the neck.
class Contact:
	var base := Vector2.ZERO
	var learned := false
	var held := 0.0                     # s continuously in reach
	var limit := LET_GO                 # how far ahead it may get before we decide it let go
	var samples := 0
	var active := false                 # on the guitar this frame
	var x := 0.0                        # where along the neck

	func forget() -> void:
		base = Vector2.ZERO
		learned = false
		held = 0.0
		samples = 0
		active = false

	## Returns how far the hand has moved across the neck since it was learned.
	func update(p: Vector3, in_reach: bool, dt: float) -> Vector2:
		var across := Vector2(p.y, p.z)
		x = p.x
		var distance := across.distance_to(base if learned else Vector2.ZERO)
		if learned:
			if active and held > SETTLE_TIME + CATCH_UP_TIME and distance > limit:
				in_reach = false
			held = held + dt if in_reach and distance < REACH else 0.0
			active = held > SETTLE_TIME
			return across - base if active else Vector2.ZERO
		active = in_reach and distance < REACH
		if not active:
			forget()
			return Vector2.ZERO
		held += dt
		samples += 1
		base += (across - base) / samples       # running mean
		learned = held >= LEARN_TIME
		return Vector2.ZERO


var enabled := true
var neck := Contact.new()
var body := Contact.new()

var _history: Array[Dictionary] = []    # [{t, xform}] over the last LET_GO_REWIND seconds
var _clock := 0.0
var _home := Transform3D.IDENTITY       # where the last match put it


func _ready() -> void:
	body.limit = REACH                  # strumming swings far more than a neck does
	process_priority = -1               # after the hands, before anything that draws the highway
	placer.placed.connect(relearn)


## Call after the highway is moved by anything other than this node.
func relearn() -> void:
	neck.forget()
	body.forget()
	_history.clear()
	_home = hw.global_transform


func status() -> String:
	if not placer.matched:
		return "not matched"
	if not enabled:
		return "fixed"
	if neck.learned:
		return "following" if neck.active else "holding (hand off neck)"
	return "learning your grip, keep still" if neck.active else "put your fretting hand on the neck"


func _process(dt: float) -> void:
	if not enabled or not placer.matched or placer.moving or matcher.step != NeckMatcher.Step.IDLE:
		return
	_clock += dt
	var scale_len := hw.scale_length
	var pivot := scale_len * BODY

	var was_active := neck.active and neck.learned
	var neck_error := _update(neck, fretting, _grip_point(fretting), -0.05 * scale_len, MAX_FRETTING * scale_len, dt)
	var body_error := _update(body, strumming, _palm_point(strumming), 0.55 * scale_len, 1.2 * scale_len, dt)

	if was_active and not neck.active:
		# The hand just left and dragged the highway a little on its way: go back to before that.
		if not _history.is_empty():
			hw.global_transform = _history[0].xform
		_history.clear()
		return
	if not (neck.learned and neck.active):
		return

	# Dead zones absorb grip changes and strumming; time constants smooth what's left.
	var at_neck := _ease(neck_error, 0.008, 0.12, dt)
	var at_body := _ease(body_error, 0.03, 0.8, dt) if body.learned and body.active else Vector2.ZERO
	_shift_neck(neck.x, at_neck, pivot, at_body)

	if hw.global_basis.x.angle_to(_home.basis.x) > MAX_TILT:
		hw.global_transform = _home
		neck.held = 0.0
		neck.active = false
		_history.clear()
		return

	_history.append({"t": _clock, "xform": hw.global_transform})
	while _clock - _history[0].t > LET_GO_REWIND:
		_history.pop_front()


func _update(c: Contact, hand: XRHand, point: Vector3, x_min: float, x_max: float, dt: float) -> Vector2:
	if not hand.tracked:
		c.active = false
		c.held = 0.0 if c.learned else c.held
		return Vector2.ZERO
	var p := hw.to_local(point)
	return c.update(p, p.x > x_min and p.x < x_max, dt)


## Tilt the neck so it moves by `a` at `xa` and by `b` at `xb` (both across the neck), keeping
## it the same length and keeping the point at xb from sliding lengthwise.
func _shift_neck(xa: float, a: Vector2, xb: float, b: Vector2) -> void:
	var pa := hw.to_global(Vector3(xa, a.x, a.y))
	var pb := hw.to_global(Vector3(xb, b.x, b.y))
	var along := (pb - pa).normalized()
	hw.global_transform = Transform3D(HighwayPlacer.neck_basis(along), pb - along * xb)


func _ease(error: Vector2, dead_zone: float, time_constant: float, dt: float) -> Vector2:
	var excess := maxf(0.0, error.length() - dead_zone)
	return error.normalized() * excess * (1.0 - exp(-dt / time_constant))


## The web between thumb and index cradles the neck whatever the fingers are doing, and it's
## on the player's side, so the headset can see it. Fingertips are hidden behind the neck.
func _grip_point(hand: XRHand) -> Vector3:
	return hand.to_global((hand.joints[XRHandTracker.HAND_JOINT_THUMB_PHALANX_DISTAL]
		+ hand.joints[XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL]) * 0.5)


func _palm_point(hand: XRHand) -> Vector3:
	return hand.to_global(hand.joints[XRHandTracker.HAND_JOINT_PALM])
