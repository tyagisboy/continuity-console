# Agent Continuity Standalone (Cross-IDE)

Portable continuity toolkit for:
- Cursor
- Claude Code
- OpenAI Codex Projects

It captures event history, decisions, and constraints into a local SQLite graph and generates compact context packets for agent handoff.

## Highlights

- Hybrid retrieval: lexical + semantic + graph scoring
- Local-first embeddings with optional API fallback
- Token-budgeted context packets
- Cross-IDE adapter bridges
- One-command bootstrap

## Requirements

- PowerShell (for bootstrap scripts)
- Python 3.10+ (optional for Python mode)

Optional for improved semantic quality:
- `sentence-transformers` (`pip install sentence-transformers`)
- OpenAI SDK and API key for fallback (`pip install openai`)

## Quick start

From project root (auto mode):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\init-agent-continuity.ps1" -TargetProjectRoot "."
```

In `auto` mode:
- if Python is available, installer runs Python engine mode
- if Python is unavailable, installer falls back to PowerShell offline mode

This initializes (mode-dependent):
- `.agent-continuity/memory.db`
- `.agent-continuity/config.json`
- `.agent-continuity/current-context-packet.md`
- Cursor continuity hooks under `.cursor/hooks`
- Claude/Codex adapter bridge scripts under `.agent-continuity/adapters`

## Commands

Direct CLI:

```powershell
python .\Agent-Continuity-Standalone\agent_continuity\cli.py init --project-root "."
python .\Agent-Continuity-Standalone\agent_continuity\cli.py capture --project-root "." --source-ide cursor --role user --text "Decision: Keep X."
python .\Agent-Continuity-Standalone\agent_continuity\cli.py build-packet --project-root "." --source-ide cursor --prompt "Continue from previous decisions"
python .\Agent-Continuity-Standalone\agent_continuity\cli.py status --project-root "."
```

PowerShell wrappers:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\bin\ac-init.ps1" -ProjectRoot "." -Mode auto
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\bin\ac-status.ps1" -ProjectRoot "." -Mode auto
```

Explicit modes:

```powershell
# force PowerShell-only mode (no Python needed)
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\bin\ac-init.ps1" -ProjectRoot "." -Mode powershell

# force Python mode
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\bin\ac-init.ps1" -ProjectRoot "." -Mode python
```

## No Python / Restricted Network

If policy blocks Python download/install, use PowerShell mode:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\init-agent-continuity.ps1" -TargetProjectRoot "." -Mode powershell
```

Expected offline artifacts created under target project:
- `.cursor/hooks.json`
- `.cursor/hooks/common.ps1`
- `.cursor/hooks/before-submit-handoff.ps1`
- `.cursor/hooks/after-response-capture.ps1`
- `.cursor/agent-memory/current-handoff.md`
- `.cursor/agent-memory/decision-index.md`
- `.cursor/agent-memory/turn-log.ndjson`
- `.cursor/agent-memory/meta.json`
- `.cursor/agent-memory/hook-contract.md`
- `.cursor/tools/continuity-status.ps1`

Health check (offline-safe):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\.cursor\tools\continuity-status.ps1"
```

Troubleshooting:
- If script execution is blocked, run with `-ExecutionPolicy Bypass` as shown above.
- If hooks do not trigger immediately, restart Cursor/reload the window.
- If files already exist and should be refreshed, rerun installer with `-Force`.

## Adapter behavior

- Cursor adapter installs hook bridge scripts to auto-capture prompt/response and rebuild packet.
- Claude Code adapter installs generic capture/build wrappers under `.agent-continuity/adapters/claude_code`.
- Codex Projects adapter installs generic capture/build wrappers under `.agent-continuity/adapters/codex_projects`.

## Docs

- Schema: `docs/MVP-SCHEMA.md`
- Scoring: `docs/SCORING.md`
- Validation matrix: `docs/VALIDATION.md`

## Overwrite mode

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\init-agent-continuity.ps1" -TargetProjectRoot "." -Mode auto -Force
```

