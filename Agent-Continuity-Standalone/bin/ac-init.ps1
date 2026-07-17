param(
    [string]$ProjectRoot = ".",
    [ValidateSet("auto", "powershell", "python")]
    [string]$Mode = "auto",
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$toolRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$offlineAssetRoot = Join-Path $toolRoot "offline-assets\cursor"

function Test-PythonAvailable {
    $py = Get-Command python -ErrorAction SilentlyContinue
    if ($null -eq $py) {
        return $false
    }
    & cmd /c "python --version >nul 2>nul"
    return ($LASTEXITCODE -eq 0)
}

function Copy-OfflineAssets {
    param(
        [string]$TargetProjectRoot,
        [switch]$Overwrite
    )

    if (-not (Test-Path $offlineAssetRoot)) {
        throw "Offline assets not found: $offlineAssetRoot"
    }

    $targetCursorRoot = Join-Path $TargetProjectRoot ".cursor"
    if (-not (Test-Path $targetCursorRoot)) {
        New-Item -ItemType Directory -Path $targetCursorRoot -Force | Out-Null
    }

    $files = Get-ChildItem -Path $offlineAssetRoot -File -Recurse
    foreach ($src in $files) {
        $relative = $src.FullName.Substring($offlineAssetRoot.Length).TrimStart("\", "/")
        $dest = Join-Path $targetCursorRoot $relative
        $destDir = Split-Path -Parent $dest
        if (-not (Test-Path $destDir)) {
            New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        }
        if ((Test-Path $dest) -and (-not $Overwrite)) {
            continue
        }
        Copy-Item -Path $src.FullName -Destination $dest -Force
    }
}

function Invoke-PythonCli {
    param([string[]]$CliArgs)
    & python -m agent_continuity.cli @CliArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Python CLI failed with exit code $LASTEXITCODE. Ensure Python 3.10+ is installed and available on PATH."
    }
}

$resolvedProjectRoot = (Resolve-Path $ProjectRoot).Path
$pythonAvailable = Test-PythonAvailable
$resolvedMode = $Mode

if ($Mode -eq "auto") {
    $resolvedMode = if ($pythonAvailable) { "python" } else { "powershell" }
}

if (($resolvedMode -eq "python") -and (-not $pythonAvailable)) {
    throw "Python mode requested but Python is not available on PATH. Use -Mode powershell for offline mode."
}

Write-Output "Agent Continuity init mode: $resolvedMode"

if ($resolvedMode -eq "python") {
    Push-Location $toolRoot
    try {
        $forceArg = @()
        if ($Force) { $forceArg = @("--force") }
        Invoke-PythonCli -CliArgs (@("init", "--project-root", $resolvedProjectRoot) + $forceArg)
        Invoke-PythonCli -CliArgs (@("install-adapter", "--project-root", $resolvedProjectRoot, "--ide", "cursor") + $forceArg)
        Invoke-PythonCli -CliArgs (@("install-adapter", "--project-root", $resolvedProjectRoot, "--ide", "claude_code") + $forceArg)
        Invoke-PythonCli -CliArgs (@("install-adapter", "--project-root", $resolvedProjectRoot, "--ide", "codex_projects") + $forceArg)
        Invoke-PythonCli -CliArgs @("status", "--project-root", $resolvedProjectRoot)
    } finally {
        Pop-Location
    }
    exit 0
}

# PowerShell-only offline mode (no Python required)
Copy-OfflineAssets -TargetProjectRoot $resolvedProjectRoot -Overwrite:$Force

$statusScript = Join-Path $resolvedProjectRoot ".cursor\tools\continuity-status.ps1"
if (Test-Path $statusScript) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File $statusScript
}

Write-Output ""
Write-Output "Offline continuity installed successfully."
Write-Output "Hooks configured in .cursor/hooks.json."
Write-Output "Use .cursor/tools/continuity-status.ps1 to inspect health."

