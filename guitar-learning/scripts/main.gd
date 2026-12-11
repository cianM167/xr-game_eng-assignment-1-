extends Node3D
## Picks XR or flat-screen mode at startup.
## Godot itself starts OpenXR before the scene loads (Project Settings > XR > OpenXR > Enabled);
## here we only check whether that worked. Force flat mode with:  godot --xr-mode off

# On a monitor real size means nothing, so stretch the board to fill the window.
const FLAT_SCALE_LENGTH := 1.6
const FLAT_SPEED := 1.5                 # m/s; slower = notes closer together but bigger and readable sooner

@onready var hw: Highway = $Highway
@onready var session: Session = $Session
@onready var placer: HighwayPlacer = $Placer
@onready var menu: RoomMenu = $Menu
@onready var camera: XRCamera3D = $XROrigin3D/XRCamera3D
@onready var hands: Array[XRHand] = [$XROrigin3D/LeftHand, $XROrigin3D/RightHand]

var _needs_placing := false


func _ready() -> void:
	hw.layout_changed.connect(_place_readout)
	_place_readout()
	session.open()
	var xr := XRServer.find_interface("OpenXR")
	if xr and xr.is_initialized():
		# The headset paces frames. Monitor vsync on top would drag 90 Hz down to 60.
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		get_viewport().use_xr = true
		var passthrough := _enable_passthrough(xr)
		print("XR: OpenXR running, passthrough %s" % ("on" if passthrough else "not offered by runtime"))
		use_xr_layout(passthrough)
		if not passthrough:
			# Some runtimes only offer it once the session is up: try once more then.
			xr.session_begun.connect(_retry_passthrough.bind(xr), CONNECT_ONE_SHOT)
		# "visible" without "focussed" = the headset's own menu is up, or it was taken off.
		xr.session_visible.connect(hw.pause)
		xr.session_stopping.connect(hw.pause)
	else:
		print("XR: no OpenXR runtime or headset, using flat-screen mode")
		_use_flat_layout()


func _retry_passthrough(xr: XRInterface) -> void:
	if _enable_passthrough(xr):
		print("XR: passthrough on")
		for h in hands:
			h.tips_only = true


func _process(_dt: float) -> void:
	# The head pose arrives a few frames after startup; place the highway once it has.
	if _needs_placing:
		var head := XRServer.get_tracker(&"head") as XRPositionalTracker
		var pose := head.get_pose(&"default") if head else null
		if pose and pose.has_tracking_data:
			_needs_placing = false
			placer.restore(camera.global_transform)
			menu.place(camera.global_transform)
			hw.visible = true
			menu.visible = true


## Separate from _ready so tests can switch to the XR layout without a headset.
func use_xr_layout(passthrough: bool) -> void:
	camera.current = true
	$HUD.visible = false                # 2D canvas isn't shown in the headset; Readout replaces it
	_set_xr_nodes(true)
	for h in hands:
		h.tips_only = passthrough
	hw.visible = false
	menu.visible = false
	_needs_placing = true
	# The song waits for the Play button, so there's time to pick up the guitar.


func _use_flat_layout() -> void:
	hw.speed = FLAT_SPEED
	hw.set_layout(FLAT_SCALE_LENGTH, 0.06, Settings.read("flat_low_string_on_top", hw.low_string_on_top))
	$Camera3D.current = true
	_set_xr_nodes(false)
	$HUD.show_menu()


## Keep the floating text centred above the panels whatever size the board is.
func _place_readout() -> void:
	var top := (hw.string_count - 1) * hw.string_spacing
	$Menu/Readout.position = Vector3(hw.width() * 0.5, top + 0.25, -0.5)


func _set_xr_nodes(on: bool) -> void:
	for n: Node3D in [$XROrigin3D, $Menu]:
		n.visible = on
		n.process_mode = PROCESS_MODE_INHERIT if on else PROCESS_MODE_DISABLED


## Passthrough = the runtime blends our image over the cameras using our alpha channel,
## so the background has to be rendered fully transparent.
func _enable_passthrough(xr: XRInterface) -> bool:
	if not XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND in xr.get_supported_environment_blend_modes():
		return false
	xr.environment_blend_mode = XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND
	get_viewport().transparent_bg = true
	var env: Environment = $WorldEnvironment.environment
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)
	return true
