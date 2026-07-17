# Continuity Console Documentation

## 1) Purpose

This document is an official and presentation-ready reference for the **Continuity Console** in DarwinCX AI.  
It explains:

- what the tool is,
- how it is implemented,
- system architecture,
- benefits and limitations,
- and best-practice usage for teams.

This version is suitable for **tech fest demos**, **internal reviews**, and **stakeholder documentation**.

---

## 2) What Continuity Console Is

Continuity Console is a local, project-level observability and handoff layer for AI-assisted development sessions.

It provides:

- **automatic continuity capture** (user and assistant turns),
- **decision tracking** (locked decisions extracted from responses),
- **health monitoring** (freshness, integrity, errors, artifacts),
- **guided remediation playbooks** for common continuity failures,
- and **snapshot export** for audit/share/reporting.

At runtime, the dashboard is generated as:

- `Agent-Continuity-Dashboard/index.html`

---

## 3) Problem It Solves

Multi-turn AI workflows often lose context when:

- sessions restart,
- model or tool switches happen,
- hooks silently fail,
- or teams hand work between people/agents.

Continuity Console solves this by keeping an always-refreshing continuity state in project artifacts and surfacing trust/health signals in one place.

### 3.1) Current pain points for developers and AI engineers

The tool is designed for issues many teams face today while working with IDE agents:

- **Context reset and memory drift** across session restarts, IDE restarts, and model switches.
- **Decision amnesia** where critical implementation choices are forgotten in later turns.
- **Silent integration failures** where hooks stop capturing without obvious UI warnings.
- **Handoff friction** between engineers/agents because the latest constraints are unclear.
- **Low operational visibility** into freshness, artifact integrity, and continuity risk.
- **Non-auditable workflows** where teams cannot easily export continuity evidence for reviews.
- **Restricted environments** where teams still need continuity without always-on cloud services.

---

## 4) Architecture Overview

Continuity Console is built as a layered local system:

```mermaid
flowchart LR
    A[Cursor Hook Events] --> B[PowerShell Hook Layer]
    B --> C[.cursor/agent-memory Artifacts]
    C --> D[continuity-status.ps1]
    D --> E[run-dashboard.ps1]
    E --> F[index.html Continuity Console]

    B --> G[Optional Python Continuity Engine]
    G --> H[.agent-continuity SQLite + packet]
    H --> I[Cross-IDE adapters]
```

### Core runtime artifacts

- `.cursor/hooks.json`  
  Registers `beforeSubmitPrompt` and `afterAgentResponse` hook commands.
- `.cursor/hooks/common.ps1`  
  Shared logic: parsing, dedupe, model tracking, reconciliation, handoff rebuild, error logging.
- `.cursor/agent-memory/turn-log.ndjson`  
  Append-only turn history.
- `.cursor/agent-memory/decision-index.md`  
  Extracted "locked decisions".
- `.cursor/agent-memory/current-handoff.md`  
  Latest concise handoff context.
- `.cursor/agent-memory/meta.json`  
  Counters, thresholds, model tracking, refresh metadata.
- `.cursor/tools/continuity-status.ps1`  
  Health/status command for diagnostics and dashboard data source.
- `Agent-Continuity-Dashboard/run-dashboard.ps1`  
  HTML generator and watch/export controller.

### Optional cross-IDE layer (Agent-Continuity-Standalone)

- `.agent-continuity/memory.db` (SQLite graph store)
- hybrid retrieval (semantic + lexical + graph + recency + decision boost)
- context packet generation (`current-context-packet.md`)
- adapter bridge scripts for Cursor / Claude Code / Codex Projects.

---

## 5) Implementation Technique

### 5.1 Event-driven capture through hooks

Continuity data is captured via Cursor hook lifecycle:

1. **beforeSubmitPrompt**
   - parse incoming payload,
   - extract prompt/model,
   - append user turn to turn-log,
   - rebuild handoff based on freshness thresholds,
   - update meta counters.
2. **afterAgentResponse**
   - parse final assistant payload,
   - append assistant turn,
   - extract and update decisions,
   - capture token usage (reported or estimated),
   - update model and reconciliation metadata.

Both hooks are **fail-open** (they return success to avoid blocking workflow).

### 5.2 Robust payload extraction

The implementation uses recursive candidate resolution to recover text/model from varied JSON shapes (`prompt`, `text`, `message`, `content`, nested objects, arrays, etc.), improving resilience to payload format variation.

### 5.3 Idempotency and self-healing

- SHA-256 dedupe hash per event prevents near-duplicate captures in a short window.
- Periodic reconciliation aligns `meta.turnCount` with valid NDJSON lines.
- Token totals in `meta.json` reconcile against turn-log token fields.
- Hook error categories are persisted to `hook-errors.log` for root-cause tracing.

### 5.4 Decision extraction strategy

Decisions are extracted using pragmatic rule-based matching:

- line starts with terms like `Decision`, `Resolution`, `Final`, `Locked`,
- or contains decision-like language (`decided`, `finalized`, `source of truth`, etc.).

