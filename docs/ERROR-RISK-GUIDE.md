# Error Risk — Simple Guide

## What you see

**System Overview → Error Risk → `71 in 24h`** (example)

Meaning: **71 warning or error events** were written to `.cursor/agent-memory/hook-errors.log` in the **last 24 hours**.

## What it is NOT

- Not “71 bugs in DarwinCX app code”
- Not “71 failed user requests”
- Not a security incident count by itself

It measures **continuity pipeline noise** (hook parsing, reconcile, runtime issues).

## Typical causes

| Category | Meaning | Severity |
|----------|---------|----------|
| `parse_error` | Hook JSON payload had BOM/format quirks; often still captures turns | Usually warn |
| `runtime_error` | PowerShell exception in hook (older builds had `.Count` issues) | Error |
| `count_reconcile` | Meta turn count auto-fixed to match log | Info (not counted in Error Risk) |
| `duplicate_event` | Idempotency skip | Info (not counted) |
| `model_switch` | Model name changed between turns | Info (not counted) |

Only **warn**, **warning**, and **error** levels in the last 24h feed Error Risk.

## How to interpret

| Range (24h) | Suggested reading |
|-------------|-------------------|
| 0 | Healthy capture pipeline |
| 1–20 | Some warnings; review if ingestion looks wrong |
| 20+ | Mostly parse warnings; check Recent Turns still updating |
| Any `runtime_error` | Open Troubleshoot → Inspect Hook Errors |

If **Recent Turns** and **Turn Count** increase while you chat, continuity is working even with elevated Error Risk.

## What to do

1. Open dashboard **Hook Errors** section (last lines of log).
2. Run playbook command (tail `hook-errors.log`).
3. If hooks are outdated, redeploy from this hub: `scripts/deploy-to-project.ps1`.
4. Re-check Error Risk after a few new turns.

## Related health signals

- **System Health → Attention Needed** often lists “N hook errors in last 24h” together with Error Risk.
- **Ingestion Active** + growing turn count = functional despite warnings.
