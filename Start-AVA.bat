@echo off
title AVA Smart Building Voice Gateway (Docker HA + Cloud + Local Wi-Fi)
cd /d "%~dp0"

echo ==========================================================
echo   Starting AVA Smart Building Infrastructure
echo ==========================================================

where docker >nul 2>&1
if %ERRORLEVEL%==0 (
    if exist "%~dp0docker\docker-compose.yml" (
        echo [+] Starting Home Assistant containers ^(Floor 1 :8124, Floor 2 :8125^)...
        docker compose -f "%~dp0docker\docker-compose.yml" up -d
    )
) else (
    echo [i] Docker CLI not on PATH; skipping HA container auto-start.
)

echo [+] Starting AVA FastAPI Server on 0.0.0.0:8000...
start "AVA FastAPI Server" cmd /k ".venv\Scripts\python.exe -m uvicorn app.main:app --host 0.0.0.0 --port 8000"
timeout /t 3 /nobreak >nul

echo [+] Starting Cloudflare Tunnel...
start "AVA Cloudflare Tunnel" powershell -ExecutionPolicy Bypass -File "%~dp0scripts\start_cloudflare_tunnel.ps1"

timeout /t 4 /nobreak >nul
echo [+] Testing Local /api/health...
.venv\Scripts\python.exe -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:8000/api/health', timeout=5).read().decode())"
pause