The index is timestamped, deduplicated, and truncated for operational readability.

### 5.5 Dashboard generation strategy

`run-dashboard.ps1` composes the console by:

- reading status + memory artifacts,
- computing derived metrics (24h activity, integrity delta, error activity, runtime state, token totals),
- generating guided playbook cards by severity,
- rendering a dark-theme static HTML with **multi-page navigation**,
- optionally refreshing in watch mode and exporting markdown/html snapshots.

#### Dashboard navigation (v1.17)

| Tab | Purpose |
|-----|---------|
| Overview | Health signals, core metrics, activity graph, playbooks, token summary, decisions, recent turns, handoff, errors |
| Token Usage | Lifetime/24h breakdown, capture quality, 12h graph, model/runtime leaders, paginated token ledger |
| Memory Organization | Artifact zones and on-disk footprint |
| KV Cache | Cache entries with runtime/source metadata |
| Agent Skills | Skills inventory for the workspace |
| Documentation | In-app index linking to hub documentation files |

Hash routing (`#overview`, `#tokens`, etc.) preserves the active tab. All tab ids must be registered in the client page router.

#### Pagination and expandable lists

- **Recent Turns** and **Latest Locked Decisions** show 5 rows initially; **View more** expands to 20 rows per page with Prev/Next controls.
- Footer layout: **View more / Show less** on the left; **Showing count + pagination** on the right.
- Locked decision entries use a 2-line preview with per-entry expand.
- Memory, KV Cache, Skills, Documentation, and Token Ledger tables use standard paginated table wrappers.

#### Token usage surfacing

When hooks capture provider usage fields (or fall back to estimation), the dashboard shows:

- header runtime chip (24h / lifetime),
- System Overview and Core Metrics token signals on Overview,
- dedicated **Token Usage** tab with breakdown bars, capture quality meter, activity graph, and per-turn ledger.

Turn log fields: `inputTokens`, `outputTokens`, `cacheReadTokens`, `cacheWriteTokens`, `totalTokens`, `tokenSource`, `runtime`, `model`.

#### Refresh behavior

- **Watch mode** re-executes the dashboard script each cycle so edits to `run-dashboard.ps1` apply without restarting watch manually.
- **In-browser soft refresh** (when enabled) replaces body content and syncs CSS from `<head>` so layout fixes apply without a hard browser reload.

### 5.6 Retrieval technique (standalone engine)

The optional Python engine retrieves context using weighted scoring:

`score = 0.35*semantic + 0.25*lexical + 0.20*graph + 0.10*recency + 0.10*decisionBoost - penalties`

Then it enforces diversity (`decision/constraint/task/file/recent_turn`) and packs output to a token budget.

### 5.7 End-to-end process (how it solves the problem)

1. **Capture**: hook events are received before prompt submit and after final response.
2. **Normalize**: payload text/model is extracted from varied JSON shapes.
3. **Protect**: idempotency hashing prevents duplicate turn inserts.
4. **Persist**: turns, metadata, and decisions are written to continuity artifacts.
5. **Reconcile**: counters self-heal against valid log entries at periodic intervals.
6. **Refresh**: handoff is rebuilt on thresholds (stale by time or turns).
7. **Observe**: status script computes health, freshness, integrity delta, and error signals.
8. **Guide**: dashboard maps severity to actionable playbook commands.
9. **Transfer**: snapshot/packet outputs make cross-session and cross-agent handoff deterministic.

---

## 6) Benefits

- **Local-first and fast**: no mandatory external service for core continuity behavior.
- **Low operational friction**: hook-based automation captures context continuously.
- **Human-readable artifacts**: markdown and NDJSON are easy to inspect/audit.
- **Cross-tool strategy available**: optional Python layer supports multiple IDE agents.
- **Actionable diagnostics**: dashboard converts raw health signals into guided commands.
- **Resilience-focused**: dedupe, reconciliation, and fail-open design reduce disruption.
- **Presentation-ready output**: snapshots can be exported for review and reporting.

---

## 7) Limitations and Constraints

Current limitations you should disclose in official/presentation contexts:

1. **Heuristic extraction quality**
   - decision and constraint extraction is regex/rule based, not deep semantic understanding.
2. **Potential false positives/negatives**
   - not every important design decision is guaranteed to match patterns.
3. **Graph signal underutilization (current implementation)**
   - event-to-file/entity edges are stored, but event-to-event graph relevance is limited.
4. **Fail-open tradeoff**
   - hook failures do not block prompts, so continuity can degrade silently unless monitored.
5. **Dashboard source bias**
   - console primarily reads `.cursor` artifacts and is most aligned to Cursor hook flow.
6. **Storage growth**
   - turn logs and memory artifacts can grow without built-in retention policies.
7. **Security/privacy posture**
   - content is stored locally in plain artifacts; governance controls must be applied by environment policy.
8. **Platform/runtime assumptions**
   - PowerShell scripts are central to current dashboard/hook operation.

---

## 8) How It Differs from Market Alternatives

### 8.1) How it differs from common tool categories

