param(
    [string]$ProjectRoot = "",
    [switch]$Open,
    [switch]$Watch,
    [ValidateRange(2, 3600)]
    [int]$IntervalSec = 10,
    [ValidateRange(1, 50)]
    [int]$RecentTurnCount = 5,
    [ValidateRange(1, 50)]
    [int]$RecentDecisionCount = 5,
    [ValidateRange(5, 100)]
    [int]$ExpandedListPageSize = 20,
    [ValidateRange(50, 5000)]
    [int]$MaxTurnRowsInDashboard = 500,
    [switch]$ExportSnapshot,
    [string]$ExportMarkdownPath = "",
    [string]$ExportHtmlPath = "",
    [ValidateRange(0, 300)]
    [int]$AutoReloadSec = 5,
    [ValidateRange(0, 10000)]
    [int]$MaxRefreshCount = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$ConsoleVersion = "1.20"

function Resolve-ProjectRoot {
    param([string]$InputPath)
    if ([string]::IsNullOrWhiteSpace($InputPath)) {
        return (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
    }
    return (Resolve-Path $InputPath).Path
}

function Resolve-OutputPath {
    param(
        [string]$BasePath,
        [string]$CandidatePath
    )
    if ([string]::IsNullOrWhiteSpace($CandidatePath)) {
        return ""
    }
    if ([System.IO.Path]::IsPathRooted($CandidatePath)) {
        return $CandidatePath
    }
    return Join-Path $BasePath $CandidatePath
}

function Encode-Html {
    param([string]$Value)
    if ($null -eq $Value) { return "" }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function Get-CountSafe {
    param($Items)
    if ($null -eq $Items) { return 0 }
    return @($Items).Length
}

function Read-FileSafe {
    param(
        [string]$Path,
        [string]$Default = ""
    )
    if (-not (Test-Path $Path)) { return $Default }
    try {
        return Get-Content -Path $Path -Raw -Encoding UTF8
    } catch {
        return $Default
    }
}

function Parse-DateTimeOffsetSafe {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    try {
        return [DateTimeOffset]::Parse($Value)
    } catch {
        return $null
    }
}

function Parse-DecisionTimestampSafe {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    try {
        $dt = [DateTime]::ParseExact($Value, "yyyy-MM-dd HH:mm", $null)
        return [DateTimeOffset]::new($dt, [TimeZoneInfo]::Local.GetUtcOffset($dt))
    } catch {
        return $null
    }
}

function Merge-ContinuityStatusWithDefaults {
    param(
        [object]$Parsed,
        [System.Collections.IDictionary]$Defaults
    )
    if ($null -eq $Parsed) {
        return [pscustomobject]$Defaults
    }
    # Malformed or unexpected JSON (e.g. array root) — avoid StrictMode property holes on the dashboard loop.
    if ($Parsed -is [System.Array]) {
        return [pscustomobject]$Defaults
    }

    $merged = [ordered]@{}
    foreach ($key in $Defaults.Keys) {
        $prop = $Parsed.PSObject.Properties[$key]
        if ($null -ne $prop) {
            $merged[$key] = $prop.Value
        } else {
            $merged[$key] = $Defaults[$key]
        }
    }
    return [pscustomobject]$merged
}

function Invoke-ContinuityStatus {
    param([string]$Root)
    $fallback = [ordered]@{
        projectRoot = $Root
        continuityEnabled = $false
        lastRefreshIso = ""
        refreshReason = "unknown"
        turnCount = 0
        turnsSinceRefresh = 0
        staleMinutesThreshold = 30
        staleTurnsThreshold = 8
        lastModel = ""
        modelSwitchCount = 0
        validLogEntries = 0
        turnDelta = 0
        totalInputTokens = 0
        totalOutputTokens = 0
        totalCacheReadTokens = 0
        totalCacheWriteTokens = 0
        totalCombinedTokens = 0
        reportedTokenTurns = 0
        estimatedTokenTurns = 0
        lastTokenCaptureIso = ""
        lockedDecisions = @()
    }

    $statusScript = Join-Path $Root ".cursor\tools\continuity-status.ps1"
    if (-not (Test-Path $statusScript)) {
        return [pscustomobject]$fallback
    }

    try {
        $raw = (& powershell -NoProfile -ExecutionPolicy Bypass -File $statusScript -AsJson 2>$null | Out-String).Trim()
        if ([string]::IsNullOrWhiteSpace($raw)) {
            return [pscustomobject]$fallback
        }
        $parsed = $raw | ConvertFrom-Json
        return (Merge-ContinuityStatusWithDefaults -Parsed $parsed -Defaults $fallback)
    } catch {
        return [pscustomobject]$fallback
    }
}

function Get-TurnEntries {
    param([string]$TurnLogPath)
    if (-not (Test-Path $TurnLogPath)) { return @() }
    $lines = Get-Content -Path $TurnLogPath -Encoding UTF8 -ErrorAction SilentlyContinue |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    if (-not $lines) { return @() }

    $items = @()
    foreach ($line in $lines) {
        try {
            $obj = $line | ConvertFrom-Json
            $parsedTs = Parse-DateTimeOffsetSafe ([string]$obj.ts)
            $rawText = [string]$obj.text
            $roleName = [string]$obj.role
            $messageText = Get-TurnMessageText -Text $rawText -Role $roleName
            $tsDisplay = Format-TurnTimestampDisplay -RawTs ([string]$obj.ts) -ParsedTs $parsedTs
            $items += [pscustomobject]@{
                ts = [string]$obj.ts
                role = $roleName
                source = [string]$obj.source
                text = $rawText
                model = if ($null -ne $obj.PSObject.Properties["model"]) { [string]$obj.model } else { "" }
                runtime = if ($null -ne $obj.PSObject.Properties["runtime"]) { [string]$obj.runtime } else { "" }
                inputTokens = if ($null -ne $obj.PSObject.Properties["inputTokens"]) { [int]$obj.inputTokens } elseif ($null -ne $obj.PSObject.Properties["input_tokens"]) { [int]$obj.input_tokens } else { 0 }
                outputTokens = if ($null -ne $obj.PSObject.Properties["outputTokens"]) { [int]$obj.outputTokens } elseif ($null -ne $obj.PSObject.Properties["output_tokens"]) { [int]$obj.output_tokens } else { 0 }
                cacheReadTokens = if ($null -ne $obj.PSObject.Properties["cacheReadTokens"]) { [int]$obj.cacheReadTokens } elseif ($null -ne $obj.PSObject.Properties["cache_read_tokens"]) { [int]$obj.cache_read_tokens } else { 0 }
                cacheWriteTokens = if ($null -ne $obj.PSObject.Properties["cacheWriteTokens"]) { [int]$obj.cacheWriteTokens } elseif ($null -ne $obj.PSObject.Properties["cache_write_tokens"]) { [int]$obj.cache_write_tokens } else { 0 }
                totalTokens = if ($null -ne $obj.PSObject.Properties["totalTokens"]) { [int]$obj.totalTokens } elseif ($null -ne $obj.PSObject.Properties["total_tokens"]) { [int]$obj.total_tokens } else { 0 }
                tokenSource = if ($null -ne $obj.PSObject.Properties["tokenSource"]) { [string]$obj.tokenSource } else { "" }
                parsedTs = $parsedTs
                displayTs = [string]$tsDisplay.display
                displayTsSub = [string]$tsDisplay.sub
                displayTsTitle = [string]$tsDisplay.title
                messageText = $messageText
                messagePreview = (Format-TurnMessagePreview -Message $messageText)
            }
        } catch {}
    }
    return @($items)
}

function Get-RecentTurns {
    param(
        [object[]]$Entries,
        [int]$Take
    )
    if (-not $Entries) { return @() }
    $sorted = @($Entries | Sort-Object -Property @{ Expression = { if ($null -ne $_.parsedTs) { $_.parsedTs.ToUnixTimeMilliseconds() } else { 0 } } } -Descending)
    if ($Take -le 0) { return $sorted }
    return @($sorted | Select-Object -First $Take)
}

function Get-TurnActivity24h {
    param([object[]]$Entries)
    $cutoff = [DateTimeOffset]::UtcNow.AddHours(-24)
    $total = 0
    $user = 0
    $assistant = 0
    foreach ($entry in @($Entries)) {
        if ($null -eq $entry.parsedTs) { continue }
        if ($entry.parsedTs.ToUniversalTime() -lt $cutoff) { continue }
        $total++
        if ($entry.role -eq "user") { $user++ }
        if ($entry.role -eq "assistant") { $assistant++ }
    }
    return [pscustomobject]@{
        total = $total
        user = $user
        assistant = $assistant
    }
}

function Estimate-TokensFromText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return 0 }
    $chars = $Text.Length
    return [int][Math]::Ceiling($chars / 4.0)
}

function Get-TokenFieldsFromEntry {
    param([object]$Entry)
    $inputTokens = [int]$Entry.inputTokens
    $outputTokens = [int]$Entry.outputTokens
    $cacheReadTokens = [int]$Entry.cacheReadTokens
    $cacheWriteTokens = [int]$Entry.cacheWriteTokens
    $totalTokens = [int]$Entry.totalTokens
    $tokenSource = [string]$Entry.tokenSource
    $hasStructured = ($inputTokens + $outputTokens + $cacheReadTokens + $cacheWriteTokens + $totalTokens) -gt 0 `
        -or ($tokenSource -in @("reported", "estimated", "legacy"))

    if (-not $hasStructured) {
        $legacy = Get-TurnTokenFields -Text ([string]$Entry.text)
        if ([bool]$legacy.hasData) {
            $inputTokens = [int]$legacy.inputTokens
            $outputTokens = [int]$legacy.outputTokens
            $cacheReadTokens = [int]$legacy.cacheReadTokens
            $cacheWriteTokens = [int]$legacy.cacheWriteTokens
            $tokenSource = "legacy"
            $hasStructured = $true
        } else {
            $estimated = Estimate-TokensFromText -Text ([string]$Entry.text)
            if ($estimated -gt 0) {
                if ([string]$Entry.role -eq "assistant") { $outputTokens = $estimated } else { $inputTokens = $estimated }
                $tokenSource = "estimated"
                $hasStructured = $true
            }
        }
    }

    if ($totalTokens -le 0) { $totalTokens = $inputTokens + $outputTokens }
    return [pscustomobject]@{
        inputTokens = $inputTokens
        outputTokens = $outputTokens
        cacheReadTokens = $cacheReadTokens
        cacheWriteTokens = $cacheWriteTokens
        totalTokens = $totalTokens
        tokenSource = if ([string]::IsNullOrWhiteSpace($tokenSource)) { "none" } else { $tokenSource }
        hasData = $hasStructured -and ($totalTokens -gt 0)
    }
}

function Get-TokenUsageStats {
    param([object[]]$Entries)
    $summary = Get-TokenUsageSummary -Entries $Entries -Status $null
    return [pscustomobject]@{
        total = [int]$summary.lifetimeCombined
        in24h = [int]$summary.combined24h
        avgPerTurn = [int]$summary.avgCombinedPerTurn
        lifetimeInput = [int]$summary.lifetimeInput
        lifetimeOutput = [int]$summary.lifetimeOutput
        combined24h = [int]$summary.combined24h
        reportedTurns = [int]$summary.reportedTurns
        estimatedTurns = [int]$summary.estimatedTurns
    }
}

function Get-TokenUsageSummary {
    param(
        [object[]]$Entries,
        [pscustomobject]$Status
    )
    $cutoff = [DateTimeOffset]::UtcNow.AddHours(-24)
    $lifetime = [ordered]@{
        input = 0; output = 0; cacheRead = 0; cacheWrite = 0; combined = 0
    }
    $recent = [ordered]@{
        input = 0; output = 0; cacheRead = 0; cacheWrite = 0; combined = 0
    }
    $reportedTurns = 0
    $estimatedTurns = 0
    $legacyTurns = 0
    $runtimeMap = @{}
    $modelMap = @{}

    foreach ($entry in @($Entries)) {
        $fields = Get-TokenFieldsFromEntry -Entry $entry
        if (-not [bool]$fields.hasData) { continue }

        $lifetime.input += [int]$fields.inputTokens
        $lifetime.output += [int]$fields.outputTokens
        $lifetime.cacheRead += [int]$fields.cacheReadTokens
        $lifetime.cacheWrite += [int]$fields.cacheWriteTokens
        $lifetime.combined += [int]$fields.totalTokens

        if ($fields.tokenSource -eq "reported") { $reportedTurns++ }
        elseif ($fields.tokenSource -eq "estimated") { $estimatedTurns++ }
        elseif ($fields.tokenSource -eq "legacy") { $legacyTurns++ }

        $runtimeKey = if ([string]::IsNullOrWhiteSpace([string]$entry.runtime)) { "unknown" } else { [string]$entry.runtime }
        if (-not $runtimeMap.ContainsKey($runtimeKey)) { $runtimeMap[$runtimeKey] = 0 }
        $runtimeMap[$runtimeKey] = [int]$runtimeMap[$runtimeKey] + [int]$fields.totalTokens

        $modelKey = if ([string]::IsNullOrWhiteSpace([string]$entry.model)) { "unknown" } else { [string]$entry.model }
        if (-not $modelMap.ContainsKey($modelKey)) { $modelMap[$modelKey] = 0 }
        $modelMap[$modelKey] = [int]$modelMap[$modelKey] + [int]$fields.totalTokens

        if (($null -ne $entry.parsedTs) -and ($entry.parsedTs.ToUniversalTime() -ge $cutoff)) {
            $recent.input += [int]$fields.inputTokens
            $recent.output += [int]$fields.outputTokens
            $recent.cacheRead += [int]$fields.cacheReadTokens
            $recent.cacheWrite += [int]$fields.cacheWriteTokens
            $recent.combined += [int]$fields.totalTokens
        }
    }

    $turnCount = Get-CountSafe $Entries
    $avgCombined = if ($turnCount -gt 0) { [Math]::Round($lifetime.combined / [double]$turnCount, 1) } else { 0 }
    $metaCombined = if ($null -ne $Status -and $Status.PSObject.Properties["totalCombinedTokens"]) { [int]$Status.totalCombinedTokens } else { 0 }
    $metaReported = if ($null -ne $Status -and $Status.PSObject.Properties["reportedTokenTurns"]) { [int]$Status.reportedTokenTurns } else { 0 }

    $topRuntime = @($runtimeMap.GetEnumerator() | Sort-Object -Property Value -Descending | Select-Object -First 3 | ForEach-Object { "{0}: {1}" -f $_.Key, $_.Value }) -join " | "
    $topModels = @($modelMap.GetEnumerator() | Sort-Object -Property Value -Descending | Select-Object -First 3 | ForEach-Object { "{0}: {1}" -f $_.Key, $_.Value }) -join " | "
    if ([string]::IsNullOrWhiteSpace($topRuntime)) { $topRuntime = "(none yet)" }
    if ([string]::IsNullOrWhiteSpace($topModels)) { $topModels = "(none yet)" }

    $cacheDenom = [Math]::Max(1, [int]$lifetime.cacheRead + [int]$lifetime.cacheWrite + [int]$lifetime.input)
    $cacheShare = if ([int]$lifetime.cacheRead -gt 0) {
        [Math]::Round((([double]$lifetime.cacheRead / $cacheDenom) * 100.0), 1)
    } else { 0.0 }

    $turnsWithTokens = $reportedTurns + $estimatedTurns + $legacyTurns
    $captureQualityPct = if ($turnsWithTokens -gt 0) {
        [Math]::Round((([double]$reportedTurns / $turnsWithTokens) * 100.0), 1)
    } else { 0.0 }
    $userTokens = 0
    $assistantTokens = 0
    foreach ($entry in @($Entries)) {
        $fields = Get-TokenFieldsFromEntry -Entry $entry
        if (-not [bool]$fields.hasData) { continue }
        if ([string]$entry.role -eq "user") { $userTokens += [int]$fields.totalTokens }
        elseif ([string]$entry.role -eq "assistant") { $assistantTokens += [int]$fields.totalTokens }
    }
    $avgInput = if ($turnsWithTokens -gt 0) { [Math]::Round($lifetime.input / [double]$turnsWithTokens, 1) } else { 0 }
    $avgOutput = if ($turnsWithTokens -gt 0) { [Math]::Round($lifetime.output / [double]$turnsWithTokens, 1) } else { 0 }
    $runtimeBreakdown = @($runtimeMap.GetEnumerator() | Sort-Object -Property Value -Descending | Select-Object -First 8 | ForEach-Object {
        [pscustomobject]@{ name = [string]$_.Key; tokens = [int]$_.Value; sharePct = if ($lifetime.combined -gt 0) { [Math]::Round((([double]$_.Value / $lifetime.combined) * 100.0), 1) } else { 0 } }
    })
    $modelBreakdown = @($modelMap.GetEnumerator() | Sort-Object -Property Value -Descending | Select-Object -First 8 | ForEach-Object {
        [pscustomobject]@{ name = [string]$_.Key; tokens = [int]$_.Value; sharePct = if ($lifetime.combined -gt 0) { [Math]::Round((([double]$_.Value / $lifetime.combined) * 100.0), 1) } else { 0 } }
    })
    $qualityLabel = if ($reportedTurns -gt 0) { "Provider-reported usage on {0} turn(s)" -f $reportedTurns } elseif ($estimatedTurns -gt 0) { "Estimated from captured text ({0} turn(s))" -f $estimatedTurns } else { "Waiting for token-bearing turns" }

    return [pscustomobject]@{
        lifetimeInput = [int]$lifetime.input
        lifetimeOutput = [int]$lifetime.output
        lifetimeCacheRead = [int]$lifetime.cacheRead
        lifetimeCacheWrite = [int]$lifetime.cacheWrite
        lifetimeCombined = [int]$lifetime.combined
        input24h = [int]$recent.input
        output24h = [int]$recent.output
        cacheRead24h = [int]$recent.cacheRead
        cacheWrite24h = [int]$recent.cacheWrite
        combined24h = [int]$recent.combined
        reportedTurns = $reportedTurns
        estimatedTurns = $estimatedTurns
        legacyTurns = $legacyTurns
        avgCombinedPerTurn = $avgCombined
        cacheSharePct = $cacheShare
        metaCombined = $metaCombined
        metaReportedTurns = $metaReported
        topRuntime = $topRuntime
        topModels = $topModels
        hasStructuredData = ($reportedTurns + $legacyTurns) -gt 0
        hasAnyData = ([int]$lifetime.combined -gt 0)
        turnsWithTokens = $turnsWithTokens
        captureQualityPct = $captureQualityPct
        userTokens = $userTokens
        assistantTokens = $assistantTokens
        avgInputPerTurn = $avgInput
        avgOutputPerTurn = $avgOutput
        runtimeBreakdown = $runtimeBreakdown
        modelBreakdown = $modelBreakdown
        qualityDetailLabel = $qualityLabel
    }
}

function Get-DirectoryBytes {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return 0 }
    $files = Get-ChildItem -Path $Path -File -Recurse -ErrorAction SilentlyContinue
    if (-not $files) { return 0 }
    return [int64](($files | Measure-Object -Property Length -Sum).Sum)
}

function Get-ResourceUsageStats {
    param([string]$Root)
    $agentMemoryBytes = Get-DirectoryBytes -Path (Join-Path $Root ".cursor\agent-memory")
    $hookBytes = Get-DirectoryBytes -Path (Join-Path $Root ".cursor\hooks")
    $totalBytes = $agentMemoryBytes + $hookBytes
    return [pscustomobject]@{
        agentMemoryBytes = $agentMemoryBytes
        hookBytes = $hookBytes
        totalBytes = $totalBytes
        agentMemoryMb = [Math]::Round(($agentMemoryBytes / 1MB), 2)
        totalMb = [Math]::Round(($totalBytes / 1MB), 2)
    }
}

function Format-BytesHuman {
    param([int64]$Bytes)
    if ($Bytes -lt 1024) { return "$Bytes B" }
    if ($Bytes -lt 1MB) { return ("{0:N1} KB" -f ($Bytes / 1KB)) }
    if ($Bytes -lt 1GB) { return ("{0:N2} MB" -f ($Bytes / 1MB)) }
    return ("{0:N2} GB" -f ($Bytes / 1GB))
}

function Get-RelativeProjectPath {
    param(
        [string]$Root,
        [string]$FullPath
    )
    $normalizedRoot = $Root.TrimEnd("\", "/")
    $normalizedFull = $FullPath
    if ($normalizedFull.StartsWith($normalizedRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $normalizedFull.Substring($normalizedRoot.Length).TrimStart("\", "/").Replace("\", "/")
    }
    return $FullPath.Replace("\", "/")
}

function Get-MemoryOrganizationItems {
    param([string]$Root)
    $zones = @(
        [pscustomobject]@{ zone = "Agent Memory"; path = ".cursor/agent-memory"; category = "continuity" },
        [pscustomobject]@{ zone = "Cursor Memory"; path = ".cursor/memory"; category = "context" },
        [pscustomobject]@{ zone = "Agent Skills"; path = ".cursor/skills"; category = "skills" },
        [pscustomobject]@{ zone = "Cursor Rules"; path = ".cursor/rules"; category = "rules" },
        [pscustomobject]@{ zone = "Cursor Tools"; path = ".cursor/tools"; category = "tools" },
        [pscustomobject]@{ zone = "Hooks"; path = ".cursor/hooks"; category = "hooks" },
        [pscustomobject]@{ zone = "Python Graph"; path = ".agent-continuity"; category = "graph" },
        [pscustomobject]@{ zone = "Hub Skills"; path = "skills"; category = "skills" }
    )

    $items = @()
    foreach ($zone in $zones) {
        $fullPath = Join-Path $Root ($zone.path -replace "/", "\")
        if (-not (Test-Path $fullPath)) {
            $items += [pscustomobject]@{
                zone = $zone.zone
                category = $zone.category
                relativePath = $zone.path
                name = "(zone root missing)"
                bytes = [int64]0
                sizeLabel = "-"
                modified = ""
                exists = $false
            }
            continue
        }

        $target = Get-Item -LiteralPath $fullPath
        if ($target.PSIsContainer) {
            $files = @(Get-ChildItem -Path $fullPath -File -Recurse -ErrorAction SilentlyContinue)
            if ((Get-CountSafe $files) -eq 0) {
                $items += [pscustomobject]@{
                    zone = $zone.zone
                    category = $zone.category
                    relativePath = $zone.path
                    name = "(empty zone)"
                    bytes = [int64]0
                    sizeLabel = "-"
                    modified = ""
                    exists = $true
                }
                continue
            }
            foreach ($file in $files) {
                $items += [pscustomobject]@{
                    zone = $zone.zone
                    category = $zone.category
                    relativePath = Get-RelativeProjectPath -Root $Root -FullPath $file.FullName
                    name = $file.Name
                    bytes = [int64]$file.Length
                    sizeLabel = Format-BytesHuman -Bytes ([int64]$file.Length)
                    modified = $file.LastWriteTime.ToString("yyyy-MM-dd HH:mm")
                    exists = $true
                }
            }
        } else {
            $items += [pscustomobject]@{
                zone = $zone.zone
                category = $zone.category
                relativePath = Get-RelativeProjectPath -Root $Root -FullPath $target.FullName
                name = $target.Name
                bytes = [int64]$target.Length
                sizeLabel = Format-BytesHuman -Bytes ([int64]$target.Length)
                modified = $target.LastWriteTime.ToString("yyyy-MM-dd HH:mm")
                exists = $true
            }
        }
    }
    return @($items | Sort-Object zone, relativePath)
}

function Get-TurnTokenFields {
    param([string]$Text)
    $fields = [ordered]@{
        inputTokens = 0
        outputTokens = 0
        cacheReadTokens = 0
        cacheWriteTokens = 0
        hasData = $false
    }
    if ([string]::IsNullOrWhiteSpace($Text)) { return [pscustomobject]$fields }

    $trimmed = $Text.Trim().Trim([char]0xFEFF)
    if ($trimmed.StartsWith("{") -and $trimmed.EndsWith("}")) {
        try {
            $obj = $trimmed | ConvertFrom-Json
            foreach ($pair in @(
                @("inputTokens", @("input_tokens", "inputTokens")),
                @("outputTokens", @("output_tokens", "outputTokens")),
                @("cacheReadTokens", @("cache_read_tokens", "cacheReadTokens")),
                @("cacheWriteTokens", @("cache_write_tokens", "cacheWriteTokens"))
            )) {
                $targetKey = [string]$pair[0]
                foreach ($sourceKey in @($pair[1])) {
                    $prop = $obj.PSObject.Properties[$sourceKey]
                    if ($null -ne $prop -and $null -ne $prop.Value) {
                        $parsed = 0
                        if ([int]::TryParse([string]$prop.Value, [ref]$parsed)) {
                            $fields[$targetKey] = $parsed
                            if ($parsed -gt 0) { $fields.hasData = $true }
                        }
                    }
                }
            }
            if ($fields.hasData) { return [pscustomobject]$fields }
        } catch {}
    }

    $regexMap = @{
        inputTokens = '"(?:input_tokens|inputTokens)"\s*:\s*(\d+)'
        outputTokens = '"(?:output_tokens|outputTokens)"\s*:\s*(\d+)'
        cacheReadTokens = '"(?:cache_read_tokens|cacheReadTokens)"\s*:\s*(\d+)'
        cacheWriteTokens = '"(?:cache_write_tokens|cacheWriteTokens)"\s*:\s*(\d+)'
    }
    foreach ($key in $regexMap.Keys) {
        if ($Text -match $regexMap[$key]) {
            $fields[$key] = [int]$Matches[1]
            if ([int]$Matches[1] -gt 0) { $fields.hasData = $true }
        }
    }
    return [pscustomobject]$fields
}

function Get-KvCacheEntries {
    param([object[]]$Entries)
    $items = @()
    foreach ($entry in @($Entries)) {
        if ([string]$entry.role -ne "assistant") { continue }
        $fields = Get-TokenFieldsFromEntry -Entry $entry
        if (-not [bool]$fields.hasData) { continue }
        if (($fields.cacheReadTokens + $fields.cacheWriteTokens + $fields.inputTokens + $fields.outputTokens) -le 0) { continue }
        $items += [pscustomobject]@{
            ts = [string]$entry.ts
            model = if ([string]::IsNullOrWhiteSpace([string]$entry.model)) { "unknown" } else { [string]$entry.model }
            runtime = if ([string]::IsNullOrWhiteSpace([string]$entry.runtime)) { "unknown" } else { [string]$entry.runtime }
            inputTokens = [int]$fields.inputTokens
            outputTokens = [int]$fields.outputTokens
            cacheReadTokens = [int]$fields.cacheReadTokens
            cacheWriteTokens = [int]$fields.cacheWriteTokens
            tokenSource = [string]$fields.tokenSource
            parsedTs = $entry.parsedTs
        }
    }
    return @($items | Sort-Object -Property @{ Expression = { if ($null -ne $_.parsedTs) { $_.parsedTs.ToUnixTimeMilliseconds() } else { 0 } } } -Descending)
}

function Get-KvCacheStats {
    param([object[]]$Entries)
    $cacheEntries = Get-KvCacheEntries -Entries $Entries
    $cutoff = [DateTimeOffset]::UtcNow.AddHours(-24)
    $totals = [ordered]@{
        entries = 0
        inputTokens = 0
        outputTokens = 0
        cacheReadTokens = 0
        cacheWriteTokens = 0
        entries24h = 0
        cacheRead24h = 0
        cacheWrite24h = 0
    }
    foreach ($item in @($cacheEntries)) {
        $totals.entries++
        $totals.inputTokens += [int]$item.inputTokens
        $totals.outputTokens += [int]$item.outputTokens
        $totals.cacheReadTokens += [int]$item.cacheReadTokens
        $totals.cacheWriteTokens += [int]$item.cacheWriteTokens
        if (($null -ne $item.parsedTs) -and ($item.parsedTs.ToUniversalTime() -ge $cutoff)) {
            $totals.entries24h++
            $totals.cacheRead24h += [int]$item.cacheReadTokens
            $totals.cacheWrite24h += [int]$item.cacheWriteTokens
        }
    }
    $cacheDenom = [Math]::Max(1, [int]$totals.cacheReadTokens + [int]$totals.cacheWriteTokens + [int]$totals.inputTokens)
    $hitRatio = if ([int]$totals.cacheReadTokens -gt 0) {
        [Math]::Round((([double]$totals.cacheReadTokens / $cacheDenom) * 100.0), 1)
    } else { 0.0 }
    $totals.hitRatio = $hitRatio
    $totals.hasData = ([int]$totals.entries -gt 0)
    return [pscustomobject]$totals
}

function Get-SkillFrontmatter {
    param([string]$Path)
    $content = Read-FileSafe -Path $Path
    $folderName = Split-Path (Split-Path $Path -Parent) -Leaf
    $name = $folderName
    $description = ""
    if ($content -match '(?ms)^---\s*\r?\n(.*?)---') {
        $yaml = $Matches[1]
        if ($yaml -match '(?m)^name:\s*(.+)$') { $name = ([string]$Matches[1]).Trim().Trim('"').Trim("'") }
        if ($yaml -match '(?m)^description:\s*(.+)$') { $description = ([string]$Matches[1]).Trim().Trim('"').Trim("'") }
    }
    if ([string]::IsNullOrWhiteSpace($description) -and $content -match '(?m)^#\s+(.+)$') {
        $description = ([string]$Matches[1]).Trim()
    }
    return [pscustomobject]@{
        name = $name
        description = if ([string]::IsNullOrWhiteSpace($description)) { "(no description)" } else { $description }
    }
}

function Get-AgentSkillEntries {
    param([string]$Root)
    $items = @()
    $scanRoots = @(
        [pscustomobject]@{ label = "Project"; relative = ".cursor/skills" },
        [pscustomobject]@{ label = "Hub"; relative = "skills" }
    )
    foreach ($scan in $scanRoots) {
        $basePath = Join-Path $Root ($scan.relative -replace "/", "\")
        if (-not (Test-Path $basePath)) { continue }
        $skillFiles = @(Get-ChildItem -Path $basePath -Filter "SKILL.md" -Recurse -File -ErrorAction SilentlyContinue)
        foreach ($file in $skillFiles) {
            $meta = Get-SkillFrontmatter -Path $file.FullName
            $items += [pscustomobject]@{
                source = $scan.label
                name = $meta.name
                description = $meta.description
                relativePath = Get-RelativeProjectPath -Root $Root -FullPath $file.FullName
                modified = $file.LastWriteTime.ToString("yyyy-MM-dd HH:mm")
            }
        }
    }
    return @($items | Sort-Object source, name)
}

function Get-DocumentationEntries {
    param(
        [string]$Root,
        [string]$DashboardDir
    )
    $items = @()
    $knownDocs = @(
        [pscustomobject]@{ title = "Hub README"; path = "README.md"; audience = "Everyone"; topic = "Overview" },
        [pscustomobject]@{ title = "AGENTS Guide"; path = "AGENTS.md"; audience = "AI agents"; topic = "Edit rules" },
        [pscustomobject]@{ title = "Documentation Index"; path = "docs/INDEX.md"; audience = "Everyone"; topic = "Doc map" },
        [pscustomobject]@{ title = "Capabilities"; path = "docs/CAPABILITIES.md"; audience = "Developers"; topic = "Components" },
        [pscustomobject]@{ title = "Hooks and Capture"; path = "docs/HOOKS-AND-CAPTURE.md"; audience = "Developers"; topic = "Capture behavior" },
        [pscustomobject]@{ title = "Deploy to Project"; path = "docs/DEPLOY-TO-PROJECT.md"; audience = "Developers"; topic = "Deployment" },
        [pscustomobject]@{ title = "Error Risk Guide"; path = "docs/ERROR-RISK-GUIDE.md"; audience = "Operators"; topic = "Metrics" },
        [pscustomobject]@{ title = "Continuity Console Docs (MD)"; path = "Agent-Continuity-Dashboard/CONTINUITY-CONSOLE-DOCUMENTATION.md"; audience = "Presentations"; topic = "Official write-up" },
        [pscustomobject]@{ title = "Continuity Console Docs (HTML)"; path = "Agent-Continuity-Dashboard/CONTINUITY-CONSOLE-DOCUMENTATION.html"; audience = "Presentations"; topic = "Rich HTML view" },
        [pscustomobject]@{ title = "Standalone README"; path = "Agent-Continuity-Standalone/README.md"; audience = "Developers"; topic = "Engine + CLI" },
        [pscustomobject]@{ title = "MVP Schema"; path = "Agent-Continuity-Standalone/docs/MVP-SCHEMA.md"; audience = "Engineers"; topic = "Python graph schema" },
        [pscustomobject]@{ title = "Scoring"; path = "Agent-Continuity-Standalone/docs/SCORING.md"; audience = "Engineers"; topic = "Retrieval scoring" },
        [pscustomobject]@{ title = "Validation"; path = "Agent-Continuity-Standalone/docs/VALIDATION.md"; audience = "Engineers"; topic = "Validation rules" },
        [pscustomobject]@{ title = "Release Notes"; path = "releases/RELEASE-NOTES.md"; audience = "Distribution"; topic = "ZIP archive" },
        [pscustomobject]@{ title = "Continuity Console Skill"; path = "skills/continuity-console/SKILL.md"; audience = "AI agents"; topic = "Agent skill" }
    )

    foreach ($doc in $knownDocs) {
        $fullPath = Join-Path $Root ($doc.path -replace "/", "\")
        $exists = Test-Path $fullPath
        $items += [pscustomobject]@{
            title = $doc.title
            audience = $doc.audience
            topic = $doc.topic
            relativePath = $doc.path
            exists = $exists
            modified = if ($exists) { (Get-Item -LiteralPath $fullPath).LastWriteTime.ToString("yyyy-MM-dd HH:mm") } else { "" }
        }
    }

    $docsDir = Join-Path $Root "docs"
    if (Test-Path $docsDir) {
        $existingPaths = @($items | ForEach-Object { $_.relativePath })
        foreach ($file in @(Get-ChildItem -Path $docsDir -Filter "*.md" -File -ErrorAction SilentlyContinue)) {
            $rel = Get-RelativeProjectPath -Root $Root -FullPath $file.FullName
            if ($existingPaths -contains $rel) { continue }
            $items += [pscustomobject]@{
                title = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
                audience = "Developers"
                topic = "Docs"
                relativePath = $rel
                exists = $true
                modified = $file.LastWriteTime.ToString("yyyy-MM-dd HH:mm")
            }
        }
    }
    return @($items | Sort-Object title)
}

function Get-LiveRuntimeState {
    param([pscustomobject]$Status)
    $lastRefresh = Parse-DateTimeOffsetSafe ([string]$Status.lastRefreshIso)
    if ($null -eq $lastRefresh) {
        return [pscustomobject]@{
            state = "idle"
            label = "Idle"
            ageMinutes = -1
            hint = "No refresh has been recorded yet."
        }
    }
    $age = [Math]::Floor(([DateTimeOffset]::UtcNow - $lastRefresh.ToUniversalTime()).TotalMinutes)
    $threshold = if ([int]$Status.staleMinutesThreshold -gt 0) { [int]$Status.staleMinutesThreshold } else { 30 }
    $isRunning = ($age -le $threshold)
    return [pscustomobject]@{
        state = if ($isRunning) { "running" } else { "idle" }
        label = if ($isRunning) { "Running" } else { "Idle" }
        ageMinutes = $age
        hint = if ($isRunning) { "Hooks are refreshing within threshold." } else { "No fresh refresh detected within threshold." }
    }
}

function Get-ModelInsights {
    param(
        [object[]]$Entries,
        [pscustomobject]$Status
    )
    $lastModel = if ($Status.PSObject.Properties["lastModel"]) { [string]$Status.lastModel } else { "" }
    $switches = if ($Status.PSObject.Properties["modelSwitchCount"]) { [int]$Status.modelSwitchCount } else { 0 }
    if ([string]::IsNullOrWhiteSpace($lastModel)) {
        foreach ($entry in @($Entries | Select-Object -Last 40)) {
            $m = [string]$entry.model
            if (-not [string]::IsNullOrWhiteSpace($m)) { $lastModel = $m }
        }
    }
    if ($switches -eq 0) {
        $prev = ""
        $calc = 0
        foreach ($entry in @($Entries | Select-Object -Last 120)) {
            $m = [string]$entry.model
            if ([string]::IsNullOrWhiteSpace($m)) { continue }
            if (-not [string]::IsNullOrWhiteSpace($prev) -and $m -ne $prev) { $calc++ }
            $prev = $m
        }
        $switches = $calc
    }
    return [pscustomobject]@{
        lastModel = if ([string]::IsNullOrWhiteSpace($lastModel)) { "unknown" } else { $lastModel }
        switches = $switches
    }
}

function Get-ContextEfficiency {
    param(
        [pscustomobject]$Status,
        [pscustomobject]$DataIntegrity,
        [pscustomobject]$Activity24h,
        [pscustomobject]$RuntimeState,
        [pscustomobject]$ModelInsights
    )
    $score = 0
    if ([bool]$Status.continuityEnabled) { $score += 20 }

    $absDelta = [Math]::Abs([int]$DataIntegrity.delta)
    $score += [Math]::Max(0, (35 - ($absDelta * 8)))

    if ($RuntimeState.state -eq "running") { $score += 20 } else { $score += 5 }
    if ([int]$Activity24h.total -gt 0) { $score += 15 } elseif ([int]$Status.turnCount -gt 0) { $score += 8 }
    if ([string]$ModelInsights.lastModel -ne "unknown") { $score += 10 } else { $score += 3 }

    if ($score -gt 100) { $score = 100 }
    if ($score -lt 0) { $score = 0 }

    $label = if ($score -ge 85) { "High" } elseif ($score -ge 65) { "Good" } elseif ($score -ge 45) { "Moderate" } else { "Low" }
    return [pscustomobject]@{
        score = [int][Math]::Round($score)
        label = $label
    }
}

function Get-ActivityStatusFromCount {
    param([int]$Count)
    if ($Count -le 0) { return "idle" }
    if ($Count -le 2) { return "low" }
    if ($Count -le 5) { return "medium" }
    return "high"
}

function Get-TimeBucketTurnSeries {
    param(
        [object[]]$Entries,
        [int]$Hours = 12,
        [ValidateSet(5, 10, 15, 20, 30, 60)]
        [int]$BucketMinutes = 15
    )

    $bucketSeconds = [Math]::Max(60, $BucketMinutes * 60)
    $now = [DateTimeOffset]::UtcNow
    $alignedNow = [DateTimeOffset]::FromUnixTimeSeconds(
        [int64]([Math]::Floor($now.ToUnixTimeSeconds() / $bucketSeconds) * $bucketSeconds)
    )
    $slotCount = [int][Math]::Max(1, [Math]::Floor(($Hours * 60) / $BucketMinutes))
    $series = @()
    for ($i = $slotCount - 1; $i -ge 0; $i--) {
        $slotStart = $alignedNow.AddMinutes(-1 * $BucketMinutes * $i)
        $slotEnd = $slotStart.AddMinutes($BucketMinutes)
        $count = 0
        foreach ($entry in @($Entries)) {
            if ($null -eq $entry.parsedTs) { continue }
            $ts = $entry.parsedTs.ToUniversalTime()
            if ($ts -ge $slotStart -and $ts -lt $slotEnd) { $count++ }
        }
        $series += [pscustomobject]@{
            label = $slotStart.ToString("HH:mm")
            count = $count
            bucketMinutes = $BucketMinutes
            status = Get-ActivityStatusFromCount -Count $count
        }
    }
    return @($series)
}

function Build-HourlyBarsHtml {
    param(
        [pscustomobject[]]$Series,
        [string]$UnitLabel = "turn(s)"
    )
    if ((Get-CountSafe $Series) -eq 0) {
        return "<div class='muted'>No turn activity yet.</div>"
    }
    $seriesList = @($Series)
    $max = [Math]::Max(1, (@($seriesList | Measure-Object -Property count -Maximum).Maximum))
    $width = 520
    $height = 126
    $padLeft = 8
    $padRight = 8
    $padTop = 8
    $padBottom = 20
    $plotWidth = [Math]::Max(1, ($width - $padLeft - $padRight))
    $plotHeight = [Math]::Max(1, ($height - $padTop - $padBottom))
    $baseY = $padTop + $plotHeight
    $slotCount = [Math]::Max(1, $seriesList.Count)

    $coords = @()
    for ($i = 0; $i -lt $seriesList.Count; $i++) {
        $item = $seriesList[$i]
        $x = if ($slotCount -le 1) { $padLeft } else { [int]([Math]::Round($padLeft + ($i * ($plotWidth / ($slotCount - 1))))) }
        $y = [int]([Math]::Round($baseY - (($item.count / [double]$max) * $plotHeight)))
        $coords += [pscustomobject]@{
            x = $x
            y = $y
            label = [string]$item.label
            count = [int]$item.count
            status = if ($item.PSObject.Properties["status"]) { [string]$item.status } else { (Get-ActivityStatusFromCount -Count ([int]$item.count)) }
        }
    }

    $polyPoints = (@($coords) | ForEach-Object { "{0},{1}" -f $_.x, $_.y }) -join " "
    $linePath = "M $($coords[0].x) $($coords[0].y) " + ((@($coords | Select-Object -Skip 1) | ForEach-Object { "L $($_.x) $($_.y)" }) -join " ")
    $areaPath = "$linePath L $($coords[-1].x) $baseY L $($coords[0].x) $baseY Z"

    $gridLines = @()
    for ($g = 0; $g -le 4; $g++) {
        $y = [int]([Math]::Round($padTop + ($g * ($plotHeight / 4.0))))
        $gridLines += "<line x1='$padLeft' y1='$y' x2='$($width - $padRight)' y2='$y' class='grid-line' />"
    }
    $gridLinesHtml = $gridLines -join "`n"

    $dotsOverlayHtml = (@($coords) | ForEach-Object {
        $title = Encode-Html ("{0} -> {1} {2} [{3}]" -f $_.label, $_.count, $UnitLabel, $_.status)
        $leftPct = [Math]::Round(($_.x * 100.0) / [double]$width, 3)
        $topPct = [Math]::Round(($_.y * 100.0) / [double]$height, 3)
        "<span class='graph-dot $($_.status)' tabindex='0' aria-label='$title' style='left:$leftPct%; top:$topPct%;' title='$title'></span>"
    }) -join "`n"

    $startLabel = Encode-Html $coords[0].label
    $endLabel = Encode-Html $coords[-1].label
    $maxLabel = Encode-Html ([string]$max)
    $bucketMinutes = 60
    if ($seriesList[0].PSObject.Properties["bucketMinutes"]) {
        $bucketMinutes = [int]$seriesList[0].bucketMinutes
    }
    $peakHourlyEquivalent = [int][Math]::Round(($max * 60.0) / [Math]::Max(1, $bucketMinutes))
    $peakLabel = if ($bucketMinutes -eq 60) {
        "Peak: $maxLabel $UnitLabel/hr"
    } else {
        "Peak: $maxLabel $UnitLabel/$bucketMinutes" + "m (~$peakHourlyEquivalent/hr)"
    }

    $idlePoints = @($coords | Where-Object { $_.status -eq "idle" }).Count
    $lowPoints = @($coords | Where-Object { $_.status -eq "low" }).Count
    $mediumPoints = @($coords | Where-Object { $_.status -eq "medium" }).Count
    $highPoints = @($coords | Where-Object { $_.status -eq "high" }).Count
    $statusSummary = Encode-Html ("Status points: idle {0}, low {1}, medium {2}, high {3}" -f $idlePoints, $lowPoints, $mediumPoints, $highPoints)

    return @"
<div class='mini-graph-wrap'>
  <div class='mini-graph'>
    <div class='mini-graph-canvas'>
      <svg viewBox='0 0 $width $height' preserveAspectRatio='none'>
        <g class='grid'>$gridLinesHtml</g>
        <path d='$areaPath' class='line-area'></path>
        <path d='$linePath' class='line-path'></path>
        <polyline points='$polyPoints' class='line-polyline'></polyline>
      </svg>
      <div class='mini-graph-dot-layer'>
        $dotsOverlayHtml
      </div>
    </div>
  </div>
  <div class='mini-graph-meta'><span>$startLabel</span><span>$peakLabel</span><span>$endLabel</span></div>
  <div class='mini-graph-legend'>
    <span><i class='legend-dot idle'></i>idle</span>
    <span><i class='legend-dot low'></i>low</span>
    <span><i class='legend-dot medium'></i>medium</span>
    <span><i class='legend-dot high'></i>high</span>
    <span class='muted'>$statusSummary</span>
  </div>
</div>
"@
}

function Get-DataIntegrityStatus {
    param(
        [int]$MetaTurnCount,
        [int]$LogEntryCount
    )
    $delta = $MetaTurnCount - $LogEntryCount
    $absDelta = [Math]::Abs($delta)
    $state = if ($absDelta -eq 0) { "ok" } elseif ($absDelta -le 2) { "warn" } else { "critical" }
    $label = if ($absDelta -eq 0) { "Aligned" } elseif ($delta -gt 0) { "Meta +$absDelta" } else { "Log +$absDelta" }
    $hint = if ($absDelta -eq 0) {
        "Meta turn count matches valid turn-log entries."
    } elseif ($delta -gt 0) {
        "Meta is ahead of the log. Reconciliation should self-heal this."
    } else {
        "Log is ahead of meta. Check recent meta write failures."
    }
    return [pscustomobject]@{
        metaTurnCount = $MetaTurnCount
        logEntryCount = $LogEntryCount
        delta = $delta
        absDelta = $absDelta
        state = $state
        label = $label
        hint = $hint
    }
}

function Get-TurnMessageText {
    param(
        [string]$Text,
        [string]$Role = ""
    )
    if ([string]::IsNullOrWhiteSpace($Text)) { return "(empty)" }
    $obj = Get-JsonObjectFromEmbeddedText -Text $Text
    if ($null -ne $obj) {
        $fieldOrder = if ($Role -eq "user") {
            @("prompt", "text", "message", "content")
        } else {
            @("text", "prompt", "message", "content")
        }
        foreach ($name in $fieldOrder) {
            $prop = $obj.PSObject.Properties[$name]
            if ($null -eq $prop) { continue }
            $val = [string]$prop.Value
            if ([string]::IsNullOrWhiteSpace($val)) { continue }
            if ($val.TrimStart().StartsWith("{") -or $val.TrimStart().StartsWith("[")) { continue }
            return $val
        }
    }
    return $Text.Trim()
}

function Format-TurnMessagePreview {
    param(
        [string]$Message,
        [int]$MaxLen = 240
    )
    if ([string]::IsNullOrWhiteSpace($Message)) { return "(empty)" }
    $lines = ($Message -split "(\r\n|\n|\r)") | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    $picked = ""
    foreach ($line in $lines) {
        if ($line -match "^(#+\s|```|\|.+\|)") { continue }
        if ($line -match '"conversation_id"|"hook_event_name"') { continue }
        $picked = $line -replace "^\s*[-*]\s+", ""
        break
    }
    if ([string]::IsNullOrWhiteSpace($picked)) {
        $picked = ($Message -replace "\r\n|\n|\r", " " -replace "\s+", " ").Trim()
    }
    if ($picked.Length -gt $MaxLen) { return $picked.Substring(0, $MaxLen) + "..." }
    return $picked
}

function Format-TurnTimestampDisplay {
    param(
        [string]$RawTs,
        $ParsedTs = $null
    )
    if ([string]::IsNullOrWhiteSpace($RawTs) -or $RawTs -eq "bootstrap") {
        return [pscustomobject]@{
            display = "Setup"
            sub = ""
            title = "Continuity initialized (bootstrap)"
        }
    }
    $dto = $ParsedTs
    if ($null -eq $dto) { $dto = Parse-DateTimeOffsetSafe $RawTs }
    if ($null -eq $dto) {
        return [pscustomobject]@{
            display = $RawTs
            sub = ""
            title = $RawTs
        }
    }

    $local = $dto.ToLocalTime()
    $now = [DateTimeOffset]::Now.ToLocalTime()
    $diff = $now - $local
    $relative = ""
    if ($diff.TotalSeconds -ge 0) {
        if ($diff.TotalMinutes -lt 1) {
            $relative = "just now"
        } elseif ($diff.TotalHours -lt 1) {
            $relative = "{0}m ago" -f [int][Math]::Floor($diff.TotalMinutes)
        } elseif ($diff.TotalDays -lt 1) {
            $relative = "{0}h ago" -f [int][Math]::Floor($diff.TotalHours)
        } elseif ($diff.TotalDays -lt 7) {
            $relative = "{0}d ago" -f [int][Math]::Floor($diff.TotalDays)
        }
    }

    $datePart = if ($local.Date -eq $now.Date) {
        "Today"
    } elseif ($local.Date -eq $now.Date.AddDays(-1)) {
        "Yesterday"
    } else {
        $local.ToString("MMM d")
    }
    $timePart = $local.ToString("h:mm tt")
    $clockLabel = "{0}, {1}" -f $datePart, $timePart

    if (-not [string]::IsNullOrWhiteSpace($relative)) {
        return [pscustomobject]@{
            display = $relative
            sub = $clockLabel
            title = "{0} (UTC {1})" -f $local.ToString("yyyy-MM-dd HH:mm:ss"), $dto.ToUniversalTime().ToString("yyyy-MM-dd HH:mm:ss 'UTC'")
        }
    }

    return [pscustomobject]@{
        display = $clockLabel
        sub = ""
        title = "{0} (UTC {1})" -f $local.ToString("yyyy-MM-dd HH:mm:ss"), $dto.ToUniversalTime().ToString("yyyy-MM-dd HH:mm:ss 'UTC'")
    }
}

function Get-JsonObjectFromEmbeddedText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $trimmed = $Text.Trim().TrimStart([char]0xFEFF)
    $candidates = @($trimmed)
    $brace = $trimmed.IndexOf('{')
    if ($brace -gt 0) {
        $candidates += $trimmed.Substring($brace)
    }
    foreach ($candidate in $candidates) {
        if (-not $candidate.StartsWith("{")) { continue }
        try {
            return ($candidate | ConvertFrom-Json)
        } catch {}
    }
    return $null
}

