extends SceneTree

const Song = preload("res://studio/song.gd")
const Sound = preload("res://studio/audio.gd")
const Studio = preload("res://studio/main.tscn")
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)

func run() -> void:
	var demo := Song.demo()
	check(Song.decode(JSON.parse_string(JSON.stringify(demo))) == demo, "Demo project round trip")
	check(Song.decode({"tracks": [], "patterns": [{}], "arrangement": []}).is_empty(), "Reject malformed projects")
	var wav := Sound.render(demo, [0, 1], true)
	check(wav.slice(0, 4).get_string_from_ascii() == "RIFF", "WAV header")
	check(wav.slice(8, 12).get_string_from_ascii() == "WAVE", "WAV format")
	check(wav.decode_u32(24) == Sound.RATE and wav.decode_u32(40) == wav.size() - 44, "WAV size and sample rate")
	check(Song.INSTRUMENTS.size() == 49, "Instrument bank includes 48 voices and a sample player")
	for voice in Song.INSTRUMENTS.size():
		check(Sound.synth(voice, 60, 0.2, 0.65).size() > 0, "Instrument patch renders: %s" % Song.INSTRUMENTS[voice])
	check(Sound.midi_program(16) == 0 and Sound.midi_program(21) == 24 and Sound.midi_program(34) == 73, "New instrument tracks export with matching MIDI programs")
	var raw_sample := PackedByteArray()
	for i in 256:
		raw_sample.resize(512)
		raw_sample.encode_s16(i * 2, 12000 if i % 2 == 0 else -12000)
	var sample_project := Song.blank()
	sample_project["user_sample"] = {"data": Marshalls.raw_to_base64(raw_sample), "mix_rate": Sound.RATE, "stereo": false, "format": 1}
	sample_project.tracks.append(Song.track(48))
	for pattern in sample_project.patterns:
		pattern.lanes.append([{"step": 0, "pitch": 60, "length": 1, "velocity": 1.0}])
	var sample_round_trip := Song.decode(JSON.parse_string(JSON.stringify(sample_project)))
	check(sample_round_trip.has("user_sample") and sample_round_trip.tracks.back().voice == 48, "Recorded sample and sampler track survive project save and load")
	var sample_render := Sound.render(sample_round_trip, [0])
	var audible_sample := false
	for value in sample_render:
		if value != 0:
			audible_sample = true
			break
	check(audible_sample, "Sample player renders imported audio into the arrangement")
	var midi := Sound.midi(demo, [0, 1])
	check(midi.slice(0, 4).get_string_from_ascii() == "MThd", "MIDI header")
	check(midi[8] == 0 and midi[9] == 1 and midi[10] == 0 and midi[11] == demo.tracks.size() + 1 and midi[12] == 1 and midi[13] == 224, "MIDI format, tracks, and timing")
	check(midi.slice(14, 18).get_string_from_ascii() == "MTrk", "MIDI contains track chunks")
	var one_bar := Sound.render(demo, [0])
	check(one_bar != Sound.render(Song.blank(), [0]), "Demo renders audible samples")
	var repeated := Sound.render(demo, [0, 0])
	check(repeated.size() == one_bar.size() * 2 and repeated.slice(0, one_bar.size() - 384) == one_bar.slice(0, one_bar.size() - 384), "Repeated patterns render in exact sequence")
	for t in demo.tracks:
		t.mute = true
	var silent := PackedByteArray()
	silent.resize(one_bar.size())
	check(Sound.render(demo, [0]) == silent, "Muted tracks remain silent")
	var studio = Studio.instantiate()
	root.add_child(studio)
	await process_frame
	studio.song = Song.demo()
	studio._add_track(6)
	check(studio.song.tracks.size() == 7 and studio.song.patterns[0].lanes.size() == 7, "Track creation updates all patterns")
	studio._history(false)
	check(studio.song.tracks.size() == 6, "Undo restores tracks and lanes")
	studio._history(true)
	check(studio.song.tracks.size() == 7, "Redo restores an edit")
	studio._add_pattern(true)
	check(studio.song.patterns.size() == 3, "Duplicate pattern")
	studio._switch_view(1)
	await process_frame
	studio._switch_view(2)
	studio._append_bar()
	check(studio.song.arrangement.back() == 2, "Append selected pattern to arrangement")
	studio._remove_bar(4)
	studio._switch_view(3)
	studio.compact = true
	studio._build()
	await process_frame
	studio._switch_view(0)
	await process_frame
	studio._toggle_play()
	while studio.render_thread:
		await process_frame
	check(studio.player.stream != null, "Transport receives rendered audio")
	studio._stop_audio()
	await create_timer(0.12).timeout
	studio._autosave()
	check(studio._read_project(studio.AUTOSAVE) == studio.song, "Autosave opens after edits")
	studio.queue_free()
	await process_frame
	print("Studio checks completed with %d failures." % failures)
	quit(1 if failures else 0)

