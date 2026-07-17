# Continuity Console

Modern dark-theme continuity dashboard with **multi-page navigation**, **token usage analytics**, and guided remediation.

For a full official and presentation-ready technical write-up, see:
- `CONTINUITY-CONSOLE-DOCUMENTATION.html` (theme-matched rich documentation view)
- `CONTINUITY-CONSOLE-DOCUMENTATION.md` (source markdown reference)

**Console version:** 1.17

## Navigation pages

| Tab | Focus |
|-----|--------|
| Overview | Health, metrics, activity graph, playbooks, token summary, decisions, turns, handoff |
| Token Usage | Breakdown bars, capture quality, 12h graph, model/runtime leaders, token ledger |
| Memory Organization | Artifact zones and disk footprint |
| KV Cache | Cache entries with runtime/source |
| Agent Skills | Workspace skills inventory |
| Documentation | In-app doc index |

## Information Architecture (Overview)

1. **System Overview**  
   Health state, ingestion, freshness, artifact integrity, error risk, decision velocity, token usage signal.
2. **Core Metrics**  
   Turn count, recency, 24h activity, token totals and capture quality.
3. **Troubleshoot Center (Guided Playbooks)**  
   Severity-based cards with heads-up + when to use + copyable command + verify guidance.
4. **Operational Detail**  
   Token Usage Summary, locked decisions (2-line clamp + expand), recent turns (model/tokens/capture), handoff, hook errors, artifact health.

## List footers (Recent Turns / Locked Decisions)

- **Left:** View more / Show less (5 rows initially, 20 per page when expanded)
- **Right:** Showing count + Prev / page numbers / Next

## First 10 Seconds Guide

When you open the console, read in this order:

1. Health badge (`Healthy` / `Attention Needed` / `Critical`)
2. System Heads-up bullets
3. System Overview cards (`Refresh Freshness`, `Artifact Integrity`, `Error Risk`, `Token Usage`)
4. Guided Playbook card with highest severity

## Playbook Card Semantics

- **Info**: routine checks / safe monitoring
- **Warning**: degradation likely, action recommended
- **Critical**: continuity risk, repair now

Each playbook includes:
- `Heads-up` (risk summary)
- `When to use`
- CTA button (`Copy Command`)
- `Verify` guidance
- expandable command details

## Run

**Easiest (double-click):** From the repo root in File Explorer, double-click **`Start Continuity Console.cmd`**. It opens the dashboard in watch mode and keeps refreshing.

From project root (PowerShell):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Dashboard\run-dashboard.ps1" -Open
```

This generates:

- `Agent-Continuity-Dashboard/index.html` (Continuity Console UI)

Use `-ProjectRoot` to point at any installed project (not only this hub folder).

## Optional Modes

Watch mode (continuous refresh; re-execs script each cycle):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Dashboard\run-dashboard.ps1" -Open -Watch -IntervalSec 5
```

Bounded watch mode (for quick validation):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Dashboard\run-dashboard.ps1" -Open -Watch -IntervalSec 5 -MaxRefreshCount 2
```

Use a custom project root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Dashboard\run-dashboard.ps1" -ProjectRoot "C:\Path\To\Project"
```

Export snapshot markdown (default under `Agent-Continuity-Dashboard/snapshots/`):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Dashboard\run-dashboard.ps1" -ExportSnapshot
```

Export snapshot markdown and html copy:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Dashboard\run-dashboard.ps1" -ExportSnapshot -ExportMarkdownPath ".\Agent-Continuity-Dashboard\snapshots\custom-snapshot.md" -ExportHtmlPath ".\Agent-Continuity-Dashboard\snapshots\custom-dashboard.html"
```

## One-Click Launcher

From project root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\open-continuity-dashboard.ps1"
```

Launcher with watch:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\open-continuity-dashboard.ps1" -Watch -IntervalSec 5
```

Launcher with bounded watch:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\open-continuity-dashboard.ps1" -Watch -IntervalSec 5 -MaxRefreshCount 2
```

Launcher with export:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\open-continuity-dashboard.ps1" -ExportSnapshot
```