function Unwrap-DecisionPayloadText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return "" }
    $obj = Get-JsonObjectFromEmbeddedText -Text $Text
    if ($null -eq $obj) { return $Text }
    $inner = $obj.PSObject.Properties["text"]
    if ($null -ne $inner -and -not [string]::IsNullOrWhiteSpace([string]$inner.Value)) {
        return [string]$inner.Value
    }
    return $Text
}

function Get-DecisionSummaryText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return "(empty)" }
    $body = Unwrap-DecisionPayloadText -Text $Text
    $lines = ($body -split "(\r\n|\n|\r)") | ForEach-Object { $_.Trim() } | Where-Object { $_ }

    foreach ($line in $lines) {
        if ($line -match "^(Decision|Resolution|Final|Locked)\s*[:|\-]?\s*(.+)$") {
            $summary = [string]$Matches[2].Trim()
            if ($summary.Length -gt 0) { return $summary }
        }
        if ($line -match "^(Decision|Resolution|Final|Locked)\b") {
            return $line
        }
    }

    foreach ($line in $lines) {
        if ($line -match "^(#+\s|```|\|.+\|)") { continue }
        if ($line.Length -lt 4) { continue }
        if ($line -match '"conversation_id"|"hook_event_name"|"generation_id"') { continue }
        if ($line -match "^\s*[\{\[]") { continue }
        $clean = $line -replace "^\s*[-*]\s+", ""
        if ($clean.Length -gt 320) { return $clean.Substring(0, 320) + "..." }
        return $clean
    }

    $oneLine = ($body -replace "\s+", " ").Trim()
    if ($oneLine.Length -eq 0) { return "(empty)" }
    if ($oneLine.Length -gt 320) { return $oneLine.Substring(0, 320) + "..." }
    return $oneLine
}

