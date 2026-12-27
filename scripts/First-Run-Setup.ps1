# ==============================================================================
# scripts/First-Run-Setup.ps1
# One-time idempotent environment & Windows setup for AVA Smart Building.
# Automatically invoked on first Start-AVA.bat run, or runnable standalone.
# ==============================================================================

param(
    [switch]$Force
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Continue"

$scriptDir = $PSScriptRoot
$projectRoot = Split-Path -Parent $scriptDir
$markerPath = Join-Path $projectRoot "storage\.ava_first_run_done.json"

. (Join-Path $scriptDir "AvaNetworkHelper.ps1")

if (-not (Test-IsAdmin)) {
    Write-Host "[!] Elevating First-Run-Setup to Administrator..." -ForegroundColor Yellow
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($Force) { $argList += " -Force" }
    $proc = Start-Process powershell.exe -Verb RunAs -ArgumentList $argList -PassThru -Wait
    exit $proc.ExitCode
}

if ((Test-Path $markerPath) -and (-not $Force)) {
    Write-Host "[OK] First-Run-Setup already completed ($markerPath)." -ForegroundColor Green
    exit 0
}

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  AVA Smart Building - First-Run Setup (Windows)" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

# 1. Create required directories
Ensure-Dirs
$dockerDir = Join-Path $projectRoot "docker"
if (-not (Test-Path $dockerDir)) { New-Item -ItemType Directory -Path $dockerDir -Force | Out-Null }
Write-Host "[1/8] Verified folders: storage, backups, logs, config, docker" -ForegroundColor Green

# 2. Default config files (.env from .env.example if missing, network_config.json)
$envFile = Join-Path $projectRoot ".env"
$envExample = Join-Path $projectRoot ".env.example"
if (-not (Test-Path $envFile) -and (Test-Path $envExample)) {
    Copy-Item -Path $envExample -Destination $envFile
    Write-Host "[2/8] Created .env from .env.example (no existing .env overwritten)" -ForegroundColor Green
} else {
    Write-Host "[2/8] Preserved existing .env and verified config/network_config.json" -ForegroundColor Green
}
Get-AvaNetworkConfig | Out-Null

# 3. Python .venv & dependencies
$venvPython = Join-Path $projectRoot ".venv\Scripts\python.exe"
if (-not (Test-Path $venvPython)) {
    $sysPy = Get-Command python.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -ErrorAction SilentlyContinue
    if (-not $sysPy) { throw "Python 3.10+ not found on PATH. Install Python first." }
    Write-Host "[3/8] Creating .venv virtual environment..." -ForegroundColor Cyan
    & $sysPy -m venv (Join-Path $projectRoot ".venv")
}
$reqFile = Join-Path $projectRoot "requirements.txt"
$needInstall = $false
& $venvPython -c "import fastapi, uvicorn, dotenv, zeroconf, psutil, requests, httpx, google.genai" 2>$null
if ($LASTEXITCODE -ne 0) { $needInstall = $true }
if ($needInstall -and (Test-Path $reqFile)) {
    Write-Host "[3/8] Installing Python dependencies into .venv..." -ForegroundColor Cyan
    & $venvPython -m pip install -r $reqFile
} else {
    Write-Host "[3/8] Python .venv & all required packages are already present." -ForegroundColor Green
}

# 4. Initialize SQLite database, users, houses & logs schema
Write-Host "[4/8] Initializing SQLite database & default schema..." -ForegroundColor Cyan
try {
    $env:AVA_PROJECT_ROOT = $projectRoot
    & $venvPython -c "import os, sys; sys.path.insert(0, os.environ['AVA_PROJECT_ROOT']); from app.auth import ensure_users_file; from app.houses import list_houses; from app.logs_store import init_logs_schema; ensure_users_file(); list_houses(); init_logs_schema(); print('DB_INIT_OK')"
} catch {
    Write-Host "[!] Warning in step 4 (non-fatal): $($_.Exception.Message)" -ForegroundColor Yellow
}

# 5. Windows Defender Firewall rules (Domain/Private/Public) - non-fatal on warning
Write-Host "[5/8] Configuring Windows Firewall rules (TCP 8000, UDP 8001, UDP 5353, Python .venv)..." -ForegroundColor Cyan
try {
    Ensure-FirewallRules
} catch {
    Write-Host "[!] Warning in step 5 firewall setup (non-fatal, continuing): $($_.Exception.Message)" -ForegroundColor Yellow
}

# 6. Set active LAN/Wi-Fi connection profiles to Private & enable Network Discovery services
Write-Host "[6/8] Setting active LAN/Wi-Fi profiles to Private & enabling SSDP/FDResPub..." -ForegroundColor Cyan
foreach ($ad in (Get-PhysicalLanAdapters)) {
    if ($ad.Status -eq "Up") {
        try {
            Set-NetConnectionProfile -InterfaceIndex $ad.InterfaceIndex -NetworkCategory Private -ErrorAction SilentlyContinue
            Write-Host "      Profile=Private set on '$($ad.Name)'" -ForegroundColor Gray
        } catch {}
    }
}
foreach ($svcName in @("FDResPub", "SSDPSRV")) {
    $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
    if ($svc) {
        try {
            if ($svc.StartType -eq "Disabled") { Set-Service -Name $svcName -StartupType Manual -ErrorAction SilentlyContinue }
            if ($svc.Status -ne "Running") { Start-Service -Name $svcName -ErrorAction SilentlyContinue }
        } catch {}
    }
}

# 7. Windows Proxy/VPN settings are intentionally left untouched (never modify ProxyOverride/ProxyEnable/VPN adapters)
Write-Host "[7/8] Skipping Windows proxy/VPN registry changes (left untouched)." -ForegroundColor Green

# 8. Register Elevated Scheduled Tasks for boot/logon autostart & network control (non-fatal on warning)
Write-Host "[8/8] Registering Elevated Task Scheduler tasks..." -ForegroundColor Cyan
try {
    Ensure-ScheduledTasks
} catch {
    Write-Host "[!] Warning in step 8 Task Scheduler setup (non-fatal, continuing): $($_.Exception.Message)" -ForegroundColor Yellow
}

$donePayload = [ordered]@{
    completed_at = (Get-Date).ToString("o")
    hostname = $env:COMPUTERNAME
    version = "stage1-v2"
    configured_items = @(
        "folders (storage, backups, logs, config, docker)",
        "config/network_config.json & .env bootstrap",
        "python .venv & requirements.txt verification",
        "sqlite schema & default users/houses init",
        "firewall rules (TCP 8000, UDP 8001, UDP 5353 In/Out, Python .venv Profile=Any)",
        "network profile Private on active LAN/Wi-Fi + FDResPub/SSDPSRV",
        "windows proxy/VPN registry untouched",
        "Task Scheduler (AVA_SmartBuilding_Autostart & AVA_Network_Apply with Highest privileges)"
    )
}
$donePayload | ConvertTo-Json -Depth 4 | Set-Content -Path $markerPath -Encoding UTF8

Write-Host "`n[DONE] First-Run-Setup complete!" -ForegroundColor Green
