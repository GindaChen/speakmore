# Speakmore macOS — Agent Guidelines

## Rules

### 🚫 Never use `Process` / `NSTask` for file format conversion

**The macOS app cannot reliably run external CLI tools** (ffmpeg, sox, etc.) via `Process`. This has caused silent failures where `.raw` → `.wav` conversion appeared to work but produced nothing.

**Root cause**: `Process` calls to `/opt/homebrew/bin/ffmpeg` silently fail inside the app — no error, no output. This is likely due to sandbox restrictions, PATH isolation, or entitlement issues in the built app bundle.

**Rule**: For any data format conversion (audio, image, text encoding, etc.), use **pure-Swift / Foundation APIs** instead of shelling out to CLI tools.

**Example — WAV conversion**:
```swift
// ✅ CORRECT: Pure-Swift WAV header wrapping
let wavData = AudioCaptureManager.createWAV(from: pcmData)
try wavData.write(to: URL(fileURLWithPath: wavPath))

// ❌ WRONG: Shelling out to ffmpeg — silently fails in the app
let process = Process()
process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
process.arguments = ["-y", "-f", "s16le", "-ar", "16000", "-ac", "1", "-i", rawPath, wavPath]
try process.run()
```

**Exception**: `Process` is acceptable for launching long-lived interactive agent processes (Claude Code CLI, background tmux sessions) — these are fundamentally different from "convert a file" and typically require actual CLI interop.

### Existing `Process` usages (intentional)

| File | Purpose | OK? |
|------|---------|-----|
| `ClaudeCodeAgentRuntime.swift` | Launch Claude Code CLI | ✅ Agent IPC |
| `DetachedProcessLauncher.swift` | Launch detached background processes | ✅ Agent IPC |
| `SecretaryService+Execution.swift` | Spawn agent workers | ✅ Agent IPC |

## Architecture Notes

- **Recordings**: stored at `~/Library/Application Support/Speakmore/recordings/{timestamp}/`
- **WAV format**: 16kHz mono s16le PCM with 44-byte RIFF header
- **M4A format**: AAC-encoded via AVFoundation (20× smaller than WAV)
- **Audio format setting**: `SpeakmoreConfig.audioStorageFormat` (wav or m4a)
- **Shared WAV creation**: `AudioCaptureManager.createWAV(from: Data) -> Data` — use this everywhere
- **Shared M4A creation**: `AudioCaptureManager.createM4A(from: Data, outputPath: String) -> Bool`

## Wishlist (Future)

### Whisper Modal STT Provider

Self-hosted Whisper endpoint on Modal for free/cheap transcription for all users.

- **Endpoint**: `https://hao-ai-lab--whisper-transcriber-transcribe-endpoint.modal.run/`
- **API**: `POST /` (batch) and `POST /stream` (SSE) — JSON body with `audio` (base64), `model`, `gpu`, `language`, `token`
- **Response**: `{text, segments, telemetry}`
- **Source**: `transcribe.py` in repo root (Modal deploy target)
- **GPUs available**: T4, L4, A10G, A100, H100
- **Models**: tiny, base, small, medium, large-v3, large-v3-turbo, distil-large-v3
- **Recommended default**: L4 + large-v3-turbo
- **Integration**: Add as 3rd `STTProviderType` case, create `WhisperModalSTTService`, add GPU/model picker to Settings
