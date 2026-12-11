extends SceneTree
## Drives the XR layout with fake hand trackers, no headset needed:
##   godot --headless --xr-mode off --path guitar-learning -s res://tests/xr_hands_test.gd
## With a screenshot path after `--` (needs a display, so drop --headless) it also saves a picture.

const HEAD := Transform3D(Basis.IDENTITY, Vector3(0.0, 1.2, 0.0))

var failures := 0
var l := XRHandTracker.new()
var r := XRHandTracker.new()


func _initialize() -> void:
	Settings.path = "user://test_xr_settings.cfg"
	var main: Node = load("res://scenes/main.tscn").instantiate()
	var placer: HighwayPlacer = main.get_node("Placer")
	placer.save_path = "user://test_placement.cfg"      # don't touch the real one
	DirAccess.remove_absolute(placer.save_path)
	root.add_child(main)
	await process_frame
	var hw: Highway = main.get_node("Highway")
	var judge: NoteJudge = main.get_node("Highway/Judge")
	var panel: Node3D = main.get_node("Menu/Panel")
	var lh: XRHand = main.get_node("XROrigin3D/LeftHand")
	hw.running = false                  # flat mode auto-started it; XR waits for Play
	hw.set_layout(0.648, 0.05, false)   # undo the flat-mode stretch
	main.use_xr_layout(false)
	main.camera.transform = HEAD

	_register(l, "left", XRPositionalTracker.TRACKER_HAND_LEFT)
	_register(r, "right", XRPositionalTracker.TRACKER_HAND_RIGHT)
	await _frames(2)
	check("untracked hand hidden", not lh.tracked and lh.multimesh.visible_instance_count == 0)
	check("highway hidden until head is tracked", not hw.visible)

	# Fake head tracker -> highway placed in front of the player.
	var head := XRPositionalTracker.new()
	head.name = &"head"
	head.type = XRServer.TRACKER_HEAD
	XRServer.add_tracker(head)
	head.set_pose(&"default", HEAD, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	await _frames(2)
	var centre := hw.to_global(Vector3(hw.fret_x(hw.fret_count) * 0.5, 0, 0))
	check("highway placed in front", hw.visible and centre.distance_to(Vector3(0, 0.85, -0.55)) < 0.01)
	check("song waits for Play", not hw.running and hw.song_time() == 0.0)

	# Poke: in front of the face, then through it.
	await _poke(panel.play)
	check("poke Play starts song", hw.running)
	check("only Pause while playing", panel.get_children().filter(func(b): return b.enabled) == [panel.play])
	await _poke(panel.autoplay)
	check("hidden buttons can't be pressed", not judge.autoplay)
	await _poke(panel.play)
	check("poke Pause", hw.paused)
	await _frames(2)
	await _poke(panel.autoplay)
	check("poke toggles autoplay", judge.autoplay)
	# Resting behind the face must not repeat; a pinching hand must not press.
	await _frames(5)
	check("no repeat while held in", judge.autoplay)
	await _poke(panel.autoplay, 0.01)
	check("pinching hand can't press", judge.autoplay)

	var songs: Node3D = main.get_node("Menu/SongPanel")
	await _poke(songs.buttons[1])
	check("poke a song loads it", main.get_node("Session").current == 1 and not hw.running)

	# Pinch does nothing until Move is on.
	var before := hw.global_transform
	_hand(l, Vector3(0, 1, -0.4), 0.01)
	await _frames(2)
	_hand(l, Vector3(0.2, 1, -0.4), 0.01)
	await _frames(2)
	check("pinch ignored when Move is off", hw.global_transform.is_equal_approx(before))

	_hand(l, Vector3(0, 1, -0.4), 0.08)
	await _frames(2)
	await _poke(panel.fixed)
	_hand(r, Vector3(0.6, 1.0, 0.2), 0.08)
	_hand(l, Vector3(0, 1, -0.4), 0.01)
	await _frames(2)
	before = hw.global_transform
	# The hand goes from straight ahead to 11 degrees right: the board turns with it, grabbed point on the fingers.
	var grabbed := before.affine_inverse() * lh.pinch_point()
	_hand(l, Vector3(0.1, 1.1, -0.5), 0.01)
	await _frames(2)
	check("one-hand drag follows the fingers", (hw.global_transform * grabbed).distance_to(lh.pinch_point()) < 0.001)
	check("keeps facing you", absf(before.basis.x.signed_angle_to(hw.global_basis.x, Vector3.UP) + atan2(0.095, 0.5)) < 0.02)

	# Second hand joins: no jump. Then spread x2 and turn 90 degrees.
	hw.global_basis = Basis.IDENTITY
	before = hw.global_transform
	var size := Vector2(hw.scale_length, hw.string_spacing)
	_hand(r, Vector3(0.3, 1.1, -0.5), 0.01)
	await _frames(2)
	check("no jump when second hand grabs", hw.global_transform.is_equal_approx(before))
	_hand(l, Vector3(0.2, 1.1, -0.3), 0.01)
	_hand(r, Vector3(0.2, 1.1, -0.7), 0.01)
	await _frames(2)
	var now := hw.global_transform
	check("two-hand scale", absf(now.basis.get_scale().x - 2.0) < 0.01)
	check("two-hand turn", now.basis.x.normalized().distance_to(Vector3(0, 0, -1)) < 0.01)
	check("stays level", now.basis.y.normalized().distance_to(Vector3.UP) < 0.001)

	# Losing tracking mid-grab releases and saves.
	l.has_tracking_data = false
	r.has_tracking_data = false
	await _frames(2)
	check("tracking loss releases", not lh.pinching and hw.global_transform.is_equal_approx(now.orthonormalized()))
	check("scaling became a real size", (Vector2(hw.scale_length, hw.string_spacing) - size * 2.0).length() < 0.02)
	now = hw.global_transform
	hw.global_transform = Transform3D.IDENTITY
	placer.restore(HEAD)
	check("placement saved and restored", absf(hw.scale_length - size.x * 2.0) < 0.02 and hw.global_transform.is_equal_approx(now))
	placer.restore(HEAD.translated(Vector3(10, 0, 0)))
	check("far-away save ignored", hw.global_position.x > 9.0)

	# Corners: stretch like a window, opposite corner stays.
	placer.reset(HEAD)
	placer.resize(0.65, 0.05)
	l.has_tracking_data = true
	_hand(l, Vector3(0, 1.5, 0.3), 0.08)
	await _frames(2)
	var songs_at := songs.global_transform
	for c in 4:
		var grab := hw.to_global(placer.corner_at(c))
		var opposite := hw.to_global(placer.corner_at(3 - c))
		var old := Vector2(hw.width(), hw.string_spacing * 5.0)
		var out := Vector3(0.1 if c & 1 else -0.1, 0.1 if c >> 1 else -0.1, 0)
		_hand(l, grab + Vector3(0.005, 0, 0), 0.01)
		await _frames(2)
		_hand(l, grab + Vector3(0.005, 0, 0) + hw.global_basis * out, 0.01)
		await _frames(2)
		check("corner %d stretches" % c, placer.corner == c
			and (Vector2(hw.width(), hw.string_spacing * 5.0) - old - Vector2(0.1, 0.1)).length() < 0.01)
		check("corner %d: opposite one stays" % c, hw.to_global(placer.corner_at(3 - c)).distance_to(opposite) < 0.001)
		_hand(l, Vector3(0, 1.5, 0.3), 0.08)
		await _frames(2)
	check("menu doesn't shift when stretching", songs.global_transform.is_equal_approx(songs_at))
	var centre_at := hw.to_global(Vector3(hw.width() * 0.5, hw.string_spacing * 2.5, 0))
	for i in 4:
		placer.next_size()
	check("size presets keep the centre", placer.size_name() != "custom"
		and hw.to_global(Vector3(hw.width() * 0.5, hw.string_spacing * 2.5, 0)).distance_to(centre_at) < 0.001)
	var chosen := Vector2(hw.scale_length, hw.string_spacing)

	# Neck matching: a 24.75" (0.6287 m) guitar, headstock raised, neck angled away from the player.
	placer.moving = false
	placer.reset(HEAD)
	r.has_tracking_data = true
	_hand(l, Vector3(-0.3, 0.7, 0.3), 0.08)
	var nut := Vector3(-0.35, 0.95, -0.35)
	var along := Vector3(0.9, -0.25, 0.2).normalized()
	while placer.neck_length() != 24.75:
		placer.next_neck_length()
	var twelfth := nut + along * 0.6287 * 0.5
	var matcher: NeckMatcher = main.get_node("NeckMatcher")
	await _poke(panel.match_neck)
	var menu_at := panel.global_transform
	check("match starts", matcher.step == NeckMatcher.Step.NUT)
	await create_timer(1.6).timeout
	check("finger still at the button isn't the nut", matcher.step == NeckMatcher.Step.NUT)
	await _hold(nut)
	check("nut captured", matcher.step == NeckMatcher.Step.TWELFTH)
	await _hold(nut + along * 0.1)
	check("too close to be the 12th fret", matcher.step == NeckMatcher.Step.TWELFTH)
	await _hold(nut + along * 0.36)
	check("too far to be the 12th fret", matcher.step == NeckMatcher.Step.TWELFTH)
	await _hold(twelfth)
	check("match finished", matcher.step == NeckMatcher.Step.IDLE and placer.matched)
	check("neck length as set", absf(hw.scale_length - 0.6287) < 0.001)
	for f: int in [0, 5, 12, 24]:
		var real := nut + along * 0.6287 * (1.0 - pow(2.0, -f / 12.0))
		var off := hw.to_global(Vector3(hw.fret_x(f), 0, 0)) - real
		check("fret %d above the real one" % f, absf(off.dot(along)) < 0.001
			and absf(off.length() - HighwayPlacer.NECK_CLEARANCE) < 0.001)
	check("notes come from the far side", (-hw.global_basis.z).dot(Vector3.FORWARD) > 0.9)
	check("low E on top", hw.string_y(0) > hw.string_y(5))
	var matched_at := hw.global_transform
	check("menu stays where it was", panel.global_transform.is_equal_approx(menu_at))
	check("swapped ends rejected", placer.match_neck(twelfth, nut, HEAD) != ""
		and hw.global_transform.is_equal_approx(matched_at))

	# The same again as a headset sees a finger on a real guitar: shaky, with dropouts and outliers.
	await _poke(panel.match_neck)
	await _shaky(nut)
	check("shaky nut captured", matcher.step == NeckMatcher.Step.TWELFTH
		and matcher.nut.distance_to(nut) < 0.004)
	await _shaky(twelfth)
	check("shaky 12th fret captured", matcher.step == NeckMatcher.Step.IDLE
		and absf(hw.scale_length - 0.6287) < 0.012)
	# A moving finger isn't a hold; nor is the other hand just resting on the neck.
	await _poke(panel.match_neck)
	var from := Time.get_ticks_msec()
	while Time.get_ticks_msec() - from < 2400:
		_hand(r, nut + along * 0.1 * (Time.get_ticks_msec() - from) / 1000.0, 0.08)
		await process_frame
	check("sliding finger not captured", matcher.step == NeckMatcher.Step.NUT)
	r.has_tracking_data = false
	_hand(l, nut, 0.08)
	await create_timer(1.8).timeout
	check("resting hand not captured", matcher.step == NeckMatcher.Step.NUT)
	_curl_middle(l)
	await create_timer(1.6).timeout
	check("other hand may point", matcher.step == NeckMatcher.Step.TWELFTH)
	check("guide shown", main.get_node("NeckGuide").visible)
	matcher.cancel()
	await _frames(2)
	check("guide hidden", not main.get_node("NeckGuide").visible)
	r.has_tracking_data = true
	placer.match_neck(nut, twelfth, HEAD)
	hw.set_layout(1.0, 0.05, false)
	placer.restore(HEAD)
	check("match saved and restored", placer.matched and absf(hw.scale_length - 0.6287) < 0.001
		and hw.low_string_on_top and hw.global_transform.is_equal_approx(matched_at))

	# Fingertip readings 2.5 cm short: same fret spacing, error shared between the ends.
	placer.match_neck(nut + along * 0.0125, twelfth - along * 0.0125, HEAD)
	check("short reading corrected", hw.global_transform.origin.distance_to(matched_at.origin) < 0.001
		and absf(hw.scale_length - 0.6287) < 0.001)

	# Fixed place: off the guitar, into Move, stays put, remembered.
	await _poke(panel.fixed)
	check("fixed place starts in Move", not placer.matched and placer.moving)
	check("fixed place keeps its size", Vector2(hw.scale_length, hw.string_spacing).is_equal_approx(chosen))
	_hand(l, Vector3(0, 1, -0.4), 0.01)
	await _frames(2)
	_hand(l, Vector3(0.1, 1.05, -0.4), 0.01)
	await _frames(2)
	_hand(l, Vector3(-0.3, 0.7, 0.3), 0.08)
	await _frames(2)
	await _poke(panel.fixed)
	var spot := hw.global_transform
	_fret_fingers(hw, [5, 6, 7, 8], true)
	await _frames(20)
	check("fixed place stays put", not placer.moving and hw.global_transform.is_equal_approx(spot))
	placer.match_neck(nut, twelfth, HEAD)
	await _poke(panel.fixed)
	check("fixed place remembered", hw.global_transform.is_equal_approx(spot))
	placer.match_neck(nut, twelfth, HEAD)

	# A controller on the headstock, pointing with the other one. No hands at all.
	l.has_tracking_data = false
	r.has_tracking_data = false
	var lc := _controller("left_hand")
	var rc := _controller("right_hand")
	var on_head := Transform3D(Basis(Vector3.UP, 0.4), nut - along * 0.1)
	_pose(lc, on_head)
	for z: float in [0.06, 0.03, -0.01]:
		_pose(rc, Transform3D(Basis.IDENTITY, panel.match_neck.to_global(Vector3(0, 0, z))))
		await _frames(2)
	check("controller pokes buttons", matcher.step == NeckMatcher.Step.NUT)
	for p in [nut, twelfth]:
		_pose(rc, Transform3D(Basis.IDENTITY, p))
		await create_timer(1.6).timeout
	var gc: GuitarController = main.get_node("GuitarController")
	check("locks to the controller on the guitar", gc.active() and gc.mounted == lh)
	var start := hw.global_transform
	var swing := Transform3D(Basis(Vector3(0.3, 1, 0.2).normalized(), 0.5), Vector3(0.1, -0.05, 0.08))
	_pose(lc, swing * on_head)
	await create_timer(0.4).timeout
	check("highway moves rigidly with it", hw.global_transform.origin.distance_to((swing * start).origin) < 0.001
		and hw.global_basis.x.angle_to((swing * start).basis.x) < 0.002)
	_pose(lc, on_head, XRPose.XR_TRACKING_CONFIDENCE_LOW)
	await _frames(20)
	check("holds still while it's out of sight", hw.global_transform.origin.distance_to((swing * start).origin) < 0.001)
	check("strapped controller isn't a hand", not lh.tracked)
	XRServer.remove_tracker(lc)
	XRServer.remove_tracker(rc)
	placer.reset(HEAD)
	check("lets go when taken off the guitar", gc.mounted == null)
	r.has_tracking_data = true
	placer.match_neck(nut, twelfth, HEAD)

	# Fingering: one finger per fret at the 5th position, as the headset would see it.
	var coach: FingerCoach = main.get_node("FingerCoach")
	main.get_node("NeckFollower").enabled = false
	hw.load_chart(Chart.exercise(2))    # frets 5, 7, 5, 8 with the hand at 5
	judge.autoplay = false
	_fret_fingers(hw, [5, 6, 7, 8], true)
	await _frames(2)
	check("finger per fret", range(4).all(func(f): return coach.finger_on(5 + f) == f))
	check("no finger at fret 11", coach.finger_on(11) == -1)
	for i in 5:
		judge.judged.emit(i, true)
	check("usual fingering: no comment", coach.seen == 5 and coach.review() == "")
	_fret_fingers(hw, [3, 4, 5, 6], true)
	await _frames(2)
	for i in 3:
		judge.judged.emit(i, true)
	check("ring finger habit noticed", coach.review().contains("ring finger 3x where the index"))
	_fret_fingers(hw, [5, 6, 7, 8], false)
	await _frames(2)
	check("guessed fingertips ignored", coach.finger_on(5) == -1)

	for angle: float in [-PI / 2, PI / 2]:      # looking straight down / up
		var t := HighwayPlacer.in_front_of(Transform3D(Basis(Vector3.RIGHT, angle), HEAD.origin), 0.5)
		check("placement ok looking %s" % ("down" if angle < 0 else "up"),
			(-t.basis.z).distance_to(Vector3.FORWARD) < 0.01)

	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		# Stand-in guitar neck (nut to 24th fret) so the picture shows how well it lines up.
		var neck := MeshInstance3D.new()
		var wood := BoxMesh.new()
		wood.size = Vector3(0.6287 * 0.75, 0.045, 0.02)
		wood.material = Highway.unshaded_material()
		wood.material.albedo_color = Color(0.35, 0.2, 0.1)
		neck.mesh = wood
		neck.transform = Transform3D(matched_at.basis, nut + along * wood.size.x * 0.5)
		main.add_child(neck)
		main.camera.look_at(nut + along * 0.25 + Vector3(0, 0.1, 0))
		_hand(l, Vector3(-0.22, 0.93, -0.3), 0.08)
		_hand(r, Vector3(0.25, 0.85, -0.1), 0.01)
		hw.start()
		await create_timer(5.0).timeout
		root.get_texture().get_image().save_png(args[0].replace(".png", "_play.png"))
		hw.pause()
		main.camera.look_at(hw.to_global(Vector3(0.25, 0.2, 0)))
		await create_timer(0.5).timeout
		root.get_texture().get_image().save_png(args[0])

	main.camera.transform = HEAD.translated(Vector3(1, 0, 0))
	await create_timer(2.3).timeout
	check("menu comes along when you move", panel.global_position.distance_to(menu_at.origin + Vector3(1, 0, 0)) < 0.2)

	DirAccess.remove_absolute(placer.save_path)
	DirAccess.remove_absolute(Settings.path)
	print("RESULT %s (%d failed)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(failures)


func check(what: String, ok: bool) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func _controller(side: String) -> XRControllerTracker:
	var c := XRControllerTracker.new()
	c.name = side
	c.profile = "/interaction_profiles/oculus/touch_controller"
	XRServer.add_tracker(c)
	return c


func _pose(c: XRControllerTracker, at: Transform3D, confidence := XRPose.XR_TRACKING_CONFIDENCE_HIGH) -> void:
	c.set_pose(&"aim", at, Vector3.ZERO, Vector3.ZERO, confidence)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _register(t: XRHandTracker, side: String, hand: int) -> void:
	t.name = "/user/hand_tracker/" + side
	t.hand = hand
	XRServer.add_tracker(t)


## Crude open hand with the index tip at `tip` and the thumb tip `gap` metres to its left.
func _hand(t: XRHandTracker, tip: Vector3, gap: float) -> void:
	t.has_tracking_data = true
	for j in XRHandTracker.HAND_JOINT_MAX:
		@warning_ignore("integer_division")
		var finger := (j - 1) / 5
		var from_tip := 4 - (j - 1) % 5
		var p := tip + Vector3((finger - 1) * 0.02, -0.01 * from_tip, 0.025 * from_tip)
		if j < 2:
			p = tip + Vector3(0.02, -0.05, 0.12 + 0.05 * j)
		t.set_hand_joint_transform(j, Transform3D(Basis.IDENTITY, p))
		t.set_hand_joint_flags(j, XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID)
	t.set_hand_joint_transform(XRHand.INDEX_TIP, Transform3D(Basis.IDENTITY, tip))
	t.set_hand_joint_transform(XRHand.THUMB_TIP, Transform3D(Basis.IDENTITY, tip + Vector3(-gap, 0, 0)))


## Left hand on the neck with its four fingertips on these frets.
func _fret_fingers(hw: Highway, frets: Array, really_seen: bool) -> void:
	_hand(l, hw.to_global(Vector3(hw.fret_centre_x(frets[0]), -HighwayPlacer.NECK_CLEARANCE, 0)), 0.08)
	for f in 4:
		var p := hw.to_global(Vector3(hw.fret_centre_x(frets[f]), -HighwayPlacer.NECK_CLEARANCE, 0.01))
		l.set_hand_joint_transform(FingerCoach.TIPS[f], Transform3D(Basis.IDENTITY, p))
		l.set_hand_joint_flags(FingerCoach.TIPS[f], XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID
			| (XRHandTracker.HAND_JOINT_FLAG_POSITION_TRACKED if really_seen else 0))


func _hold(p: Vector3) -> void:
	_hand(r, p, 0.08)
	await create_timer(1.6).timeout


## 4 mm of jitter, one frame in four lost, one in ten 5 cm off.
func _shaky(p: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var from := Time.get_ticks_msec()
	while Time.get_ticks_msec() - from < 2800:
		var noise := Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * 0.004
		if rng.randf() < 0.1:
			noise += Vector3(0, 0.05, 0)
		_hand(r, p + noise, 0.08)
		r.has_tracking_data = rng.randf() > 0.25
		await process_frame
	r.has_tracking_data = true


func _curl_middle(t: XRHandTracker) -> void:
	var tip := XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP
	var knuckle := t.get_hand_joint_transform(tip - 3)
	t.set_hand_joint_transform(tip, knuckle.translated(Vector3(0, -0.01, 0)))


func _poke(b: PokeButton, gap := 0.08) -> void:
	for z: float in [0.06, 0.03, -0.01]:
		_hand(r, b.to_global(Vector3(0, 0, z)), gap)
		await _frames(2)
