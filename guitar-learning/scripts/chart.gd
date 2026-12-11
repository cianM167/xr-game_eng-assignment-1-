class_name Chart
extends RefCounted
## One playable instrument part: notes, beats, sections, tuning, audio file.
## Reads OpenSongChart folders (github.com/mikeoliphant/OpenSongChart) or builds an exercise.

const GUITAR_OPEN: Array[int] = [40, 45, 50, 55, 59, 64]    # MIDI: E2 A2 D3 G3 B3 E4
const BASS_OPEN: Array[int] = [28, 33, 38, 43]              # E1 A1 D2 G2
const NOTE_NAMES := ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
const CHORD_EPS := 0.01                 # notes this close in time are struck together
## Natural harmonics sound at these semitones above the open string, not at the fret's own pitch.
const HARMONIC_SEMITONES := {12: 12, 7: 19, 19: 19, 5: 24, 24: 24, 4: 28, 9: 28, 16: 28}

var title := ""
var artist := ""
var part := ""
var audio_path := ""                    # "" = no audio, play against the wall clock
var is_bass := false
var open_strings: Array[int] = GUITAR_OPEN.duplicate()      # actual pitch of each open string, MIDI
var cents := 0.0                        # recording's tuning relative to A440
var notes: Array[Dictionary] = []       # see add_note()
var groups: Array[Dictionary] = []      # struck together: {t, notes: indices, midi, name, legato, muted}
var beats: Array[Dictionary] = []       # [{t, measure: bool}]
var sections: Array[Dictionary] = []    # [{name, from, to}]
var end_time := 0.0
var longest := 0.0                      # longest sustain
var error := ""


## string 0 = lowest. `hand` = lowest fret of the hand position (-1 unknown), `slide` = target fret (-1 none).
## `cont` = continuation of an earlier note: draw its sustain, but it isn't struck again.
## `bend` = points (song time, cents above the fret's pitch), straight lines in between.
func add_note(t: float, string: int, fret: int, length := 0.0, extra := {}) -> void:
	var n := {"t": t, "string": string, "fret": fret, "len": length, "slide": -1, "hand": -1,
		"legato": false, "muted": false, "harmonic": false, "cont": false, "palm": false, "vibrato": false,
		"bend": PackedVector2Array(), "mark": "", "chord": ""}
	n.merge(extra, true)
	n.midi = open_strings[string] + fret
	if n.harmonic:
		n.midi = open_strings[string] + HARMONIC_SEMITONES.get(fret, fret)
	notes.append(n)


## Cents a note should be bent up by at time `t`.
static func bend_at(n: Dictionary, t: float) -> float:
	var points: PackedVector2Array = n.bend
	var before := Vector2(n.t, 0.0)
	for p in points:
		if t < p.x:
			return lerpf(before.y, p.y, (t - before.x) / (p.x - before.x)) if t > before.x else before.y
		before = p
	return before.y if not points.is_empty() else 0.0


static func bend_peak(n: Dictionary) -> float:
	var most := 0.0
	for p: Vector2 in n.bend:
		most = maxf(most, p.y)
	return most


## How players say it: 200 cents (two frets) is a full bend.
static func bend_name(cents_up: float) -> String:
	var quarters := roundi(cents_up / 50.0)
	if quarters <= 0:
		return ""
	if quarters == 4:
		return "full"
	@warning_ignore("integer_division")
	var whole := quarters / 4
	return (str(whole) if whole > 0 else "") + ["", "\u00bc", "\u00bd", "\u00be"][quarters % 4]


