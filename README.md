<p align="center">
  <img src="docs/app-icon.png" width="84" alt="VoiceNotes app icon">
</p>

<h1 align="center">VoiceNotes</h1>

<p align="center">A native macOS notebook for writing and recording.</p>

Write a note from scratch, turn a recording into a summary, or add a recording to a note you’re already writing. A black glass bubble shows your waveform, turns into a rotating particle globe while your speech is processed, and expands into the finished note.

## Get started

Requires macOS 26 or later and Xcode 26 or its Command Line Tools.

```sh
./scripts/build-app.sh
open dist/VoiceNotes.app
```

- **New Note** starts a blank note. Edits save automatically. Use the formatting toolbar or type Markdown directly.
- **Record** starts a new voice note. The default global shortcut is **Control–Shift–Space**. Change it or switch to toggle in **Settings**.
- **Add recording** appends a summary to the note you have open and keeps the transcript with it. Use **More** to copy the transcript, export Markdown, pin, or delete the note.

VoiceNotes runs in the background without a Dock icon. Open the notebook from the globe in the menu bar or from Finder. Drag the recording bubble to move it, or reset its position above the Dock in **Settings**.

## Transcription and summaries

Audio is transcribed on your Mac. The first recording may need microphone permission and a speech asset download.

**On-device** summaries use Apple Intelligence when available. To use **DeepSeek**, choose it in Settings and save your API key to Keychain. DeepSeek receives the transcript and bills your API account.

Notes stay in `~/Library/Application Support/VoiceNotes/Notes.json`. Temporary audio is removed after transcription or when discarded. Run `./scripts/test.sh` to test the project locally.
