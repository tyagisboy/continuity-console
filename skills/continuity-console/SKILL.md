---
name: continuity-console
description: Work on Continuity Console and Agent Continuity from the Codex Project hub. Use for dashboard changes, hook/capture logic, installer, deployment to other repos, documentation, and release packaging.
---

# Continuity Console (Hub Skill)

Use when editing or deploying **Continuity Console** from:

`H:\AI Tools\Continuity Console\AI Project`

## Product map

```
Continuity Console (dashboard)
  └── Agent-Continuity-Dashboard/run-dashboard.ps1
        reads: .cursor/agent-memory/* on TARGET project

Agent Continuity (capture + handoff)
  └── Agent-Continuity-Standalone/
        init-agent-continuity.ps1  → installs hooks into target .cursor/
        offline-assets/cursor/hooks/*.ps1
```

## Dashboard (v1.20)

Multi-page static HTML console with tabs: **Overview**, **Token Usage**, **Memory Organization**, **KV Cache**, **Agent Skills**, **Documentation**.

Key UX patterns:

- **Token Usage hierarchy:** Overview shows one teaser card + 24h header chip with link; full analytics only on **Token Usage** tab (do not duplicate bars/metrics on Overview).
- **Recent Turns / Locked Decisions:** initial 5 rows, View more expands to 20/page; footer = View more|Show less (left), Showing + Prev/Next (right).
- **Token Usage tab:** breakdown, capture quality, 12h graph, model/runtime leaders, Token Ledger (paginated).
- **Backups:** before large UI changes, copy key files to `Agent-Continuity-Dashboard/backups/continuity-console-pre-*` with `RESTORE.md`.
- **Page nav:** `activateConsolePage` validPages must include every tab id (`tokens`, not just overview/memory/...).
- **Soft refresh:** updates `.wrap` and `<head><style>`; re-bind nav, pagination, expandable lists after replace.
- **Watch mode:** re-execs script each cycle so disk edits to `run-dashboard.ps1` apply without manual watch restart.

## Core behaviors (do not break)

1. **Fail-open hooks** — `beforeSubmitPrompt` must return `{ continue: true }` even on errors.
2. **Turn log append** — user on `beforeSubmitPrompt`, assistant on `afterAgentResponse`.
3. **Handoff refresh** — `Rebuild-Handoff` on submit path; `lastRefreshIso` drives Runtime chip.
4. **Dedupe** — SHA-256 + 15s window in `Add-TurnLogEntry`.
5. **Decisions** — heuristic extraction in `Extract-DecisionLines` / `Update-DecisionIndexFromText` (not all chat text).
6. **Token capture** — `Get-TokenUsageFromPayload` with reported/estimated/legacy; persist fields on turn log; reconcile meta totals.
7. **Error Risk metric** — count of warn/error hook log lines in last 24h (not app bug count).

## Common tasks

### Dashboard UI change

- Edit `Agent-Continuity-Dashboard/run-dashboard.ps1`
- Regenerate: `-ProjectRoot "<project-with-.cursor>" -Open`
- Check `index.html` for expected labels/metrics/tabs
- If user reports stale layout during watch: kill old `run-dashboard -Watch` processes and hard refresh browser

### Hook / capture change

- Edit `Agent-Continuity-Standalone/offline-assets/cursor/hooks/common.ps1` (shared)
- Mirror to deployed projects via `init-agent-continuity.ps1` or `deploy-to-project.ps1`
- Validate with `continuity-status.ps1` on target project
- Confirm token fields appear in turn log and Token Usage tab after one cycle

### Deploy to DarwinCX or other repo

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\scripts\deploy-to-project.ps1" -TargetProjectRoot "C:\Path\To\Project"
```

### Open console for a project

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Dashboard\run-dashboard.ps1" -ProjectRoot "C:\Path\To\Project" -Open -Watch -IntervalSec 5
```

Bounded validation watch:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Dashboard\run-dashboard.ps1" -ProjectRoot "C:\Path\To\Project" -Watch -IntervalSec 5 -MaxRefreshCount 2
```

## Validation checklist

- [ ] `continuity-status.ps1` → Continuity Enabled True, delta near 0
- [ ] Dashboard health not Critical (unless testing failure paths)
- [ ] Recent Turns increment after one prompt/response cycle
- [ ] Token Usage tab opens and shows ledger/breakdown when turns have token data
- [ ] All nav tabs switch correctly (Overview, Token Usage, Memory, KV Cache, Skills, Docs)
- [ ] Recent Turns / Locked Decisions footer: View more left, Showing + pagination right
- [ ] No new lint issues in edited `.ps1` files
- [ ] Documentation updated if user-facing behavior changed (`CONTINUITY-CONSOLE-DOCUMENTATION.md` + `.html`, `docs/CAPABILITIES.md`, `docs/HOOKS-AND-CAPTURE.md`)

## Reference docs in hub

- `docs/CAPABILITIES.md`
- `docs/HOOKS-AND-CAPTURE.md`
- `docs/DEPLOY-TO-PROJECT.md`
- `docs/ERROR-RISK-GUIDE.md`
- `Agent-Continuity-Dashboard/CONTINUITY-CONSOLE-DOCUMENTATION.md`

## Out of scope for this skill

- Darwin CX design system / Figma tokens (use darwin-design-governor in DarwinCX repo)
- Unrelated prototype HTML unless user links it to continuity deployment
