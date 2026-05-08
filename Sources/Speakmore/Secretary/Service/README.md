# Secretary Service

This directory holds the core secretary coordinator after the large-file split.

## File Map

- `SecretaryModels.swift`
  Shared models used by the secretary UI and service extensions.
- `SecretaryService.swift`
  Base observable type, trigger mode, shared state, and initialization.
- `SecretaryService+Transcript.swift`
  Transcript ingestion, explicit-commit buffering, and session snapshot assembly.
- `SecretaryService+Intent.swift`
  Intent classification, continuation handling, and fallback logic.
- `SecretaryService+Planning.swift`
  Planning prompt construction, response parsing, and task refresh logic.
- `SecretaryService+Execution.swift`
  Detached task execution, agent run records, and log writing.
- `SecretaryService+Lifecycle.swift`
  Reset and cleanup helpers.

## Why It Is Split This Way

The previous `SecretaryService.swift` mixed transcript buffering, intent logic, planning, execution, logging, and reset behavior in one place.

The current split is meant to optimize for navigation:

1. open `SecretaryService.swift` to understand state
2. open one extension file for one behavior area
3. avoid mixing UI concerns into the coordinator

## Boundaries

- UI belongs in `SecretaryPanelView.swift` or `BackgroundAgentsPanelView.swift`, not here.
- tmux demos belong in `Secretary/Demos/`, not here.
- runtime-specific process launching should keep moving toward `AgentRuntime`.
- intent parsing rules belong in `SecretaryIntentClassifier.swift`.

## Trigger Model

- `SecretaryTriggerMode.explicitCommit`
  Default mode. Transcript accumulates in the background and planning starts only after `requestExecutionCommit()`, which is currently wired to `Right Shift`.
- `SecretaryTriggerMode.automatic`
  Preserves the older wake-word and text-analysis flow. Transcript ingestion can debounce into `checkIntent()` and plan automatically when the classifier marks the utterance as ready.

## Follow-Up Refactors

- Introduce a dedicated planning client type.
- Introduce a dedicated job/execution manager.
- Replace direct task mutation with a more explicit state model.
- Add stronger documentation for key coordinator methods as behavior stabilizes.
