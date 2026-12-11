class_name PokeButton
extends MeshInstance3D
## A button you push with an index fingertip. Faces +Z. Plain geometry, no physics:
## it fires when the tip goes from in front of the face to behind it, inside the outline.

signal pressed

const HEIGHT := 0.034
const ARM_DISTANCE := 0.015             # tip must come back out this far before it can press again
const HOVER_DISTANCE := 0.05
const IDLE := Color(0.13, 0.14, 0.2)
const HOVER := Color(0.25, 0.3, 0.5)
const DOWN := Color(0.2, 0.6, 0.35)

var size := Vector2(0.125, HEIGHT)      # set before adding to the scene
var hands: Array[XRHand] = []
var last_hand: XRHand                   # who pressed it last
var enabled := true
var text := "":
	set(value):
		if value != text:
			text = value
			_label.text = value

var _label := Label3D.new()
var _material := Highway.unshaded_material()
var _armed := {}                        # XRHand -> true once its tip has been in front


func _ready() -> void:
	var box := BoxMesh.new()
	box.size = Vector3(size.x, size.y, 0.004)
	box.material = _material
	mesh = box
	_label.pixel_size = 0.0005
	_label.font_size = 24
	_label.position.z = 0.003
	add_child(_label)


func _process(_dt: float) -> void:
	var color := IDLE
	for h in hands:
		if not enabled:
			_armed.clear()
			break
		# A pinching hand is grabbing the highway (or holding a pick), not poking.
		if not h.tracked or h.pinching:
			_armed.erase(h)
			continue
		var p := to_local(h.poke_point())
		if absf(p.x) > size.x * 0.5 or absf(p.y) > size.y * 0.5:
			_armed.erase(h)
			continue
		if p.z > ARM_DISTANCE:
			_armed[h] = true
		elif p.z <= 0.0 and _armed.has(h):
			_armed.erase(h)
			last_hand = h
			pressed.emit()
		if absf(p.z) < HOVER_DISTANCE:
			color = HOVER if p.z > 0.0 else DOWN
	_material.albedo_color = color
