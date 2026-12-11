extends Node3D
## Song list right of the strike line. Poke a song to load it. Hidden while playing.

@export var session: Session
@export var matcher: NeckMatcher
@export var left: XRHand
@export var right: XRHand

const ROWS := 7
const ROW := 0.042
const WIDTH := 0.3

var buttons: Array[PokeButton] = []
var _page := 0
var _previous: PokeButton
var _next: PokeButton


func _ready() -> void:
	for i in ROWS:
		buttons.append(_add(Vector3(0, -i * ROW, 0), WIDTH, func(): _pick(i)))
	_previous = _add(Vector3(-0.08, -ROWS * ROW, 0), 0.14, func(): _turn(-1))
	_next = _add(Vector3(0.08, -ROWS * ROW, 0), 0.14, func(): _turn(1))
	_previous.text = "Previous page"
	_next.text = "Next page"
	session.hw.layout_changed.connect(_place)
	_place()


## Keep clear of the board whatever length the neck is.
func _place() -> void:
	position.x = session.hw.width() + WIDTH * 0.5 + 0.03


func _process(_dt: float) -> void:
	var on := not session.is_playing() and matcher.step == NeckMatcher.Step.IDLE
	for i in ROWS:
		var entry := _page * ROWS + i
		var b := buttons[i]
		b.enabled = on and entry < session.entries.size()
		b.visible = b.enabled
		if b.visible:
			b.text = ("> " if entry == session.current else "") + session.entries[entry].name.left(44)
	for b: PokeButton in [_previous, _next]:
		b.enabled = on and session.entries.size() > ROWS
		b.visible = b.enabled


func _pick(row: int) -> void:
	session.load_song(_page * ROWS + row)


func _turn(step: int) -> void:
	_page = wrapi(_page + step, 0, ceili(session.entries.size() / float(ROWS)))


func _add(at: Vector3, width: float, on_press: Callable) -> PokeButton:
	var b := PokeButton.new()
	b.size = Vector2(width, PokeButton.HEIGHT)
	b.hands = [left, right]
	b.position = at
	b.pressed.connect(on_press)
	add_child(b)
	return b