## Sort and derive groups, sections and end time. Call after the last add_note().
func finish() -> void:
	notes.sort_custom(func(a, b): return a.t < b.t)
	beats.sort_custom(func(a, b): return a.t < b.t)
	groups.clear()
	for i in notes.size():
		var n := notes[i]
		longest = maxf(longest, n.len)
		end_time = maxf(end_time, n.t + n.len)
		if n.cont:
			continue
		if groups.is_empty() or n.t - groups[-1].t > CHORD_EPS:
			groups.append({"t": n.t, "notes": PackedInt32Array(), "midi": PackedInt32Array(),
				"name": "", "legato": true, "muted": true, "palm": false, "low": 0.0, "high": 0.0})
		var g := groups[-1]
		g.notes.append(i)
		if not n.muted:
			g.midi.append(n.midi)
			g.muted = false
		g.legato = g.legato and n.legato
		g.palm = g.palm or n.palm
		# Where the pitch may be besides the fret's own, in semitones: bends and slides move it.
		g.high = maxf(g.high, bend_peak(n) / 100.0)
		if n.slide > 0:
			g.low = minf(g.low, n.slide - n.fret)
			g.high = maxf(g.high, n.slide - n.fret)
		if n.vibrato:
			g.high = maxf(g.high, 0.5)
		if n.chord != "":
			g.name = n.chord
	if sections.is_empty():
		_make_sections()


func name_line() -> String:
	var who := "%s - %s" % [artist, title] if artist != "" else title
	return "%s (%s)" % [who, part] if part != "" else who


func tuning_name() -> String:
	var standard := BASS_OPEN if is_bass else GUITAR_OPEN
	if open_strings == standard:
		return "E standard"
	var names := PackedStringArray()
	for m in open_strings:
		names.append(NOTE_NAMES[posmod(m, 12)])
	return " ".join(names)


static func midi_name(m: int) -> String:
	return "%s%d" % [NOTE_NAMES[posmod(m, 12)], floori(m / 12.0) - 1]


## No section info in the chart: cut it every 8 measures.
func _make_sections() -> void:
	var starts: Array[float] = []
	var measures := 0
	for b in beats:
		if b.measure:
			if measures % 8 == 0 and b.t < end_time:
				starts.append(b.t)
			measures += 1
	for i in starts.size():
		var to := starts[i + 1] if i + 1 < starts.size() else end_time + 0.01
		sections.append({"name": "bars %d-%d" % [i * 8 + 1, i * 8 + 8], "from": starts[i], "to": to})


# --- OpenSongChart -----------------------------------------------------------------------------

## `info` is one entry of song.json's InstrumentParts, `song` the whole file.
static func from_open_song_chart(dir: String, song: Dictionary, info: Dictionary) -> Chart:
	var c := Chart.new()
	c.title = song.get("SongName", dir.get_file())
	c.artist = song.get("ArtistName", "")
	c.part = info.get("InstrumentName", "")
	c.is_bass = is_type(info, "BassGuitar", 2)
	c.open_strings = (BASS_OPEN if c.is_bass else GUITAR_OPEN).duplicate()
	var tuning = info.get("Tuning")
	if tuning is Dictionary and tuning.get("StringSemitoneOffsets") is Array:
		var offsets: Array = tuning.StringSemitoneOffsets
		for s in mini(offsets.size(), c.open_strings.size()):
			c.open_strings[s] += int(offsets[s])
	# Some charts shift a whole octave this way (low basses); detection folds octaves anyway.
	var off := float(song.get("A440CentsOffset", 0.0))
	c.cents = off - 1200.0 * roundf(off / 1200.0)

	var audio: String = info.get("SongAudio", "")
	c.audio_path = dir.path_join(audio if audio != "" else "song.ogg")
	if not FileAccess.file_exists(c.audio_path):
		c.audio_path = ""

	var arrangement = _read_json(dir.path_join("arrangement.json"))
	if arrangement is Dictionary:
		for b in arrangement.get("Beats", []):
			c.beats.append({"t": float(b.get("TimeOffset", 0.0)), "measure": bool(b.get("IsMeasure", false))})

	var data = _read_json(dir.path_join(c.part + ".json"))
	if not data is Dictionary:
		c.error = "Can't read %s.json" % c.part
		return c
	for s in data.get("Sections", []):
		c.sections.append({"name": s.get("Name", "section"),
			"from": float(s.get("StartTime", 0.0)), "to": float(s.get("EndTime", 0.0))})
	var chords: Array = data.get("Chords", [])
	var capo := int(info.get("CapoFret", 0))
	for n in data.get("Notes", []):
		c._add_event(n, chords, capo)
	c.finish()
	if c.groups.is_empty():
		c.error = "%s has no playable notes" % c.part
	return c


