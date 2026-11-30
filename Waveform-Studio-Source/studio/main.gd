extends Control

const Song = preload("res://studio/song.gd")
const Sound = preload("res://studio/audio.gd")
const Visualizer = preload("res://studio/visualizer.gd")
const AnimatedButton = preload("res://studio/animated_button.gd")

const BG := Color("#0b0e13")
const PANEL := Color("#121821ee")
const RAISED := Color("#1a2330ec")
const BORDER := Color("#64748b66")
const INK := Color("#edf2f7")
const MUTED := Color("#92a0b2")
const LIME := Color("#66d9c8")
const AUTOSAVE := "user://current.waveform"
const NOTE_NAMES := ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

var song: Dictionary = Song.demo()
var undo_stack: Array[Dictionary] = []
var redo_stack: Array[Dictionary] = []
var current_pattern := 0
var current_track := 0
var view := 0
var compact := false
var pattern_only := true
var looping := true
var follow := true
var note_length := 2
var velocity := 0.8
var octave := 4
var player := AudioStreamPlayer.new()
var audition := AudioStreamPlayer.new()
var audition_voices: Array[AudioStreamPlayer] = []
var audition_cursor := 0
var mic_player := AudioStreamPlayer.new()
var sample_preview := AudioStreamPlayer.new()
var mic_effect: AudioEffectRecord
var sample_recording: AudioStreamWAV
var sample_dialog: Window
var sample_status: Label
var sample_record_button: Button
var sample_play_button: Button
var sample_save_button: Button
var sample_import_button: Button
var sample_track_button: Button
var record_started_msec := 0
var render_thread: Thread
var transport_ticket := 0
var active_bpm := 124
var active_bars := 1
var playhead := -1
var grid_headers: Array[Label] = []
var grid_scroll: ScrollContainer
var follow_tween: Tween
var scroll_offsets := {}
var visualizer: Control
var root: VBoxContainer
var editor: VBoxContainer
var play_button: Button
var clock_label: Label
var status_label: Label
var undo_button: Button
var redo_button: Button
var popup := PopupMenu.new()
var file_picker := FileDialog.new()
var selected_file_action := ""
var save_timer := Timer.new()

func _ready() -> void:
	if OS.has_feature("android"):
		get_window().content_scale_factor = clampf(float(DisplayServer.screen_get_dpi()) / 155.0, 1.0, 4.0)
	add_child(player)
	add_child(audition)
	audition_voices.append(audition)
	for i in 7:
		var voice := AudioStreamPlayer.new()
		add_child(voice)
		audition_voices.append(voice)
	add_child(mic_player)
	add_child(sample_preview)
	_setup_sample_recorder()
	_build_sample_dialog()
	add_child(popup)
	add_child(file_picker)
	add_child(save_timer)
	save_timer.one_shot = true
	save_timer.wait_time = 0.45
	save_timer.timeout.connect(_autosave)
	file_picker.file_selected.connect(_file_selected)
	file_picker.use_native_dialog = true
	file_picker.size = Vector2i(760, 510)
	popup.id_pressed.connect(_menu_selected)
	if FileAccess.file_exists(AUTOSAVE):
		var loaded := _read_project(AUTOSAVE)
		if not loaded.is_empty():
			song = loaded
	compact = size.x < 850
	resized.connect(_on_resize)
	_build()
	player.finished.connect(_update_transport)

func _notification(what: int) -> void:
	if is_node_ready() and what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_CLOSE_REQUEST]:
		_stop_audio()
		_autosave()

func _exit_tree() -> void:
	if render_thread and render_thread.is_started():
		render_thread.wait_to_finish()

func _on_resize() -> void:
	var small := size.x < 850
	if compact != small and root:
		compact = small
		_build()

