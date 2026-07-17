param(
    [string]$ProjectRoot = ".",
    [ValidateSet("auto", "powershell", "python")]
    [string]$Mode = "auto",
    [switch]$AsJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$toolRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$resolvedProjectRoot = (Resolve-Path $ProjectRoot).Path

function Test-PythonAvailable {
    $py = Get-Command python -ErrorAction SilentlyContinue
    if ($null -eq $py) {
        return $false
    }
    & cmd /c "python --version >nul 2>nul"
    return ($LASTEXITCODE -eq 0)
}

function Invoke-PythonCli {
    param([string[]]$CliArgs)
    & python -m agent_continuity.cli @CliArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Python CLI failed with exit code $LASTEXITCODE. Ensure Python 3.10+ is installed and available on PATH."
    }
}

Push-Location $toolRoot
try {
    $pythonAvailable = Test-PythonAvailable
    $resolvedMode = $Mode
    if ($Mode -eq "auto") {
        $resolvedMode = if ($pythonAvailable) { "python" } else { "powershell" }
    }

    if (($resolvedMode -eq "python") -and (-not $pythonAvailable)) {
        throw "Python mode requested but Python is not available on PATH."
    }

    if ($resolvedMode -eq "python") {
        if ($AsJson) {
            Invoke-PythonCli -CliArgs @("status", "--project-root", $resolvedProjectRoot, "--as-json")
        } else {
            Invoke-PythonCli -CliArgs @("status", "--project-root", $resolvedProjectRoot)
        }
    } else {
        $statusScript = Join-Path $resolvedProjectRoot ".cursor\tools\continuity-status.ps1"
        if (-not (Test-Path $statusScript)) {
            throw "Offline status script not found: $statusScript"
        }
        $argsList = @(
            "-NoProfile",
            "-ExecutionPolicy", "Bypass",
            "-File", $statusScript
        )
        if ($AsJson) {
            $argsList += "-AsJson"
        }
        & powershell @argsList
        if ($LASTEXITCODE -ne 0) {
            throw "Offline status command failed with exit code $LASTEXITCODE"
        }
    }
} finally {
    Pop-Location
}

