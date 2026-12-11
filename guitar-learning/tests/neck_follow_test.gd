extends SceneTree
## Simulates playing a guitar that moves around and measures how well the highway stays on it.
##   godot --headless --xr-mode off --fixed-fps 72 --path guitar-learning -s res://tests/neck_follow_test.gd
## --fixed-fps 72 gives a Quest-like frame step and runs faster than real time.
##
## The simulated hands are messy on purpose: tracking jitter, grip that shifts as the hand
## slides up the neck, and strumming. It's still a model, not a recording of a real player.

const DT := 1.0 / 72.0
const SCALE := 0.648
const HEAD := Transform3D(Basis.IDENTITY, Vector3(0.0, 1.2, 0.0))

var failures := 0
var l := XRHandTracker.new()
var r := XRHandTracker.new()
var rng := RandomNumberGenerator.new()
var time := 0.0
var open_hand := false
var _shake := Vector3.ZERO
var hw: Highway
var follower: NeckFollower


func _initialize() -> void:
	Settings.path = "user://test_follow_settings.cfg"
	rng.seed = 1
	var main: Node = load("res://scenes/main.tscn").instantiate()
	var placer: HighwayPlacer = main.get_node("Placer")
	placer.save_path = "user://test_follow_placement.cfg"
	root.add_child(main)
	await process_frame
	hw = main.get_node("Highway")
	follower = main.get_node("NeckFollower")
	main.use_xr_layout(false)
	main._needs_placing = false
	main.camera.transform = HEAD
	for pair in [[l, "left"], [r, "right"]]:
		pair[0].name = "/user/hand_tracker/" + pair[1]
		XRServer.add_tracker(pair[0])

	var rest := _guitar(0.0, 0.0, Vector3.ZERO)
	print("                                      mean / worst error of frets 0-12, mm")
	print("                                      following          not following")

	_match(placer, rest)
	await _play(1.5, func(_t): return rest)
	check("follows straight after the match", follower.holding)
	var still := await _play(10.0, func(_t): return rest)
	_report("still guitar, hand moving on neck", still)
	check("stays put when the guitar does", still.mean < 0.015 and still.worst < 0.03)

	await _scenario(placer, "headstock swaying 8 deg", func(t):
		return _guitar(deg_to_rad(8) * sin(t * 1.5), deg_to_rad(5) * sin(t * 1.1), Vector3.ZERO))
	await _scenario(placer, "neck raised 15 deg and kept there", func(t):
		return _guitar(0.0, deg_to_rad(15) * smoothstep(0.0, 2.0, t), Vector3.ZERO))
	await _scenario(placer, "player leans: guitar shifts 8 cm", func(t):
		return _guitar(0.0, 0.0, Vector3(0, -0.03, -0.08) * smoothstep(0.0, 3.0, t)))

	await _scenario(placer, "quick: neck swung 20 deg in 0.4 s", func(t):
		return _guitar(0.0, deg_to_rad(20) * smoothstep(1.0, 1.4, t), Vector3.ZERO))
	await _scenario(placer, "steep neck (49 deg), swaying", func(t):
		return _guitar(deg_to_rad(8) * sin(t * 1.5), deg_to_rad(37.0 + 6.0 * sin(t)), Vector3.ZERO), deg_to_rad(37))

	# Neck moved well away before the fretting hand ever touched it.
	_match(placer, rest, false)
	for i in 72:
		_hands(rest, Vector3(0, -0.6, 0.2))
		await process_frame
	var away := _guitar(0.0, deg_to_rad(25), Vector3(0, 0.03, 0))
	await _play(3.0, func(_t): return away)
	check("takes hold of a neck that moved 20+ cm", follower.holding and _error(_highway_on(away)).mean < 0.04)

	# Opening the hand stops it at once, however slowly it moves away.
	_match(placer, rest)
	await _play(2.0, func(_t): return rest)
	open_hand = true
	for i in 72:
		_hands(rest, Vector3(0, -0.2, 0.1) * i * DT)
		await process_frame
	check("open hand doesn't steer", not follower.holding and _error(_highway_on(rest)).mean < 0.02)
	open_hand = false

	# Fretting hand lets go and wanders off: the highway must not follow it.
	_match(placer, rest)
	await _play(2.0, func(_t): return rest)
	for speed: float in [1.5, 0.6, 0.25]:
		for i in roundi(0.9 / speed / DT):
			_hands(rest, Vector3(0, -0.95, 0.3) * speed * i * DT)
			await process_frame
		check("hand leaving at %.2f m/s doesn't drag it away" % speed,
			_error(_highway_on(rest)).mean < 0.03 and not follower.holding)
		await _play(2.0, func(_t): return rest)
		check("picks up again when the hand returns", follower.status() == "following"
			and _error(_highway_on(rest)).mean < 0.02)
	# Guitar moved while the hand was off it: catch up once it's back.
	for i in 72:
		_hands(rest, Vector3(0, -0.6, 0.2))
		await process_frame
	var moved := _guitar(0.0, deg_to_rad(8), Vector3.ZERO)
	await _play(2.0, func(_t): return moved)
	check("catches up after the guitar moved hands-off", _error(_highway_on(moved)).mean < 0.025)

	follower.enabled = false
	var before := hw.global_transform
	await _play(2.0, func(_t): return _guitar(0.2, 0.2, Vector3.ZERO))
	check("switch off = stays fixed", hw.global_transform.is_equal_approx(before))

	DirAccess.remove_absolute(placer.save_path)
	print("RESULT %s (%d failed)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(failures)


func _scenario(placer: HighwayPlacer, label: String, motion: Callable, pitch := 0.0) -> void:
	_match(placer, _guitar(0.0, pitch, Vector3.ZERO))
	var fixed := hw.global_transform
	await _play(2.0, func(_t): return _guitar(0.0, pitch, Vector3.ZERO))
	var e := await _play(12.0, motion, fixed)
	_report(label, e)
	check("%s: better than not following" % label, e.mean < e.fixed_mean * 0.6)


## Guitar pose (origin at the nut, x towards the body), turned about a point near the bridge.
func _guitar(yaw: float, pitch: float, shift: Vector3) -> Transform3D:
	var bridge := Vector3(0.25, 0.75, -0.2) + shift
	var along := Vector3(0.95, -0.2, 0.15).normalized()
	along = along.rotated(Vector3.UP, yaw).rotated(Vector3.BACK, -pitch)
	return Transform3D(HighwayPlacer.neck_basis(along), bridge - along * SCALE)


## Real matching happens with the fretting hand already holding the neck (or not: `held`).
func _match(placer: HighwayPlacer, g: Transform3D, held := true) -> void:
	_hands(g, Vector3.ZERO if held else Vector3(0, -0.6, 0.2))
	for h: XRHand in [follower.fretting, follower.strumming]:
		h._process(DT)
	placer.match_neck(g.origin, g * Vector3(SCALE * 0.5, 0, 0), HEAD)


func _highway_on(g: Transform3D) -> Transform3D:
	return HighwayPlacer.on_neck(g.origin, g * Vector3(SCALE * 0.5, 0, 0))


func _play(seconds: float, motion: Callable, fixed := Transform3D.IDENTITY) -> Dictionary:
	var sum := 0.0
	var worst := 0.0
	var fixed_sum := 0.0
	var fixed_worst := 0.0
	var n := roundi(seconds / DT)
	for i in n:
		var g: Transform3D = motion.call(i * DT)
		_hands(g)
		await process_frame
		var e := _error(_highway_on(g))
		sum += e.mean
		worst = maxf(worst, e.worst)
		e = _error(_highway_on(g), fixed)
		fixed_sum += e.mean
		fixed_worst = maxf(fixed_worst, e.worst)
	return {"mean": sum / n, "worst": worst, "fixed_mean": fixed_sum / n, "fixed_worst": fixed_worst}


func _error(want: Transform3D, got = null) -> Dictionary:
	var have: Transform3D = hw.global_transform if got == null else got
	var sum := 0.0
	var worst := 0.0
	for f in 13:
		var p := Vector3(hw.fret_x(f), 0, 0)
		var d := (have * p).distance_to(want * p)
		sum += d
		worst = maxf(worst, d)
	return {"mean": sum / 13.0, "worst": worst}


func _report(label: String, e: Dictionary) -> void:
	var fixed := "%5.0f / %3.0f" % [e.fixed_mean * 1000, e.fixed_worst * 1000] if e.fixed_mean < 1.0 and label[0] != "s" else "    -"
	print("  %-36s%5.0f / %3.0f         %s" % [label, e.mean * 1000, e.worst * 1000, fixed])


func _hands(g: Transform3D, let_go := Vector3.ZERO) -> void:
	time += DT
	# Fretting hand slides between frets 1 and 9; grip shifts up to ~1 cm as it goes.
	var x := SCALE * (0.22 + 0.17 * sin(time * 0.9))
	var grip := Vector3(x, -0.02 + 0.008 * sin(time * 1.9), 0.02 + 0.008 * sin(time * 2.7))
	_set_hand(l, g * grip + let_go, 0.003, g.basis)
	# Strumming hand: 5 cm up and down, twice a second.
	var strum := Vector3(SCALE * 0.88, 0.05 * sin(time * TAU * 2.0), -0.04)
	_set_hand(r, g * strum, 0.005, g.basis)


## A hand gripping at `p`: knuckles spaced along the neck, fingers curled (or stretched).
func _set_hand(t: XRHandTracker, p: Vector3, jitter: float, neck: Basis) -> void:
	t.has_tracking_data = true
	for j in XRHandTracker.HAND_JOINT_MAX:
		var at := Vector3.ZERO
		if j >= XRHandTracker.HAND_JOINT_INDEX_FINGER_METACARPAL:
			@warning_ignore("integer_division")
			var finger := (j - XRHandTracker.HAND_JOINT_INDEX_FINGER_METACARPAL) / 5
			var bone := (j - XRHandTracker.HAND_JOINT_INDEX_FINGER_METACARPAL) % 5      # 1 = knuckle, 4 = tip
			at.x = finger * 0.02
			if bone > 1:
				at += Vector3(0, 0.03, 0) * (bone - 1) if open_hand else \
					[Vector3(0, 0.0, -0.035), Vector3(0, 0.025, -0.035), Vector3(0, 0.025, -0.01)][bone - 2]
		var noise := Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * jitter
		# Joints of one hand mostly shake together; a little each on their own.
		var own := Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * 0.0005
		t.set_hand_joint_transform(j, Transform3D(Basis.IDENTITY, p + neck * at + (noise if j == 0 else _shake) + own))
		if j == 0:
			_shake = noise
		t.set_hand_joint_flags(j, XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID)


func check(what: String, ok: bool) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1
