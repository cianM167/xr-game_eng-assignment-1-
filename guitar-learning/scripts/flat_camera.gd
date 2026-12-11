extends Camera3D
## Monitor camera: slides along the neck and zooms so the notes coming up fill the screen.
## Only for flat mode. In a headset your head is the camera and moving it would make you sick.

@export var hw: Highway

const AHEAD := 2.5                      # s of upcoming notes to keep in view
const BEHIND := 0.3                     # s a played note still counts, so it doesn't jump away at once
const MIN_FRETS := 5                    # never zoom in further than this
const FILL := 0.7                       # part of the screen width those frets take up
const FOLLOW_TIME := 0.45               # s, roughly how long it takes to catch up
const PITCH := deg_to_rad(33.0)         # how far it looks down

var _centre := 0.0
var _width := 0.0                       # metres of neck in focus
var _first := 0                         # first group that still counts


func _ready() -> void:
	fov = 50.0
	hw.jumped.connect(func(): _first = 0)
	hw.chart_changed.connect(func(): _width = 0.0)      # new song: cut straight to it


func _process(dt: float) -> void:
	if not current:
		return
	var goal := _focus()
	if _width <= 0.0:
		_centre = goal.x
		_width = goal.y
	else:
		var k := 1.0 - exp(-dt / FOLLOW_TIME)
		_centre = lerpf(_centre, goal.x, k)
		_width = lerpf(_width, goal.y, k)

	var screen := get_viewport().get_visible_rect().size
	var half_height := tan(deg_to_rad(fov) * 0.5)
	var strings := (hw.string_count - 1) * hw.string_spacing
	var distance := maxf(_width / (2.0 * FILL * half_height * screen.x / screen.y),
		strings / (2.0 * 0.54 * half_height))           # strings take at most about half the height
	# Aim a little above the strings: the board sits low on the screen, the road ahead above it.
	var target := hw.to_global(Vector3(_centre, strings * 0.5 + distance * half_height * 0.42, 0))
	var back := Vector3(0, sin(PITCH), cos(PITCH)) * distance
	look_at_from_position(target + hw.global_basis * back, target, hw.global_basis.y)


## (centre, width) of the stretch of neck the next few seconds are played on.
func _focus() -> Vector2:
	var now := hw.song_time()
	var groups := hw.chart.groups
	while _first < groups.size() and groups[_first].t < now - BEHIND:
		_first += 1
	var low := hw.fret_count
	var high := 0
	for i in range(_first, groups.size()):
		if groups[i].t > now + AHEAD and high > 0:
			break                       # (if nothing is near, look at whatever comes next)
		for j in groups[i].notes:
			var n := hw.notes[j]
			if n.fret > 0:
				low = mini(low, n.fret)
				high = maxi(high, maxi(n.fret, n.slide))
			elif n.hand > 0:            # open string, drawn across the hand position
				low = mini(low, n.hand)
				high = maxi(high, n.hand + 3)
	if high == 0:
		return Vector2(_centre, _width) if _width > 0.0 else Vector2(hw.fret_x(MIN_FRETS) * 0.5, hw.fret_x(MIN_FRETS))
	while high - low + 1 < MIN_FRETS:   # widen evenly, staying on the neck
		if low > 1:
			low -= 1
		if high - low + 1 < MIN_FRETS and high < hw.fret_count:
			high += 1
	var from := hw.fret_x(low - 1)
	var to := hw.fret_x(high)
	return Vector2((from + to) * 0.5, to - from)
