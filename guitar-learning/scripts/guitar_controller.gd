class_name GuitarController
extends Node
## Locks the highway to a controller strapped to the guitar. Far more accurate than inferring the
## neck from hands: the controller is tracked directly, including roll and sliding.
##
## Nothing to switch on: if a controller is sitting on the guitar when the neck is matched, it's
## used until the next match or restart.

@export var hw: Highway
@export var placer: HighwayPlacer
@export var matcher: NeckMatcher
@export var hands: Array[XRHand]

const NEAR_NECK := 0.3                  # m sideways from the neck line that still counts as "on the guitar"
const BEHIND_NUT := 0.3                 # headstock side
const SMOOTH_TIME := 0.03               # s; hides tracking noise without visible lag

var enabled := true
var mounted: XRHand                     # whose controller is on the guitar, or null

var _offset := Transform3D.IDENTITY     # highway relative to the controller


func _ready() -> void:
	process_priority = -1
	placer.placed.connect(_on_placed)


## `pointed_with` can't be the one on the guitar: it just touched the 12th fret.
func on_matched(pointed_with: XRHand) -> void:
	_release()
	for hand in hands:
		if hand == pointed_with or not hand.controller_tracked:
			continue
		var p := hw.global_transform.affine_inverse() * hand.controller_pose.origin
		if p.x > -BEHIND_NUT and p.x < hw.scale_length * 1.5 and Vector2(p.y, p.z).length() < NEAR_NECK:
			mounted = hand
			hand.on_guitar = true
			_offset = hand.controller_pose.affine_inverse() * hw.global_transform
			print("GuitarController: locked to %s, %.0f cm along the neck" % [hand.name, p.x * 100.0])
			return
	print("GuitarController: none on the guitar, following hands")


## True while the highway belongs to a controller, even if that's out of sight for a moment.
func active() -> bool:
	return enabled and mounted != null and placer.matched


func status() -> String:
	return "locked to controller" if mounted.controller_tracked else "can't see the guitar's controller"


func _release() -> void:
	if mounted:
		mounted.on_guitar = false
	mounted = null


## Moved by hand: keep the lock, from the new position. Put elsewhere: let go.
func _on_placed() -> void:
	if not placer.matched:
		_release()
	elif mounted and mounted.controller_tracked:
		_offset = mounted.controller_pose.affine_inverse() * hw.global_transform


func _process(dt: float) -> void:
	if not active() or placer.moving or matcher.step != NeckMatcher.Step.IDLE or not mounted.controller_tracked:
		return
	var want := mounted.controller_pose * _offset
	hw.global_transform = hw.global_transform.interpolate_with(want, 1.0 - exp(-dt / SMOOTH_TIME)).orthonormalized()
