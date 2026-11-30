extends SceneTree

const Song = preload("res://studio/song.gd")
const Sound = preload("res://studio/audio.gd")
const Studio = preload("res://studio/main.tscn")
const AnimatedButton = preload("res://studio/animated_button.gd")
const Visualizer = preload("res://studio/visualizer.gd")

var failures := 0
var studio: Control

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)

func button_with_text(node: Node, value: String) -> Button:
	if node is Button and (node as Button).text == value:
		return node
	for child in node.get_children():
		var found := button_with_text(child, value)
		if found:
			return found
	return null

func button_with_tooltip(node: Node, value: String) -> Button:
	if node is Button and (node as Button).tooltip_text == value:
		return node
	for child in node.get_children():
		var found := button_with_tooltip(child, value)
		if found:
			return found
	return null

func first_node_of_type(node: Node, type_name: String) -> Node:
	if node.is_class(type_name):
		return node
	for child in node.get_children():
		var found := first_node_of_type(child, type_name)
		if found:
			return found
	return null

func dialog_with_title(title: String) -> ConfirmationDialog:
	for child in studio.get_children():
		if child is ConfirmationDialog and (child as ConfirmationDialog).title == title:
			return child
	return null

func press_key(key: Key, control := false, shift := false) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.pressed = true
	event.ctrl_pressed = control
	event.shift_pressed = shift
	studio._unhandled_key_input(event)

