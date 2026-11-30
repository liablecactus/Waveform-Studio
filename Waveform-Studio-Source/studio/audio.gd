extends RefCounted

const RATE := 44100
const Song = preload("res://studio/song.gd")

static func render(song: Dictionary, order: Array, wave: bool = false) -> PackedByteArray:
	var beat := 15.0 / float(song.bpm)
	var bar_frames := roundi(beat * RATE * Song.STEPS)
	var frame_count := bar_frames * order.size()
	if frame_count == 0:
		return PackedByteArray()
	var left := PackedFloat32Array()
	var right := PackedFloat32Array()
	left.resize(frame_count)
	right.resize(frame_count)
	var voices := {}
	var has_solo := false
	for t in song.tracks:
		has_solo = has_solo or t.solo
	for bar in order.size():
		var pattern: Dictionary = song.patterns[int(order[bar])]
		for lane in song.tracks.size():
			var track: Dictionary = song.tracks[lane]
			if track.mute or (has_solo and not track.solo):
				continue
			var angle := (float(track.pan) + 1.0) * PI / 4.0
			var gain_l := cos(angle) * float(track.gain) * float(song.master)
			var gain_r := sin(angle) * float(track.gain) * float(song.master)
			for note in pattern.lanes[lane]:
				var start := bar * bar_frames + roundi((float(note.step) + (float(song.swing) if int(note.step) % 2 == 1 else 0.0)) * beat * RATE)
				var duration := float(note.length) * beat
				var key := Vector4(track.voice, note.pitch, note.length, track.tone)
				if not voices.has(key):
					voices[key] = sampled(song.user_sample, note.pitch) if int(track.voice) == 48 and song.has("user_sample") else synth(track.voice, note.pitch, duration, track.tone)
				var samples: PackedFloat32Array = voices[key]
				for i in samples.size():
					var frame := start + i
					if frame >= frame_count:
						break
					left[frame] += samples[i] * gain_l * float(note.velocity)
					right[frame] += samples[i] * gain_r * float(note.velocity)
	var pcm := PackedByteArray()
	pcm.resize(frame_count * 4)
	for i in frame_count:
		var edge := minf(1.0, float(frame_count - i) / 96.0)
		pcm.encode_s16(i * 4, roundi(clampf(left[i], -1, 1) * edge * 32760))
		pcm.encode_s16(i * 4 + 2, roundi(clampf(right[i], -1, 1) * edge * 32760))
	return wav_header(pcm) if wave else pcm

static func sampled(sample: Dictionary, pitch: int) -> PackedFloat32Array:
	var bytes := Marshalls.base64_to_raw(str(sample.data))
	var channels := 2 if sample.stereo else 1
	var bytes_per_sample := 2 if int(sample.format) == 1 else 1
	var source_frames := bytes.size() / (channels * bytes_per_sample)
	var ratio := float(sample.mix_rate) / float(RATE) * pow(2.0, (float(pitch) - 60.0) / 12.0)
	var output_frames := maxi(1, ceili(float(source_frames) / ratio))
	var output := PackedFloat32Array()
	output.resize(output_frames)
	for i in output_frames:
		var source_pos := minf(float(source_frames - 1), float(i) * ratio)
		var frame_a := int(source_pos)
		var frame_b := mini(source_frames - 1, frame_a + 1)
		var fraction := source_pos - float(frame_a)
		var a := _sample_mono(bytes, frame_a, channels, bytes_per_sample)
		var b := _sample_mono(bytes, frame_b, channels, bytes_per_sample)
		var edge_in := minf(1.0, float(i + 1) / 96.0)
		var edge_out := minf(1.0, float(output_frames - i) / 512.0)
		output[i] = lerpf(a, b, fraction) * edge_in * edge_out
	return output

static func _sample_mono(bytes: PackedByteArray, frame: int, channels: int, bytes_per_sample: int) -> float:
	var offset := frame * channels * bytes_per_sample
	var left_sample := float(bytes.decode_s16(offset)) / 32768.0 if bytes_per_sample == 2 else (float(bytes[offset]) - 128.0) / 128.0
	if channels == 1:
		return left_sample
	var right_sample := float(bytes.decode_s16(offset + 2)) / 32768.0 if bytes_per_sample == 2 else (float(bytes[offset + 1]) - 128.0) / 128.0
	return (left_sample + right_sample) * 0.5

