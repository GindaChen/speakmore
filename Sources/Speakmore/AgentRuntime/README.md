# AgentRuntime

This directory is intentionally reserved for the shared agent execution layer.

Target responsibilities:

- define a backend-agnostic `AgentRuntime` interface
- manage runtime sessions, workers, and stream events
- support multiple backends:
  - local CLI-backed agents
  - remote server-backed agents
  - future HaoClaw gateway integration

This is the planned convergence point for the current `Secretary` and `AgentChat` execution paths.