function Get-DecisionCategoryLabel {
    param(
        [string]$RawText,
        [string]$BodyText
    )
    if ($RawText -match "^\[(Decision|Resolution|Final|Locked)\]\s") {
        return [string]$Matches[1]
    }
    if ($BodyText -match "^(Decision|Resolution|Final|Locked)\s*[:|\-]?\s") {
        return [string]$Matches[1]
    }
    if ($null -ne (Get-JsonObjectFromEmbeddedText -Text $RawText)) { return "Extracted" }
    return "Captured"
}

function Get-DecisionCategoryClass {
    param([string]$Category)
    switch -Regex ($Category) {
        "^Decision$" { return "decision" }
        "^Resolution$" { return "resolution" }
        "^Final$" { return "final" }
        "^Locked$" { return "locked" }
        "^Extracted$" { return "extracted" }
        default { return "captured" }
    }
}

function Expand-DecisionEntry {
    param([pscustomobject]$Entry)
    $raw = [string]$Entry.text
    $bodyText = Unwrap-DecisionPayloadText -Text $raw
    $model = "-"
    $source = "-"
    $category = Get-DecisionCategoryLabel -RawText $raw -BodyText $bodyText

    $obj = Get-JsonObjectFromEmbeddedText -Text $raw
    if ($null -ne $obj) {
        $modelProp = $obj.PSObject.Properties["model"]
        if ($null -ne $modelProp -and -not [string]::IsNullOrWhiteSpace([string]$modelProp.Value)) {
            $model = [string]$modelProp.Value
        }
        $hookProp = $obj.PSObject.Properties["hook_event_name"]
        if ($null -ne $hookProp -and -not [string]::IsNullOrWhiteSpace([string]$hookProp.Value)) {
            $source = [string]$hookProp.Value
        }
    }

    if ($raw -match "^\[(Decision|Resolution|Final|Locked)\]\s+(?<body>.+)$") {
        $bodyText = [string]$Matches["body"]
        $category = [string]$Matches[1]
    }

    $summary = Get-DecisionSummaryText -Text $bodyText
    $fullOneLine = ($bodyText -replace "\s+", " ").Trim()

    return [pscustomobject]@{
        stamp = [string]$Entry.stamp
        parsedTs = $Entry.parsedTs
        category = $category
        categoryClass = (Get-DecisionCategoryClass -Category $category)
        model = $model
        source = $source
        summary = $summary
        fullText = $fullOneLine
        rawLine = [string]$Entry.rawLine
    }
}

function Get-DecisionEntries {
    param([string]$DecisionIndexPath)
    if (-not (Test-Path $DecisionIndexPath)) { return @() }
    $lines = Get-Content -Path $DecisionIndexPath -Encoding UTF8
    $items = @()
    foreach ($line in $lines) {
        $trimmed = $line.Trim()
        if ($trimmed -match "^- \[(?<stamp>\d{4}-\d{2}-\d{2} \d{2}:\d{2})\] (?<txt>.+)$") {
            $ts = Parse-DecisionTimestampSafe $Matches["stamp"]
            $base = [pscustomobject]@{
                text = [string]$Matches["txt"]
                stamp = [string]$Matches["stamp"]
                parsedTs = $ts
                rawLine = $trimmed
            }
            $items += Expand-DecisionEntry -Entry $base
        } elseif ($trimmed -match "^- " -and $trimmed -ne "- (none yet)") {
            $base = [pscustomobject]@{
                text = $trimmed.Substring(2)
                stamp = ""
                parsedTs = $null
                rawLine = $trimmed
            }
            $items += Expand-DecisionEntry -Entry $base
        }
    }
    return @($items)
}

function Get-DecisionActivity24h {
    param([object[]]$Entries)
    $cutoff = [DateTimeOffset]::UtcNow.AddHours(-24)
    $count = 0
    foreach ($item in @($Entries)) {
        if ($null -eq $item.parsedTs) { continue }
        if ($item.parsedTs.ToUniversalTime() -ge $cutoff) {
            $count++
        }
    }
    return $count
}

function Get-HookErrorEntries {
    param([string]$ErrorPath)
    if (-not (Test-Path $ErrorPath)) { return @() }
    $lines = Get-Content -Path $ErrorPath -Encoding UTF8
    $items = @()
    foreach ($line in $lines) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $trimmed = $line.Trim()
        $ts = $null
        $hook = ""
        $message = $trimmed
        $level = "error"
        $category = "runtime_error"
        if ($trimmed -match "^\[(?<ts>[^\]]+)\]\s+\[(?<hook>[^\]]+)\]\s+\[(?<level>[^\]]+)\]\s+\[(?<category>[^\]]+)\]\s+(?<msg>.*)$") {
            $hook = [string]$Matches["hook"]
            $level = ([string]$Matches["level"]).ToLowerInvariant()
            $category = ([string]$Matches["category"]).ToLowerInvariant()
            $message = [string]$Matches["msg"]
            $ts = Parse-DateTimeOffsetSafe ([string]$Matches["ts"])
        } elseif ($trimmed -match "^\[(?<ts>[^\]]+)\]\s+\[(?<hook>[^\]]+)\]\s+(?<msg>.*)$") {
            $hook = [string]$Matches["hook"]
            $message = [string]$Matches["msg"]
            $ts = Parse-DateTimeOffsetSafe ([string]$Matches["ts"])
        }
        $items += [pscustomobject]@{
            ts = $ts
            hook = $hook
            level = $level
            category = $category
            message = $message
            rawLine = $trimmed
        }
    }
    return @($items)
}

function Get-HookErrorActivity24h {
    param([object[]]$Entries)
    $cutoff = [DateTimeOffset]::UtcNow.AddHours(-24)
    $count = 0
    foreach ($item in @($Entries)) {
        if ($null -eq $item.ts) { continue }
        if ($item.ts.ToUniversalTime() -lt $cutoff) { continue }
        $level = ([string]$item.level).ToLowerInvariant()
        if ($level -in @("warn", "warning", "error")) {
            $count++
        }
    }
    return $count
}

function Get-ArtifactChecks {
    param([string]$Root)
    return @(
        [pscustomobject]@{ name = "Hooks Config"; path = ".cursor/hooks.json"; exists = (Test-Path (Join-Path $Root ".cursor\hooks.json")); required = $true },
        [pscustomobject]@{ name = "Before Hook"; path = ".cursor/hooks/before-submit-handoff.ps1"; exists = (Test-Path (Join-Path $Root ".cursor\hooks\before-submit-handoff.ps1")); required = $true },
        [pscustomobject]@{ name = "After Hook"; path = ".cursor/hooks/after-response-capture.ps1"; exists = (Test-Path (Join-Path $Root ".cursor\hooks\after-response-capture.ps1")); required = $true },
        [pscustomobject]@{ name = "Common Hook Lib"; path = ".cursor/hooks/common.ps1"; exists = (Test-Path (Join-Path $Root ".cursor\hooks\common.ps1")); required = $true },
        [pscustomobject]@{ name = "Meta"; path = ".cursor/agent-memory/meta.json"; exists = (Test-Path (Join-Path $Root ".cursor\agent-memory\meta.json")); required = $true },
        [pscustomobject]@{ name = "Turn Log"; path = ".cursor/agent-memory/turn-log.ndjson"; exists = (Test-Path (Join-Path $Root ".cursor\agent-memory\turn-log.ndjson")); required = $true },
        [pscustomobject]@{ name = "Decision Index"; path = ".cursor/agent-memory/decision-index.md"; exists = (Test-Path (Join-Path $Root ".cursor\agent-memory\decision-index.md")); required = $true },
        [pscustomobject]@{ name = "Current Handoff"; path = ".cursor/agent-memory/current-handoff.md"; exists = (Test-Path (Join-Path $Root ".cursor\agent-memory\current-handoff.md")); required = $true },
        [pscustomobject]@{ name = "Status Tool"; path = ".cursor/tools/continuity-status.ps1"; exists = (Test-Path (Join-Path $Root ".cursor\tools\continuity-status.ps1")); required = $true },
        [pscustomobject]@{ name = "Hook Error Log"; path = ".cursor/agent-memory/hook-errors.log"; exists = (Test-Path (Join-Path $Root ".cursor\agent-memory\hook-errors.log")); required = $false }
    )
}

function Get-HealthAssessment {
    param(
        [bool]$ContinuityEnabled,
        [int]$MissingRequiredCount,
        [int]$RecentHookErrorCount
    )

    $state = "Healthy"
    $className = "ok"
    $reasons = @()

    if (-not $ContinuityEnabled) {
        $state = "Critical"
        $className = "critical"
        $reasons += "Continuity is not enabled."
    }

    if ($MissingRequiredCount -ge 2) {
        $state = "Critical"
        $className = "critical"
        $reasons += "$MissingRequiredCount required artifacts are missing."
    } elseif ($MissingRequiredCount -eq 1 -and $state -ne "Critical") {
        $state = "Attention Needed"
        $className = "warn"
        $reasons += "1 required artifact is missing."
    }

    if ($RecentHookErrorCount -gt 0 -and $state -ne "Critical") {
        $state = "Attention Needed"
        $className = "warn"
        $reasons += "$RecentHookErrorCount hook errors in last 24h."
    }

    if ((Get-CountSafe $reasons) -eq 0) {
        $reasons += "All core checks passed."
    }

    return [pscustomobject]@{
        state = $state
        className = $className
        reasons = @($reasons)
    }
}

function Format-TokenCount {
    param([long]$Value)
    if ($Value -ge 1000000) { return ("{0:N2}M" -f ($Value / 1000000.0)) }
    if ($Value -ge 10000) { return ("{0:N1}K" -f ($Value / 1000.0)) }
    return ("{0:N0}" -f $Value)
}

function Get-TokenSourceClass {
    param([string]$Source)
    switch ([string]$Source) {
        "reported" { return "reported" }
        "legacy" { return "legacy" }
        "estimated" { return "estimated" }
        default { return "none" }
    }
}

function Get-TokenLedgerEntries {
    param([object[]]$Entries)
    $rows = @()
    foreach ($entry in @($Entries)) {
        $fields = Get-TokenFieldsFromEntry -Entry $entry
        if (-not [bool]$fields.hasData) { continue }
        $rows += [pscustomobject]@{
            ts = [string]$entry.ts
            parsedTs = $entry.parsedTs
            role = [string]$entry.role
            source = [string]$entry.source
            model = if ([string]::IsNullOrWhiteSpace([string]$entry.model)) { "unknown" } else { [string]$entry.model }
            runtime = if ([string]::IsNullOrWhiteSpace([string]$entry.runtime)) { "unknown" } else { [string]$entry.runtime }
            inputTokens = [int]$fields.inputTokens
            outputTokens = [int]$fields.outputTokens
            cacheReadTokens = [int]$fields.cacheReadTokens
            cacheWriteTokens = [int]$fields.cacheWriteTokens
            totalTokens = [int]$fields.totalTokens
            tokenSource = [string]$fields.tokenSource
            textPreview = (Format-TurnMessagePreview -Message (Get-TurnMessageText -Text ([string]$entry.text) -Role ([string]$entry.role)))
        }
    }
    return @($rows | Sort-Object -Property @{ Expression = { if ($null -ne $_.parsedTs) { $_.parsedTs.ToUnixTimeMilliseconds() } else { 0 } } } -Descending)
}

function Get-TimeBucketTokenSeries {
    param(
        [object[]]$Entries,
        [int]$Hours = 12,
        [ValidateSet(5, 10, 15, 20, 30, 60)]
        [int]$BucketMinutes = 15
    )
    $bucketSeconds = [Math]::Max(60, $BucketMinutes * 60)
    $now = [DateTimeOffset]::UtcNow
    $alignedNow = [DateTimeOffset]::FromUnixTimeSeconds(
        [int64]([Math]::Floor($now.ToUnixTimeSeconds() / $bucketSeconds) * $bucketSeconds)
    )
    $slotCount = [int][Math]::Max(1, [Math]::Floor(($Hours * 60) / $BucketMinutes))
    $series = @()
    for ($i = $slotCount - 1; $i -ge 0; $i--) {
        $slotStart = $alignedNow.AddMinutes(-1 * $BucketMinutes * $i)
        $slotEnd = $slotStart.AddMinutes($BucketMinutes)
        $tokenSum = 0
        foreach ($entry in @($Entries)) {
            if ($null -eq $entry.parsedTs) { continue }
            $ts = $entry.parsedTs.ToUniversalTime()
            if ($ts -lt $slotStart -or $ts -ge $slotEnd) { continue }
            $fields = Get-TokenFieldsFromEntry -Entry $entry
            if ([bool]$fields.hasData) { $tokenSum += [int]$fields.totalTokens }
        }
        $series += [pscustomobject]@{
            label = $slotStart.ToString("HH:mm")
            count = $tokenSum
            bucketMinutes = $BucketMinutes
            status = Get-ActivityStatusFromCount -Count $tokenSum
        }
    }
    return @($series)
}

function Build-TokenStackBarHtml {
    param(
        [int]$InputTokens,
        [int]$OutputTokens,
        [int]$CacheRead,
        [int]$CacheWrite,
        [string]$Title = ""
    )
    $total = [Math]::Max(1, ($InputTokens + $OutputTokens + $CacheRead + $CacheWrite))
    $segments = @(
        [pscustomobject]@{ key = "input"; cls = "token-seg-input"; value = $InputTokens; label = "Input" }
        [pscustomobject]@{ key = "output"; cls = "token-seg-output"; value = $OutputTokens; label = "Output" }
        [pscustomobject]@{ key = "cache-read"; cls = "token-seg-cache-read"; value = $CacheRead; label = "Cache read" }
        [pscustomobject]@{ key = "cache-write"; cls = "token-seg-cache-write"; value = $CacheWrite; label = "Cache write" }
    )
    $segHtml = (@($segments | Where-Object { $_.value -gt 0 } | ForEach-Object {
        $width = [Math]::Max(2, [Math]::Round(($_.value / [double]$total) * 100.0, 2))
        $tip = Encode-Html ("{0}: {1}" -f $_.label, (Format-TokenCount $_.value))
        "<span class='token-stack-seg $($_.cls)' style='width:$width%;' title='$tip'></span>"
    }) -join "")
    if ([string]::IsNullOrWhiteSpace($segHtml)) {
        $segHtml = "<span class='token-stack-seg token-seg-empty' style='width:100%;'></span>"
    }
    $titleHtml = if ([string]::IsNullOrWhiteSpace($Title)) { "" } else { "<div class='token-stack-title'>" + (Encode-Html $Title) + "</div>" }
    $legendHtml = (@($segments | ForEach-Object {
        "<span><i class='token-legend-swatch $($_.cls)'></i>" + (Encode-Html $_.label) + ": " + (Encode-Html (Format-TokenCount $_.value)) + "</span>"
    }) -join "")
    return @"
<div class='token-stack-wrap'>
  $titleHtml
  <div class='token-stack-bar' aria-hidden='true'>$segHtml</div>
  <div class='token-stack-legend'>$legendHtml</div>
</div>
"@
}

function Build-TokenLeaderboardHtml {
    param([object[]]$Items, [string]$EmptyLabel = "No data yet.")
    if ((Get-CountSafe $Items) -eq 0) {
        return "<div class='muted'>" + (Encode-Html $EmptyLabel) + "</div>"
    }
    return (@($Items) | ForEach-Object {
        $name = Encode-Html ([string]$_.name)
        $tokens = Encode-Html (Format-TokenCount ([int]$_.tokens))
        $share = [Math]::Max(2, [Math]::Min(100, [int]$_.sharePct))
        "<div class='token-leader-row'><div class='token-leader-head'><span class='token-leader-name'>$name</span><span class='token-leader-value'>$tokens</span></div><div class='token-leader-track'><span class='token-leader-fill' style='width:${share}%;'></span></div></div>"
    }) -join "`n"
}

function Build-TokenCaptureMeterHtml {
    param(
        [int]$Reported,
        [int]$Estimated,
        [int]$Legacy
    )
    $total = [Math]::Max(1, ($Reported + $Estimated + $Legacy))
    $rPct = [Math]::Round(($Reported / [double]$total) * 100.0, 1)
    $ePct = [Math]::Round(($Estimated / [double]$total) * 100.0, 1)
    $lPct = [Math]::Round(($Legacy / [double]$total) * 100.0, 1)
    if (($Reported + $Estimated + $Legacy) -eq 0) {
        return "<div class='muted'>No token-bearing turns yet.</div>"
    }
    return @"
<div class='token-capture-meter' aria-hidden='true'>
  <span class='token-capture-seg reported' style='width:${rPct}%;'></span>
  <span class='token-capture-seg estimated' style='width:${ePct}%;'></span>
  <span class='token-capture-seg legacy' style='width:${lPct}%;'></span>
</div>
<div class='token-capture-legend'>
  <span><i class='token-legend-swatch token-seg-input'></i>Reported: $(Encode-Html ([string]$Reported)) turns ($rPct%)</span>
  <span><i class='token-legend-swatch token-seg-output'></i>Estimated: $(Encode-Html ([string]$Estimated)) turns ($ePct%)</span>
  <span><i class='token-legend-swatch token-seg-cache-read'></i>Legacy: $(Encode-Html ([string]$Legacy)) turns ($lPct%)</span>
</div>
"@
}

function Build-TokenOverviewTeaserHtml {
    param([pscustomobject]$Summary)
    $tokens24h = Encode-Html (Format-TokenCount ([long]$Summary.combined24h))
    $tokensTotal = Encode-Html (Format-TokenCount ([long]$Summary.lifetimeCombined))
    $qualityPct = Encode-Html ([string]$Summary.captureQualityPct)
    $reported = Encode-Html ([string]$Summary.reportedTurns)
    $estimated = Encode-Html ([string]$Summary.estimatedTurns)
    $qualityLabel = Encode-Html ([string]$Summary.qualityDetailLabel)
    $in24 = Encode-Html (Format-TokenCount ([long]$Summary.input24h))
    $out24 = Encode-Html (Format-TokenCount ([long]$Summary.output24h))
    return @"
<section class="section token-teaser-section">
  <div class="token-teaser">
    <div class="token-teaser-primary">
      <div class="token-teaser-kicker"><span class="material-icons-round mi small">data_usage</span> Token usage (at a glance)</div>
      <div class="token-teaser-hero">$tokens24h</div>
      <div class="token-teaser-subline">Last 24 hours · Lifetime $tokensTotal · In $in24 / Out $out24</div>
    </div>
    <div class="token-teaser-secondary">
      <div class="token-teaser-stat"><span class="k">Capture quality</span><span class="v">$qualityPct% reported</span></div>
      <div class="token-teaser-stat"><span class="k">Turns measured</span><span class="v">$reported reported · $estimated estimated</span></div>
      <div class="token-teaser-note">$qualityLabel</div>
    </div>
    <div class="token-teaser-action">
      <button type="button" class="btn token-teaser-cta" data-goto-page="tokens"><span class="material-icons-round mi small">analytics</span>Open Token Usage</button>
      <span class="token-teaser-hint">Full breakdown, trends, leaderboards, and per-turn ledger are on the Token Usage tab only.</span>
    </div>
  </div>
</section>
"@
}

