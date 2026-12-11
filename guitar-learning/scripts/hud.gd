extends CanvasLayer
## Status text and keyboard controls. The same text goes to a 2D label on the monitor and a
## Label3D in the headset. The keyboard works in both.

@export var session: Session
@export var readout: Label3D
@export var left: XRHand
@export var right: XRHand
@export var matcher: NeckMatcher
@export var follower: NeckFollower
@onready var _label: Label = $Label
@onready var _songs: Label = $Songs

const KEYS := """[Space] play/pause   [R] restart   [Esc] quit
[Up/Down] pick song   [Enter] load
[- / =] tempo   [, / .] section   [L] loop
[T] tuner   [F] flip strings   [A] autoplay   [I] next input device
[ [ / ] ] latency   [C] set latency from my timing"""
const LIST_ROWS := 14

var _cursor := 0                        # highlighted row in the song list

@onready var hw: Highway = session.hw
@onready var judge: NoteJudge = session.judge


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed:
		return
	match key.keycode:                  # these may repeat while held
		KEY_UP:
			_move_cursor(-1)
		KEY_DOWN:
			_move_cursor(1)
		KEY_PAGEUP:
			_move_cursor(-LIST_ROWS)
		KEY_PAGEDOWN:
			_move_cursor(LIST_ROWS)
		KEY_MINUS:
			hw.set_tempo(hw.tempo - 0.1)
		KEY_EQUAL:
			hw.set_tempo(hw.tempo + 0.1)
		KEY_BRACKETLEFT:
			judge.set_latency(judge.input_latency - 0.005)
		KEY_BRACKETRIGHT:
			judge.set_latency(judge.input_latency + 0.005)
	if key.echo:
		return
	match key.keycode:
		KEY_SPACE:
			hw.toggle_pause()
		KEY_R:
			hw.start()
		KEY_ENTER, KEY_KP_ENTER:
			if session.load_song(_cursor):
				hw.start()
		KEY_COMMA:
			hw.change_section(-1)
		KEY_PERIOD:
			hw.change_section(1)
		KEY_L:
			hw.loop = not hw.loop
		KEY_F:
			hw.set_layout(hw.scale_length, hw.string_spacing, not hw.low_string_on_top)
			if visible:                 # in XR the placement file remembers it
				Settings.write("flat_low_string_on_top", hw.low_string_on_top)
		KEY_T:
			session.tuner = not session.tuner
		KEY_A:
			judge.autoplay = not judge.autoplay
		KEY_I:
			judge.next_device()
		KEY_C:
			judge.auto_latency()
		KEY_ESCAPE:
			get_tree().quit()


func _move_cursor(step: int) -> void:
	hw.pause()
	_cursor = clampi(_cursor + step, 0, session.entries.size() - 1)


func _process(_dt: float) -> void:
	var lines := PackedStringArray()
	if session.tuner:
		lines.append(_tuner_text())
	elif session.is_playing():
		_playing_text(lines)
	else:
		_stopped_text(lines)

	if visible:
		_songs.visible = not session.is_playing()
		if _songs.visible:
			lines.append("\n" + KEYS)
			_songs.text = _song_list()
		else:
			_cursor = session.current
		_label.text = "\n".join(lines)
	else:
		var prompt := matcher.prompt()
		if prompt != "":
			lines.insert(0, prompt + "\n")
		lines.append("hands: left %s  right %s   neck: %s" % [
			"ok" if left.tracked else "--", "ok" if right.tracked else "--", follower.status()])
		readout.text = "\n".join(lines)


func _playing_text(lines: PackedStringArray) -> void:
	if judge.input == null:
		lines.append("NO AUDIO INPUT - autoplay only")
	var g := judge.next_group()
	lines.append("next: %s" % (_group_text(g) if not g.is_empty() else "-"))
	lines.append("%.0f%%   streak %d   hits %d   misses %d" % [judge.accuracy(), judge.streak, judge.hits, judge.misses])
	var extras := PackedStringArray()
	if hw.tempo != 1.0:
		extras.append("%.0f%% speed" % (hw.tempo * 100.0))
	if hw.section >= 0:
		extras.append(hw.section_name())
	if hw.loop:
		extras.append("loop")
	if judge.autoplay:
		extras.append("AUTOPLAY")
	if not extras.is_empty():
		lines.append("   ".join(extras))


