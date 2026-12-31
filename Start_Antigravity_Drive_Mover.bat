@echo off
setlocal DisableDelayedExpansion
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\menu.ps1" -Lang en
set "ADM_EXIT=%errorlevel%"
if not "%ADM_EXIT%"=="0" pause
exit /b %ADM_EXIT%