function Get-SystemOverviewSignals {
    param(
        [pscustomobject]$Status,
        [pscustomobject]$Health,
        [pscustomobject]$Activity24h,
        [int]$Decisions24h,
        [int]$MissingRequiredCount,
        [int]$HookErrors24h,
        [pscustomobject]$DataIntegrity,
        [pscustomobject]$TokenUsageSummary
    )

    $signals = @()

    $signals += [pscustomobject]@{
        key = "health"
        label = "System Health"
        icon = "health_and_safety"
        value = $Health.state
        state = if ($Health.className -eq "critical") { "critical" } elseif ($Health.className -eq "warn") { "warn" } else { "ok" }
        hint = ($Health.reasons | Select-Object -First 1)
        tooltip = "Overall health summary based on file checks, recent errors, and activity."
    }

    $ingestionState = "warn"
    $ingestionValue = "Idle"
    $ingestionHint = "No activity seen in last 24h."
    if (($Activity24h.total -gt 0) -or ([int]$Status.turnCount -gt 0)) {
        $ingestionState = "ok"
        $ingestionValue = "Active"
        $ingestionHint = "Turns are being captured."
    }
    $signals += [pscustomobject]@{
        key = "ingestion"
        label = "Ingestion"
        icon = "sync_alt"
        value = $ingestionValue
        state = $ingestionState
        hint = $ingestionHint
        tooltip = "Shows whether new user/assistant turns are being captured into memory."
    }

    $signals += [pscustomobject]@{
        key = "dataIntegrity"
        label = "Data Integrity"
        icon = "verified"
        value = $DataIntegrity.label
        state = $DataIntegrity.state
        hint = ("Meta: {0} | Log: {1} | Delta: {2}" -f $DataIntegrity.metaTurnCount, $DataIntegrity.logEntryCount, $DataIntegrity.delta)
        tooltip = "Compares meta turn count and valid log entries to catch count mismatch quickly."
    }

    $freshnessState = "warn"
    $freshnessValue = "Unknown"
    $freshnessHint = "No refresh timestamp available."
    $lastRefresh = Parse-DateTimeOffsetSafe ([string]$Status.lastRefreshIso)
    if ($null -ne $lastRefresh) {
        $mins = [Math]::Floor(([DateTimeOffset]::UtcNow - $lastRefresh.ToUniversalTime()).TotalMinutes)
        $freshnessValue = "$mins min ago"
        if ($mins -le ([int]$Status.staleMinutesThreshold)) {
            $freshnessState = "ok"
            $freshnessHint = "Within freshness threshold."
        } else {
            $freshnessState = "warn"
            $freshnessHint = "Older than configured threshold."
        }
    }
    $signals += [pscustomobject]@{
        key = "freshness"
        label = "Refresh Freshness"
        icon = "schedule"
        value = $freshnessValue
        state = $freshnessState
        hint = $freshnessHint
        tooltip = "How recently the continuity handoff/metadata was refreshed."
    }

    $artifactState = if ($MissingRequiredCount -gt 0) { "critical" } else { "ok" }
    $artifactValue = if ($MissingRequiredCount -gt 0) { "$MissingRequiredCount missing" } else { "All Present" }
    $artifactHint = if ($MissingRequiredCount -gt 0) { "Required continuity files need repair." } else { "Core artifacts are healthy." }
    $signals += [pscustomobject]@{
        key = "artifacts"
        label = "Artifact Integrity"
        icon = "inventory_2"
        value = $artifactValue
        state = $artifactState
        hint = $artifactHint
        tooltip = "Checks whether required continuity files are present and readable."
    }

    $errorState = if ($HookErrors24h -gt 0) { "warn" } else { "ok" }
    $errorValue = if ($HookErrors24h -gt 0) { "$HookErrors24h in 24h" } else { "No recent errors" }
    $errorHint = if ($HookErrors24h -gt 0) { "Recent hook issues detected." } else { "No hook issues in last 24h." }
    $signals += [pscustomobject]@{
        key = "errors"
        label = "Error Risk"
        icon = "report_problem"
        value = $errorValue
        state = $errorState
        hint = $errorHint
        tooltip = "Shows warning/error hook events in last 24 hours."
    }

    $signals += [pscustomobject]@{
        key = "decisionVelocity"
        label = "Decision Velocity"
        icon = "rule"
        value = "$Decisions24h / 24h"
        state = if ($Decisions24h -gt 0) { "ok" } else { "warn" }
        hint = if ($Decisions24h -gt 0) { "Recent decision updates captured." } else { "No new decisions in last 24h." }
        tooltip = "How many locked decisions were captured in the last 24 hours."
    }

    return @($signals)
}

function Get-PlaybookCards {
    param(
        [int]$MissingRequiredCount,
        [int]$HookErrors24h,
        [pscustomobject]$Activity24h,
        [pscustomobject]$Status
    )

    $lastRefresh = Parse-DateTimeOffsetSafe ([string]$Status.lastRefreshIso)
    $stale = $false
    if ($null -ne $lastRefresh) {
        $mins = [Math]::Floor(([DateTimeOffset]::UtcNow - $lastRefresh.ToUniversalTime()).TotalMinutes)
        if ($mins -gt ([int]$Status.staleMinutesThreshold)) {
            $stale = $true
        }
    }

    return @(
        [pscustomobject]@{
            title = "Snapshot Health"
            icon = "monitor_heart"
            severity = if ($MissingRequiredCount -eq 0 -and $HookErrors24h -eq 0) { "info" } else { "warning" }
            headsUp = "Validate current continuity status and freshness in one command."
            whenToUse = "Use this first when dashboard health is not green or after startup."
            runCommand = 'powershell -NoProfile -ExecutionPolicy Bypass -File ".\.cursor\tools\continuity-status.ps1"'
            verify = "Continuity Enabled should be True and Turn Count should increase over time."
        },
        [pscustomobject]@{
            title = "Repair Core Artifacts"
            icon = "build_circle"
            severity = if ($MissingRequiredCount -gt 0) { "critical" } else { "info" }
            headsUp = if ($MissingRequiredCount -gt 0) { "Required files are missing and continuity can break." } else { "Core files look healthy, keep this for fallback recovery." }
            whenToUse = "Use when artifacts are missing or hooks were reset after updates."
            runCommand = 'powershell -NoProfile -ExecutionPolicy Bypass -File ".\Agent-Continuity-Standalone\init-agent-continuity.ps1" -TargetProjectRoot "." -Mode auto -Force'
            verify = "Artifact Health should show all required files as Present."
        },
        [pscustomobject]@{
            title = "Recover Stale Flow"
            icon = "refresh"
            severity = if ($stale -or ($Activity24h.total -eq 0 -and [int]$Status.turnCount -gt 0)) { "warning" } else { "info" }
            headsUp = if ($stale) { "Last refresh is stale. Trigger fresh activity and monitor." } else { "Use watch mode to confirm periodic updates." }
            whenToUse = "Use when refresh age is high or new turns are not visible quickly."
            runCommand = 'powershell -NoProfile -ExecutionPolicy Bypass -File ".\open-continuity-dashboard.ps1" -Watch -IntervalSec 5'
            verify = "Recent Turns and freshness metrics should update during watch mode."
        },
        [pscustomobject]@{
            title = "Inspect Hook Errors"
            icon = "bug_report"
            severity = if ($HookErrors24h -gt 0) { "warning" } else { "info" }
            headsUp = if ($HookErrors24h -gt 0) { "$HookErrors24h hook errors were logged in last 24h." } else { "No recent hook errors detected." }
            whenToUse = "Use when ingestion stops, turn count is flat, or health state is Attention Needed."
            runCommand = 'powershell -NoProfile -ExecutionPolicy Bypass -Command "if (Test-Path ''.\.cursor\agent-memory\hook-errors.log'') { Get-Content ''.\.cursor\agent-memory\hook-errors.log'' -Tail 40 } else { ''(no hook error log yet)'' }"'
            verify = "Errors should stop increasing after fixes and latest runs should complete cleanly."
        }
    )
}

function Build-SnapshotMarkdown {
    param(
        [string]$ProjectName,
        [string]$Root,
        [string]$GeneratedAt,
        [string]$ConsoleVersion,
        [pscustomobject]$Status,
        [pscustomobject]$Health,
        [pscustomobject]$Activity24h,
        [int]$Decisions24h,
        [object[]]$DecisionEntries,
        [object[]]$RecentTurns,
        [pscustomobject[]]$ArtifactChecks,
        [string]$HookErrorsText,
        [pscustomobject]$DataIntegrity,
        [pscustomobject[]]$OverviewSignals,
        [pscustomobject[]]$PlaybookCards
    )

    $decisionLines = if ((Get-CountSafe $DecisionEntries) -gt 0) {
        (@($DecisionEntries | Select-Object -First 12) | ForEach-Object {
            $stamp = if ([string]::IsNullOrWhiteSpace([string]$_.stamp)) { "?" } else { [string]$_.stamp }
            "- [$stamp] [$($_.category)] $($_.summary)"
        }) -join "`n"
    } else {
        "- (none yet)"
    }

    $turnLines = if ((Get-CountSafe $RecentTurns) -gt 0) {
        (@($RecentTurns | Select-Object -First 12) | ForEach-Object {
            $when = if ([string]::IsNullOrWhiteSpace([string]$_.displayTs)) { [string]$_.ts } else { [string]$_.displayTs }
            $msg = if ([string]::IsNullOrWhiteSpace([string]$_.messagePreview)) { "(empty)" } else { [string]$_.messagePreview }
            "- [{0}] ({1}/{2}) {3}" -f $when, $_.role, $_.source, $msg
        }) -join "`n"
    } else {
        "- (no turns captured yet)"
    }

    $artifactLines = (@($ArtifactChecks) | ForEach-Object {
        $state = if ($_.exists) { "Present" } else { "Missing" }
        "- {0} | {1} | {2}" -f $_.name, $_.path, $state
    }) -join "`n"

    $healthReasonLines = (@($Health.reasons) | ForEach-Object { "- $_" }) -join "`n"
    $hookErrorsDisplay = if ([string]::IsNullOrWhiteSpace($HookErrorsText)) { "(no hook errors logged)" } else { $HookErrorsText.Trim() }
    $signalLines = (@($OverviewSignals) | ForEach-Object {
        "- {0}: {1} ({2}) | {3}" -f $_.label, $_.value, $_.state, $_.hint
    }) -join "`n"
    $playbookLines = (@($PlaybookCards) | ForEach-Object {
        "- [{0}] {1}`n  - Heads-up: {2}`n  - When to use: {3}`n  - Run: {4}`n  - Verify: {5}" -f $_.severity, $_.title, $_.headsUp, $_.whenToUse, $_.runCommand, $_.verify
    }) -join "`n"

    return @"
# Continuity Console Snapshot

- Project: $ProjectName
- Project Root: $Root
- Generated At: $GeneratedAt
- Console Version: $ConsoleVersion

## Health
- State: $($Health.state)
$healthReasonLines

## Metrics
- Turn Count: $($Status.turnCount)
- Log Entry Count: $($DataIntegrity.logEntryCount)
- Turn Delta (Meta-Log): $($DataIntegrity.delta)
- Data Integrity Status: $($DataIntegrity.label) [$($DataIntegrity.state)]
- Turns Since Refresh: $($Status.turnsSinceRefresh)
- Last Refresh ISO: $($Status.lastRefreshIso)
- Refresh Reason: $($Status.refreshReason)
- 24h Turns: $($Activity24h.total)
- 24h User Turns: $($Activity24h.user)
- 24h Assistant Turns: $($Activity24h.assistant)
- 24h Decision Adds: $Decisions24h

## System Overview Signals
$signalLines

## Locked Decisions
$decisionLines

## Recent Turns
$turnLines

## Artifact Health
$artifactLines

## Hook Errors
$hookErrorsDisplay

## Guided Playbooks
$playbookLines
"@
}

