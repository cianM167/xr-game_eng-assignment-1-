class_name FlatMenu
extends PanelContainer
## Mouse menu for the monitor: song list and practice settings. Shown whenever nothing is playing.
## Built in code; nothing takes keyboard focus, so the shortcuts in hud.gd always work.

var session: Session
var songs := ItemList.new()

var _captions := {}                     # Button -> Callable returning its text
var _rows := VBoxContainer.new()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	offset_left = -440.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.04, 0.07, 0.92)
	style.set_content_margin_all(14.0)
	add_theme_stylebox_override("panel", style)
	add_child(_rows)

	var title := Label.new()
	title.text = "Songs"
	title.add_theme_font_size_override("font_size", 22)
	_rows.add_child(title)
	songs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	songs.focus_mode = Control.FOCUS_NONE
	songs.item_selected.connect(func(i: int): session.load_song(i))
	songs.item_activated.connect(_play_song)
	_rows.add_child(songs)

	var hw := session.hw
	var judge := session.judge
	_row([[hw.toggle_pause, func(): return "Resume" if hw.paused else "Play"], [hw.start, func(): return "From the start"]])
	_row([[func(): hw.set_tempo(hw.tempo - 0.1), func(): return "Slower"],
		[func(): hw.set_tempo(1.0), func(): return "Speed %.0f%%" % (hw.tempo * 100.0)],
		[func(): hw.set_tempo(hw.tempo + 0.1), func(): return "Faster"]])
	_row([[func(): hw.change_section(-1), func(): return "<"],
		[func(): hw.change_section(1), func(): return hw.section_name()],
		[func(): hw.change_section(1), func(): return ">"]])
	_row([[func(): hw.loop = not hw.loop, func(): return "Loop: " + _on(hw.loop)],
		[func(): hw.set_metronome(not hw.metronome), func(): return "Metronome: " + _on(hw.metronome)],
		[session.next_level, func(): return "Level: " + Chart.LEVELS[session.level]]])
	_row([[func(): session.tuner = not session.tuner, func(): return "Tuner: " + _on(session.tuner)],
		[session.calibrator.start, func(): return "Listening..." if session.calibrator.running else "Calibrate timing"],
		[judge.next_device, func(): return "Next input"]])
	_row([[func(): OS.shell_open(ProjectSettings.globalize_path(SongLibrary.root)), func(): return "Open songs folder"],
		[_rescan, func(): return "Refresh songs"]])


func fill() -> void:
	songs.clear()
	for e in session.entries:
		songs.add_item(e.name)
	highlight(session.current)


func highlight(i: int) -> void:
	if i < songs.item_count:
		songs.select(i)                 # doesn't emit item_selected
		songs.ensure_current_is_visible()


func _process(_dt: float) -> void:
	visible = not session.is_playing()
	if visible:
		for b: Button in _captions:
			b.text = _captions[b].call()


func _play_song(i: int) -> void:
	if session.load_song(i):
		session.hw.start()


func _rescan() -> void:
	session.open()
	fill()


func _row(buttons: Array) -> void:
	var row := HBoxContainer.new()
	for spec: Array in buttons:
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.clip_text = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.y = 34.0
		b.pressed.connect(spec[0])
		_captions[b] = spec[1]
		row.add_child(b)
	_rows.add_child(row)


func _on(value: bool) -> String:
	return "on" if value else "off"
