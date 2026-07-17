param(
    [Parameter(Mandatory = $true)]
    [string]$TargetProjectRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Ensure-Dir([string]$path) {
    if (-not (Test-Path $path)) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
}

$sourceRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$targetRoot = Resolve-Path $TargetProjectRoot

$sourceCursor = Join-Path $sourceRoot "."
$targetCursor = Join-Path $targetRoot ".cursor"

Ensure-Dir $targetCursor
Ensure-Dir (Join-Path $targetCursor "hooks")
Ensure-Dir (Join-Path $targetCursor "agent-memory")
Ensure-Dir (Join-Path $targetCursor "tools")

$filesToCopy = @(
    @{ From = Join-Path $sourceRoot "hooks.json"; To = Join-Path $targetCursor "hooks.json" },
    @{ From = Join-Path $sourceRoot "hooks\\common.ps1"; To = Join-Path $targetCursor "hooks\\common.ps1" },
    @{ From = Join-Path $sourceRoot "hooks\\before-submit-handoff.ps1"; To = Join-Path $targetCursor "hooks\\before-submit-handoff.ps1" },
    @{ From = Join-Path $sourceRoot "hooks\\after-response-capture.ps1"; To = Join-Path $targetCursor "hooks\\after-response-capture.ps1" },
    @{ From = Join-Path $sourceRoot "agent-memory\\current-handoff.md"; To = Join-Path $targetCursor "agent-memory\\current-handoff.md" },
    @{ From = Join-Path $sourceRoot "agent-memory\\decision-index.md"; To = Join-Path $targetCursor "agent-memory\\decision-index.md" },
    @{ From = Join-Path $sourceRoot "agent-memory\\turn-log.ndjson"; To = Join-Path $targetCursor "agent-memory\\turn-log.ndjson" },
    @{ From = Join-Path $sourceRoot "agent-memory\\meta.json"; To = Join-Path $targetCursor "agent-memory\\meta.json" },
    @{ From = Join-Path $sourceRoot "agent-memory\\hook-contract.md"; To = Join-Path $targetCursor "agent-memory\\hook-contract.md" },
    @{ From = Join-Path $sourceRoot "tools\\continuity-status.ps1"; To = Join-Path $targetCursor "tools\\continuity-status.ps1" }
)

foreach ($item in $filesToCopy) {
    if (-not (Test-Path $item.From)) {
        Write-Error "Missing source file: $($item.From)"
        exit 1
    }
    Copy-Item -Path $item.From -Destination $item.To -Force
}

Write-Host "Agent continuity installed at: $targetCursor"

