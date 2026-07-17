Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. "$PSScriptRoot\common.ps1"

try {
    Ensure-ContinuityFiles
    $parsed = Read-StdinAsJson
    $payload = $parsed.payload
    if ($parsed.parseError) {
        Write-HookErrorLog -HookName "beforeSubmitPrompt" -Category "parse_error" -Level "warn" -Message ("Failed to parse hook payload JSON: " + $parsed.parseErrorMessage)
    }
    $promptText = Get-PrimaryPromptText -payload $payload -rawFallback $parsed.raw
    $modelName = Get-PrimaryModelName -payload $payload -rawFallback $parsed.raw
    $tokenUsage = Get-TokenUsageFromPayload -payload $payload -RawFallback $parsed.raw -Role "user" -Text $promptText -Source "beforeSubmitPrompt"

    $meta = Read-Meta
    $appendResult = Add-TurnLogEntry -Role "user" -Text $promptText -Source "beforeSubmitPrompt" -PayloadRaw $parsed.raw -ModelName $modelName -DuplicateWindowSec ([int]$meta.dedupeWindowSec) -TokenUsage $tokenUsage
    if ([bool]$appendResult.appended) {
        # Atomic sequence: only move counters after successful turn-log append.
        $meta.turnCount = [int]$meta.turnCount + 1
        $meta.turnsSinceRefresh = [int]$meta.turnsSinceRefresh + 1
        $meta = Update-MetaTokenTotals -Meta $meta -TokenUsage $tokenUsage
    }
    $meta = Update-ModelTracking -Meta $meta -ModelName $modelName -HookName "beforeSubmitPrompt"
    $periodicReconcileDue = Register-HookInvocation -Meta $meta
    if ($periodicReconcileDue -or ([int]$meta.hookInvocationCount -eq 1)) {
        $meta = Reconcile-MetaTurnCount -Meta $meta -HookName "beforeSubmitPrompt" -Reason "self_heal"
        $meta = Reconcile-TokenTotalsFromLog -Meta $meta -HookName "beforeSubmitPrompt" -Reason "self_heal"
    }

    $refreshThresholdMins = if ($meta.staleMinutesThreshold) { [int]$meta.staleMinutesThreshold } else { 30 }
    $refreshThresholdTurns = if ($meta.staleTurnsThreshold) { [int]$meta.staleTurnsThreshold } else { 8 }

    $periodicReason = ""
    $lastRefresh = $null
    if (-not [string]::IsNullOrWhiteSpace([string]$meta.lastRefreshIso)) {
        try { $lastRefresh = [DateTimeOffset]::Parse([string]$meta.lastRefreshIso) } catch { $lastRefresh = $null }
    }

    if ($null -eq $lastRefresh) {
        $periodicReason = "bootstrap"
    } else {
        $ageMins = ([DateTimeOffset]::UtcNow - $lastRefresh).TotalMinutes
        if ($ageMins -ge $refreshThresholdMins) {
            $periodicReason = "stale_minutes"
        } elseif ([int]$meta.turnsSinceRefresh -ge $refreshThresholdTurns) {
            $periodicReason = "stale_turns"
        }
    }

    $refreshReason = if (-not [string]::IsNullOrWhiteSpace($periodicReason)) { $periodicReason } else { "pre_submit" }
    Rebuild-Handoff -Reason $refreshReason
    $meta.lastRefreshIso = Get-IsoNow
    if (-not [string]::IsNullOrWhiteSpace($periodicReason)) {
        $meta.turnsSinceRefresh = 0
    }
    $meta.refreshReason = $refreshReason

    $saved = Save-Meta -meta $meta
    if (-not $saved) {
        Write-HookErrorLog -HookName "beforeSubmitPrompt" -Category "meta_write_error" -Level "error" -Message "Failed to persist updated meta after beforeSubmitPrompt."
    }

    Write-JsonOutput @{
        continue = $true
    }
    exit 0
}
catch {
    # Fail-open behavior for prompt submission.
    Write-HookErrorLog -HookName "beforeSubmitPrompt" -Category "runtime_error" -Level "error" -Message $_.Exception.Message
    Write-JsonOutput @{
        continue = $true
    }
    exit 0
}
