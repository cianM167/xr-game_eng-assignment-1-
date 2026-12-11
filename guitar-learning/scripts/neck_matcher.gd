class_name NeckMatcher
extends Node
## Measures the real guitar neck: hold an index fingertip on the nut, then on the 12th fret.
## The 12th fret is exactly halfway along the string, so two points give position, angle
## AND scale length, whatever guitar it is.
##
## Tracking a finger that touches an object is shaky and drops out, so a hold isn't "never
## moved". It looks back over the last WINDOW seconds and asks for HOLD_TIME's worth of samples
## close to their median: wobble, outliers and short dropouts only slow it down.

signal measured(nut: Vector3, twelfth: Vector3)

enum Step { IDLE, NUT, TWELFTH }

const WINDOW := 1.8                     # seconds looked back over
const HOLD_TIME := 1.0                  # seconds of steady samples needed within that
const HOLD_RADIUS := 0.015              # "steady" = this close to the median
const LEAVE_BUTTON := 0.12              # the finger must get this far from the button it poked, once
const TOO_SHORT := 0.045                # m the measured nut -> 12th fret may be under what the guitar has ...
const TOO_LONG := 0.03                  # ... or over it. Further off, one of the two points is wrong.
const LOG_EVERY := 2.0                  # s


## One hand's recent fingertip positions.
class Track:
	var times := PackedFloat64Array()
	var steps := PackedFloat64Array()   # frame time each sample stands for
	var points := PackedVector3Array()
	var median := Vector3.ZERO
	var point := Vector3.ZERO           # mean of the steady samples
	var steady := 0.0                   # seconds of them

	func clear() -> void:
		times.clear()
		steps.clear()
		points.clear()
		steady = 0.0

	func update(now: float) -> void:
		while not times.is_empty() and now - times[0] > WINDOW:
			times.remove_at(0)
			steps.remove_at(0)
			points.remove_at(0)
		steady = 0.0
		if points.is_empty():
			return
		for axis in 3:
			var values := PackedFloat32Array()
			for p in points:
				values.append(p[axis])
			values.sort()
			@warning_ignore("integer_division")
			median[axis] = values[values.size() / 2]
		var sum := Vector3.ZERO
		for i in points.size():
			if points[i].distance_to(median) < HOLD_RADIUS:
				sum += points[i] * steps[i]
				steady += steps[i]
		if steady > 0.0:
			point = sum / steady


@export var left: XRHand
@export var right: XRHand

var half_scale := 0.324                 # nut -> 12th fret of this guitar, set by HighwayPlacer
var step := Step.IDLE
var error := ""                         # why the last attempt failed, shown in the readout
var hint := ""                          # what's stopping the hold right now
var progress := 0.0                     # 0..1
var nut := Vector3.ZERO                 # valid from Step.TWELFTH on
var pointer: XRHand                     # the hand doing the pointing, as far as we can tell

var _poked_with: XRHand
var _start := Vector3.ZERO
var _left_button := false
var _tracks := {}                       # XRHand -> Track
var _clock := 0.0
var _next_log := 0.0
var _frames := 0
var _frames_seen := 0


## `hand` is the one that poked the button. The other one may point too, but is probably
## holding the neck, so it only counts with the index finger clearly stretched out.
func begin(hand: XRHand) -> void:
	_poked_with = hand
	_start = hand.poke_point()
	_left_button = false
	error = ""
	_next(Step.NUT)


func cancel() -> void:
	_next(Step.IDLE)


func prompt() -> String:
	if step == Step.IDLE:
		return error
	var where := "NUT" if step == Step.NUT else "12th FRET"
	var bar := "#".repeat(int(progress * 10.0))
	return "Hold your index fingertip on the %s\n%s" % [where, hint if hint else bar.rpad(10, "-")]


func _process(dt: float) -> void:
	if step == Step.IDLE:
		return
	_clock += dt
	_frames += 1
	if _poked_with.tracked:
		_frames_seen += 1
		if _poked_with.poke_point().distance_to(_start) > LEAVE_BUTTON:
			_left_button = true

	progress = 0.0
	hint = ""
	pointer = _poked_with
	var best: Track = null
	for hand: XRHand in [_poked_with, right if _poked_with == left else left]:
		var track: Track = _tracks[hand]
		if _usable(hand):
			track.times.append(_clock)
			track.steps.append(minf(dt, 0.05))      # a long hitch isn't evidence of a steady hand
			track.points.append(hand.poke_point())
		track.update(_clock)
		if track.steady / HOLD_TIME > progress:
			progress = minf(track.steady / HOLD_TIME, 1.0)
			best = track
			pointer = hand
	if best == null:
		hint = _why_not()
	_log_attempt()
	if progress < 1.0:
		return

	print("NeckMatcher: %s at %.3v, %d samples" % [Step.keys()[step], best.point, best.points.size()])
	if step == Step.NUT:
		nut = best.point
		_next(Step.TWELFTH)
	else:
		var twelfth := best.point
		print("NeckMatcher: nut to 12th fret %.1f cm" % (nut.distance_to(twelfth) * 100.0))
		_next(Step.IDLE)
		measured.emit(nut, twelfth)


func _usable(hand: XRHand) -> bool:
	if not hand.tracked:
		return false
	if hand == _poked_with:
		if not _left_button:
			return false
	elif not hand.pointing():
		return false
	if step == Step.NUT:
		return true
	var d := hand.poke_point().distance_to(nut)
	return d > half_scale - TOO_SHORT and d < half_scale + TOO_LONG


func _why_not() -> String:
	if not _poked_with.tracked:
		return "Can't see your hand. Look at it"
	if step == Step.TWELFTH:
		var d := _poked_with.poke_point().distance_to(nut)
		var problem := ""
		if d <= half_scale - TOO_SHORT:
			problem = "go further"
		elif d >= half_scale + TOO_LONG:
			problem = "too far"
		if problem:
			return "%.0f cm from the nut, should be %.0f: %s\nGreen dot not on the nut? Poke Cancel" % [
				d * 100.0, half_scale * 100.0, problem]
	return ""


## Goes to `adb logcat -s godot`: the only way to see what tracking was like on a real guitar.
func _log_attempt() -> void:
	if _clock < _next_log:
		return
	_next_log = _clock + LOG_EVERY
	var track: Track = _tracks[_poked_with]
	var worst := 0.0
	for p in track.points:
		worst = maxf(worst, p.distance_to(track.median))
	print("NeckMatcher: %s, hand seen %d%%, steady %.2f s, spread %.1f cm %s" % [Step.keys()[step],
		100.0 * _frames_seen / maxi(_frames, 1), track.steady, worst * 100.0, hint])
	_frames = 0
	_frames_seen = 0


func _next(s: Step) -> void:
	step = s
	progress = 0.0
	hint = ""
	_next_log = _clock + LOG_EVERY
	_frames = 0
	_frames_seen = 0
	for hand in [left, right]:
		_tracks[hand] = Track.new()