func run() -> void:
	if FileAccess.file_exists("user://current.waveform"):
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://current.waveform"))
	studio = Studio.instantiate()
	root.add_child(studio)
	root.size = Vector2i(1280, 800)
	await process_frame
	check(studio.song.title == "Midnight Drive", "Initial project and main scene")
	check(not studio.sample_dialog.visible, "Sample dialog stays hidden on startup")
	check(button_with_text(studio, "Sequencer") != null and button_with_text(studio, "Mixer") != null, "Desktop navigation is built")
	var desktop_tempo := first_node_of_type(studio, "SpinBox") as SpinBox
	check(desktop_tempo != null and desktop_tempo.custom_minimum_size.x >= 96 and desktop_tempo.value == 124, "Desktop tempo control shows a three-digit BPM value")

	# Exercise the actual button signals for each main view.
	for pair in [["Sequencer", 0], ["Piano roll", 1], ["Arrange", 2], ["Mixer", 3]]:
		var tab := button_with_text(studio, pair[0])
		check(tab != null, "View tab exists: %s" % pair[0])
		if tab:
			tab.pressed.emit()
			await process_frame
			check(studio.view == pair[1], "View tab switches to %s" % pair[0])
	
	# Sequencer note placement and removal through the step button signal.
	studio._switch_view(0)
	var step := button_with_tooltip(studio, "Kick · step 1")
	check(step != null, "Sequencer step control exists")
	if step:
		step.pressed.emit()
		check(studio.song.patterns[0].lanes[0].size() == 3, "Step button removes an existing note")
		var replacement := button_with_tooltip(studio, "Kick · step 1")
		if replacement:
			replacement.pressed.emit()
		check(studio.song.patterns[0].lanes[0].size() == 4, "Step button adds the note again")
	
	# Pattern selection, adding, duplicating, undo and redo.
	var pattern_picker := first_node_of_type(studio.editor, "OptionButton") as OptionButton
	check(pattern_picker != null and pattern_picker.item_count == 2, "Pattern picker lists patterns")
	if pattern_picker:
		pattern_picker.item_selected.emit(1)
		check(studio.current_pattern == 1, "Pattern picker changes selection")
	studio._add_pattern()
	check(studio.song.patterns.size() == 3, "Add pattern action")
	studio._duplicate_pattern()
	check(studio.song.patterns.size() == 4, "Duplicate pattern action")
	studio._history(false)
	check(studio.song.patterns.size() == 3, "Undo reverses a pattern edit")
	studio._history(true)
	check(studio.song.patterns.size() == 4, "Redo restores a pattern edit")

	# Rename and remove dialogs are driven through their confirmation signals.
	studio._rename_pattern()
	var rename_dialog := dialog_with_title("Rename pattern")
	var rename_field := first_node_of_type(rename_dialog, "LineEdit") as LineEdit if rename_dialog else null
	check(rename_field != null, "Rename dialog exposes an editable name")
	if rename_field:
		rename_field.text = "Interaction Test"
		rename_dialog.confirmed.emit()
		check(studio.song.patterns[studio.current_pattern].name == "Interaction Test", "Pattern rename applies")
		await process_frame
	studio._remove_pattern()
	var remove_dialog := dialog_with_title("Remove pattern")
	check(remove_dialog != null, "Remove pattern asks for confirmation")
	if remove_dialog:
		remove_dialog.confirmed.emit()
		check(studio.song.patterns.size() == 3, "Confirmed pattern removal updates the project")
		await process_frame

	# Track creation, edit, mute, solo, removal, and lane consistency.
	studio._instrument_menu()
	studio.popup.id_pressed.emit(106)
	check(studio.song.tracks.size() == 7 and studio.song.tracks[6].voice == 6, "Instrument menu adds the selected track")
	studio._toggle_track(0, "mute")
	check(studio.song.tracks[0].mute, "Mixer mute action toggles")
	studio._toggle_track(0, "solo")
	check(studio.song.tracks[0].solo, "Mixer solo action toggles")
	studio._track_editor(6)
	var edit_dialog := dialog_with_title("Edit track")
	var edit_name := first_node_of_type(edit_dialog, "LineEdit") as LineEdit if edit_dialog else null
	var edit_voice := first_node_of_type(edit_dialog, "OptionButton") as OptionButton if edit_dialog else null
	check(edit_name != null and edit_voice != null, "Track editor exposes name and instrument controls")
	if edit_dialog and edit_name and edit_voice:
		edit_name.text = "Bell"
		edit_voice.select(7)
		edit_dialog.confirmed.emit()
		check(studio.song.tracks[6].name == "Bell" and studio.song.tracks[6].voice == 7, "Track edit applies name and instrument")
		await process_frame
	studio._track_editor(6)
	edit_dialog = dialog_with_title("Edit track")
	if edit_dialog:
		edit_dialog.custom_action.emit("remove")
		check(studio.song.tracks.size() == 6, "Track removal action")
		check(studio.song.patterns.all(func(pattern): return pattern.lanes.size() == studio.song.tracks.size()), "Track removal keeps pattern lanes aligned")
		await process_frame

	# Arrangement controls and bounds.
	studio._switch_view(2)
	var original_bars: Array = studio.song.arrangement.duplicate()
	studio._append_bar()
	check(studio.song.arrangement.size() == original_bars.size() + 1, "Append arrangement bar")
	studio._move_bar(0, 1)
	check(studio.song.arrangement[1] == original_bars[0], "Move arrangement bar down")
	studio._move_bar(1, -1)
	check(studio.song.arrangement[0] == original_bars[0], "Move arrangement bar up")
	studio._remove_bar(studio.song.arrangement.size() - 1)
	check(studio.song.arrangement == original_bars, "Remove arrangement bar")

	# Mixer sliders, keyboard shortcuts, audition, and transport.
	studio._switch_view(3)
	var sliders := []
	_collect_sliders(studio, sliders)
	check(sliders.size() >= 3, "Mixer renders master and per-track sliders")
	if sliders.size() >= 2:
		var old_master: float = studio.song.master
		(sliders[0] as HSlider).value = clampf(old_master - 0.1, 0.0, 1.0)
		check(not is_equal_approx(studio.song.master, old_master), "Master gain slider changes project data")
	studio._switch_view(1)
	press_key(KEY_A)
	check(studio.audition.stream != null, "Piano key shortcut auditions a note")
	press_key(KEY_S, true)
	check(FileAccess.file_exists(studio.AUTOSAVE), "Ctrl+S saves the active project")
	press_key(KEY_SPACE)
	while studio.render_thread:
		await process_frame
	check(studio.player.stream != null, "Space starts rendered playback")
	press_key(KEY_SPACE)
	check(not studio.player.playing, "Space stops playback")
	var was_looping: bool = studio.looping
	studio._menu_selected(11)
	check(studio.looping != was_looping, "Loop menu action toggles")
	var was_following: bool = studio.follow
	studio._menu_selected(12)
	check(studio.follow != was_following, "Follow menu action toggles")

	# Project menu, save/open, and WAV export.
	studio._show_menu()
	check(studio.popup.item_count >= 15, "Project menu exposes project and playback commands")
	studio._menu_selected(1)
	check(studio.song.title == "Untitled Project", "New project menu action")
	studio._menu_selected(2)
	check(studio.song.title == "Midnight Drive", "Load demo menu action")
	studio.selected_file_action = "save"
	var project_path := "user://ui-interaction-test.waveform"
	studio._file_selected(project_path)
	check(FileAccess.file_exists(project_path), "Save project file action writes a project")
	studio._replace_song(Song.blank())
	studio.selected_file_action = "open"
	studio._file_selected(project_path)
	check(studio.song.title == "Midnight Drive", "Open project file action restores saved project")
	studio.selected_file_action = "export"
	var wav_path := "user://ui-interaction-test.wav"
	studio._file_selected(wav_path)
	while studio.render_thread:
		await process_frame
	check(FileAccess.file_exists(wav_path), "Export arrangement action writes a WAV")
	if FileAccess.file_exists(wav_path):
		var wav := FileAccess.get_file_as_bytes(wav_path)
		check(wav.slice(0, 4).get_string_from_ascii() == "RIFF", "Exported audio has a RIFF header")
	var recorded := AudioStreamWAV.new()
	recorded.format = AudioStreamWAV.FORMAT_16_BITS
	recorded.mix_rate = Sound.RATE
	recorded.stereo = true
	recorded.data = PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0])
	studio.sample_recording = recorded
	studio.selected_file_action = "sample"
	var sample_path := "user://ui-interaction-sample.wav"
	studio._file_selected(sample_path)
	check(FileAccess.file_exists(sample_path) and FileAccess.get_file_as_bytes(sample_path).slice(0, 4).get_string_from_ascii() == "RIFF", "Sample saves as WAV")
	studio.sample_recording = null
	studio.selected_file_action = "sample_import"
	studio._file_selected(sample_path)
	check(studio.sample_recording != null and studio.sample_recording.data.size() == recorded.data.size(), "PCM WAV sample imports into the preview workflow")
	check(not studio.sample_play_button.disabled and not studio.sample_save_button.disabled and not studio.sample_track_button.disabled, "Imported sample enables preview, save, and track creation")
	var track_count_before_sample: int = studio.song.tracks.size()
	studio._add_sample_track()
	check(studio.song.tracks.size() == track_count_before_sample + 1 and studio.song.tracks.back().voice == 48, "Imported recording creates a sampler track")
	check(studio.song.has("user_sample") and studio.song.patterns.all(func(pattern): return pattern.lanes.size() == studio.song.tracks.size()), "Sampler audio and arrangement lanes stay aligned")
	studio._preview(60)
	check(studio.audition.stream != null, "Sampler track auditions through the PC keyboard preview path")
	studio._menu_selected(15)
	check(studio.sample_dialog.visible and studio.sample_record_button.text == "Start recording" and button_with_text(studio.sample_dialog, "Import WAV") != null and button_with_text(studio.sample_dialog, "Add sample track") != null, "Sample dialog offers microphone recording, WAV import, and playable sample tracks")
	var sample_actions := first_node_of_type(studio.sample_dialog, "GridContainer") as GridContainer
	check(sample_actions != null and sample_actions.columns == 2 and sample_actions.get_child_count() == 5, "Sample actions use a touch-friendly two-column layout")
	studio.sample_dialog.hide()

	# Compact layout and animated widgets.
	studio.size = Vector2(390, 844)
	studio._on_resize()
	check(studio.compact, "Narrow window enables compact layout")
	var compact_tempo := first_node_of_type(studio, "SpinBox") as SpinBox
	check(compact_tempo != null and compact_tempo.custom_minimum_size.x >= 72 and compact_tempo.value == 124, "Compact tempo control keeps all BPM digits visible")
	check(button_with_text(studio, "Project") != null and button_with_text(studio, "Export WAV") == null, "Compact layout keeps file access while moving export into the menu")
	var compact_tab := button_with_text(studio, "Sequencer")
	check(compact_tab != null and compact_tab.custom_minimum_size.x >= 44 and compact_tab.custom_minimum_size.y >= 44, "Compact buttons meet touch target size")
	var glass_card := studio.editor.get_parent() as PanelContainer
	var glass_style := glass_card.get_theme_stylebox("panel") as StyleBoxFlat if glass_card else null
	check(glass_style != null and glass_style.shadow_size > 0 and glass_style.border_color.a > 0, "Cards use a translucent glass surface and rim")
	var animated := AnimatedButton.new()
	animated.text = "Motion test"
	animated.size = Vector2(100, 44)
	studio.add_child(animated)
	await process_frame
	for pair in [["mouse_entered", 1.025], ["mouse_exited", 1.0], ["button_down", 0.96], ["button_up", 1.0]]:
		animated.emit_signal(pair[0])
		await create_timer(0.2).timeout
		check(animated.scale.is_equal_approx(Vector2.ONE * pair[1]), "Button animation completes: %s" % pair[0])
	var visualizer := Visualizer.new()
	visualizer.size = Vector2(240, 40)
	studio.add_child(visualizer)
	visualizer.active = true
	await create_timer(0.12).timeout
	check(visualizer.time > 0.0, "Active visualizer advances its animation")
	visualizer.active = false
	var frozen_time: float = visualizer.time
	await create_timer(0.08).timeout
	check(is_equal_approx(visualizer.time, frozen_time), "Inactive visualizer stops animating")

	studio.queue_free()
	await process_frame
	print("UI interaction checks completed with %d failures." % failures)
	quit(1 if failures else 0)

func _collect_sliders(node: Node, result: Array) -> void:
	if node is HSlider:
		result.append(node)
	for child in node.get_children():
		_collect_sliders(child, result)

