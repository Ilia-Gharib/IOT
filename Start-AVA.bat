@echo off
title AVA Smart Building Voice Gateway
cd /d "%~dp0"

echo ==========================================================
echo   AVA Smart Building Voice Gateway
echo   Project Folder : %~dp0
echo   Reset Script   : %~dp0Reset-AVA.bat
echo ==========================================================
echo.

:: Auto-elevate via UAC if not running as Administrator
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [!] Requesting Administrator privileges ^(UAC^)...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Start-AVA-Manager.ps1" %*
set EXIT_CODE=%errorlevel%
if %EXIT_CODE% neq 0 (
    echo.
    echo [!] AVA Manager exited with code %EXIT_CODE%.
    pause
)
exit /b %EXIT_CODE%
