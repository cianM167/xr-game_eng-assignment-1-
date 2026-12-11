class_name HighwayPlacer
extends Node
## Positions the highway in the room. While `moving` is on: pinch anywhere to carry it, pinch a
## corner to stretch it, pinch with both hands to move + turn + scale (see PlacementHandles).
## The result is saved and restored next launch.
##
## match_neck() instead lines the highway up with the real guitar (see NeckMatcher).
##
## `moving` is an explicit mode because holding a guitar pick looks exactly like a pinch.

signal placed                           # highway was put somewhere new (not by NeckFollower)

@export var hw: Highway
@export var left: XRHand
@export var right: XRHand
@export var matcher: NeckMatcher
@export var camera: XRCamera3D

## Sizes are (scale length, string spacing) in metres. A real guitar is (0.648, 0.0105).
const SIZES := [["small", Vector2(0.65, 0.05)], ["medium", Vector2(0.95, 0.06)],
	["large", Vector2(1.3, 0.075)], ["huge", Vector2(1.8, 0.1)]]
const DEFAULT_SIZE := Vector2(0.95, 0.06)
const MIN_SIZE := Vector2(0.4, 0.025)
const MAX_SIZE := Vector2(3.0, 0.2)
const CORNER_REACH := 0.1               # pinch this close to a corner to grab it
const MAX_RESTORE_DISTANCE := 1.5       # saved spot further than this from the head: ignore it

const NECK_SPACING := 0.025             # on the neck: compact, so it doesn't block your view
const NECK_CLEARANCE := 0.04            # float this far above the neck, so your hand stays visible

## Fingertip tracking is a few cm out, so the neck's length comes from the player, not the measurement.
const NECK_LENGTHS := [24.0, 24.75, 25.5, 30.0, 34.0]   # inches; the last two are basses
const INCH := 0.0254

var moving := false
var matched := false                    # highway is at true size on a real neck: don't resize it
var corner := -1                        # the one being dragged, see corner_at()
var save_path := "user://placement.cfg"

var _grabbing: Array[XRHand] = []       # hands pinching as of the last baseline
var _start_points: Array[Vector3] = []  # where those pinches started
var _start_xform := Transform3D.IDENTITY
var _start_size := Vector2.ZERO


func _ready() -> void:
	matcher.half_scale = neck_length() * INCH * 0.5


## Inches, nut to bridge.
func neck_length() -> float:
	return Settings.read("neck_length", 25.5)


func next_neck_length() -> void:
	Settings.write("neck_length", NECK_LENGTHS[(NECK_LENGTHS.find(neck_length()) + 1) % NECK_LENGTHS.size()])
	matcher.half_scale = neck_length() * INCH * 0.5
	if matched:                         # keep the 12th fret where it is
		var twelfth := hw.to_global(Vector3(hw.scale_length * 0.5, 0, 0))
		hw.set_layout(matcher.half_scale * 2.0, hw.string_spacing, hw.low_string_on_top)
		hw.global_position = twelfth - hw.global_basis.x * matcher.half_scale
		save()
		placed.emit()


func _process(_dt: float) -> void:
	var pinching: Array[XRHand] = []
	if moving:
		for h: XRHand in [left, right]:
			if h.pinching:
				pinching.append(h)

	if pinching != _grabbing:
		# A hand joined or let go: re-baseline so the highway doesn't jump.
		_bake_scale()
		if pinching.is_empty():
			save()
			placed.emit()
		var fresh := _grabbing.is_empty()       # not the hand left over from a two-hand grab
		_grabbing = pinching
		_start_points.assign(pinching.map(func(h): return h.pinch_point()))
		_start_xform = hw.global_transform
		_start_size = Vector2(hw.scale_length, hw.string_spacing)
		corner = corner_near(_start_points[0]) if fresh and pinching.size() == 1 else -1
	elif pinching.size() == 1:
		var p := pinching[0].pinch_point()
		if corner >= 0:
			_stretch(p - _start_points[0])
		else:
			_carry(p)
	elif pinching.size() == 2:
		var lowest := maxf(MIN_SIZE.x / _start_size.x, MIN_SIZE.y / _start_size.y)
		var highest := minf(MAX_SIZE.x / _start_size.x, MAX_SIZE.y / _start_size.y)
		hw.global_transform = two_hand_transform(_start_xform, _start_points[0], _start_points[1],
			pinching[0].pinch_point(), pinching[1].pinch_point(), minf(lowest, 1.0), maxf(highest, 1.0), matched)


