# Continuity Console — Project Hub

Central repository for **Continuity Console** and **Agent Continuity Standalone**. Use this folder as the source of truth for new features, documentation, skills, and deployment into other workspaces (DarwinCX, prototypes, client projects).

**Current dashboard version:** 1.17 — multi-page UI, token usage analytics, paginated sections, expandable list footers.

## What lives here

| Path | Purpose |
|------|---------|
| `Agent-Continuity-Dashboard/` | PowerShell-generated HTML dashboard (Continuity Console UI) |
| `Agent-Continuity-Standalone/` | Cross-IDE continuity engine + Cursor hook installer |
| `open-continuity-dashboard.ps1` / `.cmd` | One-click launcher (watch mode, export) |
| `Start Continuity Console.cmd` | Double-click launcher for File Explorer |
| `tools/install-agent-continuity.ps1` | Copy hook assets into a target project's `.cursor/` |
| `scripts/deploy-to-project.ps1` | Deploy dashboard + standalone + init hooks to another repo |
| `docs/` | Architecture, deployment, capture behavior, troubleshooting |
| `skills/continuity-console/` | Cursor/Codex agent skill for working on this product |
| `releases/` | Shareable ZIP builds for teammates |

## Quick start (this hub folder)

**Open dashboard for a target project** (pass that project's root):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Dashboard\run-dashboard.ps1" -ProjectRoot "C:\Path\To\Your\Project" -Open
```

**Or** install continuity into a project, then open from that project:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\scripts\deploy-to-project.ps1" -TargetProjectRoot "C:\Path\To\Your\Project"
```

Then from the target project root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\open-continuity-dashboard.ps1"
```

## Documentation

- [Full product documentation (HTML)](Agent-Continuity-Dashboard/CONTINUITY-CONSOLE-DOCUMENTATION.html)
- [Full product documentation (Markdown)](Agent-Continuity-Dashboard/CONTINUITY-CONSOLE-DOCUMENTATION.md)
- [Deploy to another project](docs/DEPLOY-TO-PROJECT.md)
- [Capabilities and components](docs/CAPABILITIES.md)
- [Hooks, capture, and decisions](docs/HOOKS-AND-CAPTURE.md)
- [Error Risk metric (simple guide)](docs/ERROR-RISK-GUIDE.md)
- [Release archive](releases/RELEASE-NOTES.md)

## Workflow: develop here, ship elsewhere

1. Implement changes under this hub (`Agent-Continuity-Dashboard`, `Agent-Continuity-Standalone`, hooks in `offline-assets`).
2. Validate locally with `run-dashboard.ps1` against a test project root.
3. Run `scripts/deploy-to-project.ps1` to push into DarwinCX or other repos.
4. Optionally refresh `releases/` ZIP for teammate distribution.

## Related workspaces

- **Workspace root:** `H:\AI Tools\Continuity Console` (see root `README.md` for Distribution and Github Package folders)
- **Historical export ZIP**: `releases/Continuity-Console-Export-20260506-183037.zip`
