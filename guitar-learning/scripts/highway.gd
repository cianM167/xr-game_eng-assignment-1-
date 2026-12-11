class_name Highway
extends Node3D
## Chart being played, song clock and shared layout.
## Coordinates: x = along the neck (fret), y = string, z = time (-z is future). Strike line is at z = 0.

signal chart_changed                    # different song: layers resize their MultiMeshes
signal layout_changed                   # neck length / string layout changed: rebuild static geometry
signal jumped                           # song time moved other than by playing: layers reset their cursors
signal restarted                        # new attempt: scores reset
signal completed                        # reached the end of the song / section

@export var player: AudioStreamPlayer
@export var scale_length := 0.648       # metres (25.5"). Real fret spacing so it maps onto a real neck in XR.
@export var fret_count := 24
@export var string_spacing := 0.05
@export var speed := 4.0                # metres of highway per song-second
@export var look_ahead := 3.0           # seconds of notes visible
@export var low_string_on_top := true     # as you see your own guitar, looking down at it

const STRING_COLORS: Array[Color] = [   # low E -> high e
	Color("e8343a"), Color("f2d434"), Color("3a9ef2"),
	Color("f29a2e"), Color("3ad16a"), Color("b05af2"),
]
const RUN_UP := 2.0                     # s of highway before the first note of a song or section
const RESUME_REWIND := 1.5              # s to go back when unpausing
const TARGET_AHEAD := 1.5                # s before a note that its place on the board lights up
const TAIL := 1.5                       # s after the last note before it counts as finished
const STEER_TIME := 0.5                 # s over which the song clock settles onto the audio clock
const SNAP := 0.25                       # s of error beyond which it jumps instead
const MIN_TEMPO := 0.4
const MAX_TEMPO := 1.2

enum { PENDING, HIT, MISS, SKIPPED }    # `results`; SKIPPED = not judged (other section, continued notes)

var chart: Chart
var notes: Array[Dictionary] = []       # = chart.notes
var string_count := 6
var results := PackedByteArray()        # per note, written by NoteJudge

var running := false                    # started and not finished (may be paused)
var paused := false
var tempo := 1.0
var section := -1                       # index into chart.sections, -1 = whole song
var loop := false

var metronome := true

var _click_index := -1
var _position := 0.0                    # song time while stopped or paused
var _anchor_song := 0.0                 # wall clock: song time at _anchor_usec
var _anchor_usec := 0
var _audio_live := false                # clock comes from the audio player
var _audio_waiting := false             # run-up before 0:00, audio starts when we get there
var _pitch_fix: AudioEffectPitchShift
var _bus := -1
var _output_latency := 0.0
var _latency_expires := 0


func _enter_tree() -> void:
	# Load here, not in _ready: children's _ready runs BEFORE the parent's, and they
	# read the chart there. _enter_tree runs parent-first.
	if chart == null:
		_use(Chart.exercise(0))


func _ready() -> void:
	# Slowing playback down also lowers its pitch; this effect on the song's own bus shifts it back.
	_bus = AudioServer.bus_count
	AudioServer.add_bus(_bus)
	AudioServer.set_bus_name(_bus, "Song")
	_pitch_fix = AudioEffectPitchShift.new()
	AudioServer.add_bus_effect(_bus, _pitch_fix)
	AudioServer.set_bus_effect_enabled(_bus, 0, false)
	player.bus = "Song"
	player.finished.connect(_on_audio_finished)


func _exit_tree() -> void:
	if _bus >= 0:
		AudioServer.remove_bus(AudioServer.get_bus_index("Song"))
		_bus = -1


func _process(_dt: float) -> void:
	if not running or paused:
		return
	var t := song_time()
	# Start the audio early by its own latency so what you HEAR lines up with the highway.
	if _audio_waiting and t >= -_audio_delay() * tempo:
		_anchor_song = t
		_anchor_usec = Time.get_ticks_usec()
		_audio_waiting = false
		_audio_live = true
		player.play()
	if t > region().y + TAIL * tempo:
		if loop:
			start()
		else:
			_position = t
			running = false
			player.stop()
			completed.emit()


# --- Song and transport ------------------------------------------------------------------------

func load_chart(c: Chart) -> void:
	player.stop()
	running = false
	paused = false
	section = -1
	_position = 0.0
	_use(c)
	_make_stream()
	chart_changed.emit()
	layout_changed.emit()               # string count may differ
	jumped.emit()


