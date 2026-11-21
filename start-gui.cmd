@echo off
setlocal
rem Launch the Windots WinForms GUI with PowerShell 7.
cd /d "%~dp0"

set "GUI=%~dp0windots-gui.ps1"
set "PWSH="

for /f "delims=" %%i in ('where pwsh 2^>nul') do (
    if not defined PWSH set "PWSH=%%i"
)
if not defined PWSH if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not defined PWSH if exist "%LOCALAPPDATA%\Microsoft\WindowsApps\pwsh.exe" set "PWSH=%LOCALAPPDATA%\Microsoft\WindowsApps\pwsh.exe"

if not defined PWSH (
    echo [ERROR] PowerShell 7 ^(pwsh^) was not found.
    echo Install it from https://aka.ms/powershell
    echo.
    pause
    exit /b 1
)

if not exist "%GUI%" (
    echo [ERROR] "%GUI%" was not found.
    echo.
    pause
    exit /b 1
)

"%PWSH%" -NoProfile -ExecutionPolicy Bypass -File "%GUI%" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
    echo [ERROR] windots-gui exited with code %RC%.
    pause
    exit /b %RC%
)
exit /b 0
