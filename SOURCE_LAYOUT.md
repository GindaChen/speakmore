# Source Layout

This document is the source of truth for the `Sources/Speakmore` directory layout.

## Goals

- Keep capture, UI, and agent/runtime concerns separate.
- Make it obvious where to add new files.
- Prepare the codebase for a shared `AgentRuntime` abstraction instead of growing separate agent stacks.

## Top-Level Layout

```text
Sources/Speakmore/
├── AgentChat/
├── AgentRuntime/
├── App/
├── Config/
├── Dictation/
├── History/
├── Panels/
├── Resources/
├── STT/
├── Secretary/
├── Settings/
└── Wishlist/
```

## Directory Responsibilities

### `App/`

App entry points and top-level app wiring.

- `SpeakmoreApp.swift`
- `MainView.swift`
- `ShortcutNames.swift`
- `Info.plist`

### `Config/`

Global configuration and filesystem locations.

- `SpeakmoreConfig.swift`
- `DataDirectory.swift`

### `Dictation/`

Speech capture, transcript lifecycle, paste/polish flow, and dictation-side coordination.

- `TranscriptionEngine.swift`
- `TranscriptStore.swift`
- `AudioCaptureManager.swift`
- `PasteService.swift`
- `PolishService.swift`
- `ScreenContextService.swift`
- `TemplateManager.swift`

### `STT/`

Speech-to-text provider integrations and file transcription.

- `STTProvider.swift`
- `ElevenLabsSTTService.swift`
- `OpenAICompatibleSTTService.swift`
- `FileTranscriptionService.swift`
- `TranscribeFileView.swift`

### `Secretary/`

Secretary-mode intent recognition, state coordination, and secretary-specific panel UI.

- `README.md`
- `SecretaryIntentClassifier.swift`
- `SecretaryPanelView.swift`
- `BackgroundAgentsPanelView.swift`
- `Service/`
  - `SecretaryModels.swift`
  - `SecretaryService.swift`
  - `SecretaryService+Transcript.swift`
  - `SecretaryService+Intent.swift`
  - `SecretaryService+Planning.swift`
  - `SecretaryService+Execution.swift`
  - `SecretaryService+Lifecycle.swift`
- `Demos/`
  - `SecretaryTmuxClaudeDemo.swift`
  - `SecretaryTmuxLauncherDemo.swift`
  - `SecretaryTmuxDemoSupport.swift`

Planned next step:
- extract planning and execution into dedicated types instead of extensions on one service
- push execution/runtime behavior behind `AgentRuntime`

### `AgentChat/`

Direct agent chat, personas, session history, and agent-specific panels.

- `AgentService.swift`
- `AgentSessionManager.swift`
- `AgentPersona.swift`
- `AgentPanelView.swift`
- `SpawnedAgentPanelView.swift`
- `AgentHistoryView.swift`

### `AgentRuntime/`

Shared runtime layer used by both secretary mode and direct agent chat.

Current contents:
- `AgentRuntime.swift`
- `Backends/`
  - `ClaudeCodeAgentRuntime.swift`

Current status:
- `Secretary` planning/execution now routes through this layer
- `AgentChat` now routes through this layer
- Claude Code CLI is the first runtime backend

Planned next additions:
- richer event/session types if streaming backends are added
- remote server backend
- future HaoClaw backend

### `Panels/`

Reusable floating panel chrome and shared panel presentation.

- `UnifiedPanelView.swift`
- `OverlayView.swift`
- `ResizablePanel.swift`

### `Settings/`

Settings UI and agent/persona configuration UI.

- `SettingsView.swift`
- `AgentsView.swift`

### `History/`

Transcript/session history and stats UI.

- `HistoryManager.swift`
- `HistoryView.swift`
- `StatsView.swift`

### `Wishlist/`

Standalone wishlist UI.

- `README.md`
- `WishlistView.swift`

### `Resources/`

Static bundled resources.

- `AppIcon.icns`

## Naming Rules

- Product modes use product names: `Secretary`, `Dictation`.
- Runtime/execution code uses `AgentRuntime`, not persona names.
- Persona identity stays separate from runtime mechanics.

Examples:

- Good: `SecretaryCoordinator`, `AgentRuntime`, `AgentPersona`
- Avoid: `TomBackend`, `SecretaryBackend`

## Refactor Direction

The next structural refactor should move toward:

1. `Secretary` as a coordinator layer
2. `AgentChat` as a coordinator layer
3. `AgentRuntime` as the shared execution/session abstraction
4. backend adapters for Codex CLI, Claude Code, remote servers, and later HaoClaw
