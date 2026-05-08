# Secretary

Secretary mode is the passive-listening companion layer for Speakmore.
It sits between live transcript input and background agent execution.

## What Lives Here

- `SecretaryPanelView.swift`
  Main secretary UI for task state, planning status, and operator controls.
- `BackgroundAgentsPanelView.swift`
  Log-oriented view for detached workers and demo runs.
- `SecretaryIntentClassifier.swift`
  Rule-based and prompt-building logic for deciding whether the user addressed the secretary.
- `Service/`
  The secretary coordinator, state model, planning flow, and execution helpers.
- `Demos/`
  tmux-based demo entry points and shared demo support code.

## Current Architecture

The secretary is still task-centric in product behavior, even though the longer-term direction is moving toward a richer companion model with threads, artifacts, and jobs.

Current flow:

1. Transcript segments enter `SecretaryService`.
2. In the default trigger mode, transcript buffers silently until the user commits with `Right Shift`.
3. Planning turns the current buffered context into pending tasks.
4. Execution runs tasks through `AgentRuntime`.
5. Logs and status updates feed the secretary panels.

## Directory Guide

- Read [`Service/README.md`](./Service/README.md) for the service split.
- Read [`Demos/README.md`](./Demos/README.md) for the tmux/Claude demo wiring.
- Read [`DESIGN.md`](./DESIGN.md) for the trigger model and `Right Shift` commit flow.

## Architectural Risks

- The service still owns too many responsibilities, even after the file split.
- Planning and execution are still coupled through the task model.
- Demo code lives close to production code and should remain clearly isolated.
- Worker/process lifecycle visibility is still shallow in the UI.

## Next Likely Steps

- Extract planning and intent clients away from the stateful coordinator.
- Add a surfaced trigger-mode setting once explicit commit feels stable.
- Replace task-first state with companion turns, jobs, and artifacts.
- Move worker lifecycle into a dedicated job manager.
- Keep this README updated when files move between `Service/`, `Demos/`, and panels.
