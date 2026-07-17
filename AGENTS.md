# AGENTS.md — Continuity Console Hub

Instructions for AI agents working in **this repository** (`H:\AI Tools\Continuity Console\AI Project`).

## Role of this repo

This is the **canonical product folder** for Continuity Console. Do not treat DarwinCX or other client folders as the primary edit target unless explicitly deploying there.

Install is **per-project**: any Cursor workspace can run `init-agent-continuity.ps1` or `deploy-to-project.ps1`; DarwinCX is not a runtime dependency.

## Before changing code

1. Read `skills/continuity-console/SKILL.md` for scope, file map, and validation steps.
2. Read `docs/CAPABILITIES.md` for component boundaries and dashboard page map.
3. For UX/CTA work in downstream Darwin flows, Darwin design rules still apply in those repos — not duplicated here.

## Primary edit targets

| Change type | Edit here |
|-------------|-----------|
| Dashboard UI, metrics, graph, tabs, pagination, footers | `Agent-Continuity-Dashboard/run-dashboard.ps1` |
| Official docs (presentation) | `Agent-Continuity-Dashboard/CONTINUITY-CONSOLE-DOCUMENTATION.md` + sync `CONTINUITY-CONSOLE-DOCUMENTATION.html` |
| Cursor hooks, turn log, handoff, token capture | `Agent-Continuity-Standalone/offline-assets/cursor/hooks/` and `common.ps1` |
| Installer / init | `Agent-Continuity-Standalone/init-agent-continuity.ps1` |
| Python engine (optional) | `Agent-Continuity-Standalone/agent_continuity/` |
| Deploy to another repo | `scripts/deploy-to-project.ps1` |
| Agent skill / hub docs | `skills/continuity-console/SKILL.md`, `docs/*.md` |

## Dashboard features (current)

- **Tabs:** Overview, Token Usage, Memory Organization, KV Cache, Agent Skills, Documentation
- **Token usage UX:** single teaser on Overview + dedicated Token Usage tab (avoid duplicating token matrices)
- **Backups:** `Agent-Continuity-Dashboard/backups/` holds dated restore points (`RESTORE.md` inside each folder)
- **List footers:** Recent Turns and Locked Decisions — View more/Show less (left), Showing + pagination (right)
- **Watch mode:** re-execs script each refresh cycle; kill stale watch processes if layout appears stuck on old HTML

## After implementation

1. Regenerate dashboard: `run-dashboard.ps1 -ProjectRoot "<test-project>"` (or hub itself if `.cursor` exists).
2. Run bounded watch sanity: `-Watch -IntervalSec 5 -MaxRefreshCount 2`.
3. Verify all nav tabs work, including **Token Usage** (`validPages` must list every tab id).
4. Deploy to target project when user asks: `scripts/deploy-to-project.ps1 -TargetProjectRoot "..."`.
5. Update docs when behavior changes: `CAPABILITIES.md`, `HOOKS-AND-CAPTURE.md`, `CONTINUITY-CONSOLE-DOCUMENTATION.md` + `.html`, and `releases/RELEASE-NOTES.md` if shipping a new ZIP.

## Do not commit into this hub

- Live project memory: `turn-log.ndjson`, `hook-errors.log` with real user data (seed templates only in `offline-assets`).
- Secrets, API keys, `.env`.

## Skills

Load `skills/continuity-console/SKILL.md` when the task mentions Continuity Console, agent continuity, dashboard, hooks, handoff, token usage, or deployment from this hub.
