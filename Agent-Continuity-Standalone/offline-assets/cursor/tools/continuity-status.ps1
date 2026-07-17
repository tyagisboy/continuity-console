param(
    [switch]$AsJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-ProjectRoot {
    $scriptDir = Split-Path -Parent $PSCommandPath
    return (Resolve-Path (Join-Path $scriptDir "..\..")).Path
}

function Read-JsonFile([string]$path) {
    if (-not (Test-Path $path)) { return $null }
    try {
        return (Get-Content -Path $path -Raw -Encoding UTF8 | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Read-LockedDecisions([string]$path) {
    if (-not (Test-Path $path)) { return @() }
    $lines = Get-Content -Path $path -Encoding UTF8
    $items = @()
    foreach ($line in $lines) {
        $trimmed = $line.Trim()
        if ($trimmed -match "^- ") {
            if ($trimmed -eq "- (none yet)") { continue }
            $items += ($trimmed -replace "^- ", "").Trim()
        }
    }
    return @($items)
}

function Count-ValidTurnLogEntries([string]$path) {
    if (-not (Test-Path $path)) { return 0 }
    $count = 0
    $lines = Get-Content -Path $path -Encoding UTF8 -ErrorAction SilentlyContinue
    foreach ($line in @($lines)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try {
            $null = $line | ConvertFrom-Json
            $count++
        } catch {}
    }
    return $count
}

$root = Get-ProjectRoot
$agentMemory = Join-Path $root ".cursor\agent-memory"
$metaPath = Join-Path $agentMemory "meta.json"
$decisionPath = Join-Path $agentMemory "decision-index.md"
$turnLogPath = Join-Path $agentMemory "turn-log.ndjson"

$meta = Read-JsonFile -path $metaPath
$decisions = Read-LockedDecisions -path $decisionPath
$validLogEntries = Count-ValidTurnLogEntries -path $turnLogPath
$metaTurnCount = if ($null -ne $meta) { [int]$meta.turnCount } else { 0 }

$status = [ordered]@{
    projectRoot = $root
    continuityEnabled = (Test-Path $metaPath) -and (Test-Path $decisionPath)
    lastRefreshIso = if ($null -ne $meta) { [string]$meta.lastRefreshIso } else { "" }
    refreshReason = if ($null -ne $meta) { [string]$meta.refreshReason } else { "" }
    turnCount = $metaTurnCount
    turnsSinceRefresh = if ($null -ne $meta) { [int]$meta.turnsSinceRefresh } else { 0 }
    staleMinutesThreshold = if ($null -ne $meta) { [int]$meta.staleMinutesThreshold } else { 0 }
    staleTurnsThreshold = if ($null -ne $meta) { [int]$meta.staleTurnsThreshold } else { 0 }
    lastModel = if ($null -ne $meta -and $null -ne $meta.PSObject.Properties["lastModel"]) { [string]$meta.lastModel } else { "" }
    modelSwitchCount = if ($null -ne $meta -and $null -ne $meta.PSObject.Properties["modelSwitchCount"]) { [int]$meta.modelSwitchCount } else { 0 }
    validLogEntries = $validLogEntries
    turnDelta = ($metaTurnCount - $validLogEntries)
    totalInputTokens = if ($null -ne $meta -and $null -ne $meta.PSObject.Properties["totalInputTokens"]) { [int]$meta.totalInputTokens } else { 0 }
    totalOutputTokens = if ($null -ne $meta -and $null -ne $meta.PSObject.Properties["totalOutputTokens"]) { [int]$meta.totalOutputTokens } else { 0 }
    totalCacheReadTokens = if ($null -ne $meta -and $null -ne $meta.PSObject.Properties["totalCacheReadTokens"]) { [int]$meta.totalCacheReadTokens } else { 0 }
    totalCacheWriteTokens = if ($null -ne $meta -and $null -ne $meta.PSObject.Properties["totalCacheWriteTokens"]) { [int]$meta.totalCacheWriteTokens } else { 0 }
    totalCombinedTokens = if ($null -ne $meta -and $null -ne $meta.PSObject.Properties["totalCombinedTokens"]) { [int]$meta.totalCombinedTokens } else { 0 }
    reportedTokenTurns = if ($null -ne $meta -and $null -ne $meta.PSObject.Properties["reportedTokenTurns"]) { [int]$meta.reportedTokenTurns } else { 0 }
    estimatedTokenTurns = if ($null -ne $meta -and $null -ne $meta.PSObject.Properties["estimatedTokenTurns"]) { [int]$meta.estimatedTokenTurns } else { 0 }
    lastTokenCaptureIso = if ($null -ne $meta -and $null -ne $meta.PSObject.Properties["lastTokenCaptureIso"]) { [string]$meta.lastTokenCaptureIso } else { "" }
    lockedDecisions = @($decisions | Select-Object -First 8)
}

if ($AsJson) {
    $status | ConvertTo-Json -Depth 10
    exit 0
}

Write-Output "Auto Continuity Health"
Write-Output "----------------------"
Write-Output "Project Root         : $($status.projectRoot)"
Write-Output "Continuity Enabled   : $($status.continuityEnabled)"
Write-Output "Last Refresh         : $(if ([string]::IsNullOrWhiteSpace($status.lastRefreshIso)) { '(none yet)' } else { $status.lastRefreshIso })"
Write-Output "Refresh Reason       : $(if ([string]::IsNullOrWhiteSpace($status.refreshReason)) { '(none yet)' } else { $status.refreshReason })"
Write-Output "Turn Count           : $($status.turnCount)"
Write-Output "Valid Log Entries    : $($status.validLogEntries)"
Write-Output "Meta-Log Delta       : $($status.turnDelta)"
Write-Output "Turns Since Refresh  : $($status.turnsSinceRefresh)"
Write-Output "Thresholds           : $($status.staleMinutesThreshold) min / $($status.staleTurnsThreshold) turns"
Write-Output "Last Model           : $(if ([string]::IsNullOrWhiteSpace($status.lastModel)) { '(unknown)' } else { $status.lastModel })"
Write-Output "Model Switch Count   : $($status.modelSwitchCount)"
Write-Output "Total Input Tokens   : $($status.totalInputTokens)"
Write-Output "Total Output Tokens  : $($status.totalOutputTokens)"
Write-Output "Total Cache Read     : $($status.totalCacheReadTokens)"
Write-Output "Total Cache Write    : $($status.totalCacheWriteTokens)"
Write-Output "Total Combined       : $($status.totalCombinedTokens)"
Write-Output "Reported Token Turns : $($status.reportedTokenTurns)"
Write-Output "Estimated Token Turns: $($status.estimatedTokenTurns)"
Write-Output ""
Write-Output "Latest Locked Decisions"
Write-Output "-----------------------"
if ($status.lockedDecisions.Count -eq 0) {
    Write-Output "- (none yet)"
} else {
    foreach ($item in $status.lockedDecisions) {
        Write-Output "- $item"
    }
}