static func sample_preview(sample: Dictionary, pitch: int) -> AudioStreamWAV:
	var mono := sampled(sample, pitch)
	var pcm := PackedByteArray()
	pcm.resize(mono.size() * 4)
	for i in mono.size():
		var value := roundi(mono[i] * 32760)
		pcm.encode_s16(i * 4, value)
		pcm.encode_s16(i * 4 + 2, value)
	return stream(pcm)

static func render_bar(song: Dictionary, id: int, frames: int, beat: float, has_solo: bool, voices: Dictionary) -> PackedByteArray:
	var left := PackedFloat32Array()
	var right := PackedFloat32Array()
	left.resize(frames)
	right.resize(frames)
	for lane in song.tracks.size():
		var track: Dictionary = song.tracks[lane]
		if track.mute or (has_solo and not track.solo):
			continue
		var angle := (float(track.pan) + 1.0) * PI / 4.0
		var l := cos(angle) * float(track.gain)
		var r := sin(angle) * float(track.gain)
		for note in song.patterns[id].lanes[lane]:
			var start := roundi((note.step + (song.swing if int(note.step) % 2 else 0.0)) * beat * RATE)
			var duration := float(note.length) * beat
			var key := Vector4(track.voice, note.pitch, note.length, track.tone)
			if not voices.has(key):
				voices[key] = synth(track.voice, note.pitch, duration, track.tone)
			var samples: PackedFloat32Array = voices[key]
			var vl := l * float(note.velocity)
			var vr := r * float(note.velocity)
			for i in mini(samples.size(), frames - start):
				left[start + i] += samples[i] * vl
				right[start + i] += samples[i] * vr
	var pcm := PackedByteArray()
	pcm.resize(frames * 4)
	var gain := float(song.master)
	for i in frames:
		var a := left[i] * gain
		var b := right[i] * gain
		var edge := minf(1.0, float(frames - i) / 96.0)
		pcm.encode_s16(i * 4, roundi(clampf(a, -1, 1) * edge * 32760))
		pcm.encode_s16(i * 4 + 2, roundi(clampf(b, -1, 1) * edge * 32760))
	return pcm

