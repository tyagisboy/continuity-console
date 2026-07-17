# Hooks, Capture, and Decisions

Simple reference for how continuity works in Cursor.

## When capture runs

| Event | Hook | What is stored |
|-------|------|----------------|
| You send a prompt | `beforeSubmitPrompt` | User turn in `turn-log.ndjson`; may refresh `current-handoff.md` |
| Assistant finishes reply | `afterAgentResponse` | Assistant turn; may update `decision-index.md` |

Configured in `offline-assets/cursor/hooks.json` (installed to target `.cursor/hooks.json`).

## What is captured

- **Yes (typical):** Prompt text and assistant response text for the **current workspace**, across chat tabs/sessions that fire hooks.
- **Yes (when available):** Token usage from IDE/agent payloads — input, output, cache read/write, total, model, runtime.
- **No:** Unsent drafts, chats in other workspaces, non-Cursor IDEs (unless adapter used).
- **Partial:** Decisions — only lines matching decision heuristics (keywords like `Decision`, `locked`, `finalized`).

## Token capture

Implemented in `common.ps1` → `Get-TokenUsageFromPayload`:

1. **Reported** — reads provider fields (`input_tokens`, `output_tokens`, `prompt_tokens`, `completion_tokens`, cache fields, nested `usage` objects). Used when any usage number is present.
2. **Estimated** — char-length fallback for user/assistant text when no usage fields exist (`tokenSource: estimated`).
3. **Legacy** — recovered from JSON embedded in stored text on older rows (`tokenSource: legacy`).

Each turn log entry may include:

| Field | Meaning |
|-------|---------|
| `inputTokens` | Prompt / input tokens |
| `outputTokens` | Completion / output tokens |
| `cacheReadTokens` | Cache read tokens (when reported) |
| `cacheWriteTokens` | Cache write tokens (when reported) |
| `totalTokens` | Combined total |
| `tokenSource` | `reported`, `estimated`, `legacy`, or `none` |
| `runtime` | Detected IDE/agent source label |
| `model` | Model name when present in payload |

`Update-MetaTokenTotals` and `Reconcile-TokenTotalsFromLog` keep `meta.json` token counters aligned with the turn log.

Cross-tool field names supported include OpenAI, Anthropic, Ollama, and nested usage shapes in hook payloads.

## Dedupe

Same payload within `dedupeWindowSec` (default 15s) is skipped to avoid double logging.

## Handoff refresh

`beforeSubmitPrompt` calls `Rebuild-Handoff` with reasons such as:

- `pre_submit` — every prompt
- `stale_minutes` / `stale_turns` — periodic refresh thresholds

**Runtime chip “Last refresh”** = time since `meta.json` → `lastRefreshIso`, not last graph hover.

## Fail-open design

Hook scripts always allow Cursor to continue (`continue: true`). Internal errors go to `hook-errors.log` without blocking your work.

## Decision extraction logic

In `common.ps1` → `Extract-DecisionLines`:

- Lines starting with Decision / Resolution / Final / Locked
- Lines containing decided, finalized, locked, source of truth, etc.

For reliable decisions, use explicit wording in assistant output or add manual entries to `decision-index.md`.

Stored format (preferred): `- [yyyy-MM-dd HH:mm] [Decision] Your decision text here`

The dashboard parses legacy JSON blobs in the index and shows a readable summary in the Locked Decisions table. Hooks avoid saving raw hook JSON as decisions (no `\blocked\b` heuristic on full payloads).

## Practical example

User: “make export copy to C:\Projects\AI Tools”  
→ `turn-log` user entry (tokens estimated from prompt length if no usage field)

Assistant: “Export package is ready…”  
→ `turn-log` assistant entry + reported/estimated tokens + recent context in handoff  

User: “rename Last activity to Last refresh”  
→ captured as turns; only becomes a “locked decision” if phrasing matches heuristics.

## Verify capture

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\.cursor\tools\continuity-status.ps1"
```

After one prompt/response cycle, check:

- `turnCount` increments
- Recent row in `turn-log.ndjson` has expected `role`, `text`, and optional token fields
- Dashboard **Recent Turns** and **Token Usage** tab reflect new data