function Build-DashboardHtml {
    param(
        [string]$Root,
        [string]$ProjectName,
        [string]$GeneratedAt,
        [string]$ConsoleVersion,
        [int]$AutoReloadSec,
        [pscustomobject]$Status,
        [pscustomobject]$Health,
        [pscustomobject]$Activity24h,
        [int]$Decisions24h,
        [object[]]$RecentTurns,
        [int]$InitialVisibleTurns,
        [object[]]$DecisionEntries,
        [int]$InitialVisibleDecisions,
        [int]$ExpandedListPageSize,
        [int]$TurnLogTotal,
        [string]$HandoffText,
        [string]$HookErrorsText,
        [pscustomobject]$DataIntegrity,
        [pscustomobject]$RuntimeState,
        [pscustomobject]$TokenStats,
        [pscustomobject]$TokenUsageSummary,
        [string]$TokenBarsHtml,
        [object[]]$TokenLedgerEntries,
        [pscustomobject]$ResourceStats,
        [pscustomobject]$ModelInsights,
        [pscustomobject]$Efficiency,
        [string]$ActivityBarsHtml,
        [pscustomobject[]]$ArtifactChecks,
        [pscustomobject[]]$OverviewSignals,
        [pscustomobject[]]$PlaybookCards,
        [object[]]$MemoryItems,
        [pscustomobject]$KvCacheStats,
        [object[]]$KvCacheEntries,
        [object[]]$SkillEntries,
        [object[]]$DocEntries
    )

    $visibleDecisionCount = [Math]::Max(1, [int]$InitialVisibleDecisions)
    $expandedPageSize = [Math]::Max(5, [int]$ExpandedListPageSize)
    $decisionCountTotal = Get-CountSafe $DecisionEntries
    $decisionHtml = if ($decisionCountTotal -gt 0) {
        $itemIndex = -1
        (@($DecisionEntries) | ForEach-Object {
            $itemIndex++
            $stampVal = [string]$_.stamp
            $whenRaw = if ([string]::IsNullOrWhiteSpace($stampVal)) { "-" } else { $stampVal }
            $when = Encode-Html $whenRaw
            $category = Encode-Html ([string]$_.category)
            $catClass = Encode-Html ([string]$_.categoryClass)
            $model = Encode-Html ([string]$_.model)
            $source = Encode-Html ([string]$_.source)
            $summary = Encode-Html ([string]$_.summary)
            $fullTitle = Encode-Html ([string]$_.fullText)
            "<tr class='decision-row list-row' data-index='$itemIndex'><td class='decision-ts'>$when</td><td><span class='decision-pill $catClass'>$category</span></td><td>$model</td><td class='decision-source'>$source</td><td class='decision-text' title='$fullTitle'>$summary</td></tr>"
        }) -join "`n"
    } else {
        "<tr><td colspan='5' class='muted'>No locked decisions yet. Prefix important choices with <code>Decision:</code> or <code>Final:</code> in assistant output.</td></tr>"
    }
    $decisionToggleHtml = if ($decisionCountTotal -gt $visibleDecisionCount) {
        "<div class='decision-list-footer expandable-list-footer' data-initial-count='$visibleDecisionCount' data-page-size='$expandedPageSize' data-total='$decisionCountTotal'><div class='list-footer-left'><button id='decision-list-toggle' class='btn ghost' data-state='collapsed'>View more</button></div><div class='list-footer-right'><span class='muted list-footer-meta' id='decision-list-meta'>Showing $visibleDecisionCount of $decisionCountTotal</span><div id='decision-list-pagination' class='pagination-bar list-pagination hidden'></div></div></div>"
    } elseif ($decisionCountTotal -gt 0) {
        "<div class='decision-list-footer expandable-list-footer' data-initial-count='$visibleDecisionCount' data-page-size='$expandedPageSize' data-total='$decisionCountTotal'><span class='muted list-footer-meta' id='decision-list-meta'>Showing all $decisionCountTotal entries</span></div>"
    } else {
        "<div class='decision-list-footer expandable-list-footer'><span class='muted list-footer-meta' id='decision-list-meta'>No locked decisions yet</span></div>"
    }

    $visibleTurnCount = [Math]::Max(1, [int]$InitialVisibleTurns)
    $turnCountTotal = Get-CountSafe $RecentTurns
    $turnLogTotalSafe = [Math]::Max($turnCountTotal, [int]$TurnLogTotal)
    $turnCapNoteRaw = if ($turnLogTotalSafe -gt $turnCountTotal) {
        " - dashboard shows latest {0} of {1} in log" -f $turnCountTotal, $turnLogTotalSafe
    } else { "" }
    $turnCapNoteAttr = Encode-Html $turnCapNoteRaw
    $turnRows = if ($turnCountTotal -gt 0) {
        $rowIndex = -1
        (@($RecentTurns) | ForEach-Object {
            $rowIndex++
            $tsMain = Encode-Html ([string]$_.displayTs)
            $tsSubRaw = [string]$_.displayTsSub
            $tsTitle = Encode-Html ([string]$_.displayTsTitle)
            if ([string]::IsNullOrWhiteSpace($tsSubRaw)) {
                $tsCell = "<td class='turn-ts' title='$tsTitle'><span class='turn-ts-main'>$tsMain</span></td>"
            } else {
                $tsSub = Encode-Html $tsSubRaw
                $tsCell = "<td class='turn-ts' title='$tsTitle'><span class='turn-ts-main'>$tsMain</span><span class='turn-ts-sub'>$tsSub</span></td>"
            }
            $role = Encode-Html ([string]($_.role))
            $source = Encode-Html ([string]($_.source))
            $fields = Get-TokenFieldsFromEntry -Entry $_
            $modelRaw = if ([string]::IsNullOrWhiteSpace([string]$_.model)) { "-" } else { [string]$_.model }
            $model = Encode-Html $modelRaw
            if ([bool]$fields.hasData) {
                $tokenTotal = Encode-Html (Format-TokenCount ([long]$fields.totalTokens))
                $tokenDetail = Encode-Html ("in {0} / out {1}" -f (Format-TokenCount ([long]$fields.inputTokens)), (Format-TokenCount ([long]$fields.outputTokens)))
            } else {
                $tokenTotal = "-"
                $tokenDetail = ""
            }
            $srcClass = Get-TokenSourceClass -Source ([string]$fields.tokenSource)
            $srcRaw = if ([string]::IsNullOrWhiteSpace([string]$fields.tokenSource)) { "none" } else { [string]$fields.tokenSource }
            $srcLabel = Encode-Html $srcRaw
            $capturePill = if ($srcClass -eq "none") { "<span class='token-pill none'>-</span>" } else { "<span class='token-pill $srcClass'>$srcLabel</span>" }
            $text = Encode-Html ([string]$_.messagePreview)
            $textTitle = Encode-Html ([string]$_.messageText)
            "<tr class='turn-row list-row' data-index='$rowIndex'>$tsCell<td>$role</td><td>$model</td><td class='token-cell'><span class='token-cell-total'>$tokenTotal</span><span class='token-cell-sub'>$tokenDetail</span></td><td>$capturePill</td><td>$source</td><td class='turn-text' title='$textTitle'>$text</td></tr>"
        }) -join "`n"
    } else {
        "<tr><td colspan='7' class='muted'>No turns captured yet.</td></tr>"
    }
    $turnToggleHtml = if ($turnCountTotal -gt $visibleTurnCount) {
        "<div class='recent-turns-footer expandable-list-footer' data-initial-count='$visibleTurnCount' data-page-size='$expandedPageSize' data-total='$turnCountTotal' data-cap-note='$turnCapNoteAttr'><div class='list-footer-left'><button id='recent-turns-toggle' class='btn ghost' data-state='collapsed'>View more</button></div><div class='list-footer-right'><span class='muted list-footer-meta' id='recent-turns-meta'>Showing $visibleTurnCount of $turnCountTotal</span><div id='recent-turns-pagination' class='pagination-bar list-pagination hidden'></div></div></div>"
    } else {
        "<div class='recent-turns-footer expandable-list-footer' data-initial-count='$visibleTurnCount' data-page-size='$expandedPageSize' data-total='$turnCountTotal' data-cap-note='$turnCapNoteAttr'><span class='muted list-footer-meta' id='recent-turns-meta'>Showing all $turnCountTotal entries</span></div>"
    }

    $tokenLedgerRows = if ((Get-CountSafe $TokenLedgerEntries) -gt 0) {
        (@($TokenLedgerEntries) | ForEach-Object {
            $tsDisplay = Format-TurnTimestampDisplay -RawTs ([string]$_.ts) -ParsedTs $_.parsedTs
            $tsMain = Encode-Html ([string]$tsDisplay.display)
            $tsSubRaw = [string]$tsDisplay.sub
            $tsTitle = Encode-Html ([string]$tsDisplay.title)
            if ([string]::IsNullOrWhiteSpace($tsSubRaw)) {
                $ts = "<span class='turn-ts-main' title='$tsTitle'>$tsMain</span>"
            } else {
                $tsSub = Encode-Html $tsSubRaw
                $ts = "<span class='turn-ts-main' title='$tsTitle'>$tsMain</span><span class='turn-ts-sub'>$tsSub</span>"
            }
            $role = Encode-Html ([string]$_.role)
            $model = Encode-Html ([string]$_.model)
            $runtime = Encode-Html ([string]$_.runtime)
            $srcClass = Get-TokenSourceClass -Source ([string]$_.tokenSource)
            $srcLabel = Encode-Html ([string]$_.tokenSource)
            $input = Encode-Html (Format-TokenCount ([long]$_.inputTokens))
            $output = Encode-Html (Format-TokenCount ([long]$_.outputTokens))
            $read = Encode-Html (Format-TokenCount ([long]$_.cacheReadTokens))
            $write = Encode-Html (Format-TokenCount ([long]$_.cacheWriteTokens))
            $total = Encode-Html (Format-TokenCount ([long]$_.totalTokens))
            $previewRaw = [string]$_.textPreview
            if ($previewRaw.Length -gt 120) {
                $previewText = $previewRaw.Substring(0, 120) + "..."
            } else {
                $previewText = $previewRaw
            }
            $preview = Encode-Html $previewText
            "<tr><td>$ts</td><td>$role</td><td>$model</td><td>$runtime</td><td><span class='token-pill $srcClass'>$srcLabel</span></td><td>$input</td><td>$output</td><td>$read</td><td>$write</td><td>$total</td><td class='turn-text'>$preview</td></tr>"
        }) -join "`n"
    } else {
        "<tr><td colspan='11' class='muted'>No token-bearing turns captured yet. Send a prompt in Cursor after reloading the window.</td></tr>"
    }

    $artifactRows = if ((Get-CountSafe $ArtifactChecks) -gt 0) {
        (@($ArtifactChecks) | ForEach-Object {
            $name = Encode-Html $_.name
            $path = Encode-Html $_.path
            $statusLabel = if ($_.exists) { "Present" } elseif ($_.required) { "Missing" } else { "Not Created Yet" }
            $cls = if ($_.exists) { "ok" } elseif ($_.required) { "critical" } else { "muted" }
            "<tr><td>$name</td><td><code>$path</code></td><td class='$cls'>$statusLabel</td></tr>"
        }) -join "`n"
    } else {
        "<tr><td colspan='3' class='muted'>No artifacts configured.</td></tr>"
    }

    $signalCardsHtml = if ((Get-CountSafe $OverviewSignals) -gt 0) {
        (@($OverviewSignals) | ForEach-Object {
            $label = Encode-Html $_.label
            $value = Encode-Html $_.value
            $hint = Encode-Html $_.hint
            $tooltip = if ($_.PSObject.Properties["tooltip"] -and -not [string]::IsNullOrWhiteSpace([string]$_.tooltip)) { Encode-Html ([string]$_.tooltip) } else { $hint }
            $state = Encode-Html $_.state
            $icon = Encode-Html ([string]$_.icon)
            "<article class='signal-card'><div class='signal-top'><div class='signal-title'><span class='material-icons-round mi'>$icon</span><span class='signal-label tooltip-label' tabindex='0' data-tooltip='$tooltip'>$label</span></div><span class='pill $state'>$state</span></div><div class='signal-value'>$value</div><div class='signal-hint'>$hint</div></article>"
        }) -join "`n"
    } else {
        "<div class='muted'>No overview signals available.</div>"
    }

    $playbookCardsHtml = if ((Get-CountSafe $PlaybookCards) -gt 0) {
        $idx = 0
        (@($PlaybookCards) | ForEach-Object {
            $idx++
            $title = Encode-Html $_.title
            $severity = [string]$_.severity
            $severityClass = switch ($severity) {
                "critical" { "critical" }
                "warning" { "warn" }
                default { "info" }
            }
            $severityLabel = Encode-Html ($severity.ToUpper())
            $headsUp = Encode-Html $_.headsUp
            $whenToUse = Encode-Html $_.whenToUse
            $verify = Encode-Html $_.verify
            $cmdRaw = [string]$_.runCommand
            $cmdHtml = Encode-Html $cmdRaw
            $cmdAttr = Encode-Html $cmdRaw
            $icon = Encode-Html ([string]$_.icon)
            @"
<article class='playbook-card $severityClass'>
  <div class='playbook-head'>
    <div class='playbook-title'><span class='material-icons-round mi'>$icon</span><h3>$title</h3></div>
    <span class='pill $severityClass'>$severityLabel</span>
  </div>
  <p class='playbook-text'><strong>Heads-up:</strong> $headsUp</p>
  <p class='playbook-text'><strong>When to use:</strong> $whenToUse</p>
  <div class='cta-row'>
    <button class='btn ghost' data-copy="$cmdAttr">Copy Command</button>
    <span class='cta-note'>Paste in terminal and press Enter.</span>
  </div>
  <details class='playbook-details'>
    <summary>Show command + verify</summary>
    <pre><code>$cmdHtml</code></pre>
    <p class='playbook-verify'><strong>Verify:</strong> $verify</p>
  </details>
</article>
"@
        }) -join "`n"
    } else {
        "<div class='muted'>No playbooks available.</div>"
    }

    $attentionItems = @($Health.reasons | ForEach-Object { [string]$_ })
    $attentionHtml = if ((Get-CountSafe $attentionItems) -gt 0) {
        (@($attentionItems) | ForEach-Object { "<li>" + (Encode-Html $_) + "</li>" }) -join "`n"
    } else {
        "<li>All checks passed.</li>"
    }

    $handoffEscaped = Encode-Html $HandoffText
    $errorsEscaped = Encode-Html $HookErrorsText
    if ([string]::IsNullOrWhiteSpace($errorsEscaped)) {
        $errorsEscaped = "(no hook errors logged)"
    }
    $tipTurnCount = Encode-Html "Total conversation turns captured successfully in continuity memory."
    $tipDataIntegrity = Encode-Html "Quick mismatch check between meta turn count and valid turn-log rows."
    $tipTurnsSinceRefresh = Encode-Html "How many turns happened since the latest handoff refresh."
    $tip24hTurns = Encode-Html "All user plus assistant turns captured in the last 24 hours."
    $tip24hActorSplit = Encode-Html "Breakdown of last 24-hour turns by user and assistant."
    $tip24hDecisions = Encode-Html "Number of locked decisions captured in the last 24 hours."
    $tipTotalTokens = Encode-Html "Combined input + output tokens captured for this project (reported by the IDE/agent when available, otherwise estimated from text)."
    $tip24hTokens = Encode-Html "Combined token total from turns captured in the last 24 hours."
    $tipTokenCapture = Encode-Html "How many turns had provider-reported token usage vs estimated-only capture."
    $tipRefreshMetadata = Encode-Html "Why this was updated, and when it was last updated."
    $tipSystemOverview = Encode-Html "Continuity health at a glance: ingestion, freshness, artifacts, integrity, errors, and decision velocity. Token totals are summarized once below with a link to the Token Usage tab."
    $tipCoreMetrics = Encode-Html "Operational turn counters and refresh metadata. Token analytics are not duplicated here; use the Token Usage tab for breakdowns."
    $tipArtifactHealth = Encode-Html "This table validates required continuity files and scripts so you can quickly identify missing or broken setup artifacts."
    $tipCurrentHandoff = Encode-Html "This is the latest condensed context packet for handoff: recent decisions, current direction, and pending continuity context."
    $tipHookErrors = Encode-Html "This panel shows hook parsing/runtime issues that can degrade continuity capture or prevent expected updates."
    $tipLockedDecisions = Encode-Html "Structured table of locked decisions: when captured, type, model, source, and a readable summary. Use Decision: or Final: in assistant output for clearest extraction."
    $tipRecentTurns = Encode-Html "Recent user and assistant messages with readable text (prompt/response extracted from payloads) and compact local timestamps. Hover Text for the full message."
    $tipTokenUsage = Encode-Html "Structured token totals captured from IDE/agent payloads (Cursor, Claude Code, Codex, Ollama/OpenAI-compatible APIs). Falls back to text estimation when providers do not report usage."
    $tipTroubleshootCenter = Encode-Html "This section provides guided recovery playbooks with exact commands and verify steps for common continuity problems."
    $refreshReasonCode = if ([string]::IsNullOrWhiteSpace([string]$Status.refreshReason)) { "unknown" } else { [string]$Status.refreshReason }
    $refreshReasonRaw = $refreshReasonCode.ToLowerInvariant()
    $refreshReasonDisplay = [string]$refreshReasonRaw
    $refreshReasonDisplay = $refreshReasonDisplay.Replace("_", " ").Trim()
    if (-not [string]::IsNullOrWhiteSpace($refreshReasonDisplay)) {
        $refreshReasonDisplay = (Get-Culture).TextInfo.ToTitleCase($refreshReasonDisplay)
    } else {
        $refreshReasonDisplay = "Unknown"
    }
    $refreshReasonFriendly = switch ($refreshReasonRaw) {
        "pre_submit" { "Updated when you sent a prompt" }
        "stale_minutes" { "Auto-updated because it was getting old" }
        "stale_turns" { "Auto-updated after many turns" }
        "bootstrap" { "First-time setup update" }
        default { "Update reason unavailable" }
    }
    $tipRefreshReasonCode = Encode-Html $refreshReasonFriendly
    $runtimeClass = if ([string]$RuntimeState.state -eq "running") { "ok" } else { "warn" }
    $runtimeLabel = Encode-Html ([string]$RuntimeState.label)
    $runtimeHint = Encode-Html ([string]$RuntimeState.hint)
    $runtimeAge = if ([int]$RuntimeState.ageMinutes -ge 0) { [string]([int]$RuntimeState.ageMinutes) + "m ago" } else { "n/a" }
    $runtimeAgeHtml = Encode-Html $runtimeAge
    $tokens24hHtml = Encode-Html (Format-TokenCount ([long]$TokenUsageSummary.combined24h))
    $tokensTotalHtml = Encode-Html (Format-TokenCount ([long]$TokenUsageSummary.lifetimeCombined))
    $tokenAvgHtml = Encode-Html (Format-TokenCount ([long][Math]::Round([double]$TokenUsageSummary.avgCombinedPerTurn)))
    $tokenInputLifetimeHtml = Encode-Html (Format-TokenCount ([long]$TokenUsageSummary.lifetimeInput))
    $tokenOutputLifetimeHtml = Encode-Html (Format-TokenCount ([long]$TokenUsageSummary.lifetimeOutput))
    $tokenCacheReadHtml = Encode-Html (Format-TokenCount ([long]$TokenUsageSummary.lifetimeCacheRead))
    $tokenCacheWriteHtml = Encode-Html (Format-TokenCount ([long]$TokenUsageSummary.lifetimeCacheWrite))
    $tokenInput24hHtml = Encode-Html (Format-TokenCount ([long]$TokenUsageSummary.input24h))
    $tokenOutput24hHtml = Encode-Html (Format-TokenCount ([long]$TokenUsageSummary.output24h))
    $tokenReportedHtml = Encode-Html ([string]$TokenUsageSummary.reportedTurns)
    $tokenEstimatedHtml = Encode-Html ([string]$TokenUsageSummary.estimatedTurns)
    $tokenLegacyHtml = Encode-Html ([string]$TokenUsageSummary.legacyTurns)
    $tokenCacheShareHtml = Encode-Html ([string]$TokenUsageSummary.cacheSharePct)
    $tokenUserHtml = Encode-Html (Format-TokenCount ([long]$TokenUsageSummary.userTokens))
    $tokenAssistantHtml = Encode-Html (Format-TokenCount ([long]$TokenUsageSummary.assistantTokens))
    $tokenAvgInputHtml = Encode-Html ([string]$TokenUsageSummary.avgInputPerTurn)
    $tokenAvgOutputHtml = Encode-Html ([string]$TokenUsageSummary.avgOutputPerTurn)
    $tokenQualityPctHtml = Encode-Html ([string]$TokenUsageSummary.captureQualityPct)
    $tokenTurnsWithHtml = Encode-Html ([string]$TokenUsageSummary.turnsWithTokens)
    $tokenQualityLabel = [string]$TokenUsageSummary.qualityDetailLabel
    $tokenQualityLabelHtml = Encode-Html $tokenQualityLabel
    $tokenLifetimeBarHtml = Build-TokenStackBarHtml -InputTokens ([int]$TokenUsageSummary.lifetimeInput) -OutputTokens ([int]$TokenUsageSummary.lifetimeOutput) -CacheRead ([int]$TokenUsageSummary.lifetimeCacheRead) -CacheWrite ([int]$TokenUsageSummary.lifetimeCacheWrite) -Title "Lifetime breakdown"
    $token24hBarHtml = Build-TokenStackBarHtml -InputTokens ([int]$TokenUsageSummary.input24h) -OutputTokens ([int]$TokenUsageSummary.output24h) -CacheRead ([int]$TokenUsageSummary.cacheRead24h) -CacheWrite ([int]$TokenUsageSummary.cacheWrite24h) -Title "Last 24 hours"
    $tokenCaptureMeterHtml = Build-TokenCaptureMeterHtml -Reported ([int]$TokenUsageSummary.reportedTurns) -Estimated ([int]$TokenUsageSummary.estimatedTurns) -Legacy ([int]$TokenUsageSummary.legacyTurns)
    $tokenModelLeaderHtml = Build-TokenLeaderboardHtml -Items $TokenUsageSummary.modelBreakdown -EmptyLabel "Model names appear once turns include model metadata."
    $tokenRuntimeLeaderHtml = Build-TokenLeaderboardHtml -Items $TokenUsageSummary.runtimeBreakdown -EmptyLabel "Runtime labels come from IDE/agent payload source fields."
    $tokenOverviewTeaserHtml = Build-TokenOverviewTeaserHtml -Summary $TokenUsageSummary
    $tokenBarsSafe = if ([string]::IsNullOrWhiteSpace($TokenBarsHtml)) { "<div class='muted'>No token activity in the last 12 hours yet.</div>" } else { $TokenBarsHtml }
    $resourcesHtml = Encode-Html ([string]$ResourceStats.totalMb)
    $modelHtml = Encode-Html ([string]$ModelInsights.lastModel)
    $modelSwitchHtml = Encode-Html ([string]$ModelInsights.switches)
    $efficiencyLabel = Encode-Html ("{0}% ({1})" -f $Efficiency.score, $Efficiency.label)
    $activityBarsSafe = if ([string]::IsNullOrWhiteSpace($ActivityBarsHtml)) { "<div class='muted'>No activity graph available.</div>" } else { $ActivityBarsHtml }
    $autoReloadSecSafe = [Math]::Max(0, [int]$AutoReloadSec)
    $autoReloadLabel = if ($autoReloadSecSafe -gt 0) { "Auto-refresh: ${autoReloadSecSafe}s" } else { "Auto-refresh: Off" }
    $autoReloadLabelHtml = Encode-Html $autoReloadLabel
    $generatedRelative = "just now"
    try {
        $generatedLocal = [DateTime]::ParseExact(
            [string]$GeneratedAt,
            "yyyy-MM-dd HH:mm:ss",
            [System.Globalization.CultureInfo]::InvariantCulture
        )
        $ageSec = [Math]::Max(0, [int]([DateTime]::Now - $generatedLocal).TotalSeconds)
        if ($ageSec -lt 60) {
            $generatedRelative = "just now"
        } elseif ($ageSec -lt 3600) {
            $mins = [int][Math]::Floor($ageSec / 60.0)
            $generatedRelative = "$mins" + "m ago"
        } elseif ($ageSec -lt 86400) {
            $hours = [int][Math]::Floor($ageSec / 3600.0)
            $generatedRelative = "$hours" + "h ago"
        } elseif ($ageSec -lt 172800) {
            $generatedRelative = "yesterday"
        } else {
            $days = [int][Math]::Floor($ageSec / 86400.0)
            $generatedRelative = "$days" + "d ago"
        }
    } catch {
        $generatedRelative = "just now"
    }
    $generatedRelativeHtml = Encode-Html $generatedRelative
    $generatedExactHtml = Encode-Html ([string]$GeneratedAt)
    $docsRelativePath = "CONTINUITY-CONSOLE-DOCUMENTATION.html"
    $docsHrefHtml = Encode-Html $docsRelativePath

    $memoryCount = Get-CountSafe $MemoryItems
    $memoryBytesTotal = [int64](@($MemoryItems | Where-Object { $_.exists } | Measure-Object -Property bytes -Sum).Sum)
    if ($null -eq $memoryBytesTotal) { $memoryBytesTotal = 0 }
    $memoryZoneCount = (@($MemoryItems | Where-Object { $_.exists } | Select-Object -ExpandProperty zone -Unique)).Count
    $memoryBytesHtml = Encode-Html (Format-BytesHuman -Bytes $memoryBytesTotal)
    $memoryRows = if ($memoryCount -gt 0) {
        (@($MemoryItems) | ForEach-Object {
            $zone = Encode-Html ([string]$_.zone)
            $path = Encode-Html ([string]$_.relativePath)
            $name = Encode-Html ([string]$_.name)
            $size = Encode-Html ([string]$_.sizeLabel)
            $modified = Encode-Html ([string]$_.modified)
            $statusLabel = if ($_.exists) { "Present" } else { "Missing" }
            $cls = if ($_.exists) { "ok" } else { "muted" }
            "<tr><td>$zone</td><td>$name</td><td><code>$path</code></td><td>$size</td><td>$modified</td><td class='$cls'>$statusLabel</td></tr>"
        }) -join "`n"
    } else {
        "<tr><td colspan='6' class='muted'>No memory zones discovered yet.</td></tr>"
    }

    $kvHasData = [bool]$KvCacheStats.hasData
    $kvHitRatioHtml = Encode-Html ([string]$KvCacheStats.hitRatio)
    $kvEntriesHtml = Encode-Html ([string]$KvCacheStats.entries)
    $kvInputHtml = Encode-Html ([string]$KvCacheStats.inputTokens)
    $kvOutputHtml = Encode-Html ([string]$KvCacheStats.outputTokens)
    $kvReadHtml = Encode-Html ([string]$KvCacheStats.cacheReadTokens)
    $kvWriteHtml = Encode-Html ([string]$KvCacheStats.cacheWriteTokens)
    $kvRead24hHtml = Encode-Html ([string]$KvCacheStats.cacheRead24h)
    $kvWrite24hHtml = Encode-Html ([string]$KvCacheStats.cacheWrite24h)
    $kvRows = if ((Get-CountSafe $KvCacheEntries) -gt 0) {
        (@($KvCacheEntries) | ForEach-Object {
            $ts = Encode-Html ([string]$_.ts)
            $model = Encode-Html ([string]$_.model)
            $runtime = Encode-Html ([string]$_.runtime)
            $source = Encode-Html ([string]$_.tokenSource)
            $input = Encode-Html ([string]$_.inputTokens)
            $output = Encode-Html ([string]$_.outputTokens)
            $read = Encode-Html ([string]$_.cacheReadTokens)
            $write = Encode-Html ([string]$_.cacheWriteTokens)
            "<tr><td>$ts</td><td>$runtime</td><td>$model</td><td>$source</td><td>$input</td><td>$output</td><td>$read</td><td>$write</td></tr>"
        }) -join "`n"
    } else {
        "<tr><td colspan='8' class='muted'>No structured token/cache fields detected in captured turns yet.</td></tr>"
    }
    $kvEmptyHint = if ($kvHasData) {
        "Parsed from assistant turn payloads when token fields are present."
    } else {
        "Token/cache fields appear when models return input_tokens, output_tokens, cache_read_tokens, or cache_write_tokens in captured assistant payloads."
    }
    $kvEmptyHintHtml = Encode-Html $kvEmptyHint

    $skillCount = Get-CountSafe $SkillEntries
    $skillRows = if ($skillCount -gt 0) {
        (@($SkillEntries) | ForEach-Object {
            $source = Encode-Html ([string]$_.source)
            $name = Encode-Html ([string]$_.name)
            $desc = Encode-Html ([string]$_.description)
            $path = Encode-Html ([string]$_.relativePath)
            $modified = Encode-Html ([string]$_.modified)
            "<tr><td>$source</td><td>$name</td><td class='desc-cell'>$desc</td><td><code>$path</code></td><td>$modified</td></tr>"
        }) -join "`n"
    } else {
        "<tr><td colspan='5' class='muted'>No SKILL.md files found under .cursor/skills or skills/.</td></tr>"
    }

    $docCount = Get-CountSafe $DocEntries
    $docPresentCount = (@($DocEntries | Where-Object { $_.exists })).Count
    $docRows = if ($docCount -gt 0) {
        (@($DocEntries) | ForEach-Object {
            $title = Encode-Html ([string]$_.title)
            $audience = Encode-Html ([string]$_.audience)
            $topic = Encode-Html ([string]$_.topic)
            $path = Encode-Html ([string]$_.relativePath)
            $modified = Encode-Html ([string]$_.modified)
            $statusLabel = if ($_.exists) { "Available" } else { "Missing" }
            $cls = if ($_.exists) { "ok" } else { "muted" }
            $link = if ($_.exists) { "<a class='doc-table-link' href='$path' target='_blank' rel='noopener'>Open</a>" } else { "<span class='muted'>-</span>" }
            "<tr><td>$title</td><td>$audience</td><td>$topic</td><td><code>$path</code></td><td>$modified</td><td class='$cls'>$statusLabel</td><td>$link</td></tr>"
        }) -join "`n"
    } else {
        "<tr><td colspan='7' class='muted'>No documentation catalog entries found.</td></tr>"
    }

    return @"
<!doctype html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Continuity Console</title>
  <link href="https://fonts.googleapis.com/icon?family=Material+Icons+Round" rel="stylesheet">
  <style>
    :root {
      --bg: #0b1118;
      --panel: #111a24;
      --panel-soft: #15202c;
      --panel-strong: #0f1721;
      --text: #e6edf3;
      --muted: #9aa8b7;
      --ok: #3fb950;
      --warn: #d29922;
      --critical: #f85149;
      --info: #58a6ff;
      --border: #273344;
      --accent: #58a6ff;
      --shadow: 0 8px 24px rgba(0,0,0,.35);
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      background: radial-gradient(circle at top left, #0e1824, #0b1118 42%);
      color: var(--text);
      font-family: Inter, "Segoe UI", Arial, sans-serif;
      line-height: 1.52;
    }
    .wrap { max-width: 1360px; margin: 22px auto 40px; padding: 0 18px; }
    .header {
      background: linear-gradient(180deg, #121d2a, #0f1822);
      border: 1px solid var(--border);
      border-radius: 14px;
      padding: 16px 18px 14px;
      margin-bottom: 12px;
      box-shadow: var(--shadow);
    }
    .topline {
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 12px;
      flex-wrap: wrap;
    }
    .title-line {
      display: flex;
      align-items: center;
      gap: 8px;
    }
    .title { font-size: 24px; font-weight: 800; margin: 0; letter-spacing: 0.2px; }
    .subtitle {
      margin-top: 7px;
      color: var(--muted);
      font-size: 12px;
      display: flex;
      flex-wrap: wrap;
      gap: 4px 7px;
      align-items: center;
      line-height: 1.5;
    }
    .subtitle .meta-block {
      display: inline-flex;
      align-items: center;
      gap: 4px;
      min-width: 0;
    }
    .subtitle .meta-label {
      color: #98adc3;
      font-weight: 500;
    }
    .subtitle .meta-value {
      color: #d3e1ef;
      font-weight: 600;
    }
    .subtitle .meta-path {
      color: #c4d3e2;
      display: inline-block;
      max-width: 620px;
      overflow: hidden;
      text-overflow: ellipsis;
      white-space: nowrap;
      vertical-align: bottom;
    }
    .subtitle .meta-sep {
      color: #4f6278;
      margin: 0 1px;
    }
    .topline-actions {
      display: flex;
      flex-wrap: wrap;
      gap: 8px;
      align-items: center;
      justify-content: flex-end;
    }
    .topline-actions .doc-link {
      text-decoration: none;
      display: inline-flex;
      align-items: center;
      gap: 6px;
    }
    .status-badge {
      display: inline-flex;
      align-items: center;
      gap: 8px;
      padding: 6px 10px;
      border-radius: 999px;
      font-size: 12px;
      font-weight: 700;
      border: 1px solid var(--border);
      background: #0f1824;
    }
    .status-badge.ok { color: var(--ok); }
    .status-badge.warn { color: var(--warn); }
    .status-badge.critical { color: var(--critical); }
    .runtime-strip {
      margin-top: 14px;
      display: grid;
      gap: 8px;
      grid-template-columns: repeat(5, minmax(0, 1fr));
    }
    @media (min-width: 1221px) {
      .runtime-strip { margin-top: 20px; }
    }
    .runtime-chip {
      background: #101924;
      border: 1px solid var(--border);
      border-radius: 9px;
      padding: 9px 11px;
      font-size: 12px;
      color: #cfdae6;
      line-height: 1.42;
    }
    .runtime-chip .k {
      color: var(--muted);
      font-size: 11px;
      text-transform: uppercase;
      letter-spacing: .35px;
      display: block;
      margin-bottom: 2px;
    }
    .runtime-chip .v {
      color: #d8e4ef;
      font-weight: 700;
    }
    .runtime-chip .hint {
      color: var(--muted);
      font-size: 11px;
      margin-top: 2px;
    }
    .runtime-chip.state.ok .v { color: var(--ok); }
    .runtime-chip.state.warn .v { color: var(--warn); }
    .live-dot {
      display: inline-block;
      width: 8px;
      height: 8px;
      border-radius: 50%;
      margin-right: 6px;
      vertical-align: 1px;
      background: var(--warn);
      box-shadow: 0 0 0 rgba(210,153,34,0.4);
      animation: pulseWarn 1.8s infinite;
    }
    .live-dot.ok {
      background: var(--ok);
      box-shadow: 0 0 0 rgba(63,185,80,0.4);
      animation: pulseOk 1.8s infinite;
    }
    @keyframes pulseOk {
      0% { box-shadow: 0 0 0 0 rgba(63,185,80,0.4); }
      70% { box-shadow: 0 0 0 8px rgba(63,185,80,0); }
      100% { box-shadow: 0 0 0 0 rgba(63,185,80,0); }
    }
    @keyframes pulseWarn {
      0% { box-shadow: 0 0 0 0 rgba(210,153,34,0.4); }
      70% { box-shadow: 0 0 0 8px rgba(210,153,34,0); }
      100% { box-shadow: 0 0 0 0 rgba(210,153,34,0); }
    }
    .runtime-graph {
      margin-top: 8px;
      background: #0f1824;
      border: 1px solid var(--border);
      border-radius: 9px;
      padding: 8px 10px;
    }
    .runtime-graph .g-title {
      color: var(--muted);
      font-size: 11px;
      text-transform: uppercase;
      letter-spacing: .35px;
      margin-bottom: 6px;
    }
    .mini-graph-wrap {
      display: flex;
      flex-direction: column;
      gap: 6px;
    }
    .mini-graph {
      height: 126px;
      width: 100%;
    }
    .mini-graph-canvas {
      position: relative;
      width: 100%;
      height: 100%;
    }
    .mini-graph svg {
      position: absolute;
      inset: 0;
      width: 100%;
      height: 100%;
      display: block;
      border-radius: 6px;
      background: linear-gradient(180deg, #0e1824, #0c1520);
      border: 1px solid #1d2c3e;
    }
    .mini-graph-dot-layer {
      position: absolute;
      inset: 0;
      pointer-events: none;
    }
    .graph-dot {
      position: absolute;
      width: 8px;
      height: 8px;
      border-radius: 50%;
      transform: translate(-50%, -50%);
      border: 1px solid #0f1824;
      box-sizing: border-box;
      pointer-events: auto;
      cursor: pointer;
      z-index: 2;
      transition: transform .12s ease, box-shadow .12s ease;
    }
    .graph-dot::before {
      content: "";
      position: absolute;
      inset: -5px;
      border-radius: 50%;
      background: transparent;
    }
    .graph-dot:hover,
    .graph-dot:focus-visible {
      transform: translate(-50%, -50%) scale(1.2);
      box-shadow: 0 0 0 3px rgba(146, 177, 207, 0.24);
      outline: none;
    }
    .mini-graph .grid-line {
      stroke: #243547;
      stroke-width: 1;
      opacity: 0.9;
      shape-rendering: crispEdges;
      vector-effect: non-scaling-stroke;
    }
    .mini-graph .line-area {
      fill: rgba(110, 141, 170, 0.11);
    }
    .mini-graph .line-path {
      fill: none;
      stroke: #7f97b0;
      stroke-width: 1.05;
      opacity: 0.92;
      stroke-linecap: round;
      stroke-linejoin: round;
      vector-effect: non-scaling-stroke;
    }
    .mini-graph .line-polyline {
      display: none;
    }
    .graph-dot.idle { background: #6f8092; }
    .graph-dot.low { background: #7e99b7; }
    .graph-dot.medium { background: #c5a061; }
    .graph-dot.high { background: #d87a76; }
    .mini-graph-meta {
      display: flex;
      justify-content: space-between;
      color: var(--muted);
      font-size: 10px;
      letter-spacing: .2px;
    }
    .mini-graph-legend {
      display: flex;
      flex-wrap: wrap;
      gap: 8px 12px;
      align-items: center;
      color: var(--muted);
      font-size: 10px;
      letter-spacing: .2px;
    }
    .legend-dot {
      display: inline-block;
      width: 8px;
      height: 8px;
      border-radius: 50%;
      margin-right: 5px;
      vertical-align: middle;
    }
    .legend-dot.idle { background: #6f8092; }
    .legend-dot.low { background: #7e99b7; }
    .legend-dot.medium { background: #c5a061; }
    .legend-dot.high { background: #d87a76; }
    .attention {
      margin-top: 10px;
      border-radius: 10px;
      border: 1px solid var(--border);
      background: var(--panel-strong);
      padding: 10px 12px;
    }
    .attention h2 {
      margin: 0 0 8px;
      font-size: 12px;
      text-transform: uppercase;
      letter-spacing: .4px;
      color: var(--muted);
    }
    .attention ul { margin: 0; padding-left: 18px; font-size: 13px; }
    .section {
      background: var(--panel);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 12px;
      margin-bottom: 12px;
      box-shadow: var(--shadow);
    }
    .section h2 {
      margin: 0 0 12px;
      font-size: 15px;
      letter-spacing: .2px;
      line-height: 1.35;
    }
    .decision-list-wrap {
      max-height: 380px;
      overflow: auto;
      border: 1px solid var(--border);
      border-radius: 8px;
      background: #0f1823;
    }
    .decision-list-wrap.expanded {
      max-height: 860px;
    }
    .decision-table {
      table-layout: fixed;
      width: 100%;
    }
    .decision-table th:nth-child(1) { width: 128px; }
    .decision-table th:nth-child(2) { width: 108px; }
    .decision-table th:nth-child(3) { width: 110px; }
    .decision-table th:nth-child(4) { width: 140px; }
    .decision-table td.decision-ts {
      white-space: nowrap;
      font-variant-numeric: tabular-nums;
      color: var(--muted);
      font-size: 11px;
    }
    .decision-table td.decision-source {
      font-size: 11px;
      color: var(--muted);
      word-break: break-word;
    }
    .decision-table td.decision-text {
      max-width: 0;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
      line-height: 1.45;
    }
    .decision-pill {
      display: inline-block;
      padding: 2px 8px;
      border-radius: 999px;
      font-size: 10px;
      font-weight: 600;
      letter-spacing: 0.2px;
      border: 1px solid var(--border);
      white-space: nowrap;
    }
    .decision-pill.decision { color: #79c0ff; border-color: #388bfd66; background: #388bfd1a; }
    .decision-pill.resolution { color: #d2a8ff; border-color: #a371f766; background: #a371f71a; }
    .decision-pill.final { color: #7ee787; border-color: #3fb95066; background: #3fb9501a; }
    .decision-pill.locked { color: #ffa657; border-color: #d2992266; background: #d299221a; }
    .decision-pill.extracted { color: #e3b341; border-color: #d2992266; background: #d2992214; }
    .decision-pill.captured { color: var(--muted); border-color: var(--border); background: #15202c; }
    .list-row-hidden {
      display: none !important;
    }
    .list-pagination.hidden {
      display: none;
    }
    .decision-list-footer,
    .recent-turns-footer,
    .expandable-list-footer {
      margin-top: 10px;
      padding-top: 10px;
      border-top: 1px solid var(--border);
      display: flex;
      flex-direction: row;
      align-items: center;
      justify-content: space-between;
      gap: 12px;
      flex-wrap: nowrap;
      font-size: 12px;
      width: 100%;
    }
    .list-footer-left {
      display: flex;
      align-items: center;
      flex: 0 0 auto;
    }
    .list-footer-right {
      display: flex;
      align-items: center;
      justify-content: flex-end;
      gap: 10px;
      flex: 1 1 auto;
      min-width: 0;
      flex-wrap: nowrap;
    }
    .list-footer-meta {
      flex: 0 1 auto;
      min-width: 0;
      color: var(--muted);
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
      text-align: right;
    }
    .list-footer-left .btn {
      flex: 0 0 auto;
      white-space: nowrap;
    }
    .expandable-list-footer .pagination-bar.list-pagination {
      margin-top: 0;
      padding-top: 0;
      border-top: none;
      justify-content: flex-end;
      gap: 6px;
      flex: 0 0 auto;
    }
    .list-pagination .pagination-meta {
      display: none;
    }
    .list-pagination .pagination-controls {
      gap: 4px;
    }
    .list-pagination .pagination-btn {
      min-width: 32px;
      padding: 4px 8px;
      font-size: 11px;
    }
    @media (max-width: 720px) {
      .decision-list-footer,
      .recent-turns-footer,
      .expandable-list-footer {
        flex-wrap: wrap;
        gap: 8px;
      }
      .list-footer-left {
        flex: 1 1 100%;
      }
      .list-footer-right {
        flex: 1 1 100%;
        justify-content: space-between;
      }
    }
    .section-head {
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 8px;
      margin-bottom: 8px;
    }
    .section-head p {
      margin: 0;
      color: var(--muted);
      font-size: 12px;
      line-height: 1.45;
    }
    .section-intro {
      margin: -4px 0 10px;
      font-size: 12px;
      line-height: 1.45;
    }
    .overview-grid {
      display: grid;
      gap: 12px;
      grid-template-columns: repeat(3, minmax(0, 1fr));
    }
    .signal-card {
      background: linear-gradient(180deg, #13202d, #111b27);
      border: 1px solid var(--border);
      border-radius: 10px;
      padding: 14px;
      min-height: 138px;
    }
    .signal-top {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 8px;
      margin-bottom: 6px;
    }
    .signal-title {
      display: flex;
      align-items: center;
      gap: 6px;
    }
    .signal-title .mi {
      font-size: 21px;
      color: #b7d4f2;
    }
    .signal-label {
      font-size: 12px;
      color: var(--muted);
      text-transform: uppercase;
      letter-spacing: .35px;
    }
    .tooltip-label {
      position: relative;
      display: inline-block;
      cursor: help;
      border-bottom: 1px dotted #4a5f79;
      outline: none;
    }
    .tooltip-label::after {
      content: attr(data-tooltip);
      position: absolute;
      left: 0;
      bottom: calc(100% + 8px);
      min-width: 220px;
      max-width: 320px;
      background: #0f1a26;
      color: #d6e2ef;
      border: 1px solid var(--border);
      border-radius: 8px;
      padding: 8px 10px;
      font-size: 12px;
      font-weight: 500;
      font-family: Inter, "Segoe UI", Arial, sans-serif;
      line-height: 1.35;
      white-space: normal;
      box-shadow: var(--shadow);
      opacity: 0;
      pointer-events: none;
      transform: translateY(4px);
      transition: all .15s ease;
      z-index: 50;
    }
    .tooltip-label::before {
      content: "";
      position: absolute;
      left: 12px;
      bottom: calc(100% + 2px);
      border: 6px solid transparent;
      border-top-color: #0f1a26;
      opacity: 0;
      transition: opacity .15s ease;
      z-index: 51;
    }
    .tooltip-label:hover::after,
    .tooltip-label:hover::before,
    .tooltip-label:focus-visible::after,
    .tooltip-label:focus-visible::before {
      opacity: 1;
      transform: translateY(0);
    }
    .tooltip-label:focus-visible {
      border-bottom-color: #6ea6e5;
    }
    .signal-value {
      font-size: 19px;
      font-weight: 700;
      color: var(--text);
      margin-bottom: 6px;
    }
    .signal-hint {
      font-size: 13px;
      color: var(--muted);
      line-height: 1.48;
    }
    .pill {
      display: inline-flex;
      align-items: center;
      border: 1px solid var(--border);
      border-radius: 999px;
      padding: 2px 8px;
      font-size: 10px;
      font-weight: 700;
      text-transform: uppercase;
      letter-spacing: .35px;
      background: #101924;
    }
    .pill.ok { color: var(--ok); }
    .pill.warn { color: var(--warn); }
    .pill.critical { color: var(--critical); }
    .pill.info { color: var(--info); }
    .metric-grid {
      display: grid;
      gap: 12px;
      grid-template-columns: repeat(3, minmax(0, 1fr));
    }
    .metric-card {
      background: var(--panel-soft);
      border: 1px solid var(--border);
      border-radius: 10px;
      padding: 14px;
      min-height: 128px;
    }
    .metric-card .label {
      font-size: 12px;
      color: var(--muted);
      margin-bottom: 8px;
      text-transform: uppercase;
      letter-spacing: .35px;
    }
    .metric-card .value {
      font-size: 24px;
      line-height: 1;
      font-weight: 700;
      color: var(--accent);
    }
    .metric-card .sub { margin-top: 8px; font-size: 13px; color: var(--muted); line-height: 1.45; }
    .metric-card-wide {
      grid-column: 1 / -1;
      min-height: auto;
    }
    .metric-card-wide .value {
      font-size: 24px;
      line-height: 1;
      letter-spacing: 0;
      word-break: normal;
      overflow-wrap: anywhere;
    }
    .metric-value-inline {
      display: inline-flex;
      align-items: center;
      gap: 8px;
      flex-wrap: wrap;
    }
    .metric-value-inline .reason-code {
      display: inline-block;
    }
    .metric-value-inline .info-tip {
      font-size: 17px;
      color: #9bbbe0;
      border-bottom: none;
      line-height: 1;
      transform: translateY(1px);
    }
    .metric-card-wide .sub {
      margin-top: 10px;
      font-size: 14px;
      line-height: 1.5;
      color: #c7d5e4;
      word-break: break-word;
    }
    .playbook-grid {
      display: grid;
      gap: 14px;
      grid-template-columns: repeat(auto-fit, minmax(280px, 1fr));
    }
    .playbook-card {
      background: linear-gradient(180deg, #122030, #101a26);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 14px;
    }
    .playbook-card.info { border-color: #2b4865; }
    .playbook-card.warn { border-color: #5c4a25; }
    .playbook-card.critical { border-color: #5f2a2a; }
    .playbook-head {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 8px;
      margin-bottom: 10px;
    }
    .playbook-title {
      display: flex;
      align-items: center;
      gap: 9px;
    }
    .playbook-title .mi {
      font-size: 21px;
      color: #b7d4f2;
    }
    .playbook-head h3 {
      margin: 0;
      font-size: 15px;
      font-weight: 700;
      line-height: 1.32;
    }
    .playbook-text, .playbook-verify {
      margin: 0 0 10px;
      font-size: 12px;
      color: #cdd8e4;
      line-height: 1.55;
    }
    .cta-row {
      display: flex;
      gap: 10px;
      flex-wrap: wrap;
      margin-top: 4px;
      margin-bottom: 12px;
      align-items: flex-start;
    }
    .cta-note {
      font-size: 11px;
      color: var(--muted);
      line-height: 1.45;
      padding-top: 2px;
    }
    .btn {
      border: 1px solid var(--border);
      border-radius: 8px;
      padding: 7px 12px;
      font-size: 12px;
      line-height: 1.25;
      font-weight: 700;
      cursor: pointer;
      background: #0e1825;
      color: #d7e3ef;
    }
    .btn.ghost:hover { background: #132133; }
    .playbook-details summary {
      font-size: 12px;
      color: var(--muted);
      cursor: pointer;
      margin-bottom: 8px;
      line-height: 1.45;
    }
    .playbook-details[open] summary {
      color: #cbd8e4;
    }
    .playbook-details pre {
      margin-top: 6px;
    }
    .playbook-verify {
      margin-top: 8px;
    }
    .layout-2col {
      display: grid;
      grid-template-columns: 1fr 1fr;
      gap: 12px;
    }
    @media (max-width: 1100px) {
      .layout-2col { grid-template-columns: 1fr; }
    }
    @media (max-width: 1220px) {
      .overview-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
      .metric-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
      .runtime-strip { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    }
    @media (max-width: 760px) {
      .overview-grid { grid-template-columns: 1fr; }
      .metric-grid { grid-template-columns: 1fr; }
      .runtime-strip { grid-template-columns: 1fr; }
      .topline-actions { width: 100%; justify-content: flex-start; }
      .subtitle .meta-sep { display: none; }
      .subtitle .meta-block { width: 100%; }
      .subtitle .meta-path { max-width: 100%; }
    }
    @media (max-width: 980px) {
      .footer-top { flex-direction: column; align-items: flex-start; }
      .footer-meta { gap: 8px; }
    }
    @media (max-width: 560px) {
      .footer-links { width: 100%; }
      .footer-link { width: 100%; justify-content: center; }
    }
    .muted { color: var(--muted); }
    table {
      width: 100%;
      border-collapse: collapse;
      font-size: 12px;
    }
    .recent-turns-wrap {
      max-height: 380px;
      overflow: auto;
      border: 1px solid var(--border);
      border-radius: 8px;
    }
    .recent-turns-wrap.expanded {
      max-height: 860px;
    }
    .recent-turns-table {
      table-layout: fixed;
      width: 100%;
    }
    .recent-turns-table th:nth-child(1) { width: 118px; }
    .recent-turns-table th:nth-child(2) { width: 80px; }
    .recent-turns-table th:nth-child(3) { width: 100px; }
    .recent-turns-table td.turn-ts {
      white-space: nowrap;
      line-height: 1.35;
    }
    .turn-ts-main {
      display: block;
      font-size: 12px;
      font-weight: 600;
      color: var(--text);
      font-variant-numeric: tabular-nums;
    }
    .turn-ts-sub {
      display: block;
      margin-top: 2px;
      font-size: 10px;
      color: var(--muted);
      font-variant-numeric: tabular-nums;
    }
    .recent-turns-table td.turn-text {
      max-width: 0;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }
    .turn-row.hidden { display: none; }
    th, td {
      border-bottom: 1px solid var(--border);
      padding: 9px 7px;
      text-align: left;
      vertical-align: top;
      line-height: 1.5;
    }
    th { color: var(--muted); font-weight: 600; }
    ul { margin: 0; padding-left: 18px; }
    pre {
      margin: 0;
      background: #0a131d;
      border: 1px solid var(--border);
      border-radius: 8px;
      padding: 10px;
      font-size: 12px;
      color: #c9d1d9;
      max-height: 320px;
      overflow: auto;
      white-space: pre-wrap;
      word-break: break-word;
      line-height: 1.4;
      scrollbar-color: #3a4a5f #101924;
    }
    *::-webkit-scrollbar {
      width: 10px;
      height: 10px;
    }
    *::-webkit-scrollbar-track {
      background: #101924;
      border-radius: 999px;
    }
    *::-webkit-scrollbar-thumb {
      background: #3a4a5f;
      border-radius: 999px;
      border: 2px solid #101924;
    }
    *::-webkit-scrollbar-thumb:hover {
      background: #4a5f79;
    }
    code {
      font-family: Consolas, "Courier New", monospace;
      font-size: 12px;
      color: #c9d1d9;
    }
    .ok { color: var(--ok); }
    .warn { color: var(--warn); }
    .critical { color: var(--critical); }
    .footer {
      margin-top: 12px;
    }
    .footer-shell {
      border: 1px solid var(--border);
      border-radius: 14px;
      background: linear-gradient(180deg, #101a25, #0e1620);
      box-shadow: var(--shadow);
      padding: 13px 15px;
    }
    .footer-top {
      display: flex;
      justify-content: space-between;
      gap: 14px;
      align-items: flex-start;
      flex-wrap: wrap;
    }
    .footer-brand {
      min-width: 240px;
      max-width: 760px;
    }
    .footer-title {
      display: inline-flex;
      align-items: center;
      gap: 7px;
      color: #d7e4f1;
      font-size: 13px;
      font-weight: 700;
      letter-spacing: .2px;
    }
    .footer-desc {
      margin-top: 6px;
      color: var(--muted);
      font-size: 12px;
      line-height: 1.45;
    }
    .footer-links {
      display: grid;
      grid-auto-flow: column;
      gap: 8px;
      align-items: center;
    }
    .footer-link {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      padding: 6px 11px;
      background: #0f1823;
      border: 1px solid #2a3d53;
      border-radius: 999px;
      color: #b9d8ff;
      text-decoration: none;
      font-size: 12px;
      font-weight: 600;
    }
    .footer-link:hover {
      background: #142337;
      color: #d8e9ff;
      border-color: #3b5672;
    }
    .footer-meta {
      margin-top: 11px;
      padding-top: 10px;
      border-top: 1px solid #223246;
      display: flex;
      justify-content: flex-start;
      align-items: center;
      gap: 10px;
      color: var(--muted);
      font-size: 11px;
      letter-spacing: .2px;
      flex-wrap: wrap;
    }
    .footer-meta .meta-inline {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      flex-wrap: wrap;
      line-height: 1.4;
    }
    .footer-meta .meta-divider {
      color: #4f6278;
      font-size: 11px;
      line-height: 1;
      transform: translateY(-1px);
    }
    .footer-meta .meta-k {
      color: #93a8bf;
      font-size: 10px;
      letter-spacing: .35px;
      text-transform: uppercase;
      font-weight: 600;
    }
    .footer-meta .meta-v {
      color: #d4e4f4;
      font-weight: 600;
      font-size: 11px;
    }
    .mi {
      font-family: "Material Icons Round";
      font-size: 18px;
      line-height: 1;
      vertical-align: middle;
      color: #9bbbe0;
      user-select: none;
    }
    .mi.small { font-size: 16px; }
    .toast {
      position: fixed;
      right: 18px;
      bottom: 18px;
      z-index: 9999;
      background: #0f1a26;
      border: 1px solid var(--border);
      color: #d2deea;
      border-radius: 8px;
      padding: 8px 10px;
      font-size: 12px;
      opacity: 0;
      transform: translateY(6px);
      transition: all .2s ease;
      pointer-events: none;
    }
    .toast.show {
      opacity: 1;
      transform: translateY(0);
    }
    .console-nav {
      display: flex;
      flex-wrap: wrap;
      gap: 8px;
      margin-bottom: 12px;
      padding: 10px;
      background: var(--panel);
      border: 1px solid var(--border);
      border-radius: 12px;
      box-shadow: var(--shadow);
    }
    .console-nav-btn {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      padding: 8px 12px;
      border-radius: 999px;
      border: 1px solid var(--border);
      background: #101924;
      color: #c7d5e4;
      font-size: 12px;
      font-weight: 600;
      cursor: pointer;
      transition: all .15s ease;
    }
    .console-nav-btn:hover,
    .console-nav-btn:focus-visible {
      background: #142337;
      color: #e6edf3;
      border-color: #3b5672;
      outline: none;
    }
    .console-nav-btn.active {
      background: #1a3550;
      border-color: #4f79a8;
      color: #d8e9ff;
    }
    .console-page { display: none; }
    .console-page.active { display: block; }
    .page-summary-grid {
      display: grid;
      gap: 12px;
      grid-template-columns: repeat(4, minmax(0, 1fr));
      margin-bottom: 12px;
    }
    .page-summary-card {
      background: var(--panel-soft);
      border: 1px solid var(--border);
      border-radius: 10px;
      padding: 12px;
    }
    .page-summary-card .k {
      color: var(--muted);
      font-size: 11px;
      text-transform: uppercase;
      letter-spacing: .35px;
      margin-bottom: 4px;
    }
    .page-summary-card .v {
      font-size: 20px;
      font-weight: 700;
      color: var(--accent);
    }
    .page-summary-card .h {
      margin-top: 4px;
      font-size: 12px;
      color: var(--muted);
    }
    .token-visual-row { margin-top: 12px; }
    .token-stack-wrap {
      background: #101924;
      border: 1px solid var(--border);
      border-radius: 10px;
      padding: 12px;
    }
    .token-stack-title {
      font-size: 12px;
      color: var(--muted);
      margin-bottom: 8px;
      text-transform: uppercase;
      letter-spacing: .35px;
    }
    .token-stack-bar {
      display: flex;
      width: 100%;
      height: 14px;
      border-radius: 999px;
      overflow: hidden;
      background: #0d141d;
      border: 1px solid #243244;
    }
    .token-stack-seg { display: block; height: 100%; min-width: 2px; }
    .token-seg-input { background: #58a6ff; }
    .token-seg-output { background: #3fb950; }
    .token-seg-cache-read { background: #a371f7; }
    .token-seg-cache-write { background: #d29922; }
    .token-seg-empty { background: #243244; }
    .token-stack-legend,
    .token-capture-legend {
      display: flex;
      flex-wrap: wrap;
      gap: 8px 14px;
      margin-top: 8px;
      font-size: 11px;
      color: var(--muted);
    }
    .token-legend-swatch {
      display: inline-block;
      width: 10px;
      height: 10px;
      border-radius: 2px;
      margin-right: 4px;
      vertical-align: -1px;
    }
    .token-capture-meter {
      display: flex;
      width: 100%;
      height: 12px;
      border-radius: 999px;
      overflow: hidden;
      background: #0d141d;
      border: 1px solid #243244;
    }
    .token-capture-seg { display: block; height: 100%; min-width: 2px; }
    .token-capture-seg.reported { background: #3fb950; }
    .token-capture-seg.estimated { background: #d29922; }
    .token-capture-seg.legacy { background: #58a6ff; }
    .token-teaser-section {
      padding-top: 0;
    }
    .token-teaser {
      display: grid;
      grid-template-columns: minmax(0, 1.1fr) minmax(0, 1fr) auto;
      gap: 16px 20px;
      align-items: center;
      padding: 16px 18px;
      border-radius: 12px;
      border: 1px solid #2d4a68;
      background: linear-gradient(135deg, #101c2a 0%, #0f1824 55%, #121a28 100%);
      box-shadow: var(--shadow);
    }
    .token-teaser-kicker {
      display: flex;
      align-items: center;
      gap: 6px;
      font-size: 11px;
      text-transform: uppercase;
      letter-spacing: .35px;
      color: var(--muted);
      margin-bottom: 6px;
    }
    .token-teaser-hero {
      font-size: 32px;
      font-weight: 700;
      line-height: 1.1;
      color: var(--accent);
      font-variant-numeric: tabular-nums;
    }
    .token-teaser-subline {
      margin-top: 6px;
      font-size: 12px;
      color: var(--muted);
      line-height: 1.45;
    }
    .token-teaser-secondary {
      display: grid;
      gap: 8px;
      padding-left: 16px;
      border-left: 1px solid var(--border);
    }
    .token-teaser-stat {
      display: flex;
      flex-direction: column;
      gap: 2px;
    }
    .token-teaser-stat .k {
      font-size: 10px;
      text-transform: uppercase;
      letter-spacing: .3px;
      color: var(--muted);
    }
    .token-teaser-stat .v {
      font-size: 13px;
      font-weight: 600;
      color: #d4e4f4;
    }
    .token-teaser-note {
      font-size: 11px;
      color: var(--muted);
      line-height: 1.4;
    }
    .token-teaser-action {
      display: flex;
      flex-direction: column;
      align-items: flex-end;
      gap: 8px;
      min-width: 168px;
    }
    .token-teaser-cta {
      white-space: nowrap;
      background: #1a3550;
      border-color: #4f79a8;
      color: #e6edf3;
    }
    .token-teaser-cta:hover,
    .token-teaser-cta:focus-visible {
      background: #23486b;
      border-color: #6d9fd4;
    }
    .token-teaser-hint {
      font-size: 11px;
      color: var(--muted);
      text-align: right;
      line-height: 1.4;
      max-width: 200px;
    }
    .inline-link-btn {
      background: none;
      border: none;
      padding: 0;
      margin: 0;
      color: var(--accent);
      font-size: 11px;
      font-weight: 600;
      cursor: pointer;
      text-decoration: underline;
      text-underline-offset: 2px;
    }
    .inline-link-btn:hover,
    .inline-link-btn:focus-visible {
      color: #9ecaff;
      outline: none;
    }
    .token-page-lead {
      margin: 0 0 12px;
      padding: 10px 12px;
      border-radius: 8px;
      border: 1px solid var(--border);
      background: #101924;
      font-size: 12px;
      color: var(--muted);
      line-height: 1.45;
    }
    .token-leader-row { margin-bottom: 10px; }
    .token-leader-head {
      display: flex;
      justify-content: space-between;
      gap: 8px;
      font-size: 12px;
      margin-bottom: 4px;
    }
    .token-leader-name { color: #d3e1ef; }
    .token-leader-value { color: var(--accent); font-weight: 700; }
    .token-leader-track {
      height: 8px;
      border-radius: 999px;
      background: #0d141d;
      border: 1px solid #243244;
      overflow: hidden;
    }
    .token-leader-fill {
      display: block;
      height: 100%;
      background: linear-gradient(90deg, #3a78b8, #58a6ff);
    }
    .token-pill {
      display: inline-flex;
      align-items: center;
      padding: 2px 8px;
      border-radius: 999px;
      font-size: 11px;
      font-weight: 700;
      border: 1px solid var(--border);
      text-transform: lowercase;
    }
    .token-pill.reported { color: var(--ok); border-color: rgba(63,185,80,.35); background: rgba(63,185,80,.08); }
    .token-pill.estimated { color: var(--warn); border-color: rgba(210,153,34,.35); background: rgba(210,153,34,.08); }
    .token-pill.legacy { color: var(--info); border-color: rgba(88,166,255,.35); background: rgba(88,166,255,.08); }
    .token-pill.none { color: var(--muted); }
    .token-cell-total { display: block; font-weight: 700; color: var(--accent); }
    .token-cell-sub { display: block; font-size: 11px; color: var(--muted); }
    .token-ledger-table .turn-text { max-width: 280px; }
    .desc-cell {
      max-width: 420px;
      white-space: normal;
      line-height: 1.45;
    }
    .doc-table-link {
      color: #9fd0ff;
      text-decoration: none;
      font-weight: 600;
    }
    .doc-table-link:hover { color: #d8e9ff; }
    .paginated-wrap { margin-top: 8px; }
    .paginated-table tbody tr.paginated-hidden { display: none; }
    .pagination-bar {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
      flex-wrap: wrap;
      margin-top: 10px;
      padding-top: 8px;
      border-top: 1px solid var(--border);
    }
    .pagination-controls {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      flex-wrap: wrap;
    }
    .pagination-btn {
      padding: 5px 10px;
      border-radius: 8px;
      border: 1px solid var(--border);
      background: #101924;
      color: #c7d5e4;
      font-size: 12px;
      font-weight: 600;
      cursor: pointer;
    }
    .pagination-btn:hover:not(:disabled),
    .pagination-btn:focus-visible {
      background: #142337;
      border-color: #3b5672;
      outline: none;
    }
    .pagination-btn:disabled {
      opacity: 0.45;
      cursor: not-allowed;
    }
    .pagination-btn.active {
      background: #1a3550;
      border-color: #4f79a8;
      color: #d8e9ff;
    }
    .pagination-meta {
      color: var(--muted);
      font-size: 12px;
    }
    @media (max-width: 980px) {
      .page-summary-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
      .token-teaser {
        grid-template-columns: 1fr;
      }
      .token-teaser-secondary {
        padding-left: 0;
        border-left: none;
        padding-top: 8px;
        border-top: 1px solid var(--border);
      }
      .token-teaser-action {
        align-items: flex-start;
        min-width: 0;
      }
      .token-teaser-hint { text-align: left; max-width: none; }
    }
    @media (max-width: 640px) {
      .page-summary-grid { grid-template-columns: 1fr; }
    }
  </style>
</head>
<body>
  <div class="wrap">
    <div class="header">
      <div class="topline">
        <div>
          <div class="title-line">
            <span class="material-icons-round mi">hub</span>
            <h1 class="title">Continuity Console</h1>
          </div>
          <div class="subtitle">
            <span class="meta-block"><span class="meta-label">Project</span><span class="meta-value">$(Encode-Html $ProjectName)</span></span>
            <span class="meta-sep">|</span>
            <span class="meta-block"><span class="meta-label">Workspace</span><span class="meta-path" title="$(Encode-Html $Root)">$(Encode-Html $Root)</span></span>
            <span class="meta-sep">|</span>
            <span class="meta-block"><span class="meta-label">Generated</span><span>$(Encode-Html $GeneratedAt)</span></span>
            <span class="meta-sep">|</span>
            <span class="meta-block"><span class="meta-label">Refresh</span><span>$autoReloadLabelHtml</span></span>
          </div>
        </div>
        <div class="topline-actions">
          <div class="status-badge $($Health.className)"><span class="material-icons-round mi small">monitor_heart</span>Health: $(Encode-Html $Health.state)</div>
          <a class="btn ghost doc-link" href="$docsHrefHtml" target="_blank" rel="noopener"><span class="material-icons-round mi small">menu_book</span>Read Full Documentation</a>
        </div>
      </div>
      <div class="runtime-strip">
        <div class="runtime-chip state $runtimeClass"><span class="k">Runtime</span><span class="v"><span class="live-dot $runtimeClass"></span>$runtimeLabel</span><div class="hint">$runtimeHint | Last refresh: $runtimeAgeHtml</div></div>
        <div class="runtime-chip"><span class="k">Tokens (24h)</span><span class="v">$tokens24hHtml</span><div class="hint"><button type="button" class="inline-link-btn" data-goto-page="tokens">Open Token Usage tab</button></div></div>
        <div class="runtime-chip"><span class="k">Resource Usage</span><span class="v">$resourcesHtml MB</span><div class="hint">Approx .cursor continuity footprint</div></div>
        <div class="runtime-chip"><span class="k">Model Awareness</span><span class="v">$modelHtml</span><div class="hint">Switches detected: $modelSwitchHtml</div></div>
        <div class="runtime-chip"><span class="k">Context Efficiency</span><span class="v">$efficiencyLabel</span><div class="hint">Derived from reliability, freshness, and ingestion</div></div>
      </div>
      <div class="runtime-graph">
        <div class="g-title">Live activity (last 12h)</div>
        $activityBarsSafe
      </div>
      <div class="attention">
        <h2>System Heads-up</h2>
        <ul>
          $attentionHtml
        </ul>
      </div>
    </div>

    <nav class="console-nav" aria-label="Continuity Console pages">
      <button type="button" class="console-nav-btn active" data-page="overview"><span class="material-icons-round mi small">dashboard</span>Overview</button>
      <button type="button" class="console-nav-btn" data-page="tokens"><span class="material-icons-round mi small">data_usage</span>Token Usage</button>
      <button type="button" class="console-nav-btn" data-page="memory"><span class="material-icons-round mi small">folder_special</span>Memory Organization</button>
      <button type="button" class="console-nav-btn" data-page="kvcache"><span class="material-icons-round mi small">memory</span>KV Cache</button>
      <button type="button" class="console-nav-btn" data-page="skills"><span class="material-icons-round mi small">psychology</span>Agent Skills</button>
      <button type="button" class="console-nav-btn" data-page="docs"><span class="material-icons-round mi small">menu_book</span>Documentation</button>
    </nav>

    <div id="page-overview" class="console-page active" data-page="overview">
    <section class="section">
      <div class="section-head">
        <h2><span class="material-icons-round mi small">dashboard</span> <span class="tooltip-label" tabindex="0" data-tooltip="$tipSystemOverview">System Overview</span></h2>
        <p>Glance-friendly health and risk signals.</p>
      </div>
      <div class="overview-grid">
        $signalCardsHtml
      </div>
    </section>

    <div class="layout-2col">
      <section class="section">
        <div class="section-head">
          <h2><span class="material-icons-round mi small">analytics</span> <span class="tooltip-label" tabindex="0" data-tooltip="$tipCoreMetrics">Core Metrics</span></h2>
          <p>Most useful numbers first.</p>
        </div>
        <div class="metric-grid">
          <article class="metric-card"><div class="label"><span class="tooltip-label" tabindex="0" data-tooltip="$tipTurnCount">Turn Count</span></div><div class="value">$(Encode-Html ([string]$Status.turnCount))</div><div class="sub">Total captured turns.</div></article>
          <article class="metric-card"><div class="label"><span class="tooltip-label" tabindex="0" data-tooltip="$tipDataIntegrity">Data Integrity</span></div><div class="value"><span class="$(Encode-Html ([string]$DataIntegrity.state))">$(Encode-Html ([string]$DataIntegrity.label))</span></div><div class="sub">Meta: $(Encode-Html ([string]$DataIntegrity.metaTurnCount)) | Log: $(Encode-Html ([string]$DataIntegrity.logEntryCount)) | Delta: $(Encode-Html ([string]$DataIntegrity.delta))</div></article>
          <article class="metric-card"><div class="label"><span class="tooltip-label" tabindex="0" data-tooltip="$tipTurnsSinceRefresh">Turns Since Refresh</span></div><div class="value">$(Encode-Html ([string]$Status.turnsSinceRefresh))</div><div class="sub">Unrefreshed turns.</div></article>
          <article class="metric-card"><div class="label"><span class="tooltip-label" tabindex="0" data-tooltip="$tip24hTurns">24h Turns</span></div><div class="value">$(Encode-Html ([string]$Activity24h.total))</div><div class="sub">Last 24h conversation traffic.</div></article>
          <article class="metric-card"><div class="label"><span class="tooltip-label" tabindex="0" data-tooltip="$tip24hActorSplit">24h User / Assistant</span></div><div class="value">$(Encode-Html ([string]$Activity24h.user)) / $(Encode-Html ([string]$Activity24h.assistant))</div><div class="sub">Actor split.</div></article>
          <article class="metric-card"><div class="label"><span class="tooltip-label" tabindex="0" data-tooltip="$tip24hDecisions">24h Decisions Added</span></div><div class="value">$(Encode-Html ([string]$Decisions24h))</div><div class="sub">Decision velocity.</div></article>
          <article class="metric-card metric-card-wide"><div class="label"><span class="tooltip-label" tabindex="0" data-tooltip="$tipRefreshMetadata">Refresh Metadata</span></div><div class="value metric-value-inline"><span class="reason-code">$(Encode-Html $refreshReasonDisplay)</span><span class="material-icons-round mi small tooltip-label info-tip" tabindex="0" data-tooltip="$tipRefreshReasonCode">info</span></div><div class="sub">Last updated: $(Encode-Html ([string]$Status.lastRefreshIso))</div></article>
        </div>
      </section>
      <section class="section">
        <h2><span class="material-icons-round mi small">table_view</span> <span class="tooltip-label" tabindex="0" data-tooltip="$tipArtifactHealth">Artifact Health (Detailed)</span></h2>
        <table>
          <thead><tr><th>Artifact</th><th>Path</th><th>Status</th></tr></thead>
          <tbody>
            $artifactRows
          </tbody>
        </table>
      </section>
    </div>

    $tokenOverviewTeaserHtml

    <div class="layout-2col">
      <section class="section">
        <h2><span class="material-icons-round mi small">summarize</span> <span class="tooltip-label" tabindex="0" data-tooltip="$tipCurrentHandoff">Current Handoff Snapshot</span></h2>
        <pre>$handoffEscaped</pre>
      </section>
      <section class="section">
        <h2><span class="material-icons-round mi small">bug_report</span> <span class="tooltip-label" tabindex="0" data-tooltip="$tipHookErrors">Hook Errors</span></h2>
        <pre>$errorsEscaped</pre>
      </section>
    </div>

    <section class="section">
      <h2><span class="material-icons-round mi small">gavel</span> <span class="tooltip-label" tabindex="0" data-tooltip="$tipLockedDecisions">Latest Locked Decisions</span></h2>
      <p class="muted section-intro">When, type, model, source, and decision summary. Hover the Decision column for full text.</p>
      <div id="decision-list-wrap" class="decision-list-wrap">
        <table class="decision-table">
          <thead><tr><th>When</th><th>Type</th><th>Model</th><th>Source</th><th>Decision</th></tr></thead>
          <tbody>
            $decisionHtml
          </tbody>
        </table>
      </div>
      $decisionToggleHtml
    </section>

    <section class="section">
      <h2><span class="material-icons-round mi small">history</span> <span class="tooltip-label" tabindex="0" data-tooltip="$tipRecentTurns">Recent Turns</span></h2>
      <p class="muted section-intro">Readable message text and compact local time. Hover a row's Text cell for the full message.</p>
      <div id="recent-turns-wrap" class="recent-turns-wrap">
        <table class="recent-turns-table">
          <thead><tr><th>Timestamp</th><th>Role</th><th>Model</th><th>Tokens</th><th>Capture</th><th>Source</th><th>Text</th></tr></thead>
          <tbody>
            $turnRows
          </tbody>
        </table>
      </div>
      $turnToggleHtml
    </section>

    <section class="section">
      <div class="section-head">
        <h2><span class="material-icons-round mi small">construction</span> <span class="tooltip-label" tabindex="0" data-tooltip="$tipTroubleshootCenter">Troubleshoot Center</span></h2>
        <p>Guided playbooks with heads-up and clear terminal actions.</p>
      </div>
      <div class="playbook-grid">
        $playbookCardsHtml
      </div>
    </section>
    </div>

    <div id="page-tokens" class="console-page" data-page="tokens">
      <p class="token-page-lead"><strong>Canonical token analytics.</strong> All detailed token charts, capture quality, leaderboards, and the per-turn ledger live here. The Overview tab shows only a short summary to avoid repeating the same metrics.</p>
      <section class="section">
        <div class="section-head">
          <h2><span class="material-icons-round mi small">data_usage</span> <span class="tooltip-label" tabindex="0" data-tooltip="$tipTokenUsage">Token Usage</span></h2>
          <p>$tokenQualityLabelHtml</p>
        </div>
        <div class="page-summary-grid">
          <article class="page-summary-card"><div class="k">Lifetime Combined</div><div class="v">$tokensTotalHtml</div><div class="h">Input: $tokenInputLifetimeHtml | Output: $tokenOutputLifetimeHtml | Cache read: $tokenCacheReadHtml</div></article>
          <article class="page-summary-card"><div class="k">Last 24 Hours</div><div class="v">$tokens24hHtml</div><div class="h">Input: $tokenInput24hHtml | Output: $tokenOutput24hHtml</div></article>
          <article class="page-summary-card"><div class="k">User / Assistant Split</div><div class="v">$tokenUserHtml / $tokenAssistantHtml</div><div class="h">Avg/turn: $tokenAvgHtml combined</div></article>
          <article class="page-summary-card"><div class="k">Cache Share</div><div class="v">$tokenCacheShareHtml%</div><div class="h">Read: $tokenCacheReadHtml | Write: $tokenCacheWriteHtml</div></article>
        </div>
      </section>

      <div class="layout-2col">
        <section class="section">
          <div class="section-head"><h2><span class="material-icons-round mi small">stacked_bar_chart</span> Token Breakdown</h2><p>Input, output, and cache token composition.</p></div>
          $tokenLifetimeBarHtml
          <div style="margin-top:14px;">$token24hBarHtml</div>
        </section>
        <section class="section">
          <div class="section-head"><h2><span class="material-icons-round mi small">verified</span> Capture Quality</h2><p>How turns were measured: provider-reported vs estimated vs legacy parsed.</p></div>
          $tokenCaptureMeterHtml
          <div class="metric-grid" style="margin-top:14px;">
            <article class="metric-card"><div class="label">Reported Turns</div><div class="value">$tokenReportedHtml</div><div class="sub">IDE/agent supplied usage fields.</div></article>
            <article class="metric-card"><div class="label">Estimated Turns</div><div class="value">$tokenEstimatedHtml</div><div class="sub">Char-length fallback when usage missing.</div></article>
            <article class="metric-card"><div class="label">Legacy Parsed</div><div class="value">$tokenLegacyHtml</div><div class="sub">Recovered from JSON embedded in text.</div></article>
          </div>
        </section>
      </div>

      <section class="section">
        <div class="section-head"><h2><span class="material-icons-round mi small">show_chart</span> Token Activity (last 12h)</h2><p>Combined tokens per 15-minute bucket from captured turns.</p></div>
        <div class="runtime-graph">$tokenBarsSafe</div>
      </section>

      <div class="layout-2col">
        <section class="section">
          <div class="section-head"><h2><span class="material-icons-round mi small">psychology</span> By Model</h2><p>Combined tokens grouped by model name when available.</p></div>
          $tokenModelLeaderHtml
        </section>
        <section class="section">
          <div class="section-head"><h2><span class="material-icons-round mi small">devices</span> By Runtime</h2><p>Cursor, Claude Code, Codex, Ollama, and other detected sources.</p></div>
          $tokenRuntimeLeaderHtml
        </section>
      </div>

      <section class="section">
        <div class="section-head"><h2><span class="material-icons-round mi small">receipt_long</span> Token Ledger</h2><p>Per-turn token detail from the continuity turn log.</p></div>
        <div class="paginated-wrap" data-page-size="15">
          <table class="paginated-table token-ledger-table">
            <thead><tr><th>Timestamp</th><th>Role</th><th>Model</th><th>Runtime</th><th>Capture</th><th>Input</th><th>Output</th><th>Cache Read</th><th>Cache Write</th><th>Total</th><th>Preview</th></tr></thead>
            <tbody>$tokenLedgerRows</tbody>
          </table>
          <div class="pagination-bar" data-pagination-for="tokens"></div>
        </div>
      </section>
    </div>

    <div id="page-memory" class="console-page" data-page="memory">
      <section class="section">
        <div class="section-head">
          <h2><span class="material-icons-round mi small">folder_special</span> Memory Organization</h2>
          <p>Inspect continuity memory zones, artifact files, and on-disk footprint.</p>
        </div>
        <div class="page-summary-grid">
          <article class="page-summary-card"><div class="k">Tracked Files</div><div class="v">$memoryCount</div><div class="h">Across agent-memory, memory, skills, rules, tools, hooks, and graph zones.</div></article>
          <article class="page-summary-card"><div class="k">Total Size</div><div class="v">$memoryBytesHtml</div><div class="h">Combined bytes for present memory artifacts.</div></article>
          <article class="page-summary-card"><div class="k">Active Zones</div><div class="v">$memoryZoneCount</div><div class="h">Zones with at least one present file.</div></article>
          <article class="page-summary-card"><div class="k">Project Root</div><div class="v" style="font-size:14px;">$(Encode-Html $ProjectName)</div><div class="h">Memory paths are relative to this workspace.</div></article>
        </div>
        <div class="paginated-wrap" data-page-size="12">
          <table class="paginated-table">
            <thead><tr><th>Zone</th><th>File</th><th>Path</th><th>Size</th><th>Modified</th><th>Status</th></tr></thead>
            <tbody>$memoryRows</tbody>
          </table>
          <div class="pagination-bar" data-pagination-for="memory"></div>
        </div>
      </section>
    </div>

    <div id="page-kvcache" class="console-page" data-page="kvcache">
      <section class="section">
        <div class="section-head">
          <h2><span class="material-icons-round mi small">memory</span> KV Cache</h2>
          <p>$kvEmptyHintHtml</p>
        </div>
        <div class="page-summary-grid">
          <article class="page-summary-card"><div class="k">Entries Parsed</div><div class="v">$kvEntriesHtml</div><div class="h">Assistant turns with token/cache metadata.</div></article>
          <article class="page-summary-card"><div class="k">Cache Read</div><div class="v">$kvReadHtml</div><div class="h">24h: $kvRead24hHtml tokens</div></article>
          <article class="page-summary-card"><div class="k">Cache Write</div><div class="v">$kvWriteHtml</div><div class="h">24h: $kvWrite24hHtml tokens</div></article>
          <article class="page-summary-card"><div class="k">Cache Share</div><div class="v">$kvHitRatioHtml%</div><div class="h">Input: $kvInputHtml | Output: $kvOutputHtml</div></article>
        </div>
        <div class="paginated-wrap" data-page-size="10">
          <table class="paginated-table">
            <thead><tr><th>Timestamp</th><th>Runtime</th><th>Model</th><th>Source</th><th>Input</th><th>Output</th><th>Cache Read</th><th>Cache Write</th></tr></thead>
            <tbody>$kvRows</tbody>
          </table>
          <div class="pagination-bar" data-pagination-for="kvcache"></div>
        </div>
      </section>
    </div>

    <div id="page-skills" class="console-page" data-page="skills">
      <section class="section">
        <div class="section-head">
          <h2><span class="material-icons-round mi small">psychology</span> Agent Skills</h2>
          <p>Skills discovered from project and hub SKILL.md files.</p>
        </div>
        <div class="page-summary-grid">
          <article class="page-summary-card"><div class="k">Skills Found</div><div class="v">$skillCount</div><div class="h">Includes .cursor/skills and skills/ roots.</div></article>
          <article class="page-summary-card"><div class="k">Project Skills</div><div class="v">$(Encode-Html ([string](@($SkillEntries | Where-Object { $_.source -eq 'Project' }).Count)))</div><div class="h">Installed in .cursor/skills.</div></article>
          <article class="page-summary-card"><div class="k">Hub Skills</div><div class="v">$(Encode-Html ([string](@($SkillEntries | Where-Object { $_.source -eq 'Hub' }).Count)))</div><div class="h">Available from skills/ in project root.</div></article>
          <article class="page-summary-card"><div class="k">Format</div><div class="v" style="font-size:14px;">SKILL.md</div><div class="h">Name and description parsed from frontmatter.</div></article>
        </div>
        <div class="paginated-wrap" data-page-size="8">
          <table class="paginated-table">
            <thead><tr><th>Source</th><th>Skill</th><th>Description</th><th>Path</th><th>Modified</th></tr></thead>
            <tbody>$skillRows</tbody>
          </table>
          <div class="pagination-bar" data-pagination-for="skills"></div>
        </div>
      </section>
    </div>

    <div id="page-docs" class="console-page" data-page="docs">
      <section class="section">
        <div class="section-head">
          <h2><span class="material-icons-round mi small">menu_book</span> Documentation</h2>
          <p>Product docs catalog with quick open links for this workspace.</p>
        </div>
        <div class="page-summary-grid">
          <article class="page-summary-card"><div class="k">Catalog Entries</div><div class="v">$docCount</div><div class="h">Known docs across hub, dashboard, and standalone.</div></article>
          <article class="page-summary-card"><div class="k">Available Now</div><div class="v">$docPresentCount</div><div class="h">Files present on disk in this project.</div></article>
          <article class="page-summary-card"><div class="k">Rich HTML</div><div class="v" style="font-size:14px;"><a class="doc-table-link" href="$docsHrefHtml" target="_blank" rel="noopener">Open</a></div><div class="h">Full Continuity Console presentation page.</div></article>
          <article class="page-summary-card"><div class="k">Index</div><div class="v" style="font-size:14px;">docs/INDEX.md</div><div class="h">Central documentation map for this hub.</div></article>
        </div>
        <div class="paginated-wrap" data-page-size="8">
          <table class="paginated-table">
            <thead><tr><th>Title</th><th>Audience</th><th>Topic</th><th>Path</th><th>Modified</th><th>Status</th><th>Open</th></tr></thead>
            <tbody>$docRows</tbody>
          </table>
          <div class="pagination-bar" data-pagination-for="docs"></div>
        </div>
      </section>
    </div>

    <div class="footer">
      <div class="footer-shell">
        <div class="footer-top">
          <div class="footer-brand">
            <div class="footer-title"><span class="material-icons-round mi small">auto_awesome</span>Continuity Console</div>
            <div class="footer-desc">Keep handoff context reliable across agent turns with transparent memory artifacts and guided troubleshooting.</div>
          </div>
          <div class="footer-links">
            <a class="footer-link" href="$docsHrefHtml" target="_blank" rel="noopener"><span class="material-icons-round mi small">menu_book</span>Documentation</a>
          </div>
        </div>
        <div class="footer-meta">
          <span class="meta-inline"><span class="meta-k">Version</span><span class="meta-v">$(Encode-Html $ConsoleVersion)</span></span>
          <span class="meta-divider">|</span>
          <span class="meta-inline"><span class="meta-k">Generated</span><span class="meta-v" title="Exact: $generatedExactHtml">$generatedRelativeHtml</span></span>
        </div>
      </div>
    </div>
  </div>
  <div id="copy-toast" class="toast">Command copied to clipboard.</div>
  <script>
    (function () {
      const toast = document.getElementById("copy-toast");
      function showToast(message) {
        if (!toast) return;
        toast.textContent = message;
        toast.classList.add("show");
        setTimeout(() => toast.classList.remove("show"), 1400);
      }

      async function copyText(text) {
        try {
          if (navigator.clipboard && navigator.clipboard.writeText) {
            await navigator.clipboard.writeText(text);
            return true;
          }
        } catch (_) {}
        const ta = document.createElement("textarea");
        ta.value = text;
        document.body.appendChild(ta);
        ta.select();
        try {
          document.execCommand("copy");
          document.body.removeChild(ta);
          return true;
        } catch (_) {
          document.body.removeChild(ta);
          return false;
        }
      }

      function bindCopyButtons(root = document) {
        root.querySelectorAll("[data-copy]").forEach((btn) => {
          if (btn.dataset.copyBound === "1") return;
          btn.dataset.copyBound = "1";
          btn.addEventListener("click", async () => {
            const cmd = btn.getAttribute("data-copy") || "";
            const ok = await copyText(cmd);
            showToast(ok ? "Command copied. Paste in terminal and run." : "Copy failed. Select command manually.");
          });
        });
      }

      function bindExpandablePaginatedSection(root, options) {
        const btn = root.getElementById(options.toggleId);
        const wrap = root.getElementById(options.wrapId);
        const pagination = root.getElementById(options.paginationId);
        const meta = root.getElementById(options.metaId);
        if (!wrap) return;
        let footer = null;
        if (wrap.nextElementSibling && wrap.nextElementSibling.classList.contains("expandable-list-footer")) {
          footer = wrap.nextElementSibling;
        } else if (wrap.parentElement) {
          footer = wrap.parentElement.querySelector(".expandable-list-footer");
        }
        if (!footer) return;

        const initialCount = Math.max(1, parseInt(footer.dataset.initialCount || "5", 10));
        const pageSize = Math.max(5, parseInt(footer.dataset.pageSize || "20", 10));
        const total = Math.max(0, parseInt(footer.dataset.total || "0", 10));
        const capNote = footer.dataset.capNote || "";
        const items = () => Array.from(wrap.querySelectorAll(options.itemSelector));
        let expanded = false;
        let currentPage = 1;

        function totalPages() {
          return Math.max(1, Math.ceil(total / pageSize));
        }

        function updateMeta() {
          if (!meta) return;
          if (!expanded) {
            const shown = Math.min(initialCount, total);
            meta.textContent = total > 0
              ? ("Showing " + shown + " of " + total + capNote)
              : "No entries yet";
            return;
          }
          const start = (currentPage - 1) * pageSize;
          const end = Math.min(total, start + pageSize);
          meta.textContent = "Showing " + (start + 1) + "-" + end + " of " + total + capNote + " | Page " + currentPage + " of " + totalPages();
        }

        function applyVisibility() {
          items().forEach((el) => {
            const index = parseInt(el.dataset.index || "0", 10);
            if (!expanded) {
              el.classList.toggle("list-row-hidden", index >= initialCount);
            } else {
              const start = (currentPage - 1) * pageSize;
              const end = start + pageSize;
              el.classList.toggle("list-row-hidden", index < start || index >= end);
            }
          });
          updateMeta();
        }

        function showPage(page) {
          currentPage = Math.min(Math.max(1, page), totalPages());
          applyVisibility();
          if (expanded && pagination) {
            renderPaginationBar(pagination, currentPage, totalPages(), showPage);
          }
        }

        if (btn) {
          if (btn.dataset.paginatedBound === "1") return;
          btn.dataset.paginatedBound = "1";
          btn.addEventListener("click", () => {
            expanded = btn.dataset.state !== "expanded";
            if (expanded) {
              wrap.classList.add("expanded");
              btn.dataset.state = "expanded";
              btn.textContent = "Show less";
              if (pagination) pagination.classList.remove("hidden");
              currentPage = 1;
              showPage(1);
            } else {
              wrap.classList.remove("expanded");
              btn.dataset.state = "collapsed";
              btn.textContent = "View more";
              if (pagination) {
                pagination.classList.add("hidden");
                pagination.innerHTML = "";
              }
              applyVisibility();
              wrap.scrollTop = 0;
            }
          });
        }

        applyVisibility();
      }

      function bindDecisionListToggle(root = document) {
        bindExpandablePaginatedSection(root, {
          toggleId: "decision-list-toggle",
          wrapId: "decision-list-wrap",
          paginationId: "decision-list-pagination",
          metaId: "decision-list-meta",
          itemSelector: ".decision-row.list-row"
        });
      }

      function bindRecentTurnsToggle(root = document) {
        bindExpandablePaginatedSection(root, {
          toggleId: "recent-turns-toggle",
          wrapId: "recent-turns-wrap",
          paginationId: "recent-turns-pagination",
          metaId: "recent-turns-meta",
          itemSelector: ".turn-row.list-row"
        });
      }

      function activateConsolePage(pageId, root = document, pushHash = true) {
        const validPages = ["overview", "tokens", "memory", "kvcache", "skills", "docs"];
        const target = validPages.includes(pageId) ? pageId : "overview";
        root.querySelectorAll(".console-nav-btn").forEach((btn) => {
          btn.classList.toggle("active", btn.dataset.page === target);
        });
        root.querySelectorAll(".console-page").forEach((panel) => {
          panel.classList.toggle("active", panel.dataset.page === target);
        });
        if (pushHash && window.location.hash.replace("#", "") !== target) {
          history.replaceState(null, "", "#" + target);
        }
      }

      function bindGotoPageButtons(root = document) {
        root.querySelectorAll("[data-goto-page]").forEach((btn) => {
          if (btn.dataset.gotoBound === "1") return;
          btn.dataset.gotoBound = "1";
          btn.addEventListener("click", () => {
            const page = btn.getAttribute("data-goto-page") || "overview";
            activateConsolePage(page, root, true);
            window.scrollTo({ top: 0, behavior: "smooth" });
          });
        });
      }

      function bindPageNav(root = document) {
        root.querySelectorAll(".console-nav-btn").forEach((btn) => {
          if (btn.dataset.navBound === "1") return;
          btn.dataset.navBound = "1";
          btn.addEventListener("click", () => {
            activateConsolePage(btn.dataset.page || "overview", root, true);
          });
        });
        bindGotoPageButtons(root);
        const hashPage = (window.location.hash || "").replace("#", "");
        if (hashPage) {
          activateConsolePage(hashPage, root, false);
        }
        window.addEventListener("hashchange", () => {
          const nextPage = (window.location.hash || "").replace("#", "");
          activateConsolePage(nextPage || "overview", root, false);
        });
      }

      function renderPaginationBar(bar, currentPage, totalPages, onChange) {
        bar.innerHTML = "";
        const controls = document.createElement("div");
        controls.className = "pagination-controls";

        const prev = document.createElement("button");
        prev.type = "button";
        prev.className = "pagination-btn";
        prev.textContent = "Prev";
        prev.disabled = currentPage <= 1;
        prev.addEventListener("click", () => onChange(currentPage - 1));
        controls.appendChild(prev);

        const maxButtons = 5;
        let start = Math.max(1, currentPage - 2);
        let end = Math.min(totalPages, start + maxButtons - 1);
        start = Math.max(1, end - maxButtons + 1);
        for (let page = start; page <= end; page++) {
          const pageBtn = document.createElement("button");
          pageBtn.type = "button";
          pageBtn.className = "pagination-btn" + (page === currentPage ? " active" : "");
          pageBtn.textContent = String(page);
          pageBtn.addEventListener("click", () => onChange(page));
          controls.appendChild(pageBtn);
        }

        const next = document.createElement("button");
        next.type = "button";
        next.className = "pagination-btn";
        next.textContent = "Next";
        next.disabled = currentPage >= totalPages;
        next.addEventListener("click", () => onChange(currentPage + 1));
        controls.appendChild(next);

        const meta = document.createElement("div");
        meta.className = "pagination-meta";
        meta.textContent = "Page " + currentPage + " of " + totalPages;

        bar.appendChild(meta);
        bar.appendChild(controls);
      }

      function bindPaginatedTables(root = document) {
        root.querySelectorAll(".paginated-wrap").forEach((wrap) => {
          if (wrap.dataset.paginationBound === "1") return;
          wrap.dataset.paginationBound = "1";

          const table = wrap.querySelector(".paginated-table");
          const bar = wrap.querySelector(".pagination-bar");
          if (!table || !bar) return;

          const rows = Array.from(table.querySelectorAll("tbody tr"));
          const pageSize = Math.max(1, parseInt(wrap.dataset.pageSize || "10", 10));
          if (rows.length === 0) {
            bar.innerHTML = "<div class='pagination-meta'>No rows to paginate.</div>";
            return;
          }

          let currentPage = 1;
          const totalPages = Math.max(1, Math.ceil(rows.length / pageSize));

          const showPage = (page) => {
            currentPage = Math.min(Math.max(1, page), totalPages);
            const start = (currentPage - 1) * pageSize;
            const end = start + pageSize;
            rows.forEach((row, index) => {
              row.classList.toggle("paginated-hidden", index < start || index >= end);
            });
            renderPaginationBar(bar, currentPage, totalPages, showPage);
          };

          showPage(1);
        });
      }

      let refreshInFlight = false;
      async function softRefresh() {
        if (refreshInFlight) return;
        refreshInFlight = true;
        try {
          const fetchUrl = window.location.pathname + "?_ts=" + Date.now();
          const response = await fetch(fetchUrl, { cache: "no-store" });
          if (!response.ok) return;
          const html = await response.text();
          const parser = new DOMParser();
          const nextDoc = parser.parseFromString(html, "text/html");
          const nextWrap = nextDoc.querySelector(".wrap");
          const currentWrap = document.querySelector(".wrap");
          const nextStyle = nextDoc.querySelector("head style");
          const currentStyle = document.querySelector("head style");
          if (nextStyle && currentStyle && nextStyle.textContent !== currentStyle.textContent) {
            currentStyle.textContent = nextStyle.textContent;
          }
          if (nextWrap && currentWrap) {
            const scrollY = window.scrollY;
            currentWrap.replaceWith(nextWrap);
            bindCopyButtons(document);
            bindDecisionListToggle(document);
            bindRecentTurnsToggle(document);
            bindPageNav(document);
            bindGotoPageButtons(document);
            bindPaginatedTables(document);
            window.scrollTo(0, scrollY);
          }
        } catch (_) {
          // Keep UI stable on transient refresh/read issues.
        } finally {
          refreshInFlight = false;
        }
      }

      bindCopyButtons(document);
      bindDecisionListToggle(document);
      bindRecentTurnsToggle(document);
      bindPageNav(document);
      bindGotoPageButtons(document);
      bindPaginatedTables(document);
      const autoReloadSec = $autoReloadSecSafe;
      if (autoReloadSec > 0) {
        window.setInterval(() => {
          if (document.visibilityState === "visible") {
            softRefresh();
          }
        }, autoReloadSec * 1000);
      }
    })();
  </script>
</body>
</html>
"@
}

function Export-Snapshot {
    param(
        [string]$DefaultBaseDir,
        [string]$MarkdownCandidatePath,
        [string]$HtmlCandidatePath,
        [string]$DashboardHtmlPath,
        [string]$MarkdownBody
    )

    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $defaultMdPath = Join-Path $DefaultBaseDir ("snapshots\continuity-snapshot-" + $stamp + ".md")
    $mdPath = if ([string]::IsNullOrWhiteSpace($MarkdownCandidatePath)) { $defaultMdPath } else { $MarkdownCandidatePath }
    $mdDir = Split-Path -Parent $mdPath
    if (-not (Test-Path $mdDir)) {
        New-Item -ItemType Directory -Path $mdDir -Force | Out-Null
    }
    Set-Content -Path $mdPath -Value $MarkdownBody -Encoding UTF8

    $resolvedHtmlPath = ""
    if (-not [string]::IsNullOrWhiteSpace($HtmlCandidatePath)) {
        $resolvedHtmlPath = $HtmlCandidatePath
        $htmlDir = Split-Path -Parent $resolvedHtmlPath
        if (-not (Test-Path $htmlDir)) {
            New-Item -ItemType Directory -Path $htmlDir -Force | Out-Null
        }
        Copy-Item -Path $DashboardHtmlPath -Destination $resolvedHtmlPath -Force
    }

    return [pscustomobject]@{
        markdownPath = $mdPath
        htmlPath = $resolvedHtmlPath
    }
}

$resolvedRoot = Resolve-ProjectRoot -InputPath $ProjectRoot
$projectName = Split-Path -Leaf $resolvedRoot
$dashboardHtml = Join-Path $PSScriptRoot "index.html"
$openedOnce = $false
$snapshotExported = $false
$iteration = 0

$exportMdResolved = Resolve-OutputPath -BasePath $resolvedRoot -CandidatePath $ExportMarkdownPath
$exportHtmlResolved = Resolve-OutputPath -BasePath $resolvedRoot -CandidatePath $ExportHtmlPath

do {
    $iteration++
    $generatedAt = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")

    $status = Invoke-ContinuityStatus -Root $resolvedRoot
    $artifactChecks = Get-ArtifactChecks -Root $resolvedRoot
    $missingRequired = @($artifactChecks | Where-Object { $_.required -and (-not $_.exists) }).Count

    $turnLogPath = Join-Path $resolvedRoot ".cursor\agent-memory\turn-log.ndjson"
    $turnEntries = Get-TurnEntries -TurnLogPath $turnLogPath
    $turnLogTotal = Get-CountSafe $turnEntries
    $recentTurns = Get-RecentTurns -Entries $turnEntries -Take 0
    if ((Get-CountSafe $recentTurns) -gt $MaxTurnRowsInDashboard) {
        $recentTurns = @($recentTurns | Select-Object -First $MaxTurnRowsInDashboard)
    }
    $activity24h = Get-TurnActivity24h -Entries $turnEntries
    $dataIntegrity = Get-DataIntegrityStatus -MetaTurnCount ([int]$status.turnCount) -LogEntryCount (Get-CountSafe $turnEntries)
    $tokenStats = Get-TokenUsageStats -Entries $turnEntries
    $tokenUsageSummary = Get-TokenUsageSummary -Entries $turnEntries -Status $status
    $resourceStats = Get-ResourceUsageStats -Root $resolvedRoot
    $runtimeState = Get-LiveRuntimeState -Status $status
    $modelInsights = Get-ModelInsights -Entries $turnEntries -Status $status
    $efficiency = Get-ContextEfficiency -Status $status -DataIntegrity $dataIntegrity -Activity24h $activity24h -RuntimeState $runtimeState -ModelInsights $modelInsights
    $activityBarsHtml = Build-HourlyBarsHtml -Series (Get-TimeBucketTurnSeries -Entries $turnEntries -Hours 12 -BucketMinutes 15)
    $tokenBarsHtml = Build-HourlyBarsHtml -Series (Get-TimeBucketTokenSeries -Entries $turnEntries -Hours 12 -BucketMinutes 15) -UnitLabel "token(s)"
    $tokenLedgerEntries = Get-TokenLedgerEntries -Entries $turnEntries

    $decisionPath = Join-Path $resolvedRoot ".cursor\agent-memory\decision-index.md"
    $decisionEntries = Get-DecisionEntries -DecisionIndexPath $decisionPath
    $decisions24h = Get-DecisionActivity24h -Entries $decisionEntries

    $handoffPath = Join-Path $resolvedRoot ".cursor\agent-memory\current-handoff.md"
    $errorsPath = Join-Path $resolvedRoot ".cursor\agent-memory\hook-errors.log"
    $handoffText = Read-FileSafe -Path $handoffPath -Default "(handoff file missing)"
    $errorsText = Read-FileSafe -Path $errorsPath -Default ""
    $hookErrorEntries = Get-HookErrorEntries -ErrorPath $errorsPath
    $hookErrors24h = Get-HookErrorActivity24h -Entries $hookErrorEntries

    $health = Get-HealthAssessment -ContinuityEnabled ([bool]$status.continuityEnabled) -MissingRequiredCount $missingRequired -RecentHookErrorCount $hookErrors24h
    $overviewSignals = Get-SystemOverviewSignals -Status $status -Health $health -Activity24h $activity24h -Decisions24h $decisions24h -MissingRequiredCount $missingRequired -HookErrors24h $hookErrors24h -DataIntegrity $dataIntegrity -TokenUsageSummary $tokenUsageSummary
    $playbookCards = Get-PlaybookCards -MissingRequiredCount $missingRequired -HookErrors24h $hookErrors24h -Activity24h $activity24h -Status $status
    $memoryItems = Get-MemoryOrganizationItems -Root $resolvedRoot
    $kvCacheStats = Get-KvCacheStats -Entries $turnEntries
    $kvCacheEntries = Get-KvCacheEntries -Entries $turnEntries
    $skillEntries = Get-AgentSkillEntries -Root $resolvedRoot
    $docEntries = Get-DocumentationEntries -Root $resolvedRoot -DashboardDir $PSScriptRoot

    $html = Build-DashboardHtml `
        -Root $resolvedRoot `
        -ProjectName $projectName `
        -GeneratedAt $generatedAt `
        -ConsoleVersion $ConsoleVersion `
        -AutoReloadSec $AutoReloadSec `
        -Status $status `
        -Health $health `
        -Activity24h $activity24h `
        -Decisions24h $decisions24h `
        -RecentTurns $recentTurns `
        -InitialVisibleTurns $RecentTurnCount `
        -DecisionEntries $decisionEntries `
        -InitialVisibleDecisions $RecentDecisionCount `
        -ExpandedListPageSize $ExpandedListPageSize `
        -TurnLogTotal $turnLogTotal `
        -HandoffText $handoffText `
        -HookErrorsText $errorsText `
        -DataIntegrity $dataIntegrity `
        -RuntimeState $runtimeState `
        -TokenStats $tokenStats `
        -TokenUsageSummary $tokenUsageSummary `
        -TokenBarsHtml $tokenBarsHtml `
        -TokenLedgerEntries $tokenLedgerEntries `
        -ResourceStats $resourceStats `
        -ModelInsights $modelInsights `
        -Efficiency $efficiency `
        -ActivityBarsHtml $activityBarsHtml `
        -ArtifactChecks $artifactChecks `
        -OverviewSignals $overviewSignals `
        -PlaybookCards $playbookCards `
        -MemoryItems $memoryItems `
        -KvCacheStats $kvCacheStats `
        -KvCacheEntries $kvCacheEntries `
        -SkillEntries $skillEntries `
        -DocEntries $docEntries
    Set-Content -Path $dashboardHtml -Value $html -Encoding UTF8

    Write-Output ("Continuity Console refreshed: " + $dashboardHtml)

    if ($ExportSnapshot -and (-not $snapshotExported)) {
        $snapshotMarkdown = Build-SnapshotMarkdown `
            -ProjectName $projectName `
            -Root $resolvedRoot `
            -GeneratedAt $generatedAt `
            -ConsoleVersion $ConsoleVersion `
            -Status $status `
            -Health $health `
            -Activity24h $activity24h `
            -Decisions24h $decisions24h `
            -DecisionEntries $decisionEntries `
            -RecentTurns $recentTurns `
            -ArtifactChecks $artifactChecks `
            -HookErrorsText $errorsText `
            -DataIntegrity $dataIntegrity `
            -OverviewSignals $overviewSignals `
            -PlaybookCards $playbookCards

        $exportResult = Export-Snapshot `
            -DefaultBaseDir $PSScriptRoot `
            -MarkdownCandidatePath $exportMdResolved `
            -HtmlCandidatePath $exportHtmlResolved `
            -DashboardHtmlPath $dashboardHtml `
            -MarkdownBody $snapshotMarkdown

        Write-Output ("Snapshot markdown exported: " + $exportResult.markdownPath)
        if (-not [string]::IsNullOrWhiteSpace($exportResult.htmlPath)) {
            Write-Output ("Snapshot html copy exported: " + $exportResult.htmlPath)
        }
        $snapshotExported = $true
    }

    if ($Open -and (-not $openedOnce)) {
        try {
            Start-Process $dashboardHtml | Out-Null
            $openedOnce = $true
        } catch {
            Write-Warning "Unable to auto-open browser. Open index.html manually."
        }
    }

    if (-not $Watch) { break }
    if ($MaxRefreshCount -gt 0 -and $iteration -ge $MaxRefreshCount) { break }

    Start-Sleep -Seconds $IntervalSec

    # Re-exec each watch cycle so dashboard script edits on disk take effect without manual restart.
    $watchArgs = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", $PSCommandPath,
        "-ProjectRoot", $resolvedRoot,
        "-AutoReloadSec", $AutoReloadSec,
        "-RecentTurnCount", $RecentTurnCount,
        "-RecentDecisionCount", $RecentDecisionCount,
        "-ExpandedListPageSize", $ExpandedListPageSize,
        "-MaxTurnRowsInDashboard", $MaxTurnRowsInDashboard,
        "-Watch",
        "-IntervalSec", $IntervalSec
    )
    if ($MaxRefreshCount -gt 0) {
        $remaining = $MaxRefreshCount - $iteration
        if ($remaining -le 0) { break }
        $watchArgs += @("-MaxRefreshCount", $remaining)
    }
    & powershell @watchArgs
    break
} while ($true)

