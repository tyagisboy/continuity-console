param(
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$githubRoot = Split-Path -Parent $PSCommandPath
$workspaceRoot = Split-Path -Parent $githubRoot
$aiProjectRoot = Join-Path $workspaceRoot "AI Project"

if (-not (Test-Path $aiProjectRoot)) {
    throw "AI Project folder not found: $aiProjectRoot"
}

$excludePatterns = @(
    ".cursor\agent-memory\turn-log.ndjson",
    ".cursor\agent-memory\hook-errors.log",
    ".cursor\agent-memory\meta.json",
    ".cursor\agent-memory\current-handoff.md",
    "Agent-Continuity-Dashboard\index.html",
    "Agent-Continuity-Dashboard\backups",
    "Agent-Continuity-Dashboard\snapshots",
    "knowledge",
    "TRANSFER-README.md",
    "releases\*.zip"
)

function Test-Excluded([string]$RelativePath) {
    $normalized = $RelativePath -replace '/', '\'
    foreach ($pattern in $excludePatterns) {
        if ($pattern -like '*\*') {
            $prefix = $pattern.TrimEnd('*').TrimEnd('\')
            if ($normalized -like "$prefix*") { return $true }
        }
        elseif ($normalized -ieq $pattern) {
            return $true
        }
    }
    return $false
}

function Sync-Directory([string]$SourceDir, [string]$DestDir, [string]$RelativePrefix = "") {
    if (-not (Test-Path $SourceDir)) { return }

    if (-not (Test-Path $DestDir)) {
        New-Item -ItemType Directory -Path $DestDir -Force | Out-Null
    }

    Get-ChildItem -Path $SourceDir -Force | ForEach-Object {
        $rel = if ($RelativePrefix) { Join-Path $RelativePrefix $_.Name } else { $_.Name }
        if (Test-Excluded $rel) {
            Write-Host "  Skip: $rel"
            return
        }

        $destPath = Join-Path $DestDir $_.Name
        if ($_.PSIsContainer) {
            Sync-Directory -SourceDir $_.FullName -DestDir $destPath -RelativePrefix $rel
        }
        else {
            $copy = $true
            if ((Test-Path $destPath) -and -not $Force) {
                $srcHash = (Get-FileHash $_.FullName -Algorithm SHA256).Hash
                $dstHash = (Get-FileHash $destPath -Algorithm SHA256).Hash
                if ($srcHash -eq $dstHash) { $copy = $false }
            }
            if ($copy) {
                Copy-Item -Path $_.FullName -Destination $destPath -Force
                Write-Host "  Sync: $rel"
            }
        }
    }
}

Write-Host "Syncing AI Project -> Github Package"
Write-Host "  Source: $aiProjectRoot"
Write-Host "  Target: $githubRoot"
Write-Host ""

# Top-level folders and files to mirror
$topFolders = @(
    "Agent-Continuity-Dashboard",
    "Agent-Continuity-Standalone",
    "docs",
    "scripts",
    "skills",
    "tools",
    "releases"
)
foreach ($folder in $topFolders) {
    $src = Join-Path $aiProjectRoot $folder
    $dst = Join-Path $githubRoot $folder
    if (Test-Path $src) {
        Write-Host "Folder: $folder"
        Sync-Directory -SourceDir $src -DestDir $dst -RelativePrefix $folder
    }
}

$rootFiles = @(
    "AGENTS.md",
    "open-continuity-dashboard.ps1",
    "open-continuity-dashboard.cmd",
    "Start Continuity Console.cmd"
)
foreach ($file in $rootFiles) {
    $src = Join-Path $aiProjectRoot $file
    if (-not (Test-Path $src)) { continue }
    $dst = Join-Path $githubRoot $file
    Copy-Item -Path $src -Destination $dst -Force
    Write-Host "  Sync: $file"
}

# Product readme (keep Github Package README.md for git workflow docs)
$productReadmeSrc = Join-Path $aiProjectRoot "README.md"
$productReadmeDst = Join-Path $githubRoot "PRODUCT-README.md"
if (Test-Path $productReadmeSrc) {
    Copy-Item -Path $productReadmeSrc -Destination $productReadmeDst -Force
    Write-Host "  Sync: PRODUCT-README.md (from AI Project README.md)"
}

# Publish offline .cursor templates (not live memory)
Write-Host "Folder: .cursor (templates from offline-assets)"
$cursorDst = Join-Path $githubRoot ".cursor"
if (Test-Path $cursorDst) {
    Remove-Item -Path $cursorDst -Recurse -Force
}
$offlineCursor = Join-Path $aiProjectRoot "Agent-Continuity-Standalone\offline-assets\cursor"
Copy-Item -Path $offlineCursor -Destination $cursorDst -Recurse -Force
Write-Host "  Sync: .cursor (seed templates)"

Write-Host ""
Write-Host "Sync complete. Review with: git -C `"$githubRoot`" status"
