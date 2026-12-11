class_name SongLibrary
## Finds playable parts: your OpenSongChart folders plus the built-in exercises.
## Songs live in user://songs/<song folder>/song.json (subfolders are searched too).
## Another place can be used with:  godot ... -- --songs=/path/to/songs

const PLAYABLE := [["LeadGuitar", 0], ["RhythmGuitar", 1], ["BassGuitar", 2]]
const MAX_DEPTH := 3                    # songs/artist/song at most

static var root := _default_root()


## On the headset user:// is private to the app. This folder is the app's too, but a PC can reach
## it over USB:  adb push MySong /sdcard/Android/data/<package>/files/songs/
static func _default_root() -> String:
	if OS.get_name() != "Android":
		return "user://songs"
	var package := OS.get_user_data_dir().trim_suffix("/files").get_file()
	return "/sdcard/Android/data/%s/files/songs" % package


## [{id, name, load: Callable -> Chart}], songs first. `id` is stable, used for saving scores.
static func scan() -> Array[Dictionary]:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--songs="):
			root = arg.trim_prefix("--songs=")
	if not DirAccess.dir_exists_absolute(root):
		DirAccess.make_dir_recursive_absolute(root)
	var found: Array[Dictionary] = []
	_scan_dir(root, MAX_DEPTH, found)
	found.sort_custom(func(a, b): return a.name.naturalnocasecmp_to(b.name) < 0)

	if FileAccess.file_exists("user://test_chart.json"):
		found.append({"id": "test_chart", "name": "My test chart",
			"load": Chart.from_simple.bind("user://test_chart.json", "user://song.ogg")})
	for i in Chart.EXERCISES.size():
		found.append({"id": "exercise/%d" % i, "name": "Exercise: " + Chart.EXERCISES[i],
			"load": Chart.exercise.bind(i)})
	return found


static func _scan_dir(dir: String, depth: int, found: Array[Dictionary]) -> void:
	var song_file := dir.path_join("song.json")
	if FileAccess.file_exists(song_file):
		var song = Chart._read_json(song_file)
		if song is Dictionary:
			for info in song.get("InstrumentParts", []):
				if PLAYABLE.any(func(p): return Chart.is_type(info, p[0], p[1])):
					found.append({
						"id": "%s/%s" % [dir.trim_prefix(root).trim_prefix("/"), info.get("InstrumentName", "")],
						"name": "%s - %s (%s)" % [song.get("ArtistName", "?"), song.get("SongName", "?"), info.get("InstrumentName", "?")],
						"load": Chart.from_open_song_chart.bind(dir, song, info)})
		return
	if depth > 0:
		for sub in DirAccess.get_directories_at(dir):
			_scan_dir(dir.path_join(sub), depth - 1, found)
