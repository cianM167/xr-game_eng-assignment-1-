class_name FingerCoach
extends Node
## EXPERIMENTAL: which finger did you fret that note with, and is it the usual one?
##
## Needs a matched neck, because that turns "fingertip position" into "fret". Headset cameras often
## can't see fingertips behind the neck, and then the runtime makes them up. So this only counts
## fingers that are really being tracked, only single notes, and only speaks up about a habit.

@export var hw: Highway
@export var judge: NoteJudge
@export var placer: HighwayPlacer
@export var fretting: XRHand

const TIPS := [XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP,
	XRHandTracker.HAND_JOINT_RING_FINGER_TIP, XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP]
const NAMES := ["index", "middle", "ring", "little"]
const NEAR_NECK := 0.1                  # m from the neck line; further away the hand isn't fretting
const SLACK := 0.008                    # m a fingertip may be outside the fret and still count
const MIN_LEAD := 0.006                 # m the best finger must beat the next by, else it's a toss-up
const HABIT := 3                        # times before it's worth mentioning

var seen := 0                           # notes where the finger was clear
var _wrong := {}                        # [used, usual] -> count


func _ready() -> void:
	judge.judged.connect(_on_judged)
	hw.restarted.connect(_reset)


func _reset() -> void:
	seen = 0
	_wrong.clear()


func _on_judged(i: int, hit: bool) -> void:
	var n := hw.notes[i]
	if not hit or judge.autoplay or not placer.matched or n.fret <= 0 or n.hand <= 0 or n.chord != "":
		return
	var used := finger_on(n.fret)
	if used < 0:
		return
	seen += 1
	var usual := clampi(n.fret - n.hand, 0, 3)      # one finger per fret from the hand position
	if used != usual:
		var key := [used, usual]
		_wrong[key] = _wrong.get(key, 0) + 1


## Finger on this fret (0 = index ... 3 = little), or -1 if that can't be told.
func finger_on(fret: int) -> int:
	var tracker := XRServer.get_tracker(fretting.tracker_name) as XRHandTracker
	if not fretting.tracked or tracker == null:
		return -1
	var best := -1
	var distance := INF
	var second := INF
	for f in TIPS.size():
		if tracker.get_hand_joint_flags(TIPS[f]) & XRHandTracker.HAND_JOINT_FLAG_POSITION_TRACKED == 0:
			continue
		var p := hw.to_local(fretting.to_global(fretting.joints[TIPS[f]]))
		if Vector2(p.y + HighwayPlacer.NECK_CLEARANCE, p.z).length() > NEAR_NECK:
			continue
		var d := absf(p.x - hw.fret_centre_x(fret))
		if d < distance:
			second = distance
			distance = d
			best = f
		else:
			second = minf(second, d)
	if distance > hw.fret_width(fret) * 0.5 + SLACK or second - distance < MIN_LEAD:
		return -1
	return best


## A line for the end-of-song review, "" if there's nothing worth saying.
func review() -> String:
	var worst: Array = []
	for key: Array in _wrong:
		if _wrong[key] >= HABIT and (worst.is_empty() or _wrong[key] > _wrong[worst]):
			worst = key
	if worst.is_empty():
		return ""
	return "fingering (experimental): %s finger %dx where the %s is usual (saw %d notes)" % [
		NAMES[worst[0]], _wrong[worst], NAMES[worst[1]], seen]
