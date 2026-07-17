param(
    [switch]$Watch,
    [switch]$NoWatch,
    [ValidateRange(2, 3600)]
    [int]$IntervalSec = 5,
    [ValidateRange(0, 300)]
    [int]$AutoReloadSec = 5,
    [ValidateRange(0, 10000)]
    [int]$MaxRefreshCount = 0,
    [ValidateRange(5, 200)]
    [int]$RecentTurnCount = 20,
    [switch]$ExportSnapshot,
    [string]$ExportMarkdownPath = "",
    [string]$ExportHtmlPath = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$projectRoot = Split-Path -Parent $PSCommandPath
$dashboardRunner = Join-Path $projectRoot "Agent-Continuity-Dashboard\run-dashboard.ps1"

if (-not (Test-Path $dashboardRunner)) {
    throw "Dashboard runner not found at: $dashboardRunner"
}

$argsList = @(
    "-NoProfile",
    "-ExecutionPolicy", "Bypass",
    "-File", $dashboardRunner,
    "-ProjectRoot", $projectRoot,
    "-Open",
    "-AutoReloadSec", $AutoReloadSec,
    "-RecentTurnCount", $RecentTurnCount
)

$shouldWatch = $true
if ($NoWatch) { $shouldWatch = $false }
if ($Watch) { $shouldWatch = $true }

if ($shouldWatch) {
    $argsList += @("-Watch", "-IntervalSec", $IntervalSec)
    if ($MaxRefreshCount -gt 0) {
        $argsList += @("-MaxRefreshCount", $MaxRefreshCount)
    }
}

if ($ExportSnapshot) {
    $argsList += "-ExportSnapshot"
}
if (-not [string]::IsNullOrWhiteSpace($ExportMarkdownPath)) {
    $argsList += @("-ExportMarkdownPath", $ExportMarkdownPath)
}
if (-not [string]::IsNullOrWhiteSpace($ExportHtmlPath)) {
    $argsList += @("-ExportHtmlPath", $ExportHtmlPath)
}

Write-Output "Launching Continuity Console..."
& powershell @argsList
if ($LASTEXITCODE -ne 0) {
    throw "Dashboard launcher failed with exit code $LASTEXITCODE."
}
