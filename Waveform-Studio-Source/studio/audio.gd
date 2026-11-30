extends RefCounted

const RATE := 32000
const Song = preload("res://studio/song.gd")

static func render(song: Dictionary, order: Array, wave: bool = false) -> PackedByteArray:
	var beat := 15.0 / float(song.bpm)
	var bar_frames := roundi(beat * RATE * Song.STEPS)
	var size := bar_frames * order.size()
	var pcm := PackedByteArray()
	if size == 0:
		return pcm
	var patterns := {}
	var voices := {}
	var has_solo := false
	for t in song.tracks:
		has_solo = has_solo or t.solo
	for id in order:
		if not patterns.has(id):
			patterns[id] = render_bar(song, id, bar_frames, beat, has_solo, voices)
		pcm.append_array(patterns[id])
	return wav_header(pcm) if wave else pcm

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
	var release := 0.06 if voice != 7 else 0.24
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
		smooth = lerpf(smooth, value, 0.13 + tone * 0.84)
		samples[i] = smooth * envelope
	return samples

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
