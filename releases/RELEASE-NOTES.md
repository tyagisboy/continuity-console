# Release Archive

## Hub changelog (v1.20 — 2026-06-01)

### Token Usage UX consolidation

- Overview no longer repeats token metrics in System Overview, Core Metrics, and a full summary section.
- Single **token teaser** on Overview with CTA to Token Usage tab; header strip shows 24h only with link.
- **Token Usage tab** remains the canonical place for breakdowns, charts, leaderboards, and ledger.
- Backup before this change: `Agent-Continuity-Dashboard/backups/continuity-console-pre-token-ux-20260601-2036/` (see `RESTORE.md`).

---

## Hub changelog (v1.17 — 2026-05-30)

Development continues in the live hub; this section tracks notable hub changes not yet packaged as a new ZIP.

### Dashboard (v1.17)

- Multi-page navigation: Overview, **Token Usage**, Memory Organization, KV Cache, Agent Skills, Documentation
- Structured token capture display: header chip, Overview summary, dedicated Token Usage tab with ledger
- Paginated tables across Memory, KV Cache, Skills, Docs, Token Ledger
- Recent Turns / Locked Decisions: 5-row default, View more to 20/page, footer toolbar (CTA left, Showing + pagination right)
- Locked Decisions: 2-line clamp, per-entry expand
- Soft refresh syncs CSS from `<head>`; watch mode re-execs script each cycle
- Token Usage tab routing fix (`tokens` in page router whitelist)

### Hooks / capture

- `Get-TokenUsageFromPayload` — cross-tool token extraction (reported / estimated / legacy)
- Turn log fields: input/output/cache/total tokens, `tokenSource`, `runtime`, `model`
- Meta token totals reconcile from turn log

### Docs / rules

- Updated `CAPABILITIES.md`, `HOOKS-AND-CAPTURE.md`, `SKILL.md`, `AGENTS.md`, official presentation docs

---

## Continuity-Console-Export-20260506-183037.zip

| Field | Value |
|-------|--------|
| **Built** | 2026-05-06 |
| **Source** | DarwinCX AI workspace export |
| **Size** | ~241 KB |
| **SHA-256** | `EF106028831709645BF1005705B0CEF6365A46F3BFCA51B4A2AD91C750F6321D` |

### Contents

- `Agent-Continuity-Dashboard/` (dashboard + documentation)
- `Agent-Continuity-Standalone/` (installer + hooks + Python engine)
- `open-continuity-dashboard.ps1` / `.cmd`

### Usage

1. Unzip to any folder or copy into a project root.
2. Run `init-agent-continuity.ps1` from the target project.
3. Open dashboard via `open-continuity-dashboard.ps1`.

### Note

The **live hub** at `C:\Projects\Codex Project\Continuity Console` is now the canonical source for ongoing development. Prefer deploying from the hub (`scripts/deploy-to-project.ps1`) rather than redistributing old ZIPs after hub updates.

### Verify checksum (optional)

```powershell
Get-FileHash -Algorithm SHA256 ".\Continuity-Console-Export-20260506-183037.zip"
```
