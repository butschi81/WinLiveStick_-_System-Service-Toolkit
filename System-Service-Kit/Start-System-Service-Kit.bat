@echo off
setlocal
set "SCRIPT=%~dp0System-Service-Kit.ps1"

if not exist "%SCRIPT%" (echo System-Service-Kit.ps1 wurde nicht gefunden:
    echo "%SCRIPT%"
    pause
    exit /b 1
)

rem Immer die native PowerShell verwenden (aus einem 32-Bit-Prozess heraus liegt die 64-Bit-Version unter Sysnative).
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"

start "" "%PS%" -NoLogo -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -STA -File "%SCRIPT%"
exit /b 0
