@echo off
title AVA Smart Building - Reset & Restore Network
cd /d "%~dp0"

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [!] Requesting Administrator privileges ^(UAC^)...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Reset-AVA.ps1"
echo.
pause
exit /b %errorlevel%
