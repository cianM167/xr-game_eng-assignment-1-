extends Node3D
## Poke buttons left of the strike line: practice controls, and setup next to them.
## While a song plays only Pause is there, so a stray finger can't change anything.

@export var session: Session
@export var placer: HighwayPlacer
@export var matcher: NeckMatcher
@export var follower: NeckFollower
@export var menu: RoomMenu
@export var camera: XRCamera3D
@export var left: XRHand
@export var right: XRHand

const ROW := 0.042
const COLUMN := 0.135

var play: PokeButton
var match_neck: PokeButton
var move: PokeButton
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
	_add(1, 1, _toggle_follow, func(): return "Follow guitar: " + _on(follower.enabled))
	move = _add(1, 2, func(): placer.moving = not placer.moving, func(): return "Move: ON (pinch)" if placer.moving else "Move: off")
	_add(1, 3, _reset_position, func(): return "Reset position")
	_add(1, 4, _flip_strings, func(): return "Low string: " + ("top" if hw.low_string_on_top else "bottom"))
	autoplay = _add(1, 5, func(): judge.autoplay = not judge.autoplay, func(): return "Autoplay: " + _on(judge.autoplay))
	_add(1, 6, judge.auto_latency, func(): return "Latency from playing")
	_add(1, 7, func(): judge.set_latency(judge.input_latency - 0.005), func(): return "Latency -")
	_add(1, 8, func(): judge.set_latency(judge.input_latency + 0.005), func(): return "Latency +")
	_add(1, 9, judge.next_device, func(): return "Next input device")
	matcher.measured.connect(_on_measured)


func _process(_dt: float) -> void:
	for b: PokeButton in _captions:
		# While matching, the finger may pass through the panel on its way to the neck.
		b.enabled = b == match_neck if _matching() else (b == play or not session.is_playing())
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


func _reset_position() -> void:
	placer.reset(camera.global_transform)
	menu.place(camera.global_transform)


func _toggle_follow() -> void:
	follower.enabled = not follower.enabled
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