func _process(_delta: float) -> void:
	if mic_effect and mic_effect.is_recording_active() and Time.get_ticks_msec() - record_started_msec >= 15000:
		_finish_sample_recording()
	if render_thread and render_thread.is_started() and not render_thread.is_alive():
		var result: Dictionary = render_thread.wait_to_finish()
		render_thread = null
		if result.action == "export":
			_write_file(result.path, result.pcm)
		elif result.ticket == transport_ticket:
			player.stream = Sound.stream(result.pcm, looping)
			player.play()
			_status("Playing pattern" if pattern_only else "Playing arrangement")
		_update_transport()
	var step := -1
	if player.playing:
		var running_step := int(player.get_playback_position() * active_bpm / 15.0)
		step = running_step % 16
		clock_label.text = "%02d.%02d" % [mini(active_bars, running_step / 16 + 1), step + 1]
	if playhead == step:
		return
	if playhead >= 0 and playhead < grid_headers.size():
		grid_headers[playhead].remove_theme_color_override("font_color")
	playhead = step
	if step >= 0 and step < grid_headers.size():
		grid_headers[step].add_theme_color_override("font_color", LIME)
		if follow and grid_scroll:
			var target := maxi(0, int(grid_headers[step].position.x - grid_scroll.size.x * 0.65))
			if absi(target - grid_scroll.scroll_horizontal) > 10:
				if follow_tween and follow_tween.is_valid():
					follow_tween.kill()
				follow_tween = grid_scroll.create_tween()
				follow_tween.tween_property(grid_scroll, "scroll_horizontal", target, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.keycode == KEY_SPACE:
		_toggle_play()
	elif event.ctrl_pressed and event.keycode == KEY_Z:
		_history(event.shift_pressed)
	elif event.ctrl_pressed and event.keycode == KEY_S:
		_autosave()
		_status("Project saved on this device")
	else:
		var keys := [KEY_A, KEY_W, KEY_S, KEY_E, KEY_D, KEY_F, KEY_T, KEY_G, KEY_Y, KEY_H, KEY_U, KEY_J]
		var key := keys.find(event.keycode)
		if key == -1 or event.ctrl_pressed:
			return
		_preview((octave + 1) * 12 + key)
	get_viewport().set_input_as_handled()

func _build() -> void:
	if root:
		_remember_scroll()
		grid_scroll = null
		var old := root.get_parent()
		remove_child(old)
		old.queue_free()
	undo_button = null
	redo_button = null
	var theme_data := Theme.new()
	theme_data.default_font_size = 15
	theme_data.set_color("font_color", "Label", INK)
	theme_data.set_color("font_color", "Button", INK)
	theme_data.set_color("font_hover_color", "Button", INK)
	theme_data.set_stylebox("panel", "PopupMenu", _box(PANEL, BORDER))
	theme = theme_data
	var background := ColorRect.new()
	background.color = BG
	background.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(background)
	root = VBoxContainer.new()
	root.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var inset := 12 if compact else 26
	root.offset_left = inset
	root.offset_right = -inset
	root.offset_top = inset
	root.offset_bottom = -inset
	root.add_theme_constant_override("separation", 12)
	background.add_child(root)
	_build_header()
	_build_transport()
	var tabs := _row(root, 6)
	for i in 4:
		var names := ["Sequencer", "Piano roll", "Arrange", "Mixer"]
		var tab := _button(tabs, names[i], _switch_view.bind(i), LIME if i == view else Color.TRANSPARENT)
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL if compact else Control.SIZE_FILL
		if compact:
			tab.add_theme_font_size_override("font_size", 13)
	var surface := _card(root, PANEL, 12 if compact else 18)
	surface.get_parent().size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor = surface
	_render_editor(false)
	var foot := _row(root, 10)
	status_label = _label(foot, "Autosaved on this device", 12, MUTED)
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(foot, "WAVEFORM STUDIO", 11, MUTED)
	_update_transport()

func _setup_sample_recorder() -> void:
	var bus := AudioServer.get_bus_index("Waveform Mic")
	if bus == -1:
		bus = AudioServer.bus_count
		AudioServer.add_bus(bus)
		AudioServer.set_bus_name(bus, "Waveform Mic")
		AudioServer.set_bus_send(bus, "Master")
		AudioServer.set_bus_volume_db(bus, -80.0)
		AudioServer.add_bus_effect(bus, AudioEffectRecord.new())
	mic_effect = AudioServer.get_bus_effect(bus, 0) as AudioEffectRecord
	mic_player.bus = "Waveform Mic"
	mic_player.stream = AudioStreamMicrophone.new()

func _build_sample_dialog() -> void:
	sample_dialog = Window.new()
	sample_dialog.title = "Record a sample"
	sample_dialog.min_size = Vector2i(340, 310)
	sample_dialog.size = Vector2i(560, 310)
	sample_dialog.exclusive = true
	sample_dialog.close_requested.connect(sample_dialog.hide)
	var surface := PanelContainer.new()
	surface.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	surface.add_theme_stylebox_override("panel", _box(PANEL, BORDER, 12, 16))
	sample_dialog.add_child(surface)
	var controls := VBoxContainer.new()
	controls.add_theme_constant_override("separation", 10)
	surface.add_child(controls)
	var description := _label(controls, "Record up to 15 seconds, or import a WAV recorded with any trusted recorder.", 13, MUTED)
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sample_status = _label(controls, "Ready to record", 13, MUTED)
	var actions := GridContainer.new()
	actions.columns = 2
	actions.add_theme_constant_override("h_separation", 8)
	actions.add_theme_constant_override("v_separation", 8)
	controls.add_child(actions)
	sample_record_button = _button(actions, "Start recording", _toggle_sample_recording, LIME)
	sample_import_button = _button(actions, "Import WAV", _import_sample)
	sample_play_button = _button(actions, "Preview", _preview_sample)
	sample_save_button = _button(actions, "Save WAV", _save_sample_recording)
	sample_track_button = _button(actions, "Add sample track", _add_sample_track)
	sample_play_button.disabled = true
	sample_save_button.disabled = true
	sample_track_button.disabled = true
	add_child(sample_dialog)
	sample_dialog.hide()

func _toggle_sample_recording() -> void:
	if mic_effect.is_recording_active():
		_finish_sample_recording()
		return
	if OS.has_feature("android") and not OS.request_permission("android.permission.RECORD_AUDIO"):
		sample_status.text = "Allow microphone access in Android settings, then try again."
		return
	_stop_audio()
	sample_recording = null
	sample_preview.stop()
	sample_play_button.disabled = true
	sample_save_button.disabled = true
	sample_track_button.disabled = true
	if mic_player.stream == null:
		mic_player.stream = AudioStreamMicrophone.new()
	if mic_effect == null:
		sample_status.text = "Microphone input is unavailable on this device."
		return
	mic_effect.set_recording_active(true)
	if not mic_effect.is_recording_active():
		sample_status.text = "Could not start microphone recording. Check system microphone access."
		return
	record_started_msec = Time.get_ticks_msec()
	mic_player.play()
	sample_record_button.text = "Stop recording"
	sample_status.text = "Recording… 15 second maximum"

func _finish_sample_recording() -> void:
	if mic_effect == null or not mic_effect.is_recording_active():
		return
	sample_recording = mic_effect.get_recording()
	mic_effect.set_recording_active(false)
	mic_player.stop()
	sample_record_button.text = "Start recording"
	if sample_recording and sample_recording.data.size() > 0:
		sample_status.text = "Recorded %.1f seconds — preview or save the WAV sample." % (float(sample_recording.data.size()) / float(sample_recording.mix_rate * (4 if sample_recording.stereo else 2)))
		sample_play_button.disabled = false
		sample_save_button.disabled = false
		sample_track_button.disabled = false
	else:
		sample_status.text = "No audio captured. Check your microphone and system permissions."

func _preview_sample() -> void:
	if sample_recording:
		sample_preview.stream = sample_recording
		sample_preview.play()

func _save_sample_recording() -> void:
	if sample_recording == null:
		return
	_pick_file("sample")

func _import_sample() -> void:
	_stop_audio()
	_pick_file("sample_import")

func _add_sample_track() -> void:
	if sample_recording == null or sample_recording.data.is_empty():
		return
	if sample_recording.format not in [AudioStreamWAV.FORMAT_8_BITS, AudioStreamWAV.FORMAT_16_BITS]:
		sample_status.text = "Use uncompressed 8-bit or 16-bit PCM WAV audio."
		return
	if sample_recording.data.size() > 3000000:
		sample_status.text = "Trim this sample below 3 MB before adding it to a project."
		return
	var sampler_track := -1
	for i in song.tracks.size():
		if int(song.tracks[i].voice) == 48:
			sampler_track = i
			break
	if sampler_track == -1 and song.tracks.size() >= Song.MAX_TRACKS:
		sample_status.text = "Remove a track before adding your recorded sample."
		return
	_checkpoint()
	song["user_sample"] = {"data": Marshalls.raw_to_base64(sample_recording.data), "mix_rate": sample_recording.mix_rate, "stereo": sample_recording.stereo, "format": sample_recording.format}
	if sampler_track == -1:
		song.tracks.append(Song.track(48))
		for pattern in song.patterns:
			pattern.lanes.append([])
		sampler_track = song.tracks.size() - 1
		_status("Recorded sample added as a playable track")
	else:
		_status("Sample instrument updated")
	current_track = sampler_track
	_changed()
	_render_editor()
	sample_dialog.hide()

func _build_header() -> void:
	var header := _row(root, 10)
	var badge := _button(header, "∿", _show_menu, LIME)
	badge.custom_minimum_size = Vector2(44, 42)
	badge.add_theme_font_size_override("font_size", 25)
	badge.tooltip_text = "Project menu"
	var project := VBoxContainer.new()
	project.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	project.add_theme_constant_override("separation", 0)
	header.add_child(project)
	_label(project, "WAVEFORM  /  AUDIO WORKSTATION", 11, LIME)
	var title := _label(project, song.title, 22 if compact else 28, INK)
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if not compact:
		undo_button = _button(header, "Undo", _history.bind(false))
		redo_button = _button(header, "Redo", _history.bind(true))
	_button(header, "Project", _show_menu)
	if not compact:
		_button(header, "Export WAV", _pick_file.bind("export"), LIME)
	_update_history()

func _build_transport() -> void:
	var body := _card(root, PANEL, 9)
	var line := _row(body, 7)
	play_button = _button(line, "▶", _toggle_play, LIME)
	play_button.tooltip_text = "Play / stop (Space)"
	_button(line, "■", _stop_audio).tooltip_text = "Stop"
	clock_label = _label(line, "01.01", 19, INK)
	clock_label.custom_minimum_size.x = 58
	var tempo := SpinBox.new()
	tempo.min_value = 45
	tempo.max_value = 240
	tempo.value = song.bpm
	tempo.suffix = "BPM" if not compact else ""
	tempo.custom_minimum_size.x = 96 if not compact else 72
	tempo.tooltip_text = "Tempo in BPM"
	tempo.value_changed.connect(func(value: float): _checkpoint(); song.bpm = int(value); _changed())
	line.add_child(tempo)
	if not compact:
		visualizer = _new_visualizer(line)
	else:
		visualizer = null
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(spacer)
	var mode := _button(line, "Pattern" if pattern_only else "Song", func():
		pattern_only = not pattern_only
		_stop_audio()
		_build()
	)
	mode.tooltip_text = "Switch between pattern and song playback"
	if not compact:
		var loop_button := _button(line, "Loop", _toggle_loop, LIME if looping else Color.TRANSPARENT)
		loop_button.tooltip_text = "Toggle playback looping"

func _new_visualizer(parent: Container) -> Control:
	var display := Visualizer.new()
	display.custom_minimum_size = Vector2(45, 26)
	display.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	display.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(display)
	return display

func _switch_view(index: int) -> void:
	_remember_scroll()
	grid_scroll = null
	view = index
	_build()

func _render_editor(animate: bool = true) -> void:
	_remember_scroll()
	grid_headers.clear()
	grid_scroll = null
	for child in editor.get_children():
		editor.remove_child(child)
		child.queue_free()
	match view:
		0: _sequencer()
		1: _piano_roll()
		2: _arrange()
		3: _mixer()
	if grid_scroll:
		var offset: Vector2i = scroll_offsets.get(view, Vector2i.ZERO)
		grid_scroll.set_deferred("scroll_horizontal", offset.x)
		grid_scroll.set_deferred("scroll_vertical", offset.y)
	if animate:
		editor.modulate.a = 0.76
		editor.create_tween().tween_property(editor, "modulate:a", 1.0, 0.17)
	_update_history()

func _remember_scroll() -> void:
	if is_instance_valid(grid_scroll):
		scroll_offsets[view] = Vector2i(grid_scroll.scroll_horizontal, grid_scroll.scroll_vertical)

func _heading(title: String, subtitle: String) -> HBoxContainer:
	var heading := _row(editor, 6)
	var copy := VBoxContainer.new()
	copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy.add_theme_constant_override("separation", 2)
	heading.add_child(copy)
	_label(copy, title, 23 if compact else 29, INK)
	if not compact:
		_label(copy, subtitle, 13, MUTED)
	return heading

func _pattern_picker(parent: Container) -> void:
	var choice := OptionButton.new()
	for p in song.patterns:
		choice.add_item(p.name)
	choice.select(current_pattern)
	choice.custom_minimum_size.x = 112
	choice.clip_text = true
	parent.add_child(choice)
	choice.item_selected.connect(func(index: int):
		current_pattern = index
		if pattern_only:
			_stop_audio()
		_render_editor()
	)

func _scroll(parent: Container, horizontal: bool) -> VBoxContainer:
	grid_scroll = ScrollContainer.new()
	grid_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if horizontal else ScrollContainer.SCROLL_MODE_DISABLED
	grid_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	grid_scroll.scroll_deadzone = 12
	grid_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	grid_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(grid_scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 5)
	grid_scroll.add_child(body)
	return body

func _sequencer() -> void:
	var heading := _heading("Step Sequencer", "16 steps per pattern  ·  Tap a step to build your rhythm")
	_pattern_picker(heading)
	var controls := _row(editor, 6)
	_button(controls, "+ Track", _instrument_menu)
	_button(controls, "+ Pattern", _add_pattern)
	if not compact:
		_button(controls, "Duplicate", _duplicate_pattern)
		_button(controls, "Rename", _rename_pattern)
	var body := _scroll(editor, true)
	var labels := _row(body, 4)
	_track_label(labels, "TRACK", MUTED)
	for step in 16:
		var mark := _label(labels, "%02d" % (step + 1), 12, MUTED)
		mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		mark.custom_minimum_size.x = _cell_width()
		mark.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid_headers.append(mark)
	for index in song.tracks.size():
		var track: Dictionary = song.tracks[index]
		var color := Color("#" + track.color)
		var lane := _row(body, 4)
		var select_track := _button(lane, track.name, _open_piano.bind(index), color.darkened(0.78))
		select_track.alignment = HORIZONTAL_ALIGNMENT_LEFT
		select_track.clip_text = true
		select_track.custom_minimum_size.x = _track_width()
		select_track.add_theme_color_override("font_color", color)
		select_track.tooltip_text = "Open %s in piano roll" % track.name
		for step in 16:
			var cell := Button.new()
			cell.custom_minimum_size = Vector2(_cell_width(), 45 if compact else 52)
			cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cell.tooltip_text = "%s · step %d" % [track.name, step + 1]
			_style_step(cell, index, step, -1)
			cell.pressed.connect(_toggle_note.bind(index, step, -1, cell))
			lane.add_child(cell)
	if not compact:
		var strip := _card(editor, BG, 10)
		var row := _row(strip, 10)
		_label(row, "SWING", 12, MUTED)
		_slider(row, song.swing, 0, 0.5, 0.01, 130, func(v: float): song.swing = v, "Swing")
		_label(row, "MASTER", 12, MUTED)
		_slider(row, song.master, 0, 1, 0.01, 130, func(v: float): song.master = v, "Master gain")

func _piano_roll() -> void:
	var heading := _heading("Piano Roll", "Draw notes or play A W S E D F T G Y H U J on your PC keyboard.")
	_pattern_picker(heading)
	var controls := _row(editor, 6)
	var track_list := OptionButton.new()
	for track in song.tracks:
		track_list.add_item(track.name)
	track_list.select(current_track)
	track_list.clip_text = true
	track_list.custom_minimum_size.x = 105
	track_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	track_list.item_selected.connect(func(i: int): current_track = i; _render_editor())
	controls.add_child(track_list)
	var reg := SpinBox.new()
	reg.min_value = 1
	reg.max_value = 7
	reg.value = octave
	reg.prefix = "Oct"
	reg.value_changed.connect(func(v: float): octave = int(v); _render_editor(false))
	controls.add_child(reg)
	var length := SpinBox.new()
	length.min_value = 1
	length.max_value = 8
	length.value = note_length
	length.prefix = "Len"
	length.tooltip_text = "Length of new notes in steps"
	length.value_changed.connect(func(v: float): note_length = int(v))
	controls.add_child(length)
	var vel := SpinBox.new()
	vel.min_value = 5
	vel.max_value = 100
	vel.value = velocity * 100.0
	vel.prefix = "Vel"
	vel.tooltip_text = "Velocity of new notes"
	vel.value_changed.connect(func(v: float): velocity = v / 100.0)
	if compact:
		var extra := _row(editor, 6)
		extra.add_child(vel)
	else:
		controls.add_child(vel)
	var grid := _scroll(editor, true)
	var header := _row(grid, 4)
	var caption := _label(header, "NOTE", 12, MUTED)
	caption.custom_minimum_size.x = 70
	for step in 16:
		var label := _label(header, str(step + 1), 12, MUTED)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.custom_minimum_size.x = _cell_width()
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid_headers.append(label)
	for semitone in range(11, -1, -1):
		var pitch := (octave + 1) * 12 + semitone
		var lane := _row(grid, 4)
		var key := _button(lane, NOTE_NAMES[semitone] + str(octave), _preview.bind(pitch), INK if semitone in [0, 2, 4, 5, 7, 9, 11] else RAISED)
		key.custom_minimum_size = Vector2(70, 35)
		for step in 16:
			var cell := Button.new()
			cell.custom_minimum_size = Vector2(_cell_width(), 35)
			cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cell.tooltip_text = "%s%d · step %d" % [NOTE_NAMES[semitone], octave, step + 1]
			_style_step(cell, current_track, step, pitch)
			cell.pressed.connect(_toggle_note.bind(current_track, step, pitch, cell))
			lane.add_child(cell)

func _arrange() -> void:
	var heading := _heading("Arrangement", "Build a song by placing patterns in playback order.")
	_pattern_picker(heading)
	_button(editor, "+ Add selected pattern", _append_bar, LIME)
	var body := _scroll(editor, false)
	if song.arrangement.is_empty():
		_label(body, "Add a pattern to start your arrangement.", 15, MUTED)
	for i in song.arrangement.size():
		var block := _card(body, RAISED, 8)
		var line := _row(block, 5)
		_label(line, "%02d" % (i + 1), 13, LIME)
		var p := OptionButton.new()
		for item in song.patterns:
			p.add_item(item.name)
		p.select(song.arrangement[i])
		p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		p.clip_text = true
		p.item_selected.connect(func(index: int): _checkpoint(); song.arrangement[i] = index; _changed())
		line.add_child(p)
		_button(line, "↑", _move_bar.bind(i, -1)).disabled = i == 0
		_button(line, "↓", _move_bar.bind(i, 1)).disabled = i == song.arrangement.size() - 1
		_button(line, "×", _remove_bar.bind(i)).tooltip_text = "Remove bar"

func _mixer() -> void:
	var heading := _heading("Mixer", "Shape each instrument and balance your master output.")
	_button(heading, "+ Track", _instrument_menu)
	var body := _scroll(editor, false)
	var master := _card(body, RAISED, 10)
	_label(master, "Master", 17, LIME)
	_mix_slider(master, "Gain", song.master, 0, 1, func(v: float): song.master = v)
	_mix_slider(master, "Swing", song.swing, 0, 0.5, func(v: float): song.swing = v)
	for i in song.tracks.size():
		var track: Dictionary = song.tracks[i]
		var wrap := _card(body, BG, 10)
		var line := _row(wrap, 6)
		var name_label := _label(line, track.name, 17, Color("#" + track.color))
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_button(line, "Mute", _toggle_track.bind(i, "mute"), LIME if track.mute else Color.TRANSPARENT)
		_button(line, "Solo", _toggle_track.bind(i, "solo"), LIME if track.solo else Color.TRANSPARENT)
		_button(line, "Edit", _track_editor.bind(i))
		_mix_slider(wrap, "Gain", track.gain, 0, 1.4, func(v: float): track.gain = v)
		_mix_slider(wrap, "Pan", track.pan, -1, 1, func(v: float): track.pan = v)
		_mix_slider(wrap, "Tone", track.tone, 0, 1, func(v: float): track.tone = v)

func _box(fill: Color, border: Color = Color.TRANSPARENT, radius: int = 8, margin: int = 0) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = border
	box.set_border_width_all(1 if border.a > 0 else 0)
	box.set_corner_radius_all(radius)
	for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
		box.set_content_margin(side, margin)
	return box

func _row(parent: Container, gap: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", gap)
	parent.add_child(row)
	return row

func _card(parent: Container, color: Color, inset: int) -> VBoxContainer:
	var box := PanelContainer.new()
	var glass := _box(color, BORDER, 12, inset)
	glass.shadow_color = Color("#00000066")
	glass.shadow_size = 7
	glass.shadow_offset = Vector2(0, 3)
	box.add_theme_stylebox_override("panel", glass)
	parent.add_child(box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	box.add_child(column)
	return column

func _label(parent: Container, value: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label

func _button(parent: Container, value: String, action: Callable, fill: Color = Color.TRANSPARENT) -> Button:
	var button := AnimatedButton.new()
	button.text = value
	button.custom_minimum_size = Vector2(44, 44) if compact else Vector2(34, 36)
	button.add_theme_font_size_override("font_size", 14)
	var color := RAISED if fill.a == 0 else fill
	button.add_theme_stylebox_override("normal", _box(color, color.lightened(0.09), 7, 6))
	button.add_theme_stylebox_override("hover", _box(color.lightened(0.11), color.lightened(0.25), 7, 6))
	button.add_theme_stylebox_override("pressed", _box(color.darkened(0.15), color, 7, 6))
	button.add_theme_stylebox_override("disabled", _box(BG, BORDER, 7, 6))
	button.add_theme_stylebox_override("focus", _box(Color.TRANSPARENT, LIME, 7))
	if color.get_luminance() > 0.5:
		for key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			button.add_theme_color_override(key, BG)
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _track_width() -> int:
	return 108 if compact else 145

func _cell_width() -> int:
	return 36 if compact else 31

func _track_label(parent: Container, value: String, color: Color) -> void:
	var label := _label(parent, value, 12, color)
	label.custom_minimum_size.x = _track_width()

func _slider(parent: Container, value: float, low: float, high: float, step: float, width: int, setter: Callable, title: String) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.value = value
	slider.tooltip_text = title
	slider.custom_minimum_size = Vector2(width, 40 if compact else 29)
	slider.drag_started.connect(_checkpoint)
	slider.value_changed.connect(func(v: float):
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not OS.has_feature("android"):
			_checkpoint()
		setter.call(v)
		_changed()
	)
	parent.add_child(slider)
	return slider

func _mix_slider(parent: Container, title: String, value: float, low: float, high: float, setter: Callable) -> void:
	var line := _row(parent, 7)
	_label(line, title, 13, MUTED).custom_minimum_size.x = 54
	var slider := _slider(line, value, low, high, 0.01, 55, setter, title)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var amount := _label(line, "%.2f" % value, 13, INK)
	amount.custom_minimum_size.x = 46
	slider.value_changed.connect(func(v: float): amount.text = "%.2f" % v)

func _has_note(index: int, step: int, pitch: int) -> bool:
	for note in song.patterns[current_pattern].lanes[index]:
		if note.step == step and (pitch < 0 or pitch == note.pitch):
			return true
	return false

func _style_step(button: Button, index: int, step: int, pitch: int) -> void:
	var tint := Color("#" + song.tracks[index].color)
	var on := _has_note(index, step, pitch)
	var color := tint if on else (RAISED if step / 4 % 2 == 0 else BG.lightened(0.022))
	if pitch >= 0 and not on:
		for note in song.patterns[current_pattern].lanes[index]:
			if note.pitch == pitch and step > note.step and step < note.step + note.length:
				color = tint.darkened(0.64)
				break
	for entry in [["normal", color], ["hover", color.lightened(0.13)], ["pressed", color.lightened(0.22)]]:
		button.add_theme_stylebox_override(entry[0], _box(entry[1], color.lightened(0.06), 5))
	button.add_theme_stylebox_override("focus", _box(Color.TRANSPARENT, tint, 5))
	button.text = "·" if on else ""
	button.add_theme_color_override("font_color", BG)
	button.add_theme_color_override("font_hover_color", BG)
	button.add_theme_color_override("font_pressed_color", BG)
	button.add_theme_color_override("font_focus_color", BG)

func _toggle_note(index: int, step: int, pitch: int, cell: Button) -> void:
	_checkpoint()
	var lane: Array = song.patterns[current_pattern].lanes[index]
	if _has_note(index, step, pitch):
		for i in range(lane.size() - 1, -1, -1):
			if lane[i].step == step and (pitch < 0 or lane[i].pitch == pitch):
				lane.remove_at(i)
	else:
		var chosen: int = pitch if pitch >= 0 else _default_pitch(song.tracks[index].voice)
		lane.append({"step": step, "pitch": chosen, "length": note_length if pitch >= 0 else 1, "velocity": velocity})
		_preview(chosen, index)
	if pitch < 0:
		_style_step(cell, index, step, pitch)
	else:
		var row := cell.get_parent()
		for column in 16:
			_style_step(row.get_child(column + 1), index, column, pitch)
	cell.pivot_offset = cell.size / 2
	cell.scale = Vector2.ONE * 0.89
	cell.create_tween().tween_property(cell, "scale", Vector2.ONE, 0.20).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_changed()

func _open_piano(index: int) -> void:
	current_track = index
	var lane: Array = song.patterns[current_pattern].lanes[index]
	if not lane.is_empty():
		octave = int(lane[0].pitch) / 12 - 1
	_switch_view(1)

func _instrument_menu() -> void:
	if song.tracks.size() >= Song.MAX_TRACKS:
		_status("This project has reached its 12-track limit")
		return
	popup.clear()
	var families := [
		["DRUMS", range(0, 4)], ["SYNTHS & KEYS", range(4, 21)], ["GUITARS", range(21, 26)],
		["BASS", range(26, 28)], ["STRINGS", range(28, 34)], ["WINDS", range(34, 39)],
		["CHOIR", range(39, 41)], ["MALLETS & FOLK", range(41, 48)], ["YOUR RECORDINGS", range(48, 49)]
	]
	for family in families:
		popup.add_separator(family[0])
		for i in family[1]:
			popup.add_item(Song.INSTRUMENTS[i], 100 + i)
	_position_popup()

func _add_track(voice: int) -> void:
	if voice == 48 and not song.has("user_sample"):
		sample_status.text = "Record or import a sample before adding this track."
		sample_dialog.popup_centered()
		return
	_checkpoint()
	song.tracks.append(Song.track(voice))
	for p in song.patterns:
		p.lanes.append([])
	current_track = song.tracks.size() - 1
	_render_editor()
	_changed()

func _add_pattern(duplicate: bool = false) -> void:
	if song.patterns.size() >= Song.MAX_PATTERNS:
		_status("This project has reached its 12-pattern limit")
		return
	_checkpoint()
	var p: Dictionary = song.patterns[current_pattern].duplicate(true) if duplicate else Song.pattern("Pattern %d" % (song.patterns.size() + 1), song.tracks.size())
	if duplicate:
		p.name = str(p.name).substr(0, 31) + " copy"
	song.patterns.append(p)
	current_pattern = song.patterns.size() - 1
	if pattern_only:
		_stop_audio()
	_render_editor()
	_changed()

func _duplicate_pattern() -> void:
	_add_pattern(true)

func _rename_pattern() -> void:
	_name_dialog("Rename pattern", song.patterns[current_pattern].name, 36, func(value: String):
		_checkpoint()
		song.patterns[current_pattern].name = value
		_render_editor()
		_changed()
	)

func _remove_pattern() -> void:
	if song.patterns.size() <= 1:
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = "Remove pattern"
	dialog.dialog_text = "Remove this pattern and its bars from the arrangement?"
	dialog.confirmed.connect(func():
		_checkpoint()
		song.patterns.remove_at(current_pattern)
		for i in range(song.arrangement.size() - 1, -1, -1):
			if song.arrangement[i] == current_pattern:
				song.arrangement.remove_at(i)
			elif song.arrangement[i] > current_pattern:
				song.arrangement[i] -= 1
		_clamp_selection()
		_stop_audio()
		_render_editor()
		_changed()
		dialog.queue_free()
	)
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered(Vector2i(310, 130))

func _append_bar() -> void:
	if song.arrangement.size() >= Song.MAX_ARRANGEMENT:
		_status("This arrangement has reached its 24-bar limit")
		return
	_checkpoint()
	song.arrangement.append(current_pattern)
	_render_editor()
	_changed()

func _move_bar(index: int, offset: int) -> void:
	_checkpoint()
	var other := index + offset
	var previous: int = song.arrangement[other]
	song.arrangement[other] = song.arrangement[index]
	song.arrangement[index] = previous
	_render_editor(false)
	_changed()

func _remove_bar(index: int) -> void:
	_checkpoint()
	song.arrangement.remove_at(index)
	_render_editor(false)
	_changed()

func _toggle_track(index: int, key: String) -> void:
	_checkpoint()
	song.tracks[index][key] = not song.tracks[index][key]
	_render_editor(false)
	_changed()

func _track_editor(index: int) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "Edit track"
	dialog.ok_button_text = "Apply"
	dialog.add_button("Remove track", true, "remove").disabled = song.tracks.size() == 1
	var fields := VBoxContainer.new()
	dialog.add_child(fields)
	var field := LineEdit.new()
	field.text = song.tracks[index].name
	field.max_length = 36
	fields.add_child(field)
	var voice_picker := OptionButton.new()
	for instrument in Song.INSTRUMENTS:
		voice_picker.add_item(instrument)
	voice_picker.select(song.tracks[index].voice)
	fields.add_child(voice_picker)
	dialog.confirmed.connect(func():
		_checkpoint()
		var track: Dictionary = song.tracks[index]
		track.voice = voice_picker.selected
		track.color = Song.COLORS[track.voice]
		track.name = field.text.strip_edges() if not field.text.strip_edges().is_empty() else Song.INSTRUMENTS[track.voice]
		_render_editor()
		_changed()
		dialog.queue_free()
	)
	dialog.custom_action.connect(func(_action: StringName):
		_checkpoint()
		song.tracks.remove_at(index)
		for p in song.patterns:
			p.lanes.remove_at(index)
		current_track = mini(current_track, song.tracks.size() - 1)
		_render_editor()
		_changed()
		dialog.queue_free()
	)
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered(Vector2i(315, 160))

func _name_dialog(title: String, original: String, limit: int, callback: Callable) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = title
	var field := LineEdit.new()
	field.text = original
	field.max_length = limit
	dialog.add_child(field)
	dialog.register_text_enter(field)
	dialog.confirmed.connect(func():
		var value := field.text.strip_edges()
		if not value.is_empty():
			callback.call(value)
		dialog.queue_free()
	)
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered(Vector2i(305, 110))
	field.grab_focus()
	field.select_all()

func _checkpoint() -> void:
	if undo_stack.is_empty() or undo_stack.back() != song:
		undo_stack.append(song.duplicate(true))
		if undo_stack.size() > 60:
			undo_stack.pop_front()
	redo_stack.clear()

func _history(redo: bool) -> void:
	var source := redo_stack if redo else undo_stack
	var destination := undo_stack if redo else redo_stack
	if source.is_empty():
		return
	destination.append(song.duplicate(true))
	song = source.pop_back()
	_clamp_selection()
	_stop_audio()
	_build()
	_changed()

func _clamp_selection() -> void:
	current_pattern = clampi(current_pattern, 0, song.patterns.size() - 1)
	current_track = clampi(current_track, 0, song.tracks.size() - 1)

func _update_history() -> void:
	if is_instance_valid(undo_button):
		undo_button.disabled = undo_stack.is_empty()
	if is_instance_valid(redo_button):
		redo_button.disabled = redo_stack.is_empty()

func _changed() -> void:
	save_timer.start()
	_update_history()
	_status("Restart playback to hear edits" if player.playing or render_thread else "Saving project…")

func _autosave() -> void:
	var file := FileAccess.open(AUTOSAVE + ".tmp", FileAccess.WRITE)
	if file == null:
		_status("Could not save this project")
		return
	file.store_string(JSON.stringify(song))
	file.close()
	var result := DirAccess.rename_absolute(AUTOSAVE + ".tmp", AUTOSAVE)
	if result != OK:
		_status("Could not save this project")
	elif not player.playing and not render_thread:
		_status("Autosaved on this device")

func _status(message: String) -> void:
	if is_instance_valid(status_label):
		status_label.text = message
		status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS

func _show_menu() -> void:
	popup.clear()
	popup.add_item("New project", 1)
	popup.add_item("Load demo", 2)
	popup.add_item("Rename project", 3)
	popup.add_separator()
	popup.add_item("Open project file", 4)
	popup.add_item("Save project file", 5)
	popup.add_item("Export arrangement as WAV mixdown", 6)
	popup.add_item("Export arrangement as MIDI", 14)
	popup.add_item("Record or import a sample", 15)
	popup.add_separator()
	popup.add_item("Undo", 7)
	popup.set_item_disabled(popup.item_count - 1, undo_stack.is_empty())
	popup.add_item("Redo", 8)
	popup.set_item_disabled(popup.item_count - 1, redo_stack.is_empty())
	popup.add_item("Duplicate selected pattern", 9)
	popup.add_item("Rename selected pattern", 10)
	popup.add_item("Remove selected pattern", 13)
	popup.set_item_disabled(popup.item_count - 1, song.patterns.size() == 1)
	popup.add_check_item("Loop playback", 11)
	popup.set_item_checked(popup.item_count - 1, looping)
	popup.add_check_item("Follow playhead", 12)
	popup.set_item_checked(popup.item_count - 1, follow)
	_position_popup()

func _position_popup() -> void:
	popup.reset_size()
	var point := Vector2i(get_local_mouse_position())
	if compact:
		point = Vector2i(12, 48)
	point.x = clampi(point.x, 6, maxi(6, int(size.x) - 248))
	point.y = clampi(point.y, 6, maxi(6, int(size.y) - popup.size.y - 6))
	popup.position = point
	popup.popup()

func _menu_selected(id: int) -> void:
	if id >= 100:
		_add_track(id - 100)
		return
	match id:
		1: _replace_song(Song.blank())
		2: _replace_song(Song.demo())
		3: _name_dialog("Rename project", song.title, 70, func(value: String): _checkpoint(); song.title = value; _build(); _changed())
		4: _pick_file("open")
		5: _pick_file("save")
		6: _pick_file("export")
		7: _history(false)
		8: _history(true)
		9: _duplicate_pattern()
		10: _rename_pattern()
		11: _toggle_loop()
		12: follow = not follow
		13: _remove_pattern()
		14: _pick_file("midi")
		15: sample_dialog.popup_centered()

func _replace_song(next: Dictionary) -> void:
	_checkpoint()
	song = next
	current_pattern = 0
	current_track = 0
	_stop_audio()
	_build()
	_changed()

func _pick_file(action: String) -> void:
	selected_file_action = action
	file_picker.access = FileDialog.ACCESS_USERDATA if OS.has_feature("android") else FileDialog.ACCESS_FILESYSTEM
	file_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE if action in ["open", "sample_import"] else FileDialog.FILE_MODE_SAVE_FILE
	file_picker.title = {"open": "Open project", "save": "Save project", "export": "Export arrangement as WAV mixdown", "midi": "Export arrangement as MIDI", "sample": "Save sample as WAV", "sample_import": "Import WAV sample"}[action]
	file_picker.filters = PackedStringArray(["*.mid ; MIDI file"] if action == "midi" else (["*.waveform ; Waveform project"] if action in ["open", "save"] else ["*.wav ; WAV audio"]))
	if action not in ["open", "sample_import"]:
		file_picker.current_file = song.title.validate_filename() + (" Sample.wav" if action == "sample" else (".wav" if action == "export" else (".mid" if action == "midi" else ".waveform")))
	file_picker.popup_centered_ratio(0.90)

func _file_selected(path: String) -> void:
	match selected_file_action:
		"open":
			var next := _read_project(path)
			if next.is_empty():
				_status("This file is not a valid Waveform project")
			else:
				_replace_song(next)
		"save":
			_write_file(_with_extension(path, ".waveform"), JSON.stringify(song, "  ").to_utf8_buffer())
		"export":
			if song.arrangement.is_empty():
				_status("Place a pattern in the arrangement before exporting")
			else:
				_start_render("export", song.arrangement, _with_extension(path, ".wav"))
		"midi":
			if song.arrangement.is_empty():
				_status("Place a pattern in the arrangement before exporting")
			else:
				_write_file(_with_extension(path, ".mid"), Sound.midi(song, song.arrangement))
		"sample":
			if sample_recording == null:
				_status("Record or import a WAV sample before saving it")
			else:
				var save_error := sample_recording.save_to_wav(_with_extension(path, ".wav"))
				_status("Saved sample as WAV" if save_error == OK else "Could not save sample")
		"sample_import":
			var imported := AudioStreamWAV.load_from_file(path)
			if imported == null or imported.data.is_empty() or imported.format not in [AudioStreamWAV.FORMAT_8_BITS, AudioStreamWAV.FORMAT_16_BITS]:
				sample_status.text = "Choose an uncompressed 8-bit or 16-bit PCM WAV file."
				return
			sample_recording = imported
			sample_status.text = "WAV sample loaded — preview or save a copy."
			sample_play_button.disabled = false
			sample_save_button.disabled = false
			sample_track_button.disabled = false

func _with_extension(path: String, extension: String) -> String:
	return path if path.to_lower().ends_with(extension) else path + extension

func _read_project(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 6 * 1024 * 1024:
		return {}
	return Song.decode(JSON.parse_string(file.get_as_text()))

func _write_file(path: String, bytes: PackedByteArray) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_status("Could not write " + path.get_file())
		return
	file.store_buffer(bytes)
	var result := file.get_error()
	file.close()
	_status(("Saved " if result == OK else "Could not write ") + path.get_file())

func _toggle_loop() -> void:
	looping = not looping
	_stop_audio()
	_build()

func _toggle_play() -> void:
	if player.playing or render_thread:
		_stop_audio()
		return
	var order: Array = [current_pattern] if pattern_only else song.arrangement
	if order.is_empty():
		_status("Add a pattern to the arrangement first")
		return
	active_bpm = song.bpm
	active_bars = order.size()
	_start_render("play", order)

func _stop_audio() -> void:
	transport_ticket += 1
	player.stop()
	player.stream = null
	if is_instance_valid(clock_label):
		clock_label.text = "01.01"
	_update_transport()

func _start_render(action: String, order: Array, path: String = "") -> void:
	if render_thread:
		_status("An audio render is already running")
		return
	var snapshot := song.duplicate(true)
	var snapshot_order := order.duplicate()
	var ticket := transport_ticket
	render_thread = Thread.new()
	var result := render_thread.start(func() -> Dictionary:
		return {"action": action, "ticket": ticket, "path": path, "pcm": Sound.render(snapshot, snapshot_order, action == "export")}
	)
	if result != OK:
		render_thread = null
		_status("Could not start audio rendering")
	else:
		_status("Rendering audio…")
	_update_transport()

func _update_transport() -> void:
	if is_instance_valid(play_button):
		play_button.text = "Ⅱ" if player.playing else ("…" if render_thread else "▶")
	if is_instance_valid(visualizer):
		visualizer.active = player.playing
		visualizer.queue_redraw()

func _preview(pitch: int, index: int = -1) -> void:
	var track: Dictionary = song.tracks[current_track if index == -1 else index]
	var target := audition
	for voice in audition_voices:
		if not voice.playing:
			target = voice
			break
	if target.playing:
		target = audition_voices[audition_cursor % audition_voices.size()]
		audition_cursor += 1
	target.stream = Sound.sample_preview(song.user_sample, pitch) if int(track.voice) == 48 and song.has("user_sample") else Sound.preview(track, pitch)
	target.play()

func _default_pitch(voice: int) -> int:
	match voice:
		0: return 36
		1: return 38
		2: return 42
		3: return 39
		4: return 36
		7: return 48
		_: return 60

