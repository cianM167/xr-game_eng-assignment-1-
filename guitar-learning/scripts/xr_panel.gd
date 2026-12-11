extends Node3D
## Poke buttons left of the strike line: practice controls, and setup next to them.
## While a song plays only Pause is there, so a stray finger can't change anything.

@export var session: Session
@export var placer: HighwayPlacer
@export var matcher: NeckMatcher
@export var follower: NeckFollower
@export var controller: GuitarController
@export var menu: RoomMenu
@export var camera: XRCamera3D
@export var left: XRHand
@export var right: XRHand

const ROW := 0.042
const COLUMN := 0.135

var play: PokeButton
var match_neck: PokeButton
var move: PokeButton
var fixed: PokeButton
var size: PokeButton
var reset: PokeButton
var autoplay: PokeButton

var _captions := {}                     # PokeButton -> Callable returning its text

@onready var hw: Highway = session.hw
@onready var judge: NoteJudge = session.judge


func _ready() -> void:
	play = _add(0, 0, hw.toggle_pause, func(): return "Pause" if session.is_playing() else ("Resume" if hw.paused else "Play"))
	_add(0, 1, hw.start, func(): return "Restart")
	_add(0, 2, func(): hw.set_tempo(hw.tempo - 0.1), func(): return "Slower")
	_add(0, 3, func(): hw.set_tempo(hw.tempo + 0.1), func(): return "Faster (%.0f%%)" % (hw.tempo * 100.0))
	_add(0, 4, func(): hw.change_section(-1), func(): return "Previous part")
	_add(0, 5, func(): hw.change_section(1), func(): return "Next part")
	_add(0, 6, func(): hw.loop = not hw.loop, func(): return "Loop: " + _on(hw.loop))
	_add(0, 7, func(): session.tuner = not session.tuner, func(): return "Tuner: " + _on(session.tuner))

	_add(0, 8, func(): hw.set_metronome(not hw.metronome), func(): return "Metronome: " + _on(hw.metronome))
	_add(0, 9, session.next_level, func(): return "Level: " + Chart.LEVELS[session.level])

	match_neck = _add(1, 0, _toggle_match, func(): return "Cancel" if _matching() else "Match neck")
	fixed = _add(1, 1, _toggle_fixed, _fixed_caption)
	_add(1, 2, _toggle_follow, func(): return "Follow guitar: " + _on(follower.enabled))
	move = _add(1, 3, func(): placer.moving = not placer.moving, func(): return "Move: ON (pinch)" if placer.moving else "Move: off")
	reset = _add(1, 4, _reset_position, func(): return "Reset position")
	_add(1, 5, placer.next_neck_length, func(): return "Neck: %s in" % str(placer.neck_length()))
	_add(1, 6, _flip_strings, func(): return "Low string: " + ("top" if hw.low_string_on_top else "bottom"))
	autoplay = _add(1, 7, func(): judge.autoplay = not judge.autoplay, func(): return "Autoplay: " + _on(judge.autoplay))
	_add(2, 5, session.calibrator.start, func(): return "Listening..." if session.calibrator.running else "Calibrate timing")
	_add(2, 0, judge.auto_latency, func(): return "Latency from playing")
	_add(2, 1, func(): judge.set_latency(judge.input_latency - 0.005), func(): return "Latency -")
	_add(2, 2, func(): judge.set_latency(judge.input_latency + 0.005), func(): return "Latency +")
	_add(2, 3, judge.next_device, func(): return "Next input device")
	size = _add(1, 8, placer.next_size, func(): return "Size: " + placer.size_name())
	_add(2, 4, session.refresh, func(): return "Refresh songs")
	matcher.measured.connect(_on_measured)


func _process(_dt: float) -> void:
	menu.get_node("Readout").visible = not placer.moving    # the placing instructions go there
	for b: PokeButton in _captions:
		# While matching, the finger may pass through the panel on its way to the neck.
		if _matching():
			b.enabled = b == match_neck
		elif placer.moving:             # only what helps, so the board isn't hidden behind buttons
			b.enabled = b in [move, reset] if placer.matched else b in [fixed, size, reset]
		else:
			b.enabled = b == play or (not session.is_playing() and b != (size if placer.matched else move))
		b.visible = b.enabled
		if b.visible:
			b.text = _captions[b].call()


func _on(value: bool) -> String:
	return "ON" if value else "off"


func _matching() -> bool:
	return matcher.step != NeckMatcher.Step.IDLE


func _toggle_match() -> void:
	if _matching():
		matcher.cancel()
		return
	placer.moving = false
	matcher.begin(match_neck.last_hand)


func _on_measured(nut: Vector3, twelfth: Vector3) -> void:
	matcher.error = placer.match_neck(nut, twelfth, camera.global_transform)
	if matcher.error == "":
		controller.on_matched(matcher.pointer)


func _reset_position() -> void:
	placer.reset(camera.global_transform)
	menu.place(camera.global_transform)


## On the guitar -> choose a spot -> done, leave it there (and again to move it).
func _toggle_fixed() -> void:
	if placer.matched:
		placer.place_fixed(camera.global_transform)
	else:
		placer.moving = not placer.moving


func _fixed_caption() -> String:
	if placer.matched:
		return "Fixed place"
	return "Done placing" if placer.moving else "Move highway"


func _toggle_follow() -> void:
	follower.enabled = not follower.enabled
	controller.enabled = follower.enabled
	follower.relearn()


func _flip_strings() -> void:
	hw.set_layout(hw.scale_length, hw.string_spacing, not hw.low_string_on_top)
	placer.save()


func _add(column: int, row: int, on_press: Callable, caption: Callable) -> PokeButton:
	var b := PokeButton.new()
	b.hands = [left, right]
	b.position = Vector3(-column * COLUMN, -row * ROW, 0)
	b.pressed.connect(on_press)
	_captions[b] = caption
	add_child(b)
	return b