static func synth(voice: int, pitch: int, gate: float, tone: float) -> PackedFloat32Array:
	var release := 0.06
	if voice in [7, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 41, 42, 43, 44, 45, 46]:
		release = 0.42
	elif voice == 12:
		release = 0.72
	elif voice in [28, 29, 30, 31, 33, 34, 35, 36, 37, 38, 39, 40, 47]:
		release = 0.34
	var durations := [0.40, 0.25, 0.105, 0.28]
	var duration: float = durations[voice] if voice < 4 else gate + release
	var samples := PackedFloat32Array()
	samples.resize(ceili(duration * RATE))
	var hz := 440.0 * pow(2.0, (pitch - 69.0) / 12.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 86701 + pitch
	var smooth := 0.0
	var last_noise := 0.0
	for i in samples.size():
		var t := float(i) / RATE
		var p := TAU * hz * t
		var value := 0.0
		var envelope := minf(1.0, t * 230.0) * clampf((duration - t) / release, 0, 1)
		match voice:
			0:
				value = sin(TAU * (50.0 * t + 4.3 * (1.0 - exp(-42.0 * t)))) * exp(-10.0 * t) * 0.88
			1:
				value = (rng.randf_range(-1, 1) * 0.67 + sin(TAU * 182 * t) * 0.33) * exp(-19 * t) * 0.68
			2:
				var noise := rng.randf_range(-1, 1)
				value = (noise - last_noise) * exp(-43.0 * t) * 0.27
				last_noise = noise
			3:
				var burst := exp(-90.0 * absf(t - 0.013)) + exp(-100.0 * absf(t - 0.028))
				value = rng.randf_range(-1, 1) * (burst * 0.27 + exp(-18 * t) * 0.30)
			4:
				value = (sin(p) + sin(p * 2) * 0.24 * tone) * 0.55
			5:
				value = (sin(p + sin(p * 2) * exp(-5 * t) * tone) + sin(p * 2.002) * 0.18) * exp(-1.7 * t) * 0.35
			6:
				for harmonic in [1, 3, 5, 7]:
					if harmonic * hz < RATE * 0.45:
						value += sin(p * harmonic) / harmonic
				value *= 0.30
			7:
				value = (sin(p * 0.997) + sin(p * 1.003) + 0.36 * sin(p * 2.01)) * 0.15
				envelope *= minf(1.0, t * 8)
			8:
				value = (sin(p) + sin(p * 2.01) * 0.42 + sin(p * 3.98) * 0.16) * exp(-5.4 * t) * 0.5
			9:
				value = sin(p + sin(p * 2.01) * (1.2 + tone * 5.0) * exp(-2.2 * t)) * exp(-1.25 * t) * 0.52
			10:
				value = (sin(p * 0.985) + sin(p * 1.015) + sin(p * 2.0) * 0.25) * 0.21
			11:
				value = (sin(p) + sin(p * 2.0) * 0.46 + sin(p * 3.0) * 0.22 + sin(p * 4.0) * 0.11) * 0.31
			12:
				value = (sin(p * 2.0) * exp(-3.2 * t) + sin(p * 3.91) * exp(-6.0 * t) * 0.42 + sin(p * 6.17) * exp(-9.0 * t) * 0.18) * 0.38
				envelope *= minf(1.0, t * 28.0)
			13:
				value = 0.0
				for harmonic in [1, 2, 3, 4, 5]:
					if harmonic * hz < RATE * 0.45:
						value += sin(p * harmonic) / float(harmonic)
				value *= 0.27
				envelope *= minf(1.0, t * 18.0)
			14:
				var noise_sweep := rng.randf_range(-1.0, 1.0)
				smooth = lerpf(smooth, noise_sweep, 0.025 + tone * 0.24)
				value = smooth * sin(PI * clampf(t / maxf(gate, 0.05), 0.0, 1.0)) * 0.35
			15:
				var vibrato := sin(TAU * 5.2 * t) * 0.012
				value = (sin(p * (0.997 + vibrato)) + sin(p * (1.003 + vibrato)) + sin(p * 2.0) * 0.19) * 0.22
				envelope *= minf(1.0, t * 3.5)
			16, 17:
				var piano_brightness := 0.72 if voice == 16 else 0.42
				for harmonic in range(1, 9):
					var partial := float(harmonic)
					var stiff := sqrt(1.0 + 0.000035 * partial * partial)
					value += sin(p * partial * stiff) * pow(piano_brightness, partial - 1.0) * exp(-t * (1.8 + partial * 0.24))
				value *= 0.28
				envelope *= exp(-1.05 * t)
			18:
				value = (sin(p + sin(p * 2.0) * exp(-2.8 * t) * 1.7) + sin(p * 2.0) * 0.28 + sin(p * 3.0) * 0.12) * exp(-2.8 * t) * 0.38
			19:
				for harmonic in [1, 2, 3, 4, 5, 6, 7]:
					value += sin(p * harmonic) / float(harmonic)
				value *= exp(-3.2 * t) * 0.26
			20:
				for harmonic in [1, 2, 3, 4, 5, 6, 7, 8]:
					value += sin(p * harmonic) * exp(-0.15 * harmonic) / float(harmonic)
				value *= exp(-3.4 * t) * 0.34
			21, 22, 23, 24, 25:
				var guitar_brightness: float = [0.60, 0.76, 0.64, 0.42, 0.86][voice - 21]
				var guitar_decay: float = [2.4, 2.0, 1.8, 3.1, 1.2][voice - 21]
				for harmonic in range(1, 8):
					var partial := float(harmonic)
					value += sin(p * partial * (1.0 + 0.00001 * partial * partial)) * pow(guitar_brightness, partial - 1.0) * exp(-t * guitar_decay * (0.48 + partial * 0.13))
				value += rng.randf_range(-1.0, 1.0) * exp(-95.0 * t) * (0.12 if voice == 25 else 0.035)
				value *= 0.24
			26:
				value = (sin(p) + sin(p * 2.0) * 0.52 + sin(p * 3.0) * 0.22) * exp(-3.6 * t) * 0.36
				value += rng.randf_range(-1.0, 1.0) * exp(-100.0 * t) * 0.12
			27:
				value = (sin(p) + sin(p * 2.0) * 0.2 + sin(p * 3.0) * 0.08) * (0.72 + 0.28 * exp(-5.0 * t)) * 0.34
			28, 29, 30, 31, 33:
				var vibrato := sin(TAU * (5.0 + float(voice - 28) * 0.22) * t) * 0.009
				for harmonic in range(1, 7):
					value += sin(p * harmonic * (1.0 + vibrato)) / pow(float(harmonic), 1.18)
				value *= 0.15 if voice != 33 else 0.19
				envelope *= minf(1.0, t * (4.0 if voice == 33 else 7.0))
			32:
				value = (sin(p) + sin(p * 2.0) * 0.38 + sin(p * 3.0) * 0.12) * exp(-5.8 * t) * 0.36
			34, 35, 36, 37, 38:
				var breath := rng.randf_range(-1.0, 1.0)
				var formant := 1.0 if voice == 34 else (0.62 if voice in [35, 36] else 0.78)
				value = (sin(p) + sin(p * 2.0) * formant * 0.34 + sin(p * 3.0) * formant * 0.19 + sin(p * 4.0) * formant * 0.09 + breath * 0.025) * 0.29
				envelope *= minf(1.0, t * (5.0 if voice == 34 else 9.0))
			39, 40:
				var vowel := sin(p * (2.1 if voice == 39 else 1.55)) * 0.14 + sin(p * (3.4 if voice == 39 else 2.7)) * 0.12
				value = (sin(p) * 0.48 + vowel + sin(p * 4.0) * 0.045) * 0.33
				envelope *= minf(1.0, t * 3.2)
			41, 42, 43, 44, 45, 46:
				var strike: float = [3.8, 2.5, 4.2, 2.9, 3.4, 5.0][voice - 41]
				value = (sin(p) * 0.6 + sin(p * strike) * 0.28 + sin(p * (strike + 1.37)) * 0.12) * exp(-t * (4.0 + (voice - 41) * 0.5)) * 0.44
			47:
				value = (sin(p) + sin(p * 2.0) * 0.7 + sin(p * 3.0) * 0.35 + sin(p * 4.0) * 0.15) * 0.20
				envelope *= minf(1.0, t * 12.0)
		smooth = lerpf(smooth, value, 0.13 + tone * 0.84)
		samples[i] = smooth * envelope
	return samples

static func midi(song: Dictionary, order: Array) -> PackedByteArray:
	const TICKS_PER_STEP := 120
	const TICKS_PER_BAR := 1920
	var conductor: Array[Dictionary] = []
	var micros := roundi(60000000.0 / float(song.bpm))
	conductor.append({"tick": 0, "order": -1, "data": PackedByteArray([0xFF, 0x03, 0x08, 87, 97, 118, 101, 102, 111, 114, 109])})
	conductor.append({"tick": 0, "order": 0, "data": PackedByteArray([0xFF, 0x51, 0x03, (micros >> 16) & 255, (micros >> 8) & 255, micros & 255])})
	conductor.append({"tick": order.size() * TICKS_PER_BAR, "order": 2, "data": PackedByteArray([0xFF, 0x2F, 0x00])})
	var tracks: Array[PackedByteArray] = [_midi_track(conductor)]
	for lane in song.tracks.size():
		var track: Dictionary = song.tracks[lane]
		var channel: int = 9 if int(track.voice) < 4 else (lane if lane < 9 else lane + 1)
		var events: Array[Dictionary] = []
		var title := str(track.name).to_utf8_buffer()
		var named := PackedByteArray([0xFF, 0x03, title.size()])
		named.append_array(title)
		events.append({"tick": 0, "order": -2, "data": named})
		events.append({"tick": 0, "order": -1, "data": PackedByteArray([0xC0 | channel, midi_program(track.voice)])})
		if not track.mute:
			for bar in order.size():
				var pattern: Dictionary = song.patterns[int(order[bar])]
				for note in pattern.lanes[lane]:
					var tick := roundi((bar * 16.0 + float(note.step) + (float(song.swing) if int(note.step) % 2 == 1 else 0.0)) * TICKS_PER_STEP)
					var pitch := clampi(int(note.pitch), 0, 127)
					var velocity := clampi(roundi(float(note.velocity) * 127.0), 1, 127)
					events.append({"tick": tick, "order": 1, "data": PackedByteArray([0x90 | channel, pitch, velocity])})
					events.append({"tick": tick + maxi(1, int(note.length) * TICKS_PER_STEP), "order": 0, "data": PackedByteArray([0x80 | channel, pitch, 0])})
		events.append({"tick": order.size() * TICKS_PER_BAR, "order": 2, "data": PackedByteArray([0xFF, 0x2F, 0x00])})
		tracks.append(_midi_track(events))
	var result := PackedByteArray([77, 84, 104, 100])
	result.append_array(_midi_u32(6))
	result.append_array(_midi_u16(1))
	result.append_array(_midi_u16(tracks.size()))
	result.append_array(_midi_u16(480))
	for track_data in tracks:
		result.append_array(PackedByteArray([77, 84, 114, 107]))
		result.append_array(_midi_u32(track_data.size()))
		result.append_array(track_data)
	return result

static func midi_program(voice: int) -> int:
	var programs := [118, 0, 0, 0, 38, 4, 80, 89, 81, 10, 38, 16, 98, 62, 96, 50, 0, 1, 4, 7, 6, 24, 25, 27, 28, 29, 36, 33, 40, 41, 42, 43, 45, 48, 73, 71, 65, 56, 57, 52, 53, 12, 11, 108, 114, 8, 10, 21, 0]
	return programs[voice] if voice >= 0 and voice < programs.size() else 0

static func _midi_track(events: Array[Dictionary]) -> PackedByteArray:
	events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.tick) < int(b.tick) or (int(a.tick) == int(b.tick) and int(a.order) < int(b.order))
	)
	var out := PackedByteArray()
	var previous := 0
	for event in events:
		out.append_array(_midi_vlq(maxi(0, int(event.tick) - previous)))
		out.append_array(event.data)
		previous = int(event.tick)
	return out

