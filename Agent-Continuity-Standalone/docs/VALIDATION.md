# Cross-IDE Validation Matrix (MVP)

## Scenarios

### 1) Fresh install
- Command:
  - `powershell -NoProfile -ExecutionPolicy Bypass -File ".\init-agent-continuity.ps1" -TargetProjectRoot "."`
- Expected:
  - `.agent-continuity` created with `memory.db`, `config.json`, `current-context-packet.md`
  - Cursor adapter hooks under `.cursor/hooks`
  - Claude/Codex adapter scripts under `.agent-continuity/adapters/*`

### 2) Capture + packet generation
- Command:
  - `python -m agent_continuity.cli capture --project-root "." --source-ide cursor --role user --text "Decision: Keep API fallback."`
  - `python -m agent_continuity.cli build-packet --project-root "." --source-ide cursor --prompt "continue implementation"`
- Expected:
  - Event inserted into `events`
  - Decision extracted into `decisions`
  - Packet regenerated

### 3) Status command
- Command:
  - `python -m agent_continuity.cli status --project-root "."`
  - `python -m agent_continuity.cli status --project-root "." --as-json`
- Expected:
  - Human-readable and JSON outputs both include counts + latest locked decisions

### 4) Adapter install idempotency
- Command:
  - `python -m agent_continuity.cli install-adapter --project-root "." --ide cursor`
  - `python -m agent_continuity.cli install-adapter --project-root "." --ide cursor --force`
- Expected:
  - Scripts/config created
  - `--force` safely overwrites

## Validation Notes

- In constrained environments where Python runtime is unavailable on PATH, CLI execution cannot be fully smoke-tested.
- Structural validation still confirms:
  - Required files and modules exist
  - Adapter wiring is present
  - Schema/scoring docs match implementation contract

