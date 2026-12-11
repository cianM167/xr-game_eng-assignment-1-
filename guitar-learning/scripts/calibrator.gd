class_name Calibrator
extends Node
## Measures the delay between "the game plays a sound" and "the game hears it", by playing clicks
## through the speakers and listening for them with the microphone. That is exactly what
## NoteJudge.input_latency has to cancel out, since you play along to what you hear.
## Can't work through headphones: there the microphone hears nothing.

@export var hw: Highway
@export var judge: NoteJudge

const CLICKS := 12
const GAPS := [0.52, 0.61, 0.57, 0.68]  # uneven, so a click can't be mistaken for its neighbour
const MAX_DELAY := 0.4
const AGREE := 0.012                    # s clicks may differ from the median and still count
const NEEDED := 7

var running := false
var result := ""                        # outcome in words, for the menus

var _player := AudioStreamPlayer.new()
var _at := PackedFloat64Array()         # when each click sounds
var _delays := PackedFloat64Array()
var _onsets := 0
var _metronome := AudioStreamWAV.new()


func _ready() -> void:
	add_child(_player)
	hw.restarted.connect(func(): result = "")
	var t := 0.6
	for i in CLICKS:
		_at.append(t)
		t += GAPS[i % GAPS.size()]
	var rate := Chart.CLICK_RATE
	var data := PackedByteArray()
	data.resize(int(t * rate) * 2)
	for at in _at:
		for i in int(0.04 * rate):
			var fade := 1.0 - i / (0.04 * rate)
			data.encode_s16((int(at * rate) + i) * 2, int(sin(TAU * 1500.0 * i / rate) * fade * fade * 30000.0))
	_metronome.format = AudioStreamWAV.FORMAT_16_BITS
	_metronome.mix_rate = rate
	_metronome.data = data
	_player.stream = _metronome


func start() -> void:
	if judge.input == null:
		result = "Can't calibrate: no microphone"
		return
	hw.pause()
	_delays.clear()
	_onsets = judge.input.onsets()
	running = true
	result = "Calibrating: keep quiet, let the clicks play"
	_player.play()


func _process(_dt: float) -> void:
	if not running:
		return
	if hw.running and not hw.paused:    # started playing instead
		_player.stop()
		running = false
		result = ""
		return
	# The judge has already read this frame's sound (its process_priority is lower).
	if judge.input.onsets() != _onsets:
		_onsets = judge.input.onsets()
		add_heard(_now() - judge.input.onset_age())
	if not _player.playing or _player.get_playback_position() > _at[-1] + MAX_DELAY:
		_player.stop()
		running = false
		_finish()


## Same clock as Highway.audio_time().
func _now() -> float:
	return _player.get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency()


func add_heard(t: float) -> void:
	for at in _at:
		if t > at - 0.03 and t < at + MAX_DELAY:
			_delays.append(t - at)
			return


func _finish() -> void:
	var delay := agreed_delay(_delays)
	if is_nan(delay):
		result = "Heard only %d of %d clicks clearly. Turn the volume up, unplug headphones, keep quiet.\nWith headphones use \"Latency from playing\" instead." % [
			_delays.size(), CLICKS]
	else:
		judge.set_latency(delay)
		result = "Timing calibrated: %d ms" % roundi(judge.input_latency * 1000.0)
	print("Calibrator: %s  %s" % [result, _delays])


## The delay most clicks agree on, or NAN. Talking or a chair creaking gives stray ones.
static func agreed_delay(delays: PackedFloat64Array) -> float:
	var best := NAN
	var most := NEEDED - 1
	for d in delays:
		var sum := 0.0
		var count := 0
		for e in delays:
			if absf(e - d) <= AGREE:
				sum += e
				count += 1
		if count > most:
			most = count
			best = sum / count
	return best
