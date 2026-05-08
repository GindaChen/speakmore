# Research Companion Architecture

## Why Change Direction

The current secretary-mode design is too centered on task planning:

- transcript
- intent
- planner
- tasks
- workers

That worked as a first shipping shape, but it is not the right product model for a research companion.

The app is better framed as a companion that:

- listens to ongoing discussion
- maintains research threads
- stores notes and artifacts
- optionally launches opaque jobs
- replies with useful context and suggestions

Tasks should become optional outputs, not the center of the system.

## Product Model

Replace "secretary that plans tasks" with "research companion that maintains state."

Primary entities:

1. `ResearchThread`
   A topic or inquiry, such as `Glass ML survey`.

2. `ResearchNote`
   Captured observations, summaries, references, open questions, or decisions.

3. `ResearchArtifact`
   A concrete output such as a memo, summary, source list, draft outline, or transcript excerpt.

4. `ResearchJob`
   An opaque worker execution with a script path, log path, status, and optional result summary.

5. `CompanionTurn`
   The visible user/agent conversation in the companion panel.

## Minimal State Model

```swift
struct ResearchThread: Identifiable {
    let id: String
    var title: String
    var summary: String
    var status: Status
    var notes: [ResearchNote]
    var artifacts: [ResearchArtifactRef]
    var jobs: [ResearchJobRef]
    var updatedAt: Date
}

struct ResearchNote: Identifiable {
    let id: String
    var kind: NoteKind
    var content: String
    var createdAt: Date
}

struct ResearchArtifact: Identifiable {
    let id: String
    var kind: ArtifactKind
    var title: String
    var content: String
    var createdAt: Date
}

struct ResearchJob: Identifiable {
    let id: String
    var title: String
    var scriptURL: URL
    var logURL: URL
    var status: Status
    var startedAt: Date
    var finishedAt: Date?
}

struct CompanionTurn: Identifiable {
    let id: String
    var speaker: Speaker
    var text: String
    var createdAt: Date
}
```

## Behavioral Model

The companion should do only three things:

1. `understand`
   - detect whether the user is addressing the companion
   - decide whether the utterance updates a thread, asks for advice, or requests execution

2. `update state`
   - append notes
   - revise thread summaries
   - create artifacts
   - optionally suggest or attach jobs

3. `launch opaque job`
   - write a script
   - execute it
   - record script path, log path, pid if known, and exit status
   - avoid over-interpreting the child process

This is intentionally simpler than task orchestration.

## What Stays Simple

Worker execution should remain boring.

Desired contract:

- input:
  - prompt or command
  - working directory
  - log path
- execution:
  - write `job-id.sh`
  - run it
  - redirect stdout and stderr to `job-id.log`
- output:
  - script path
  - log path
  - status
  - optional short final summary

The app should not depend on rich runtime parsing to understand worker progress.

## UI Direction

Secretary mode should evolve into a companion-oriented panel with sections like:

- `Status`
  - ambient / addressed / thinking / running job
- `Threads`
  - current research threads
- `Companion`
  - recent user and companion turns
- `Jobs`
  - running and finished opaque jobs
- `Artifacts`
  - notes, summaries, source dumps, outlines

Current "Tasks" can survive temporarily, but should stop being the primary abstraction.

## Recommended Refactor

### Keep

- `Sources/Speakmore/AgentRuntime/DetachedProcessLauncher.swift`
- the simple script-plus-log execution model
- current intent recognition as a front door

### Split

Current `SecretaryService.swift` carries too much responsibility. It should be split into:

- `ResearchCompanionCoordinator.swift`
- `ResearchState.swift`
- `ResearchJobManager.swift`

### Shrink or Retire

- pending-task refresh logic
- "Run All" semantics
- planner behavior that exists only to generate task lists

## Migration Plan

1. Rename `SecretaryService` toward a coordinator role.
2. Introduce `ResearchThread`, `ResearchNote`, `ResearchArtifact`, and `ResearchJob`.
3. Change planning output from "task list" to:
   - thread summary updates
   - note/artifact creation
   - optional suggested jobs
4. Keep worker execution opaque and local.
5. Revisit multi-backend agent loops later.

## Agent Loop Strategy

Do not optimize for multiple agent runtimes yet.

Better sequence:

1. stabilize the product state model
2. simplify local job execution
3. make the companion useful as a research tool
4. only then add alternate backends:
   - Claude Code
   - Codex
   - HaoClaw server

This avoids swapping runtimes while the product model itself is still wrong.

## Immediate Next Step

The next architectural move should be:

- reduce secretary/task orchestration
- promote threads, notes, artifacts, and jobs into the main state model
- treat jobs as opaque child processes

That is a better foundation for a research companion than further investing in task-manager semantics.