static func is_type(info: Dictionary, name: String, number: int) -> bool:
	var type = info.get("InstrumentType")
	return type == name if type is String else type != null and int(type) == number


## The format omits integers that are -1, so every missing int means -1 (a missing Fret is NOT open).
func _add_event(n: Dictionary, chords: Array, capo: int) -> void:
	var tech := {}
	for name: String in str(n.get("Techniques", "")).split(",", false):
		tech[name.strip_edges()] = true
	var extra := {
		"slide": int(n.get("SlideFret", -1)),
		"hand": int(n.get("HandFret", -1)),
		"legato": tech.has("HammerOn") or tech.has("PullOff") or tech.has("Tap"),
		"muted": tech.has("FretHandMute"),
		"harmonic": tech.has("Harmonic"),
		"cont": tech.has("Continued"),
		"palm": tech.has("PalmMute"),
		"vibrato": tech.has("Vibrato"),
		"mark": _mark(tech),
	}
	var bend := PackedVector2Array()
	var offsets = n.get("CentsOffsets")
	if offsets is Array:
		for o in offsets:
			bend.append(Vector2(float(o.get("TimeOffset", 0.0)), float(o.get("Cents", 0.0))))
	extra.bend = bend
	var t := float(n.get("TimeOffset", 0.0))
	var length := float(n.get("TimeLength", 0.0))
	var chord_id := int(n.get("ChordID", -1))
	if tech.has("Chord") and chord_id >= 0 and chord_id < chords.size():
		if tech.has("ChordNote"):
			return                      # its notes follow as separate events
		var chord: Dictionary = chords[chord_id]
		extra.chord = str(chord.get("Name", ""))
		extra.slide = -1
		var frets: Array = chord.get("Frets", [])
		for s in frets.size():
			_add_checked(t, s, int(frets[s]), length, extra, capo)
	else:
		_add_checked(t, int(n.get("String", -1)), int(n.get("Fret", -1)), length, extra, capo)


func _add_checked(t: float, string: int, fret: int, length: float, extra: Dictionary, capo: int) -> void:
	if fret < 0 or string < 0 or string >= open_strings.size():
		return
	add_note(t, string, fret, length, extra)
	if fret == 0 and capo > 0:
		notes[-1].midi += capo          # "open" rings at the capo


## Short technique marker shown next to the fret number.
static func _mark(tech: Dictionary) -> String:
	for pair in [["FretHandMute", "x"], ["PalmMute", "PM"], ["HammerOn", "H"], ["PullOff", "P"], ["Tap", "T"],
			["Bend", "b"], ["PinchHarmonic", "PH"], ["Harmonic", "o"], ["Tremolo", "tr"], ["Vibrato", "~"], ["Slide", "/"]]:
		if tech.has(pair[0]):
			return pair[1]
	return ""


static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		push_warning("%s line %d: %s" % [path, json.get_error_line(), json.get_error_message()])
		return null
	return json.data


