class_name HighwayPlacer
extends Node
## Positions the highway in the room. While `moving` is on: pinch with one hand to drag,
## pinch with both to drag + turn + resize. The result is saved and restored next launch.
##
## match_neck() instead lines the highway up with the real guitar (see NeckMatcher).
##
## `moving` is an explicit mode because holding a guitar pick looks exactly like a pinch.

signal placed                           # highway was put somewhere new (not by NeckFollower)

@export var hw: Highway
@export var left: XRHand
@export var right: XRHand

const MIN_SCALE := 0.5
const MAX_SCALE := 3.0
const MAX_RESTORE_DISTANCE := 1.5       # saved spot further than this from the head: ignore it

# Free-standing: rows spaced for reading. On the neck: compact, so it doesn't block your view.
const FREE_SPACING := 0.05
const NECK_SPACING := 0.025
const NECK_CLEARANCE := 0.04            # float this far above the neck, so your hand stays visible

var moving := false
var matched := false                    # highway is at true size on a real neck: don't resize it
var save_path := "user://placement.cfg"

var _grabbing: Array[XRHand] = []       # hands pinching as of the last baseline
var _start_points: Array[Vector3] = []  # where those pinches started
var _start_xform := Transform3D.IDENTITY


func _process(_dt: float) -> void:
	var pinching: Array[XRHand] = []
	if moving:
		for h: XRHand in [left, right]:
			if h.pinching:
				pinching.append(h)

	if pinching != _grabbing:
		# A hand joined or let go: re-baseline so the highway doesn't jump.
		if pinching.is_empty():
			save()
			placed.emit()
		_grabbing = pinching
		_start_points.assign(pinching.map(func(h): return h.pinch_point()))
		_start_xform = hw.global_transform
	elif pinching.size() == 1:
		hw.global_transform = _start_xform.translated(pinching[0].pinch_point() - _start_points[0])
	elif pinching.size() == 2:
		hw.global_transform = two_hand_transform(_start_xform, _start_points[0], _start_points[1],
			pinching[0].pinch_point(), pinching[1].pinch_point(), matched)


## Move `start` so that points a0,b0 follow a1,b1: translate, turn about vertical, scale.
## Turning is yaw-only so the highway always stays level.
static func two_hand_transform(start: Transform3D, a0: Vector3, b0: Vector3,
		a1: Vector3, b1: Vector3, keep_size := false) -> Transform3D:
	var d0 := b0 - a0
	var d1 := b1 - a1
	var start_scale := start.basis.get_scale().x
	var ratio := d1.length() / maxf(d0.length(), 0.01)
	ratio = clampf(start_scale * ratio, MIN_SCALE, MAX_SCALE) / start_scale
	if keep_size:
		ratio = 1.0
	var yaw := Vector2(d1.x, -d1.z).angle() - Vector2(d0.x, -d0.z).angle()
	var turn_and_scale := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * ratio))
	return turn_and_scale.translated((a1 + b1) * 0.5) * start.translated(-(a0 + b0) * 0.5)


## Level, centred, at arm's length in front of the head and below eye height.
static func in_front_of(head: Transform3D, width: float) -> Transform3D:
	var forward := -head.basis.z
	if absf(forward.y) > 0.9:           # looking straight down/up: use the top of the head instead
		forward = head.basis.y * -signf(forward.y)
	forward.y = 0.0
	var facing := Basis.looking_at(forward.normalized())    # -Z (the future) points away from the player
	var centre := head.origin + forward.normalized() * 0.55 + Vector3.DOWN * 0.35
	return Transform3D(facing, centre - facing.x * width * 0.5)


## Highway pose for a neck running nut -> 12th fret: frets line up with the real ones, the
## neck's tilt is kept, and notes come from the side facing away from the player.
static func on_neck(nut: Vector3, twelfth: Vector3) -> Transform3D:
	var b := neck_basis((twelfth - nut).normalized())
	return Transform3D(b, nut + b.y * NECK_CLEARANCE)


## Orientation for a neck pointing along `x` (nut -> body), rolled so the strings face level.
static func neck_basis(x: Vector3) -> Basis:
	var z := x.cross(Vector3.UP).normalized()
	return Basis(x, z.cross(x), z)


## Returns "" on success, otherwise what to tell the player.
func match_neck(nut: Vector3, twelfth: Vector3, head: Transform3D) -> String:
	var along := twelfth - nut
	if absf(along.normalized().y) > 0.85:
		return "Neck is too upright. Hold it closer to level and try again."
	if along.dot(head.basis.x) <= 0.0:
		return "Nut should be on your left: touch the nut first, then the 12th fret."
	matched = true
	hw.set_layout(along.length() * 2.0, NECK_SPACING, true)     # held guitar: low E is the top string
	hw.global_transform = on_neck(nut, twelfth)
	save()
	placed.emit()
	return ""


## Back to free-standing. Keeps the measured neck length.
func reset(head: Transform3D) -> void:
	matched = false
	hw.set_layout(hw.scale_length, FREE_SPACING, hw.low_string_on_top)
	hw.global_transform = in_front_of(head, hw.width())
	save()
	placed.emit()


## Use the saved spot if it's within reach, otherwise put the highway in front of the player.
func restore(head: Transform3D) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(save_path) == OK:
		matched = cfg.get_value("placement", "matched", false)
		hw.set_layout(cfg.get_value("placement", "scale_length", hw.scale_length),
			NECK_SPACING if matched else FREE_SPACING,
			cfg.get_value("placement", "low_string_on_top", hw.low_string_on_top))
		var saved = cfg.get_value("placement", "transform", null)
		if saved is Transform3D and saved.origin.distance_to(head.origin) < MAX_RESTORE_DISTANCE:
			hw.global_transform = saved
			placed.emit()
			return
	reset(head)


func save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("placement", "transform", hw.global_transform)
	cfg.set_value("placement", "matched", matched)
	cfg.set_value("placement", "scale_length", hw.scale_length)
	cfg.set_value("placement", "low_string_on_top", hw.low_string_on_top)
	var err := cfg.save(save_path)
	if err != OK:
		push_warning("Couldn't save highway placement: %s" % error_string(err))