func _use(c: Chart) -> void:
	chart = c
	notes = c.notes
	string_count = c.open_strings.size()
	_reset_results()


## Song and metronome as one stream, so they share one clock.
func _make_stream() -> void:
	var parts: Array[AudioStream] = []
	var song: AudioStream = AudioStreamOggVorbis.load_from_file(chart.audio_path) if chart.audio_path != "" else null
	if song:
		parts.append(song)
	var clicks := chart.click_track()
	if clicks:
		parts.append(clicks)
	player.stream = null
	if parts.is_empty():
		return
	var both := AudioStreamSynchronized.new()
	both.stream_count = parts.size()
	for i in parts.size():
		both.set_sync_stream(i, parts[i])
	player.stream = both
	_click_index = parts.size() - 1 if clicks else -1
	set_metronome(Settings.read(_metronome_key(), song == null))


func set_metronome(on: bool) -> void:
	metronome = on
	Settings.write(_metronome_key(), on)
	if player.stream and _click_index >= 0:
		player.stream.set_sync_stream_volume(_click_index, 0.0 if on else -80.0)


## Remembered separately: you usually want clicks in an exercise but not over a song.
func _metronome_key() -> String:
	return "metronome_song" if chart.audio_path != "" else "metronome_exercise"


## Play the song, or just the chosen section, from its start.
func start() -> void:
	_reset_results()
	running = true
	paused = false
	restarted.emit()
	_play_from(region().x)


func toggle_pause() -> void:
	if not running:
		start()
	elif paused:
		paused = false
		_play_from(maxf(_position - RESUME_REWIND * tempo, region().x))
	else:
		pause()


func pause() -> void:
	if running and not paused:
		_position = song_time()
		paused = true
		player.stop()


func set_tempo(value: float) -> void:
	var t := song_time()
	tempo = clampf(snappedf(value, 0.05), MIN_TEMPO, MAX_TEMPO)
	player.pitch_scale = tempo
	_pitch_fix.pitch_scale = 1.0 / tempo
	AudioServer.set_bus_effect_enabled(_bus, 0, tempo != 1.0)
	if running and not paused:
		_play_from(t)


## Step through: whole song, section 1, section 2, ... Stops playback so you can look first.
func change_section(step: int) -> void:
	section = wrapi(section + 1 + step, 0, chart.sections.size() + 1) - 1
	player.stop()
	running = false
	paused = false
	_reset_results()
	_position = region().x
	jumped.emit()


## A note or chord in words.
func describe(g: Dictionary) -> String:
	if g.name != "":
		return g.name
	var parts := PackedStringArray()
	for i in g.notes:
		var n := notes[i]
		parts.append("%s string %d fret %d" % [Chart.midi_name(n.midi), string_count - n.string, n.fret])
	return " + ".join(parts) if parts.size() < 3 else "%d strings" % parts.size()


func section_name() -> String:
	return "whole song" if section < 0 else chart.sections[section].name


## (start, end) of what's being played, in song time, including the run-up.
func region() -> Vector2:
	if section >= 0:
		return Vector2(chart.sections[section].from - RUN_UP, chart.sections[section].to)
	var first: float = notes[0].t if not notes.is_empty() else 0.0
	return Vector2(minf(0.0, first - RUN_UP), chart.end_time)


func _reset_results() -> void:
	results.resize(notes.size())
	results.fill(PENDING)
	for i in notes.size():
		if notes[i].cont or (section >= 0 and not (notes[i].t >= chart.sections[section].from and notes[i].t < chart.sections[section].to)):
			results[i] = SKIPPED


func _play_from(t: float) -> void:
	player.stop()
	_anchor_song = t
	_anchor_usec = Time.get_ticks_usec()
	var has_audio := player.stream != null and t < player.stream.get_length()
	_audio_waiting = has_audio and t < 0.0
	_audio_live = has_audio and t >= 0.0
	if _audio_live:
		player.play(t)
		_anchor_song = t - _audio_delay() * tempo   # not audible yet
	jumped.emit()


## Audio ended before the chart did: carry on with the wall clock from there.
func _on_audio_finished() -> void:
	if _audio_live:
		song_time()                     # bring the anchor up to now
		_audio_live = false


