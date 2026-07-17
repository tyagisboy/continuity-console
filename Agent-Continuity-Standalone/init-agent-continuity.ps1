param(
    [string]$TargetProjectRoot = ".",
    [ValidateSet("auto", "powershell", "python")]
    [string]$Mode = "auto",
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$toolRoot = Split-Path -Parent $PSCommandPath
$initScript = Join-Path $toolRoot "bin\ac-init.ps1"

if (-not (Test-Path $initScript)) {
    Write-Error "Missing bootstrap script: $initScript"
    exit 1
}

Write-Output "Initializing Agent Continuity (cross-IDE) in $TargetProjectRoot ..."
$argsList = @(
    "-NoProfile",
    "-ExecutionPolicy", "Bypass",
    "-File", $initScript,
    "-ProjectRoot", $TargetProjectRoot,
    "-Mode", $Mode
)
if ($Force) {
    $argsList += "-Force"
}
& powershell @argsList
if ($LASTEXITCODE -ne 0) {
    Write-Error "Bootstrap failed with exit code $LASTEXITCODE."
    exit $LASTEXITCODE
}

Write-Output ""
Write-Output "Install complete."
Write-Output "Run status:"
Write-Output "  powershell -NoProfile -ExecutionPolicy Bypass -File `".\bin\ac-status.ps1`" -ProjectRoot `"$TargetProjectRoot`""

