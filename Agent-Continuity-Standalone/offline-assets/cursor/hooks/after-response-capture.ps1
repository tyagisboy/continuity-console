Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. "$PSScriptRoot\common.ps1"

try {
    Ensure-ContinuityFiles
    $parsed = Read-StdinAsJson
    $payload = $parsed.payload
    if ($parsed.parseError) {
        Write-HookErrorLog -HookName "afterAgentResponse" -Category "parse_error" -Level "warn" -Message ("Failed to parse hook payload JSON: " + $parsed.parseErrorMessage)
    }
    $responseText = Get-PrimaryPromptText -payload $payload -rawFallback $parsed.raw
    $modelName = Get-PrimaryModelName -payload $payload -rawFallback $parsed.raw
    $tokenUsage = Get-TokenUsageFromPayload -payload $payload -RawFallback $parsed.raw -Role "assistant" -Text $responseText -Source "afterAgentResponse"

    $meta = Read-Meta
    $appendResult = Add-TurnLogEntry -Role "assistant" -Text $responseText -Source "afterAgentResponse" -PayloadRaw $parsed.raw -ModelName $modelName -DuplicateWindowSec ([int]$meta.dedupeWindowSec) -TokenUsage $tokenUsage

    if ([bool]$appendResult.appended) {
        Update-DecisionIndexFromText -Text $responseText
        # Atomic sequence: only move counters after successful turn-log append.
        $meta.turnCount = [int]$meta.turnCount + 1
        $meta.turnsSinceRefresh = [int]$meta.turnsSinceRefresh + 1
        $meta = Update-MetaTokenTotals -Meta $meta -TokenUsage $tokenUsage
    }
    $meta = Update-ModelTracking -Meta $meta -ModelName $modelName -HookName "afterAgentResponse"
    $periodicReconcileDue = Register-HookInvocation -Meta $meta
    if ($periodicReconcileDue -or ([int]$meta.hookInvocationCount -eq 1)) {
        $meta = Reconcile-MetaTurnCount -Meta $meta -HookName "afterAgentResponse" -Reason "self_heal"
        $meta = Reconcile-TokenTotalsFromLog -Meta $meta -HookName "afterAgentResponse" -Reason "self_heal"
    }
    $saved = Save-Meta -meta $meta
    if (-not $saved) {
        Write-HookErrorLog -HookName "afterAgentResponse" -Category "meta_write_error" -Level "error" -Message "Failed to persist updated meta after afterAgentResponse."
    }

    # This event has no documented output contract; return empty object.
    Write-JsonOutput @{}
    exit 0
}
catch {
    Write-HookErrorLog -HookName "afterAgentResponse" -Category "runtime_error" -Level "error" -Message $_.Exception.Message
    Write-JsonOutput @{}
    exit 0
}