static func _midi_vlq(value: int) -> PackedByteArray:
	var remaining := maxi(0, value)
	var bytes := [remaining & 127]
	remaining >>= 7
	while remaining > 0:
		bytes.push_front((remaining & 127) | 128)
		remaining >>= 7
	return PackedByteArray(bytes)

static func _midi_u16(value: int) -> PackedByteArray:
	return PackedByteArray([(value >> 8) & 255, value & 255])

static func _midi_u32(value: int) -> PackedByteArray:
	return PackedByteArray([(value >> 24) & 255, (value >> 16) & 255, (value >> 8) & 255, value & 255])

static func stream(pcm: PackedByteArray, loop: bool = false) -> AudioStreamWAV:
	var audio := AudioStreamWAV.new()
	audio.format = AudioStreamWAV.FORMAT_16_BITS
	audio.mix_rate = RATE
	audio.stereo = true
	audio.data = pcm
	if loop:
		audio.loop_mode = AudioStreamWAV.LOOP_FORWARD
		audio.loop_end = pcm.size() / 4
	return audio

static func preview(track: Dictionary, pitch: int) -> AudioStreamWAV:
	var mono := synth(track.voice, pitch, 0.22, track.tone)
	var pcm := PackedByteArray()
	pcm.resize(mono.size() * 4)
	for i in mono.size():
		var sample := roundi(mono[i] * 17000)
		pcm.encode_s16(i * 4, sample)
		pcm.encode_s16(i * 4 + 2, sample)
	return stream(pcm)

static func wav_header(pcm: PackedByteArray) -> PackedByteArray:
	var header := Marshalls.base64_to_raw("UklGRgAAAABXQVZFZm10IBAAAAABAAIAAAAAAAAAAAAEABAAZGF0YQAAAAA=")
	header.encode_u32(4, pcm.size() + 36)
	header.encode_u32(24, RATE)
	header.encode_u32(28, RATE * 4)
	header.encode_u32(40, pcm.size())
	header.append_array(pcm)
	return header

