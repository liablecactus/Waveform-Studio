extends RefCounted

const INSTRUMENTS := [
	"Kick", "Snare", "Closed Hat", "Clap", "Sub Bass", "Soft Keys", "Pulse Lead", "Air Pad",
	"Pluck", "FM Bell", "Reese Bass", "Organ", "Glass Keys", "Brass Lead", "Noise Sweep", "Soft Strings",
	"Grand Piano", "Soft Piano", "Electric Piano", "Clavinet", "Harpsichord", "Nylon Guitar", "Steel Acoustic Guitar", "Clean Electric Guitar",
	"Muted Electric Guitar", "Overdrive Guitar", "Slap Bass", "Electric Bass", "Violin", "Viola", "Cello", "Contrabass",
	"Pizzicato Strings", "String Ensemble", "Flute", "Clarinet", "Alto Saxophone", "Trumpet", "Trombone", "Choir Aahs",
	"Choir Oohs", "Marimba", "Vibraphone", "Kalimba", "Steel Pan", "Celesta", "Music Box", "Accordion", "Recorded Sample"
]
const COLORS := [
	"70d6ff", "ff8c69", "ffd166", "f78fb3", "8aafff", "bd93f9", "62e6c6", "e3abff",
	"7dd3fc", "f3a6ff", "8aafff", "f6bd60", "a0e7e5", "fb7185", "a3e635", "c4b5fd",
	"78a9ff", "8bb6ff", "7de2d1", "f6bd60", "e9c46a", "e7a977", "f4a261", "68c3a3",
	"8bbf9f", "e76f51", "bc6c25", "dda15e", "b8a1ff", "cdb4db", "9b8cff", "8f7aa8",
	"e0aaff", "c77dff", "83c5be", "90be6d", "f4a261", "e76f51", "d97757", "ffafcc",
	"cdb4db", "e9c46a", "a8dadc", "b7e4c7", "f4a261", "c9ada7", "ffd166", "a0c4ff", "ff70a6"
]
const STEPS := 16
const MAX_TRACKS := 12
const MAX_PATTERNS := 12
const MAX_ARRANGEMENT := 24

static func track(voice: int) -> Dictionary:
	return {"name": INSTRUMENTS[voice], "voice": voice, "color": COLORS[voice], "gain": 0.8, "pan": 0.0, "tone": 0.65, "mute": false, "solo": false}

static func pattern(title: String, count: int) -> Dictionary:
	var lanes := []
	for i in count:
		lanes.append([])
	return {"name": title, "lanes": lanes}

static func demo() -> Dictionary:
	var tracks := []
	for voice in [0, 1, 2, 4, 5, 7]:
		tracks.append(track(voice))
	var first := pattern("Night Drive", tracks.size())
	var notes: Array = [
		[[0,36,1],[6,36,1],[8,36,1],[11,36,1]],
		[[4,38,1],[12,38,1]],
		[[0,42,1],[2,42,1],[4,42,1],[6,42,1],[8,42,1],[10,42,1],[12,42,1],[14,42,1]],
		[[0,36,3],[6,36,2],[8,39,3],[13,34,2]],
		[[0,60,3],[3,63,2],[6,67,2],[9,65,3],[13,62,2]],
		[[0,48,7],[8,51,7]]
	]
	for lane in notes.size():
		for n in notes[lane]:
			first.lanes[lane].append({"step": n[0], "pitch": n[1], "length": n[2], "velocity": 0.54 if lane == 2 else 0.84})
	var second := first.duplicate(true)
	second.name = "After Hours"
	second.lanes[4] = [{"step": 0, "pitch": 67, "length": 4, "velocity": 0.8}, {"step": 7, "pitch": 70, "length": 3, "velocity": 0.72}, {"step": 12, "pitch": 63, "length": 3, "velocity": 0.8}]
	return {"title": "Midnight Drive", "bpm": 124, "swing": 0.08, "master": 0.85, "tracks": tracks, "patterns": [first, second], "arrangement": [0, 0, 1, 0]}

static func blank() -> Dictionary:
	return {"title": "Untitled Project", "bpm": 120, "swing": 0.0, "master": 0.85, "tracks": [track(0), track(4)], "patterns": [pattern("Pattern 1", 2)], "arrangement": [0]}

static func decode(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	for key in ["tracks", "patterns", "arrangement"]:
		if not raw.get(key) is Array:
			return {}
	if raw.tracks.is_empty() or raw.tracks.size() > MAX_TRACKS or raw.patterns.is_empty() or raw.patterns.size() > MAX_PATTERNS or raw.arrangement.size() > MAX_ARRANGEMENT:
		return {}
	var clean := blank()
	clean.title = str(raw.get("title", "Untitled Project")).substr(0, 70)
	clean.bpm = int(number(raw.get("bpm"), 120, 45, 240))
	clean.swing = number(raw.get("swing"), 0, 0, 0.5)
	clean.master = number(raw.get("master"), 0.85, 0, 1)
	clean.tracks = []
	clean.patterns = []
	clean.arrangement = []
	for item in raw.tracks:
		if not item is Dictionary:
			return {}
		var t := track(int(number(item.get("voice"), 0, 0, INSTRUMENTS.size() - 1)))
		t.name = str(item.get("name", t.name)).substr(0, 36)
		t.gain = number(item.get("gain"), 0.8, 0, 1.4)
		t.pan = number(item.get("pan"), 0, -1, 1)
		t.tone = number(item.get("tone"), 0.65, 0, 1)
		t.mute = item.get("mute") == true
		t.solo = item.get("solo") == true
		clean.tracks.append(t)
	for item in raw.patterns:
		if not item is Dictionary or not item.get("lanes") is Array or item.lanes.size() != clean.tracks.size():
			return {}
		var p := pattern(str(item.get("name", "Pattern")).substr(0, 36), clean.tracks.size())
		for i in item.lanes.size():
			if not item.lanes[i] is Array or item.lanes[i].size() > STEPS * 85:
				return {}
			for n in item.lanes[i]:
				if not n is Dictionary:
					return {}
				p.lanes[i].append({"step": int(number(n.get("step"), 0, 0, 15)), "pitch": int(number(n.get("pitch"), 60, 24, 108)), "length": int(number(n.get("length"), 1, 1, 8)), "velocity": number(n.get("velocity"), 0.8, 0.05, 1)})
		clean.patterns.append(p)
	for item in raw.arrangement:
		if not (item is int or item is float) or item < 0 or item >= clean.patterns.size():
			return {}
		clean.arrangement.append(int(item))
	if raw.has("user_sample"):
		var sample: Variant = raw.user_sample
		if not sample is Dictionary or not sample.get("data") is String or str(sample.data).length() > 5000000:
			return {}
		var sample_data := Marshalls.base64_to_raw(sample.data)
		var sample_rate := int(number(sample.get("mix_rate"), 44100, 8000, 192000))
		var sample_format := int(sample.get("format", 1))
		if sample_data.is_empty() or sample_data.size() > 3000000 or sample_format not in [0, 1]:
			return {}
		clean["user_sample"] = {"data": sample.data, "mix_rate": sample_rate, "stereo": sample.get("stereo") == true, "format": sample_format}
	return clean

static func number(value: Variant, fallback: float, low: float, high: float) -> float:
	return clampf(float(value), low, high) if (value is int or value is float) and is_finite(float(value)) else fallback

