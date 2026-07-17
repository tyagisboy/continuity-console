@echo off
REM Double-click this file in File Explorer to open the Continuity Console for this project.
setlocal
title Continuity Console
cd /d "%~dp0"

echo.
echo  Starting Continuity Console...
echo  A browser window should open. Keep this window open while the dashboard refreshes.
echo  Close this window when you are finished.
echo.

call "%~dp0open-continuity-dashboard.cmd" %*
if errorlevel 1 (
  echo.
  echo  The launcher reported an error. See messages above.
  pause
)

endlocal
