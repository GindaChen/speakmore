# Secretary Demos

This directory contains developer-facing demo entry points for validating detached execution behavior.

These files are intentionally separate from the production coordinator so demo logic does not disappear into `SecretaryService`.

## File Map

- `SecretaryTmuxClaudeDemo.swift`
  Runs the Claude-backed tmux demo that is currently exposed in the UI.
- `SecretaryTmuxLauncherDemo.swift`
  Lower-level tmux shell demo kept for comparison and debugging.
- `SecretaryTmuxDemoSupport.swift`
  Shared script rendering and tmux session launch helpers.

## Resource Pairing

These Swift files render templates from:

- `Sources/Speakmore/Resources/Scripts/Demos/`

Keep the template names and the Swift entry points aligned when moving or renaming files.

## Rules

- Demo scripts should be template-backed, not multiline strings embedded in Swift.
- Demo logs should remain inspectable and safe to run manually.
- Only the Claude demo is currently shown in the UI.
- If a demo becomes production behavior, move it out of `Demos/`.
