class_name Session
extends Node
## What the menus act on: the song list, the loaded song, best scores and the tuner.

@export var hw: Highway
@export var judge: NoteJudge

var entries: Array[Dictionary] = []     # from SongLibrary.scan()
var current := 0                        # index of the loaded song
var tuner := false
var message := ""                       # last problem or result, shown on the HUD


func _ready() -> void:
	hw.completed.connect(_on_completed)


## Scan for songs and load the one from last time.
func open() -> void:
	entries = SongLibrary.scan()
	var last: String = Settings.read("last_song", "")
	for i in entries.size():
		if entries[i].id == last and load_song(i):
			return
	for i in entries.size():            # first run, or that song is gone/broken
		if load_song(i):
			return


func load_song(i: int) -> bool:
	var chart: Chart = entries[i].load.call()
	if chart.error != "":
		message = "%s: %s" % [entries[i].name, chart.error]
		push_warning(message)
		return false
	current = i
	message = ""
	hw.load_chart(chart)
	Settings.write("last_song", entries[i].id)
	return true


func best() -> float:
	return Settings.read("best " + entries[current].id, 0.0) if not entries.is_empty() else 0.0


func is_playing() -> bool:
	return hw.running and not hw.paused


func _on_completed() -> void:
	if judge.hits + judge.misses == 0:
		message = "Finished (nothing was judged)"
		return
	message = "Finished: %.0f%%, best streak %d" % [judge.accuracy(), judge.best_streak]
	var weak := judge.weakest_section()
	if not weak.is_empty() and hw.section < 0 and hw.chart.sections.size() > 1:
		message += "\nPractise next: %s (%.0f%%)" % [weak.name, weak.accuracy]
	# Only a full run at full speed counts as a score.
	if hw.section < 0 and hw.tempo >= 1.0 and not judge.autoplay and judge.accuracy() > best():
		Settings.write("best " + entries[current].id, judge.accuracy())
		message += "\nNew best!"
