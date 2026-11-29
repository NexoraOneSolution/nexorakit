@echo off
setlocal
title NexoraKit - NexoraOne Solution

:: Check for Administrator privileges
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [NexoraKit] Requesting Administrator privileges...
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs -ArgumentList '%*'"
    exit /b
)

:: Launch Main.ps1 from the same directory
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\Main.ps1" %*
endlocal
