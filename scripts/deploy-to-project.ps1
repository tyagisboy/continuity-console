param(
    [Parameter(Mandatory = $true)]
    [string]$TargetProjectRoot,
    [switch]$Force,
    [ValidateSet("auto", "powershell", "python")]
    [string]$InitMode = "auto",
    [switch]$SkipInit
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Ensure-Dir([string]$Path) {
    if (-not (Test-Path $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

$hubRoot = Resolve-Path (Split-Path -Parent $PSScriptRoot)
$targetRoot = Resolve-Path $TargetProjectRoot

Write-Host "Continuity Console deploy"
Write-Host "  Hub:    $hubRoot"
Write-Host "  Target: $targetRoot"

$folders = @("Agent-Continuity-Dashboard", "Agent-Continuity-Standalone")
foreach ($folder in $folders) {
    $src = Join-Path $hubRoot $folder
    $dst = Join-Path $targetRoot $folder
    if (-not (Test-Path $src)) {
        throw "Missing hub folder: $src"
    }
    if ((Test-Path $dst) -and -not $Force) {
        Write-Host "  Skip (exists): $folder  (use -Force to overwrite)"
        continue
    }
    if (Test-Path $dst) {
        Remove-Item -Path $dst -Recurse -Force
    }
    Copy-Item -Path $src -Destination $targetRoot -Recurse -Force
    Write-Host "  Copied: $folder"
}

$rootFiles = @(
    "open-continuity-dashboard.ps1",
    "open-continuity-dashboard.cmd",
    "Start Continuity Console.cmd"
)
foreach ($file in $rootFiles) {
    $src = Join-Path $hubRoot $file
    if (-not (Test-Path $src)) { continue }
    Copy-Item -Path $src -Destination (Join-Path $targetRoot $file) -Force
    Write-Host "  Copied: $file"
}

if (-not $SkipInit) {
    $initScript = Join-Path $targetRoot "Agent-Continuity-Standalone\init-agent-continuity.ps1"
    if (-not (Test-Path $initScript)) {
        throw "Init script missing after copy: $initScript"
    }
    Write-Host "  Running init-agent-continuity ($InitMode)..."
    & powershell -NoProfile -ExecutionPolicy Bypass -File $initScript -TargetProjectRoot $targetRoot -Mode $InitMode -Force
    if ($LASTEXITCODE -ne 0) {
        throw "init-agent-continuity failed with exit code $LASTEXITCODE"
    }
}

$statusScript = Join-Path $targetRoot ".cursor\tools\continuity-status.ps1"
if (Test-Path $statusScript) {
    Write-Host ""
    Write-Host "--- continuity-status ---"
    & powershell -NoProfile -ExecutionPolicy Bypass -File $statusScript
}

Write-Host ""
Write-Host "Deploy complete. Open dashboard from target:"
Write-Host "  powershell -NoProfile -ExecutionPolicy Bypass -File `"$targetRoot\open-continuity-dashboard.ps1`""