# --- Fixed place: size and corners -------------------------------------------------------------

## Corner i of the board in highway space: 0 bottom left, 1 bottom right, 2 top left, 3 top right.
func corner_at(i: int) -> Vector3:
	return Vector3(hw.width() * (i & 1), (hw.string_count - 1) * hw.string_spacing * (i >> 1), 0.0)


## The corner a pinch at `p` would grab, or -1. Not on a real neck: that has a fixed size.
func corner_near(p: Vector3) -> int:
	var best := -1
	var distance := CORNER_REACH
	if matched:
		return best
	for i in 4:
		var d := hw.to_global(corner_at(i)).distance_to(p)
		if d < distance:
			distance = d
			best = i
	return best


## One hand: carry it around. It keeps its angle to you, like something held at arm's length.
func _carry(p: Vector3) -> void:
	var moved := _start_xform.translated(p - _start_points[0])
	if matched:
		hw.global_transform = moved
		return
	var before := _start_points[0] - camera.global_position
	var after := p - camera.global_position
	if Vector2(before.x, before.z).length() > 0.15 and Vector2(after.x, after.z).length() > 0.15:
		var yaw := Vector2(after.x, -after.z).angle() - Vector2(before.x, -before.z).angle()
		moved = Transform3D(Basis(Vector3.UP, yaw), p) * Transform3D(Basis.IDENTITY, -p) * moved
	hw.global_transform = moved


## Drag the grabbed corner; the opposite one stays where it is.
func _stretch(drag: Vector3) -> void:
	var local := _start_xform.basis.inverse() * drag
	var wide := _start_size.x * _width_ratio() + local.x * (1 if corner & 1 else -1)
	var high := _start_size.y * (hw.string_count - 1) + local.y * (1 if corner >> 1 else -1)
	hw.global_transform = _start_xform
	# In steps: every change of size rebuilds the board and its labels.
	resize(snappedf(wide / _width_ratio(), 0.01), snappedf(high / (hw.string_count - 1), 0.001),
		Vector2(0 if corner & 1 else 1, 0 if corner >> 1 else 1), _start_size)


## Change size, keeping one point of the board in place: (0, 0) = bottom left, (1, 1) = top right.
func resize(length: float, spacing: float, keep := Vector2(0.5, 0.5), from := Vector2.ZERO) -> void:
	if from == Vector2.ZERO:
		from = Vector2(hw.scale_length, hw.string_spacing)
	var to := Vector2(length, spacing).clamp(MIN_SIZE, MAX_SIZE)
	if to != Vector2(hw.scale_length, hw.string_spacing):
		hw.set_layout(to.x, to.y, hw.low_string_on_top)
	var shift := (from - to) * Vector2(_width_ratio(), hw.string_count - 1) * keep
	hw.global_position += hw.global_basis.orthonormalized() * Vector3(shift.x, shift.y, 0)


## Name of the preset it's at, or "custom".
func size_name() -> String:
	for preset in SIZES:
		if Vector2(hw.scale_length, hw.string_spacing).is_equal_approx(preset[1]):
			return preset[0]
	return "custom"


## Next preset up from the current size, wrapping round.
func next_size() -> void:
	var next: Vector2 = SIZES[0][1]
	for preset in SIZES:
		if preset[1].x > hw.scale_length + 0.005:
			next = preset[1]
			break
	resize(next.x, next.y)
	save()
	placed.emit()


