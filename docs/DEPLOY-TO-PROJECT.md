# Deploy Continuity Console to Another Project

Use this hub as source; target folder is any Cursor workspace root (e.g. DarwinCX AI).

## Option A — One script (recommended)

From this hub:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\scripts\deploy-to-project.ps1" -TargetProjectRoot "C:\Projects\Darwin CX- Dec 2025\DarwinCX AI"
```

This will:

1. Copy `Agent-Continuity-Dashboard` and `Agent-Continuity-Standalone` into the target (if missing or `-Force`).
2. Copy root launchers (`open-continuity-dashboard.ps1`, `.cmd`, `Start Continuity Console.cmd`).
3. Run `init-agent-continuity.ps1` to install `.cursor` hooks and memory seeds.

Add `-Force` to overwrite existing dashboard/standalone folders in the target.

## Option B — Manual steps

### 1. Copy product folders

Copy into target project root:

- `Agent-Continuity-Dashboard/`
- `Agent-Continuity-Standalone/`
- `open-continuity-dashboard.ps1`
- `open-continuity-dashboard.cmd`
- `Start Continuity Console.cmd` (optional)

### 2. Initialize hooks

From target root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\init-agent-continuity.ps1" -TargetProjectRoot "." -Mode auto -Force
```

### 3. Verify

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\.cursor\tools\continuity-status.ps1"
```

### 4. Open dashboard

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\open-continuity-dashboard.ps1"
```

## Deploy only hooks (lightweight)

If dashboard already exists in target and you only updated hook scripts:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\init-agent-continuity.ps1" -TargetProjectRoot "C:\Path\To\Project" -Mode powershell -Force
```

## Cursor skill in target project

Copy or symlink hub skill into target:

```
<target>/.cursor/skills/continuity-console/SKILL.md
```

Source: `skills/continuity-console/SKILL.md` from this hub.

## Do not overwrite on deploy

Unless intentional, preserve target live data:

- `.cursor/agent-memory/turn-log.ndjson`
- `.cursor/agent-memory/hook-errors.log`

`init-agent-continuity.ps1 -Force` refreshes hook **scripts**; review whether to backup memory files first.
