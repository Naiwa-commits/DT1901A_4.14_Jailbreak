@echo off
setlocal
rem setup-device.cmd - double-clickable Windows launcher for setup-device.ps1.
rem Any arguments are passed to setup-device.ps1 (e.g. -Serial <serial>).
rem Set NOPAUSE=1 to suppress the end-of-run pause.

set "SCRIPT=%~dp0setup-device.ps1"
if not exist "%SCRIPT%" (
    echo ERROR: setup-device.ps1 not found next to this .cmd
    exit /b 1
)

set "PSEXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PSEXE%" set "PSEXE=powershell.exe"

"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
    echo [setup-device] OK
) else (
    echo [setup-device] FAILED ^(exit code %RC%^)
)

rem Keep the window open only when launched double-clicked (cmd /c).
if not defined NOPAUSE (
    echo %cmdcmdline% | find /i "/c" >nul
    if not errorlevel 1 pause
)
exit /b %RC%
