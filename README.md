# Agent OS 🎙️

**AI-powered voice dictation for macOS** — tap `Right ⌘`, speak, get polished text pasted at your cursor.

## Features

- **System-wide dictation** — tap the Right Command key to start/stop recording from anywhere
- **Real-time transcription** — streams audio to your chosen STT provider, shows partial results live
- **LM polish** *(beta)* — optionally sends transcript to an LLM endpoint for grammar/style cleanup before pasting
- **Prompt templates** — customizable polish prompts stored in `data/templates.json`
- **Auto-paste** — polished (or raw) text pasted at the active cursor via simulated ⌘V
- **Agent mode** — tap `Right ⌥` to switch between dictation and conversational agent mode
- **Session recordings** — each session saved with audio, transcript, and polished text
- **History browser** — view, re-polish, copy, play, and manage past sessions
- **Web companion** — browser-based dictation UI at `localhost:3457`

## How It Works

```
┌─────────────────────────────────────────────────────────┐
│  macOS App (SwiftUI)                                    │
│  ┌──────────┐  ┌───────────────┐  ┌──────────────────┐  │
│  │ Right ⌘  │→ │ AudioCapture  │→ │ STT Provider     │  │
│  │ (CGEvent)│  │ (AVAudioEngine│  │ (configurable)   │  │
│  └──────────┘  └───────────────┘  └────────┬─────────┘  │
│                                            │ transcript  │
│                                   ┌────────▼─────────┐  │
│                                   │ PolishService     │  │
│                                   │ (LLM endpoint)   │  │
│                                   └────────┬─────────┘  │
│                                            │ polished    │
│                                   ┌────────▼─────────┐  │
│                                   │ PasteService     │  │
│                                   │ (⌘V simulation)  │  │
│                                   └──────────────────┘  │
└─────────────────────────────────────────────────────────┘
```

## Keyboard Shortcuts

| Shortcut | Action |
|----------|--------|
| `Right ⌘` (tap) | Toggle dictation on/off |
| `Right ⌥` (tap) | Toggle agent / dictation mode |
| `⌘ ,` | Open settings |

## Prerequisites

- **macOS 14+** (Sonoma)
- **Swift 5.9+**
- **An STT API key** — see [Supported Services](#supported-services) below
- **ffmpeg** — for WAV conversion (`brew install ffmpeg`)
- **Accessibility permission** — required for shortcut key interception and paste simulation

## Quick Start

```bash
# 1. Clone
git clone https://github.com/GindaChen/retrograde-celestial.git
cd retrograde-celestial

# 2. Set API key (e.g. for ElevenLabs)
echo "ELEVENLABS_API_KEY=your_key_here" > .env

# 3. Build & run
swift run

# 4. Grant permissions when prompted:
#    System Settings → Privacy & Security → Accessibility → enable the app
```

Tap `Right ⌘` to start dictating. Tap again to stop — text will be transcribed (and optionally polished) then pasted at your cursor.

## Testing

For secretary-mode changes, use the checklist in [TESTING.md](./TESTING.md). The short version is:

```bash
swift test
python3 scripts/eval_secretary_intents.py --repetitions 3
```

## Source Layout

The source tree is organized by responsibility. See [SOURCE_LAYOUT.md](./SOURCE_LAYOUT.md) before moving files or adding new app modules.

## Architecture Notes

The current redesign direction for secretary mode is documented in [RESEARCH_COMPANION_ARCHITECTURE.md](./RESEARCH_COMPANION_ARCHITECTURE.md).

## Configuration

All settings are in the app's **Settings** window (`⌘ ,`):

| Setting | Default | Description |
|---------|---------|-------------|
| STT Provider | ElevenLabs | Speech-to-text backend |
| API Key | — | Provider API key |
| Language | Auto-detect | Transcription language |
| LM Polish | Enabled | Send to LLM for cleanup |
| Polish Endpoint | — | LLM API endpoint |
| Model | — | LLM model name |

## Polish *(beta)*

Polish sends your raw transcript to an LLM endpoint for grammar, punctuation, and style cleanup before pasting.

> **⚠️ Beta notice:** You have full control to customize the polish prompt template, but the default template is still being refined. With the default settings, the LLM may not always produce the exact output you expect — experimenting with your own prompt template is encouraged.

Prompt templates can be managed in **Settings → Templates** or by editing `data/templates.json` directly.

## Web App

A companion web UI is included for browser-based dictation:

```bash
node web/proxy.js
# Open http://localhost:3457
```

## Supported Services

### Speech-to-Text (STT)

| Provider | Mode | Description |
|----------|------|-------------|
| **ElevenLabs** | Realtime streaming (WebSocket) | Low-latency streaming transcription |
| **OpenAI-compatible API** | Record → upload → transcribe | Works with OpenAI Whisper, DeepInfra, Groq, and any endpoint that implements the OpenAI `/v1/audio/transcriptions` API |

### LLM Polish

Any **OpenAI-compatible chat completions API** can be used as the polish endpoint — including OpenAI, Anthropic-compatible proxies, local models (Ollama, LM Studio), or any custom endpoint.

## License

Private — all rights reserved.
