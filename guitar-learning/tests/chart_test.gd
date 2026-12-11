extends SceneTree
## OpenSongChart loading, the song library and playback controls, using a made-up song.
##   godot --headless --xr-mode off --path guitar-learning -s res://tests/chart_test.gd -- [song.ogg]
## With an .ogg (30 s or longer) it also checks the audio clock at normal and half speed.

const DIR := "user://test_songs"
var failures := 0


func _initialize() -> void:
	Settings.path = "user://test_chart_settings.cfg"
	DirAccess.remove_absolute(Settings.path)
	var args := Array(OS.get_cmdline_user_args())
	_write_song(args[0] if not args.is_empty() else "")
	SongLibrary.root = DIR

	var entries := SongLibrary.scan()
	var names := entries.map(func(e): return e.name)
	check("library finds both guitar parts, not vocals",
		"Nobody - Made Up (lead)" in names and "Nobody - Made Up (bass)" in names and not names.any(func(n): return "vocals" in n))
	check("exercises listed", names.filter(func(n): return n.begins_with("Exercise")).size() == Chart.EXERCISES.size())

	var lead: Chart = entries[names.find("Nobody - Made Up (lead)")].load.call()
	check("loads without error", lead.error == "")
	check("tuning applied (Eb)", lead.open_strings[0] == 39 and lead.tuning_name() == "D# G# C# F# A# D#")
	check("A440 offset", lead.cents == 30.0)
	check("missing Fret is not an open string", not lead.notes.any(func(n): return n.t == 5.0))
	check("simple chord expands to its strings", lead.groups[0].name == "A" and lead.groups[0].notes.size() == 5)
	check("chord pitches", Array(lead.groups[0].midi) == [44, 51, 56, 60, 63])
	check("chord with separate notes isn't doubled", lead.groups[1].notes.size() == 2)
	check("hammer-on is legato", lead.groups[2].legato and not lead.groups[0].legato)
	check("muted strum has no pitch", lead.groups[3].muted and lead.groups[3].midi.is_empty())
	check("harmonic sounds above the fret", lead.groups[4].midi[0] == lead.open_strings[2] + 24)
	check("continued note is drawn but not struck", lead.notes.any(func(n): return n.cont) and lead.groups.size() == 6)
	check("slide target", lead.notes.any(func(n): return n.slide == 7))
	check("sections and beats", lead.sections.size() == 2 and lead.beats.size() == 40)
	var bass: Chart = entries[names.find("Nobody - Made Up (bass)")].load.call()
	check("bass has 4 strings", bass.is_bass and bass.open_strings == Chart.BASS_OPEN and bass.notes[0].midi == 31)
	check("broken part reports an error", (entries[names.find("Nobody - Made Up (rhythm)")].load.call() as Chart).error != "")
	for i in Chart.EXERCISES.size():
		check("exercise '%s'" % Chart.EXERCISES[i], Chart.exercise(i).groups.size() > 10)

	var full := Chart.exercise(2)       # quarter notes, then eighths
	var easy := full.thinned(0)
	check("easy keeps about the on-beat notes", easy.groups.size() < full.groups.size() and easy.groups.size() >= full.groups.size() / 2)
	check("easy leaves room between notes", range(1, easy.groups.size()).all(func(i): return easy.groups[i].t - easy.groups[i - 1].t >= 0.49))
	check("easy chords have 2 strings", Chart.exercise(1).thinned(0).groups.all(func(g): return g.notes.size() == 2))
	check("full level is untouched", full.thinned(2) == full)
	check("thinned song keeps tuning, audio, sections", lead.thinned(0).open_strings == lead.open_strings and lead.thinned(0).audio_path == lead.audio_path and lead.thinned(0).sections.size() == 2)

	# Now in the real scene.
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var hw: Highway = main.get_node("Highway")
	var judge: NoteJudge = main.get_node("Highway/Judge")
	var session: Session = main.get_node("Session")
	hw.load_chart(Chart.exercise(0))
	await _check_clicks(hw)
	judge.autoplay = true
	check("load bass: 4 rows", session.load_song(names.find("Nobody - Made Up (bass)")) and hw.string_count == 4)
	check("broken song refused, old one kept", not session.load_song(names.find("Nobody - Made Up (rhythm)")) and hw.chart.is_bass and session.message != "")
	session.load_song(names.find("Nobody - Made Up (lead)"))
	hw.start()
	await _wait(1.0)
	var rate := await _clock_rate(hw)
	check("clock runs at real speed (%.3f)" % rate, absf(rate - 1.0) < 0.03)
	if not args.is_empty():
		check("clock follows the audio", hw._audio_live and hw.player.playing)
	hw.pause()
	var at := hw.song_time()
	await _wait(0.3)
	check("pause holds", hw.song_time() == at and not hw.player.playing)
	hw.toggle_pause()
	check("resume rewinds a little", absf(hw.song_time() - (at - Highway.RESUME_REWIND)) < 0.1)
	hw.set_tempo(0.5)
	await _wait(0.5)
	rate = await _clock_rate(hw)
	check("half speed (%.3f)" % rate, absf(rate - 0.5) < 0.03)
	hw.set_tempo(1.0)

	hw.change_section(2)                # whole song -> section 1 -> section 2
	check("section picked", hw.section == 1 and not hw.running and hw.song_time() == 10.0 - Highway.RUN_UP)
	hw.loop = true
	hw.start()
	await _until(func(): return hw.song_time() > 10.8, 5.0)
	check("only the section is judged", judge.hits == 1 and judge.misses == 0)
	await _until(func(): return hw.song_time() < 9.0, 12.0)
	check("loops back", hw.running and judge.hits == 0)
	hw.loop = false
	await _until(func(): return not hw.running, 14.0)
	check("stops at the end without loop", not hw.running and session.message.begins_with("Finished"))

	main.queue_free()
	await process_frame
	for f in DirAccess.get_files_at(DIR + "/made_up"):
		DirAccess.remove_absolute(DIR + "/made_up/" + f)
	DirAccess.remove_absolute(DIR + "/made_up")
	DirAccess.remove_absolute(DIR)
	DirAccess.remove_absolute(Settings.path)
	print("RESULT %s (%d failed)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(failures)


## Record what the player puts out and see whether the clicks are where the clock says they are.
func _check_clicks(hw: Highway) -> void:
	var tap := AudioEffectCapture.new()
	tap.buffer_length = 6.0
	var bus := AudioServer.get_bus_index("Song")
	AudioServer.add_bus_effect(bus, tap)
	for on: bool in [true, false]:
		hw.set_metronome(on)
		hw.start()
		await _until(func(): return hw.song_time() > 0.5, 5.0)
		tap.clear_buffer()
		await _wait(2.2)
		var heard := tap.get_buffer(tap.get_frames_available())
		var end := hw.player.get_playback_position()
		var clicks: Array[float] = []
		for i in heard.size():
			var t := end - (heard.size() - i) / AudioServer.get_mix_rate()
			if absf(heard[i].x) > 0.05 and (clicks.is_empty() or t - clicks[-1] > 0.2):
				clicks.append(t)
		if on:
			check("metronome on the beat %s" % str(clicks), clicks.size() == 2 and clicks.all(func(t): return absf(t - roundf(t)) < 0.03))
		else:
			check("metronome off is silent", clicks.is_empty())
	hw.set_metronome(true)
	AudioServer.remove_bus_effect(bus, AudioServer.get_bus_effect_count(bus) - 1)


func _clock_rate(hw: Highway) -> float:
	var t0 := hw.song_time()
	var w0 := Time.get_ticks_usec()
	await _wait(2.0)
	return (hw.song_time() - t0) / ((Time.get_ticks_usec() - w0) / 1.0e6)


func _wait(s: float) -> void:
	await create_timer(s).timeout


func _until(done: Callable, timeout: float) -> void:
	var end := Time.get_ticks_msec() + timeout * 1000.0
	while not done.call() and Time.get_ticks_msec() < end:
		await process_frame


func _write_song(ogg: String) -> void:
	DirAccess.make_dir_recursive_absolute(DIR + "/made_up")
	var flat := {"StringSemitoneOffsets": [-1, -1, -1, -1, -1, -1]}
	_write("song", {"SongName": "Made Up", "ArtistName": "Nobody", "A440CentsOffset": 30, "InstrumentParts": [
		{"InstrumentName": "lead", "InstrumentType": "LeadGuitar", "Tuning": flat},
		{"InstrumentName": "rhythm", "InstrumentType": "RhythmGuitar", "Tuning": flat},     # no file for this one
		{"InstrumentName": "bass", "InstrumentType": "BassGuitar"},
		{"InstrumentName": "vocals", "InstrumentType": "Vocals"}]})
	_write("arrangement", {"Beats": range(40).map(func(i): return {"TimeOffset": i * 0.5, "IsMeasure": i % 4 == 0})})
	_write("bass", {"Notes": [{"TimeOffset": 1.0, "String": 0, "Fret": 3}]})
	_write("lead", {
		"Sections": [{"Name": "intro", "StartTime": 0.0, "EndTime": 10.0}, {"Name": "verse", "StartTime": 10.0, "EndTime": 14.0}],
		"Chords": [{"Name": "A", "Fingers": [-1, -1, 1, 2, 3, -1], "Frets": [-1, 0, 2, 2, 2, 0]}],
		"Notes": [
			{"TimeOffset": 2.0, "TimeLength": 0.5, "Techniques": "Chord", "ChordID": 0, "HandFret": 1},
			{"TimeOffset": 3.0, "Techniques": "Chord, ChordNote", "ChordID": 0},
			{"TimeOffset": 3.0, "String": 1, "Fret": 0, "Techniques": "ChordNote"},
			{"TimeOffset": 3.0, "String": 2, "Fret": 2, "Techniques": "ChordNote"},
			{"TimeOffset": 4.0, "String": 3, "Fret": 5, "Techniques": "HammerOn"},
			{"TimeOffset": 5.0, "String": 3},
			{"TimeOffset": 6.0, "String": 2, "Fret": 5, "Techniques": "FretHandMute"},
			{"TimeOffset": 7.0, "String": 2, "Fret": 5, "Techniques": "Harmonic"},
			{"TimeOffset": 10.5, "TimeLength": 1.0, "String": 1, "Fret": 5, "SlideFret": 7, "Techniques": "Slide"},
			{"TimeOffset": 11.5, "TimeLength": 1.0, "String": 1, "Fret": 7, "Techniques": "Continued"}]})
	if ogg != "":
		DirAccess.copy_absolute(ogg, DIR + "/made_up/song.ogg")


func _write(name: String, data: Dictionary) -> void:
	FileAccess.open("%s/made_up/%s.json" % [DIR, name], FileAccess.WRITE).store_string(JSON.stringify(data))


func check(what: String, ok: bool) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	failures += int(not ok)