func _stopped_text(lines: PackedStringArray) -> void:
	lines.append(hw.chart.name_line())
	lines.append("tuning: %s%s   best: %.0f%%" % [hw.chart.tuning_name(),
		" %+.0f cents" % hw.chart.cents if absf(hw.chart.cents) >= 1.0 else "", session.best()])
	lines.append("%s   speed %.0f%%   loop %s%s" % [hw.section_name(), hw.tempo * 100.0,
		"on" if hw.loop else "off", "   AUTOPLAY" if judge.autoplay else ""])
	if hw.paused:
		lines.append("PAUSED   %.0f%%   hits %d   misses %d" % [judge.accuracy(), judge.hits, judge.misses])
	if session.message != "":
		lines.append("\n" + session.message)
	lines.append("")
	if judge.input == null:
		lines.append("NO AUDIO INPUT (extension not built or device failed, see Output)")
	else:
		lines.append("input: %s  %s" % [judge.input.device_name(), _level_bar()])
		lines.append("heard: %s" % _heard())
	var e := judge.timing_error()
	lines.append("latency %d ms%s" % [roundi(judge.input_latency * 1000.0),
		"" if is_nan(e) else "   you play %d ms %s" % [roundi(absf(e) * 1000.0), "late" if e > 0 else "early"]])


## Nearest open string of the song's tuning and how far off it is.
func _tuner_text() -> String:
	var midi := judge.precise_midi()
	var title := "TUNER   %s" % hw.chart.tuning_name()
	if midi < 0.0:
		return "%s\npluck one string   %s\n " % [title, _level_bar()]
	var open := hw.chart.open_strings
	var s := 0
	for i in open.size():
		if absf(midi - open[i]) < absf(midi - open[s]):
			s = i
	var off := (midi - open[s]) * 100.0
	var needle := clampi(roundi(off / 5.0), -10, 10) + 10
	var dial := ""
	for i in 21:
		dial += "O" if i == needle else ("|" if i == 10 else "-")
	var advice := "in tune" if absf(off) < 4.0 else ("tune up" if off < 0 else "tune down")
	return "%s\nstring %d (%s)   %+.0f cents   %s\n[%s]" % [
		title, open.size() - s, Chart.midi_name(open[s]), off, advice, dial]


func _group_text(g: Dictionary) -> String:
	if g.name != "":
		return g.name
	var parts := PackedStringArray()
	for i in g.notes:
		var n := hw.notes[i]
		parts.append("%s string %d fret %d" % [Chart.midi_name(n.midi), hw.string_count - n.string, n.fret])
	return " + ".join(parts) if parts.size() < 3 else "%d strings" % parts.size()


func _heard() -> String:
	var midi := judge.detected_midi()
	if midi < 0.0:
		return "-"
	return "%s %+d cents" % [Chart.midi_name(roundi(midi)), roundi((midi - roundf(midi)) * 100.0)]


## Loudness from -70 dB to 0, with "!" where sound starts to count.
func _level_bar() -> String:
	if judge.input == null:
		return ""
	var level := _bar_position(judge.input.level())
	var gate := _bar_position(judge.input.gate())
	var bar := ""
	for i in 36:
		bar += "!" if i == gate else ("|" if i < level else ".")
	return "[%s]%s" % [bar, " TOO LOUD" if judge.input.level() > 0.5 else ""]


func _bar_position(level: float) -> int:
	return clampi(roundi((linear_to_db(maxf(level, 0.00001)) + 70.0) / 2.0), 0, 35)


func _song_list() -> String:
	var n := session.entries.size()
	var from := clampi(_cursor - LIST_ROWS / 2, 0, maxi(0, n - LIST_ROWS))
	var rows := PackedStringArray(["SONGS  %d/%d" % [_cursor + 1, n]])
	for i in range(from, mini(from + LIST_ROWS, n)):
		rows.append("%s %s" % [">" if i == _cursor else "  ", session.entries[i].name.left(48)])
	return "\n".join(rows)
