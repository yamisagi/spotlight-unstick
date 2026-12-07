@echo off
setlocal
echo Running Windows 11 Desktop Spotlight Fix...
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Fix-DesktopSpotlight.ps1" -Force
echo.
pause
