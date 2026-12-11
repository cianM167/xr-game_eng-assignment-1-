class_name NeckMatcher
extends Node
## Measures the real guitar neck: hold an index fingertip on the nut, then on the 12th fret.
## The 12th fret is exactly halfway along the string, so two points give position, angle
## AND scale length, whatever guitar it is.

signal measured(nut: Vector3, twelfth: Vector3)

enum Step { IDLE, NUT, TWELFTH }

const HOLD_TIME := 1.0                  # seconds the fingertip has to rest
const HOLD_RADIUS := 0.01               # ...without moving further than this
const LEAVE_BUTTON := 0.15              # ignore the finger until it's this far from the button it just poked
const MIN_HALF_SCALE := 0.26            # nut -> 12th fret: short-scale guitar (~0.29) ...
const MAX_HALF_SCALE := 0.45            # ... to long-scale bass (~0.43)

var step := Step.IDLE
var error := ""                         # why the last attempt failed, shown in the readout

var _hand: XRHand
var _start := Vector3.ZERO
var _nut := Vector3.ZERO
var _anchor := Vector3.INF
var _held := 0.0
var _sum := Vector3.ZERO
var _samples := 0


## `hand` is the one that poked the button; the other is probably holding the neck.
func begin(hand: XRHand) -> void:
	_hand = hand
	_start = hand.poke_point()
	error = ""
	_next(Step.NUT)


func cancel() -> void:
	_next(Step.IDLE)


func prompt() -> String:
	if step == Step.IDLE:
		return error
	var where := "NUT" if step == Step.NUT else "12th FRET"
	var bar := "#".repeat(int(_held / HOLD_TIME * 10.0))
	return "Hold your index fingertip on the %s\n%s" % [where, bar.rpad(10, "-")]


func _process(dt: float) -> void:
	if step == Step.IDLE:
		return
	if not _hand.tracked or not _in_range(_hand.poke_point()):
		_restart_hold(Vector3.INF)
		return
	var p := _hand.poke_point()
	if p.distance_to(_anchor) > HOLD_RADIUS:
		_restart_hold(p)
		return
	_held += dt
	_sum += p                           # average over the hold to smooth out tracking jitter
	_samples += 1
	if _held < HOLD_TIME:
		return

	var point := _sum / _samples
	if step == Step.NUT:
		_nut = point
		_next(Step.TWELFTH)
	else:
		_next(Step.IDLE)
		measured.emit(_nut, point)


func _in_range(p: Vector3) -> bool:
	if step == Step.NUT:
		return p.distance_to(_start) > LEAVE_BUTTON
	var d := p.distance_to(_nut)
	return d > MIN_HALF_SCALE and d < MAX_HALF_SCALE


func _next(s: Step) -> void:
	step = s
	_restart_hold(Vector3.INF)


func _restart_hold(anchor: Vector3) -> void:
	_anchor = anchor
	_held = 0.0
	_sum = Vector3.ZERO
	_samples = 0