- **Versus chat-history-only assistants**: this adds health checks, artifact integrity checks, and guided remediation (not just transcript recall).
- **Versus prompt libraries/templates**: this is runtime continuity infrastructure, not static prompt reuse.
- **Versus cloud memory services**: this is local-first and inspectable on disk by default.
- **Versus generic vector memory tools**: this combines hook lifecycle capture + retrieval + operational dashboard.
- **Versus observability/APM products**: this monitors AI workflow continuity state, not application runtime telemetry only.

### 8.2) What is unique about this tool

- **Dual-mode deployment**: PowerShell-only offline mode plus optional Python advanced mode.
- **Hook-native reliability controls**: fail-open execution, dedupe hashing, and periodic self-heal reconciliation.
- **Transparent continuity artifacts**: markdown/NDJSON/meta files are human-readable and auditable.
- **Operationally actionable UI**: severity-based playbooks provide command-level recovery guidance.
- **Decision-locking workflow**: locked decisions are extracted and reinforced as continuity guardrails.
- **Cross-IDE bridge strategy**: shared continuity model with adapters for Cursor, Claude Code, and Codex Projects.
- **Context budget discipline**: token-budgeted packet generation with diversity-aware retrieval selection.

Positioning note: these differences describe architectural behavior and workflow scope, not a third-party benchmark ranking.

---

## 9) Best Way to Utilize Continuity Console

Recommended operating model:

1. **Install and verify**
   - run initialization (`init-agent-continuity.ps1`) and validate with `continuity-status.ps1`.
2. **Use clear decision syntax**
   - prefix major decisions with `Decision:` or `Final:` to improve extraction fidelity.
3. **Monitor health at session start**
   - open dashboard and check: Health badge, Freshness, Artifact Integrity, Error Risk.
4. **Use guided playbooks first**
   - execute provided command cards before manual debugging.
5. **Run watch mode during active work**
   - `open-continuity-dashboard.ps1 -Watch -IntervalSec 5`.
6. **Export snapshots for official records**
   - use `-ExportSnapshot` for shareable markdown/html evidence.
7. **Treat locked decisions as source-of-truth**
   - update intentionally; avoid accidental drift by free-form edits.

---

## 10) Command Quick Reference

### Dashboard launch

**File Explorer (no terminal):** double-click **`Start Continuity Console.cmd`** in the project root.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\open-continuity-dashboard.ps1"
```

### Watch mode

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\open-continuity-dashboard.ps1" -Watch -IntervalSec 5
```

### Export snapshot

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\open-continuity-dashboard.ps1" -ExportSnapshot
```

### Status health check

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\.cursor\tools\continuity-status.ps1"
```

### Reinstall/repair continuity artifacts

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\init-agent-continuity.ps1" -TargetProjectRoot "." -Mode auto -Force
```

---

## 11) Suggested Tech Fest Presentation Flow

### 10.1 60-second elevator pitch

"Continuity Console is a local continuity reliability layer for AI coding workflows.  
It automatically captures conversation turns and locked decisions, tracks health of continuity artifacts, and gives guided playbooks when things drift. Instead of losing context on session changes, teams get a transparent, observable, and repairable continuity pipeline."

### 10.2 Slide sequence (8 slides)

1. **Why continuity fails in AI workflows**
2. **What Continuity Console is**
3. **Architecture and data flow**
4. **Implementation techniques (hooks + dedupe + self-heal + retrieval)**
5. **Live dashboard walkthrough**
6. **Benefits and measurable outcomes**
7. **Limitations and risk controls**
8. **Roadmap and adoption plan**

### 10.3 Live demo script (short)

1. Show console in healthy state.
2. Trigger a few prompt/response turns.
3. Show turn count + freshness update.
4. Open **Token Usage** tab and highlight capture quality + ledger.
5. Highlight locked decision extraction and paginated list footers.
6. Simulate a missing artifact and show playbook guidance.
7. Export snapshot and show generated markdown.

---

## 12) Governance and Official Usage Notes

- Treat continuity artifacts as project records.
- Avoid storing secrets or regulated data in prompts/responses.
- Align retention/cleanup policy with organizational compliance requirements.
- Use snapshot exports for milestone handoffs and audit trails.

---

## 13) Roadmap Recommendations

Suggested next upgrades for production maturity:

- semantic decision extraction with confidence calibration,
- event-to-event graph linkage for stronger graph scoring,
- built-in retention and archival controls,
- role-based redaction/sanitization pipeline,
- adapter-parity dashboard checks across all supported IDEs,
- optional signed snapshot outputs for audit integrity.

---

## 14) Version Context

This documentation reflects the repository implementation where the Continuity Console dashboard runtime is generated by `Agent-Continuity-Dashboard/run-dashboard.ps1` (console version string currently set to **1.17**) and continuity hooks are configured under `.cursor/hooks.json`.

**v1.17 highlights:** multi-page dashboard navigation, structured token capture and Token Usage tab, paginated section tables, expandable Recent Turns / Locked Decisions footers, soft-refresh CSS sync, watch-mode script re-exec.