## Hand-written chart: a list of {t, string, fret[, len]} or {"notes": [...], "beats": [...]}.
static func from_simple(path: String, audio: String) -> Chart:
	var c := Chart.new()
	c.title = "My test chart"
	var data = _read_json(path)
	if data is Array:
		data = {"notes": data}
	if not data is Dictionary:
		c.error = "Can't read %s" % path
		return c
	for n in data.get("notes", []):
		c._add_checked(float(n.get("t", 0.0)), int(n.get("string", -1)), int(n.get("fret", -1)), float(n.get("len", 0.0)), {}, 0)
	for b in data.get("beats", []):
		c.beats.append({"t": float(b.get("t", 0.0)), "measure": bool(b.get("measure", false))})
	c.audio_path = audio if FileAccess.file_exists(audio) else ""
	c.finish()
	return c


# --- Difficulty --------------------------------------------------------------------------------

const LEVELS := ["Easy", "Medium", "Full"]
const LEVEL_GAP := [0.6, 0.25]          # s between notes kept, at least
const LEVEL_STRINGS := [2, 3]           # strings kept of a chord, lowest first


## Easier version with fewer notes. Keeps the ones on the beat, since those carry the tune.
func thinned(level: int) -> Chart:
	if level >= LEVELS.size() - 1:
		return self
	var order := range(groups.size())
	var beat_times := PackedFloat64Array()
	for b in beats:
		beat_times.append(b.t)
	var weight := PackedInt32Array()
	for g in groups:
		weight.append(_beat_weight(g.t, beat_times) - (1 if g.legato else 0))
	order.sort_custom(func(a, b): return weight[a] > weight[b] if weight[a] != weight[b] else a < b)
	var kept := PackedFloat64Array()    # sorted times
	var keep := {}
	for i: int in order:
		var t: float = groups[i].t
		var at := kept.bsearch(t)
		if (at > 0 and t - kept[at - 1] < LEVEL_GAP[level] - CHORD_EPS) \
				or (at < kept.size() and kept[at] - t < LEVEL_GAP[level] - CHORD_EPS):
			continue
		kept.insert(at, t)
		var strings := Array(groups[i].notes)
		strings.sort_custom(func(a, b): return notes[a].string < notes[b].string)
		for n in strings.slice(0, LEVEL_STRINGS[level]):
			keep[n] = true

	var c := Chart.new()
	for field in ["title", "artist", "part", "audio_path", "is_bass", "open_strings", "cents", "beats", "sections"]:
		c.set(field, get(field))
	var sounding := {}                  # string -> was its last struck note kept?
	for i in notes.size():
		if not notes[i].cont:
			sounding[notes[i].string] = keep.has(i)
		if sounding.get(notes[i].string, false):
			var n := notes[i].duplicate()
			n.legato = false            # the note it was hammered from may be gone
			c.notes.append(n)
	c.finish()
	return c


## 3 = start of a measure, 2 = on a beat, 1 = halfway between beats, 0 = anywhere else.
func _beat_weight(t: float, beat_times: PackedFloat64Array) -> int:
	var at := beat_times.bsearch(t)
	for i in [at - 1, at]:
		if i >= 0 and i < beats.size() and absf(beats[i].t - t) < 0.03:
			return 3 if beats[i].measure else 2
	if at > 0 and at < beats.size() and absf((beats[at - 1].t + beats[at].t) * 0.5 - t) < 0.03:
		return 1
	return 0


# --- Metronome ---------------------------------------------------------------------------------

const CLICK_RATE := 22050
const CLICK_SECONDS := 0.03


