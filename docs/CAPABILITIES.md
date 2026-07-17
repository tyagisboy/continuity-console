# Capabilities and Components

## Continuity Console (Dashboard)

**Purpose:** At-a-glance operational view of agent continuity health for a Cursor project.

**Generator:** `Agent-Continuity-Dashboard/run-dashboard.ps1` (console version **1.20**)

**Output:** `Agent-Continuity-Dashboard/index.html` (static HTML, no server required)

### Navigation pages

The dashboard uses a top tab bar. Each tab is a self-contained page (`data-page` id):

| Tab | Page id | What it shows |
|-----|---------|----------------|
| **Overview** | `overview` | System Overview signals, Core Metrics (turns only), token **teaser** (single summary + link), Live Activity graph, Troubleshoot playbooks, Locked Decisions, Recent Turns, Handoff, Hook Errors, Artifact Health |
| **Token Usage** | `tokens` | Lifetime/24h totals, breakdown bars, capture quality meter, 12h activity graph, model/runtime leaderboards, paginated Token Ledger |
| **Memory Organization** | `memory` | Memory zones, artifact files, on-disk footprint (paginated table) |
| **KV Cache** | `kvcache` | Cache entries with runtime/source columns (paginated table) |
| **Agent Skills** | `skills` | Installed skills inventory (paginated table) |
| **Documentation** | `docs` | In-app doc index with links to hub markdown/HTML references |

Hash routing is supported (`#overview`, `#tokens`, `#memory`, etc.). The page router whitelist must include every tab id (e.g. `tokens`).

### Overview page sections

| Section | What it shows |
|---------|----------------|
| System Overview | Health, ingestion, freshness, artifacts, error risk, decision velocity, **token usage signal** |
| Core Metrics | Turn count, 24h activity, model insights, context efficiency, **total/24h tokens, token capture quality** |
| Live Activity Graph | 15-minute buckets over 12 hours |
| Troubleshoot Center | Guided playbooks with copyable PowerShell commands |
| Token teaser (Overview) | One glance card: 24h total, capture quality, CTA to Token Usage tab (no duplicate charts on Overview) |
| Latest Locked Decisions | Table (When, Type, Model, Source, Decision); parses legacy JSON into readable summaries; paginated footer |
| Recent Turns | Turn log table with compact local timestamps, readable message text (extracted from payloads), Model, Tokens, Capture; paginated footer |
| Handoff / Hook Errors / Artifact Health | Snapshots from agent-memory |

### Pagination and list footers

**Recent Turns** and **Latest Locked Decisions** use a shared footer toolbar:

- **Left:** View more / Show less (initial **5** rows, expands to **20** per page)
- **Right:** Showing count text + Prev / page numbers / Next

Other sections (Memory Organization, KV Cache, Agent Skills, Documentation index, Token Ledger) use table pagination via `.paginated-wrap`.

### Token usage (dashboard + capture)

When hooks capture provider usage fields, the dashboard surfaces:

- Header runtime chip: Token Usage (24h / lifetime)
- Overview: Token Usage Summary card + Core Metrics token columns
- Token Usage tab: breakdown bars, capture quality (reported vs estimated vs legacy), 12h graph, model/runtime leaderboards, Token Ledger

Turn log fields written by hooks: `inputTokens`, `outputTokens`, `cacheReadTokens`, `cacheWriteTokens`, `totalTokens`, `tokenSource` (`reported` | `estimated` | `legacy` | `none`), `runtime`, `model`.

### Refresh behavior

- **Watch mode (`-Watch`):** Regenerates `index.html` on an interval; re-execs the script each cycle so on-disk script edits apply without restarting watch manually.
- **In-browser soft refresh:** When `-AutoReloadSec` is set, fetches updated HTML and replaces `.wrap` **and** syncs `<head><style>` so CSS changes apply without a hard reload.

### Launcher scripts

- `open-continuity-dashboard.ps1` — watch mode, export snapshot
- `Start Continuity Console.cmd` — double-click entry point

### Dashboard parameters (common)

| Parameter | Default | Role |
|-----------|---------|------|
| `-RecentTurnCount` | 5 | Initial visible Recent Turns rows |
| `-RecentDecisionCount` | 5 | Initial visible Locked Decisions rows |
| `-ExpandedListPageSize` | 20 | Rows per page after View more |
| `-MaxTurnRowsInDashboard` | 500 | Cap on turn rows embedded in HTML |
| `-AutoReloadSec` | 0 | In-browser soft refresh interval (0 = off) |

---

## Agent Continuity Standalone

**Purpose:** Capture IDE agent turns, maintain handoff/decision artifacts, optional Python graph memory.

### Modes

| Mode | When |
|------|------|
| `auto` | Python if available, else PowerShell offline hooks |
| `powershell` | Hooks + NDJSON turn log only (no Python) |
| `python` | SQLite graph + hybrid retrieval + context packets |

### Key artifacts (per target project)

| File | Role |
|------|------|
| `.cursor/hooks.json` | Wires beforeSubmitPrompt + afterAgentResponse |
| `.cursor/agent-memory/turn-log.ndjson` | Event history (includes token fields when captured) |
| `.cursor/agent-memory/current-handoff.md` | Auto handoff summary |
| `.cursor/agent-memory/decision-index.md` | Locked decisions (heuristic) |
| `.cursor/agent-memory/meta.json` | Counters, refresh timestamps, token totals |
| `.cursor/agent-memory/hook-errors.log` | Pipeline warnings/errors |
| `.cursor/tools/continuity-status.ps1` | CLI health check |

### Python engine (optional)

- `agent_continuity/cli.py` — init, capture, build-packet, status
- `agent_continuity/token_usage.py` — token field extraction for Python capture path
- Docs: `docs/MVP-SCHEMA.md`, `SCORING.md`, `VALIDATION.md`

---

## Hub-only utilities

| Script | Role |
|--------|------|
| `scripts/deploy-to-project.ps1` | Copy product + init hooks into another repo |
| `tools/install-agent-continuity.ps1` | Copy hook bundle into `.cursor/` (legacy/simple path) |
