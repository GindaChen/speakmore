# Working Set

## Current Goal

Reframe secretary mode toward a research-companion architecture, with opaque job execution and richer thread/note/artifact state instead of task-manager semantics.

## Current Refactor Scope

- Document the research-companion redesign clearly enough that future refactors have a stable target.
- Keep worker execution simple and opaque.
- Use the current secretary implementation as a stepping stone, not the final model.
- Simplify detached worker execution so it is just script generation, process launch, and log inspection.
- Leave a checkpoint trail so the next session can resume without reconstructing architecture from chat.

## Current Status

- [x] Secretary-mode intent and planning flow shipped on `main`.
- [x] Current source files regrouped into `App`, `Config`, `Dictation`, `STT`, `Secretary`, `AgentChat`, `Panels`, `Settings`, `History`, and `Wishlist`.
- [x] Source tree layout documented in `SOURCE_LAYOUT.md`.
- [x] `AgentRuntime` introduced as a shared execution abstraction.
- [x] Secretary planning/execution moved behind `AgentRuntime`.
- [x] Direct agent chat moved behind the same `AgentRuntime`.
- [x] First runtime backend implemented: Claude Code CLI.
- [x] Worker launcher simplified toward script + log execution.
- [x] Secretary service split into transcript, intent, planning, execution, and lifecycle files.
- [x] Secretary demo code moved into a dedicated `Secretary/Demos/` directory.
- [x] Secretary directory-level documentation added for `Secretary/`, `Secretary/Service/`, and `Secretary/Demos/`.
- [x] Wishlist checkpoint wording tightened for the next session.
- [x] Research-companion redesign documented in `RESEARCH_COMPANION_ARCHITECTURE.md`.
- [ ] Remove streaming-style detached worker execution from `AgentRuntime`.
- [ ] Make detached workers require a concrete log/script path.
- [ ] Extract worker-launch ownership out of `SecretaryService`.
- [ ] Add process-level visibility for detached jobs (pid and exit code).
- [ ] Replace task-centric secretary state with thread/note/artifact/job state.
- [ ] Replace service extensions with dedicated planning, intent, and execution types.
- [ ] Rework secretary UI around companion turns, threads, artifacts, and jobs.
- [ ] Revisit remote/server-backed runtimes only after the state model is stable.

## Acceptance For This Iteration

- The research-companion direction is documented in the repo instead of being implicit in chat history.
- The worker launcher remains simple and inspectable.
- Future refactors have a clearer target than "improve secretary tasks."
- Detached workers no longer depend on Swift-side streaming semantics.

## Refactor Later

- Replace task-first planning with thread/note/artifact updates.
- Rename `SecretaryService` toward a research-companion coordinator name.
- Extract job launching into its own manager.
- Centralize companion state instead of deriving everything from task refreshes.
- Add backend adapters for Codex CLI, remote servers, and later HaoClaw once the companion state model is settled.
- Decide whether intent classification becomes its own provider-backed service.
- Revisit planning optimization only after the state model is correct.

## Known Issues

- `.env` changes are not live-reloaded. Dictation keys are read at app launch, and an existing STT session must be restarted to use a new key.
- Secretary mode is still task-centric in implementation, even though that is no longer the preferred product model.
- Claude worker execution still needs more validation under real workloads even though the launcher/logging path is now inspectable.
- Detached jobs still do not expose enough process lifecycle state in the UI.
- Wishlist persistence still depends on repo-local `data/wishlist.json` rather than `DataDirectory`.

## Latest Evaluation

- Date: 2026-03-09
- Command: `swift test`
- Result: green after secretary service and demo reorganization.
- Follow-up validation:
  - `python3 scripts/eval_secretary_intents.py --repetitions 3`
  - manual secretary-mode smoke test after runtime refactors begin
  - `claude -p --permission-mode bypassPermissions --system-prompt 'Reply with exactly: pong' 'ping'`

## Resume Here Next Time

- Decide whether to move secretary intent, planning, and execution into separate concrete types instead of service extensions.
- Move wishlist storage behind `DataDirectory` or keep it repo-local intentionally and document that choice.
- Add directory-level READMEs to other high-change areas after `Secretary/` if this pattern proves useful.
- Re-evaluate the product model: "task secretary" versus "research companion."

## How To Evaluate

Run:

```bash
swift test
python3 scripts/eval_secretary_intents.py --repetitions 3
```
