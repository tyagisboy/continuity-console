@echo off
setlocal

set "SCRIPT_DIR=%~dp0"
cd /d "%SCRIPT_DIR%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%open-continuity-dashboard.ps1" %*
if errorlevel 1 (
  echo.
  echo Dashboard launcher failed. Press any key to close.
  pause >nul
)

endlocal