## Clicks on every beat as one long sound. Played together with the song by the same player, so it
## can't drift, and it slows down with it.
func click_track() -> AudioStreamWAV:
	if beats.is_empty():
		return null
	var data := PackedByteArray()
	data.resize(int((maxf(beats[-1].t, 0.0) + 0.5) * CLICK_RATE) * 2)
	for b in beats:
		if b.t < 0.0:
			continue
		var first := int(b.t * CLICK_RATE)
		var hz := 1760.0 if b.measure else 1175.0
		for i in int(CLICK_SECONDS * CLICK_RATE):
			var fade := 1.0 - i / (CLICK_SECONDS * CLICK_RATE)
			data.encode_s16((first + i) * 2, int(sin(TAU * hz * i / CLICK_RATE) * fade * fade * 12000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = CLICK_RATE
	wav.data = data
	return wav


# --- Built-in exercises ------------------------------------------------------------------------

const EXERCISES := ["Pentatonic walk", "Open chords", "Same note, steady picking", "Slides and held notes", "Bends"]
## Frets per string, low to high, -1 = not played.
const CHORD_SHAPES := {
	"Em": [0, 2, 2, 0, 0, 0], "G": [3, 2, 0, 0, 0, 3], "D": [-1, -1, 0, 2, 3, 2],
	"C": [-1, 3, 2, 0, 1, 0], "Am": [-1, 0, 2, 2, 1, 0], "E5": [0, 2, 2, -1, -1, -1], "A5": [-1, 0, 2, 2, -1, -1],
}


static func exercise(which: int) -> Chart:
	var c := Chart.new()
	c.title = EXERCISES[which]
	c.artist = "Exercise"
	var t := 3.0
	match which:
		0:  # E minor pentatonic, open position, up and down, 2 notes per beat
			var riff := [[0, 0], [0, 3], [1, 0], [1, 2], [2, 0], [2, 2],
				[3, 0], [3, 2], [4, 0], [4, 3], [5, 0], [5, 3]]
			for rep in 4:
				var seq: Array = riff.duplicate()
				if rep % 2 == 1:
					seq.reverse()
				for sf in seq:
					c.add_note(t, sf[0], sf[1], 0.0, {"hand": 1})
					t += 0.5
		1:  # two strums per chord
			for rep in 2:
				for name: String in ["Em", "G", "D", "C", "Am", "Em", "E5", "A5"]:
					for strum in 2:
						for s in 6:
							if CHORD_SHAPES[name][s] >= 0:
								c.add_note(t, s, CHORD_SHAPES[name][s], 0.8 if strum == 1 else 0.0, {"chord": name, "hand": 1})
						t += 1.0
		2:  # quarter notes, then eighths
			for fret: int in [5, 7, 5, 8]:
				for i in 4:
					c.add_note(t, 1, fret, 0.0, {"hand": 5})
					t += 1.0
				for i in 8:
					c.add_note(t, 1, fret, 0.0, {"hand": 5})
					t += 0.5
		3:
			for rep in 4:
				c.add_note(t, 2, 5, 1.5, {"slide": 7, "hand": 5, "mark": "/"})
				c.add_note(t + 2.0, 3, 5, 1.5, {"hand": 5})
				c.add_note(t + 4.0, 3, 7, 0.4, {"hand": 5})
				c.add_note(t + 4.5, 3, 5, 0.4, {"hand": 5, "legato": true, "mark": "P"})
				c.add_note(t + 5.0, 2, 7, 2.5, {"hand": 5})
				t += 8.0
		4:  # half and full bends on the G and B strings, held, and one released again
			for rep in 2:
				for b: Array in [[3, 7, 100.0], [3, 7, 200.0], [4, 8, 100.0], [4, 8, 200.0]]:
					c.add_note(t, b[0], b[1], 0.8, {"hand": 5})         # the plain note first, to compare
					c.add_note(t + 1.0, b[0], b[1], 1.8, {"hand": 5, "mark": "b",
						"bend": PackedVector2Array([Vector2(t + 1.4, b[2])])})
					t += 4.0
				c.add_note(t, 3, 7, 2.4, {"hand": 5, "mark": "b", "bend": PackedVector2Array([
					Vector2(t + 0.5, 200.0), Vector2(t + 1.5, 200.0), Vector2(t + 2.0, 0.0)])})
				t += 4.0
	var i := -3                         # three beats of count-in
	while 3.0 + i < t + 2.0:            # 60 BPM, 4/4
		c.beats.append({"t": 3.0 + i, "measure": posmod(i, 4) == 0})
		i += 1
	c.finish()
	return c
