# Retrograde Celestial – macOS Development Guide

A real-time voice dictation app for macOS, powered by [ElevenLabs Scribe v2 Realtime](https://elevenlabs.io/docs/api-reference/speech-to-text/v-1-speech-to-text-realtime). Speak naturally, and your words are transcribed in real-time and pasted into any app.

---

## Prerequisites

| Requirement | Version |
|------------|---------|
| macOS | 14.0 (Sonoma) or later |
| Xcode | 15.0 or later |
| Swift | 5.9 or later |
| ElevenLabs API Key | From [elevenlabs.io/app/settings/api-keys](https://elevenlabs.io/app/settings/api-keys) |

Verify your setup:
```bash
swift --version    # Should show 5.9+
xcodebuild -version # Should show Xcode 15+
```

---

## Project Structure

The source tree is no longer a flat directory.

Use [SOURCE_LAYOUT.md](./SOURCE_LAYOUT.md) as the source of truth for:

- which directories exist under `Sources/Speakmore`
- what belongs in each one
- the intended refactor direction toward a shared `AgentRuntime`

---

## Building & Running

### Option 1: Command Line (SwiftPM)

```bash
# Navigate to project root
cd /path/to/retrograde-celestial

# Build
swift build

# Run
swift run
```

### Option 2: Xcode

```bash
# Generate Xcode project (optional)
open Package.swift
# Xcode will open with the SwiftPM package
# Select the RetroCelestial scheme → My Mac → Run (⌘R)
```

> **Note:** Running via `swift run` will launch the app as a menu-bar item. Look for the 🎙️ icon in your menu bar, not in the Dock.

---

## Testing

Use [TESTING.md](./TESTING.md) as the source of truth for secretary-mode validation.

Minimum required loop after secretary changes:

```bash
swift test
python3 scripts/eval_secretary_intents.py --repetitions 3
```

---

## Required Permissions

After launching, you must grant two permissions:

### 1. Microphone Access
- A system dialog will appear on first run: **"RetroCelestial would like to access the microphone"**
- Click **Allow**
- If denied, go to: **System Settings → Privacy & Security → Microphone → Enable RetroCelestial**

### 2. Accessibility Access (for ⌘V paste simulation)
- Go to: **System Settings → Privacy & Security → Accessibility**
- Click the **+** button
- Add the built binary:
  - For SwiftPM: `~/.build/debug/RetroCelestial` (or find via `which RetroCelestial`)
  - For Xcode: the built `.app` in DerivedData
- Toggle it **ON**

> **Why?** The app simulates ⌘V keystrokes via `CGEvent` to paste text into your active app. macOS requires Accessibility permission for synthetic keyboard events.

---

## Usage

1. **Launch** the app — a mic icon (🎙️) appears in the menu bar
2. **Click the menu bar icon** or press **⌥D** (Option+D) to start dictation
3. **Speak naturally** — partial transcript appears in the live overlay
4. **Pause speaking** — ElevenLabs VAD auto-commits the transcript segment
5. **Click again** or press **⌥D** to stop — the final transcript is pasted (⌘V) into your active text field

### Quick Test
1. Open **TextEdit** or **Notes**
2. Click in a text area
3. Click the 🎙️ menu bar icon → Start Dictation
4. Say "Hello, this is a test of real-time voice dictation"
5. Stop dictation → text should appear in TextEdit/Notes

---

## How It Works

### Architecture Flow

```
Microphone → AVAudioEngine → PCM 16kHz Int16 → base64 → WebSocket → ElevenLabs
                                                                         ↓
Paste ⌘V ← NSPasteboard ← TranscriptStore ← committed_transcript ← WebSocket
```

### Key Components

| Component | Responsibility |
|-----------|---------------|
| `AudioCaptureManager` | Captures mic audio, converts to 16kHz mono PCM Int16, base64 encodes |
| `ElevenLabsSTTService` | WebSocket connection to `wss://api.elevenlabs.io/v1/speech-to-text/realtime` |
| `TranscriptionEngine` | Coordinates the pipeline, manages state machine |
| `TranscriptStore` | `@Observable` model driving the UI |
| `PasteService` | Copies to clipboard and simulates ⌘V |

### WebSocket Protocol

**Sending audio:**
```json
{
  "type": "input_audio_chunk",
  "audio_base_64": "<base64 PCM Int16 data>",
  "sample_rate": 16000
}
```

**Receiving transcripts:**
```json
{"type": "partial_transcript", "text": "Hello wo"}
{"type": "committed_transcript", "text": "Hello world"}
```

### VAD Commit Strategy
The app uses Voice Activity Detection (VAD) to automatically finalize transcript segments when you pause speaking (~1.5s of silence). This means you don't need to manually trigger "commit" — just speak naturally.

---

## Configuration

### Settings Panel
Click the ⚙️ Settings option in the menu bar dropdown to access:

| Setting | Description | Default |
|---------|-------------|---------|
| API Key | Your ElevenLabs API key | Pre-filled |
| Language | Speech language | English |

### Supported Languages
Auto-detect, English, Spanish, French, German, Italian, Portuguese, Japanese, Korean, Chinese, Arabic, Hindi, Russian, Dutch, Swedish, Polish, Turkish — and 100+ more via ElevenLabs.

---

## Troubleshooting

| Issue | Solution |
|-------|----------|
| No menu bar icon | Ensure `LSUIElement` is `true` in Info.plist. Check that the app launched successfully |
| "No microphone" error | Grant Microphone permission in System Settings |
| Text not pasting | Grant Accessibility permission for the app binary |
| "Connection lost" | Check internet connection; verify API key is valid |
| "Auth error" | API key is invalid or expired — get a new one from elevenlabs.io |
| "Quota exceeded" | You've hit your ElevenLabs usage limit |
| Build fails with linker errors | Ensure Xcode 15+ with macOS 14 SDK is installed |

---

## Next Steps & Enhancements

- [ ] **Global hotkey** — register a system-wide ⌥Space via `CGEvent` tap (requires extra Accessibility setup)
- [ ] **Filler word removal** — post-process transcripts to remove "um", "uh", "like"
- [ ] **Auto-formatting** — detect lists, bullet points, and structure text
- [ ] **Single-use tokens** — add a local server to generate tokens instead of exposing API key
- [ ] **Persistent settings** — save API key and language to UserDefaults/Keychain
- [ ] **Translation mode** — translate speech to a different language on the fly
- [ ] **Per-app tone** — adjust formality based on which app is in the foreground
- [ ] **App sandbox + notarization** — for Mac App Store distribution

---

## API Reference

- [ElevenLabs STT Realtime API](https://elevenlabs.io/docs/api-reference/speech-to-text/v-1-speech-to-text-realtime)
- [Client-side Streaming Guide](https://elevenlabs.io/docs/eleven-api/guides/cookbooks/speech-to-text/realtime/client-side-streaming)
- [Event Reference](https://elevenlabs.io/docs/developer-guides/cookbooks/speech-to-text/realtime/event-reference)
- [Transcripts & Commit Strategies](https://elevenlabs.io/docs/developer-guides/cookbooks/speech-to-text/realtime/transcripts-and-commit-strategies)
