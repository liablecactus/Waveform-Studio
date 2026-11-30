# Waveform Studio

Waveform Studio is a native music production app for Windows and Android, built with Godot. It opens with an editable demo called Midnight Drive and works offline.

- Program drums and pitched instruments on a 16-step grid. Use the piano roll for chords, octave selection, note length, and velocity.
- Arrange up to 24 bars, with up to 12 reusable patterns and 12 tracks per project. Use **Pattern** or **Song** on the transport to choose what plays.
- Mix 48 built-in instrument voices across drums, pianos, electric keys, clavinet, harpsichord, acoustic/electric guitars, basses, bowed and plucked strings, woodwinds, brass, choir, mallet instruments, and synths. Shape tracks with gain, pan, tone, mute, and solo, plus project swing and master gain. The Piano Roll lets you audition the selected instrument on the PC keyboard with `A W S E D F T G Y H U J`; its octave control shifts the range.
- The app autosaves your active project. The Project menu opens or saves portable `.waveform` project files, exports a 44.1 kHz stereo PCM WAV mixdown, and exports an arrangement as a multitrack Standard MIDI File for use in other music software.
- **Record or import a sample** offers a 15-second microphone recorder and a WAV import fallback. You can preview and save an uncompressed 8-bit or 16-bit PCM WAV, or add it as a playable **Recorded Sample** track; the audio is stored with the project and can be triggered from the sequencer or PC keyboard. Use a separate recorder and import its WAV when the device microphone driver or permissions are unreliable. Microphone permission is requested only when recording starts. Windows can browse the file system; Android file access uses the app's accessible storage.
- On Windows, use **Space** for transport, **Ctrl+Z** and **Ctrl+Shift+Z** for undo and redo, and the **A/W/S/E/D/F/T/G/Y/H/U/J** piano layout to audition notes. On Android, swipe the grid to scroll and use the Project menu for undo and redo. The Android file picker saves to the app's storage.

## Build with GitHub Actions

1. Extract the source archive and add its contents to the root of a GitHub repository. Include the hidden `.github` directory.
2. Open **Actions → Build native apps**. A push starts a build automatically. **Run workflow** starts one manually.
3. Download the artifacts from the completed run.

| Artifact | Use |
| --- | --- |
| **Waveform-Studio-Windows-x64** | Extract the inner ZIP and run `Waveform Studio.exe` with the `.pck` file alongside it. |
| **Waveform-Studio-Android** | Extract the artifact and install its APK on an ARM64 Android device or x86-64 emulator. |

The Windows executable is unsigned. The Android workflow uses an ephemeral development signing key for sideloading. Installing a rebuild over an earlier CI build requires the same signing key. For development builds signed by different keys, uninstalling the earlier build clears its app data, so preserve any projects you need before doing so.

## Run from source

Open `project.godot` in Godot 4.4.1 or newer and press **F6** from `studio/main.tscn` or **F5** from the project. Run the smoke checks after importing the project with:

```sh
godot --headless --script res://tests/studio_test.gd
godot --headless --script res://tests/ui_interaction_test.gd
```

The checks cover DSP output across the built-in instrument bank, sample persistence and arrangement rendering, MIDI/WAV data, project validation, editor controls, note and pattern editing, tracks, arrangement, mixer sliders, keyboard shortcuts, transport, save/open/export actions, compact layout, button animations, the visualizer, and autosave. The workflow cross-exports both native targets using matching Godot templates.

