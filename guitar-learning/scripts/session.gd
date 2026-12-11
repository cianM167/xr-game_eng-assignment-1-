class_name Session
extends Node
## What the menus act on: the song list, the loaded song, best scores and the tuner.

@export var hw: Highway
@export var judge: NoteJudge
@export var coach: FingerCoach
@export var calibrator: Calibrator

var entries: Array[Dictionary] = []     # from SongLibrary.scan()
var current := 0                        # index of the loaded song
var level := Chart.LEVELS.size() - 1    # difficulty, index into Chart.LEVELS
var tuner := false
var message := ""                       # last problem or result, shown on the HUD


func _ready() -> void:
	hw.completed.connect(_on_completed)


## Scan for songs and load the one from last time.
func open() -> void:
	entries = SongLibrary.scan()
	level = clampi(Settings.read("level", level), 0, Chart.LEVELS.size() - 1)
	var last: String = Settings.read("last_song", "")
	for i in entries.size():
		if entries[i].id == last and load_song(i):
			return
	for i in entries.size():            # first run, or that song is gone/broken
		if load_song(i):
			return


## Look for songs copied in since, keeping the loaded one.
func refresh() -> void:
	var loaded: String = entries[current].id
	entries = SongLibrary.scan()
	for i in entries.size():
		if entries[i].id == loaded:
			current = i
			return
	current = 0
	load_song(0)


func load_song(i: int) -> bool:
	var chart: Chart = entries[i].load.call()
	if chart.error != "":
		message = "%s: %s" % [entries[i].name, chart.error]
		push_warning(message)
		return false
	current = i
	message = ""
	hw.load_chart(chart.thinned(level))
	Settings.write("last_song", entries[i].id)
	return true


## Next difficulty (wraps round). Reloads the song.
func next_level() -> void:
	level = (level + 1) % Chart.LEVELS.size()
	Settings.write("level", level)
	load_song(current)


func _best_key() -> String:
	var key: String = "best " + entries[current].id
	return key if level == Chart.LEVELS.size() - 1 else "%s %s" % [key, Chart.LEVELS[level]]


func best() -> float:
	return Settings.read(_best_key(), 0.0) if not entries.is_empty() else 0.0


func is_playing() -> bool:
	return hw.running and not hw.paused


func _on_completed() -> void:
	if judge.hits + judge.misses == 0:
		message = "Finished (nothing was judged)"
		return
	message = "Finished: %.0f%%, best streak %d" % [judge.accuracy(), judge.best_streak]
	message += "\n" + judge.review()
	var fingering := coach.review()
	if fingering != "":
		message += "\n" + fingering
	judge.save_log()
	var fit := judge.best_latency()
	if not judge.autoplay and not is_nan(fit) and absf(fit - judge.input_latency) > 0.025:
		if Settings.read("input_latency", -1.0) < 0.0:
			judge.set_latency(fit)      # never calibrated: anything measured beats the default
			message += "\nTiming set to %d ms from how you played" % roundi(fit * 1000.0)
		else:
			message += "\nYour timing fits %d ms better: try \"Calibrate timing\"" % roundi(fit * 1000.0)
	var weak := judge.weakest_section()
	if not weak.is_empty() and hw.section < 0 and hw.chart.sections.size() > 1:
		message += "\nPractise next: %s (%.0f%%)" % [weak.name, weak.accuracy]
	# Only a full run at full speed counts as a score.
	if hw.section < 0 and hw.tempo >= 1.0 and not judge.autoplay and judge.accuracy() > best():
		Settings.write(_best_key(), judge.accuracy())
		message += "\nNew best!"