## Two-hand scaling scales the node, which is smooth. Afterwards turn that into a real size.
func _bake_scale() -> void:
	var by := hw.global_basis.get_scale().x
	if matched or is_equal_approx(by, 1.0):
		return
	hw.global_basis = hw.global_basis.orthonormalized()
	var size := (Vector2(hw.scale_length, hw.string_spacing) * by).clamp(MIN_SIZE, MAX_SIZE)
	hw.set_layout(size.x, size.y, hw.low_string_on_top)


func _width_ratio() -> float:
	return hw.width() / hw.scale_length


## Move `start` so that points a0,b0 follow a1,b1: translate, turn about vertical, scale.
## Turning is yaw-only so the highway always stays level.
static func two_hand_transform(start: Transform3D, a0: Vector3, b0: Vector3,
		a1: Vector3, b1: Vector3, lowest: float, highest: float, keep_size := false) -> Transform3D:
	var d0 := b0 - a0
	var d1 := b1 - a1
	var ratio := 1.0 if keep_size else clampf(d1.length() / maxf(d0.length(), 0.05), lowest, highest)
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
	moving = false
	# Each point is off by a bit: spread that over both by centring the known length between them.
	var half := along.normalized() * matcher.half_scale * 0.5
	var middle := (nut + twelfth) * 0.5
	hw.set_layout(matcher.half_scale * 2.0, NECK_SPACING, true)     # held guitar: low E is the top string
	hw.global_transform = on_neck(middle - half, middle + half)
	save()
	placed.emit()
	return ""


## Free-standing in the room, where the player last put it if that's in reach. Starts in Move mode.
func place_fixed(head: Transform3D) -> void:
	matched = false
	moving = true
	var cfg := ConfigFile.new()
	cfg.load(save_path)
	_use_fixed_size(cfg)
	var spot = cfg.get_value("placement", "fixed", null)
	hw.global_transform = spot if spot is Transform3D and spot.origin.distance_to(head.origin) < MAX_RESTORE_DISTANCE \
		else in_front_of(head, hw.width())
	_bake_scale()                       # saved by an older version
	save()
	placed.emit()


func _use_fixed_size(cfg: ConfigFile) -> void:
	var size: Vector2 = cfg.get_value("placement", "fixed_size", DEFAULT_SIZE)
	hw.set_layout(size.x, size.y, hw.low_string_on_top)


## Back to free-standing, straight in front, in the size it last had there.
func reset(head: Transform3D) -> void:
	matched = false
	var cfg := ConfigFile.new()
	cfg.load(save_path)
	_use_fixed_size(cfg)
	hw.global_transform = in_front_of(head, hw.width())
	save()
	placed.emit()


## Use the saved spot if it's within reach, otherwise put the highway in front of the player.
func restore(head: Transform3D) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(save_path) == OK:
		matched = cfg.get_value("placement", "matched", false)
		hw.low_string_on_top = cfg.get_value("placement", "low_string_on_top", hw.low_string_on_top)
		if matched:
			hw.set_layout(cfg.get_value("placement", "scale_length", hw.scale_length), NECK_SPACING, hw.low_string_on_top)
		else:
			_use_fixed_size(cfg)
		var saved = cfg.get_value("placement", "transform", null)
		if saved is Transform3D and saved.origin.distance_to(head.origin) < MAX_RESTORE_DISTANCE:
			hw.global_transform = saved
			_bake_scale()
			placed.emit()
			return
	reset(head)


func save() -> void:
	var cfg := ConfigFile.new()
	cfg.load(save_path)                 # keep the fixed spot while on the guitar
	if not matched:
		cfg.set_value("placement", "fixed", hw.global_transform)
		cfg.set_value("placement", "fixed_size", Vector2(hw.scale_length, hw.string_spacing))
	cfg.set_value("placement", "transform", hw.global_transform)
	cfg.set_value("placement", "matched", matched)
	cfg.set_value("placement", "scale_length", hw.scale_length)
	cfg.set_value("placement", "low_string_on_top", hw.low_string_on_top)
	var err := cfg.save(save_path)
	if err != OK:
		push_warning("Couldn't save highway placement: %s" % error_string(err))