## Song time in seconds. Follows the audio when there is any, the wall clock otherwise.
func song_time() -> float:
	if not running or paused:
		return _position
	var usec := Time.get_ticks_usec()
	var elapsed := (usec - _anchor_usec) / 1_000_000.0 * tempo
	if not _audio_live:
		return _anchor_song + elapsed
	# The audio clock is right on average but jittery (mixing isn't perfectly regular), which would
	# make the notes stutter. So run on the wall clock and steer it gently towards the audio.
	var error := audio_time() - (_anchor_song + elapsed)
	if absf(error) > SNAP:
		_anchor_song = audio_time()
	else:
		var pull := error * (1.0 - exp(-elapsed / (STEER_TIME * tempo)))
		_anchor_song += elapsed + clampf(pull, -0.5 * elapsed, 0.5 * elapsed)    # never runs backwards
	_anchor_usec = usec
	return _anchor_song


## What you're hearing right now, straight from the audio server.
func audio_time() -> float:
	# playback_position only advances per mix chunk (~10-20 ms): add the time since that
	# chunk was mixed, subtract the time until it reaches your ears.
	return player.get_playback_position() \
		+ (AudioServer.get_time_since_last_mix() - _audio_delay()) * tempo


## Seconds between the mixer reading the song and it being audible.
func _audio_delay() -> float:
	# Asking the driver is slow (Godot's docs say not every frame), so only once a second.
	if Time.get_ticks_msec() >= _latency_expires:
		_latency_expires = Time.get_ticks_msec() + 1000
		_output_latency = AudioServer.get_output_latency()
	var delay := _output_latency
	if tempo != 1.0:
		delay += (2048 - 512) / AudioServer.get_mix_rate()  # PitchShift: FFT size 2048, oversampling 4
	return delay


## Index of the next group to play if it's close enough to show on the board, else -1.
## `from` = where to start looking (groups before it have been passed).
func target_group(from: int, now: float) -> int:
	for i in range(from, chart.groups.size()):
		if chart.groups[i].t > now + TARGET_AHEAD:
			break
		if results[chart.groups[i].notes[0]] == PENDING:
			return i
	return -1


# --- Layout ------------------------------------------------------------------------------------

## Length along the neck from the nut to the last fret.
func width() -> float:
	return fret_x(fret_count)


func set_layout(new_scale_length: float, new_string_spacing: float, low_on_top: bool) -> void:
	scale_length = new_scale_length
	string_spacing = new_string_spacing
	low_string_on_top = low_on_top
	layout_changed.emit()


## Distance of fret wire `fret` from the nut (12-TET fret formula).
func fret_x(fret: float) -> float:
	return scale_length * (1.0 - pow(2.0, -fret / 12.0))


## Where a note on `fret` sits: midway between the wire behind it and the wire in front of it.
func fret_centre_x(fret: int) -> float:
	if fret == 0:
		return -0.015
	return (fret_x(fret - 1) + fret_x(fret)) * 0.5


func fret_width(fret: int) -> float:
	if fret == 0:
		return 0.02
	return fret_x(fret) - fret_x(fret - 1)


## (centre, width) of a note along the neck. An open string has no fret, so it's drawn as a
## bar across the four frets your hand is over; without a hand position it sits behind the nut.
func note_span(n: Dictionary) -> Vector2:
	if n.fret == 0 and n.hand > 0:
		var from := fret_x(n.hand - 1)
		var to := fret_x(mini(n.hand + 3, fret_count))
		return Vector2((from + to) * 0.5, to - from)
	return Vector2(fret_centre_x(n.fret), fret_width(n.fret) * 0.7)


func string_y(s: int) -> float:
	var row: int = (string_count - 1 - s) if low_string_on_top else s
	return row * string_spacing


func time_to_z(t: float, now: float) -> float:
	return -(t - now) * speed


## Unit mesh scaled per instance, with per-instance colour: what every moving layer uses.
static func make_multimesh(mesh: PrimitiveMesh, count: int, alpha := false) -> MultiMesh:
	mesh.material = unshaded_material(alpha)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true                # must be set BEFORE instance_count
	mm.mesh = mesh
	mm.instance_count = count
	mm.visible_instance_count = 0
	return mm


static func unit_box() -> BoxMesh:
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	return box


## Flat-colour material driven by per-vertex / per-instance colour.
static func unshaded_material(alpha := false) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true      # our Color("...") values are sRGB; without this they look washed out
	if alpha:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat
