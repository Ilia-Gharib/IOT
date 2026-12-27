# ==============================================================================
# scripts/Start-AVA-Manager.ps1
# Orchestrates AVA startup with:
# - Unclean-shutdown recovery & original network backup
# - Automatic First-Run-Setup on fresh systems
# - Conflict-checked Static IP assignment + 30s connectivity verification
# - Docker HA (when ready), FastAPI Server, and Cloudflare Tunnel
# - Automatic clean restore of IP/DNS/DHCP on Ctrl+C, 'Q', or window close (X)
# ==============================================================================

param(
    [switch]$AutoStart,
    [switch]$RunSetup,
    [switch]$NoWait
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$scriptDir = $PSScriptRoot
$projectRoot = Split-Path -Parent $scriptDir
. (Join-Path $scriptDir "AvaNetworkHelper.ps1")
$ErrorActionPreference = "Continue"

if (-not (Test-IsAdmin)) {
    Write-Host "[!] Requesting Administrator privileges (UAC)..." -ForegroundColor Yellow
    $argStr = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($AutoStart) { $argStr += " -AutoStart" }
    if ($RunSetup) { $argStr += " -RunSetup" }
    if ($NoWait) { $argStr += " -NoWait" }
    $proc = Start-Process powershell.exe -Verb RunAs -ArgumentList $argStr -PassThru -Wait
    exit $proc.ExitCode
}

$script:ServerProc = $null
$script:TunnelProc = $null
$script:CleanupDone = $false

function Invoke-AvaCleanupAndRestore {
    if ($script:CleanupDone) { return }
    $script:CleanupDone = $true
    Write-Host "`n[!] Shutting down AVA and restoring original network settings..." -ForegroundColor Yellow

    if ($script:TunnelProc -and (-not $script:TunnelProc.HasExited)) {
        try { Stop-Process -Id $script:TunnelProc.Id -Force -ErrorAction SilentlyContinue } catch {}
    }
    $cfPidFile = Join-Path $scriptDir "cloudflared.pid"
    if (Test-Path $cfPidFile) {
        try {
            $cfPid = [int](Get-Content $cfPidFile -Raw).Trim()
            Stop-Process -Id $cfPid -Force -ErrorAction SilentlyContinue
        } catch {}
    }
    if ($script:ServerProc -and (-not $script:ServerProc.HasExited)) {
        try { Stop-Process -Id $script:ServerProc.Id -Force -ErrorAction SilentlyContinue } catch {}
    }

    try {
        $restored = Restore-AllNetworkSettings
        Write-Host "[OK] Network restored: $($restored -join '; ')" -ForegroundColor Green
    } catch {
        Write-Host "[!] Restore warning: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Register Win32 SetConsoleCtrlHandler so even clicking the window 'X' button triggers cleanup
$ctrlTypeDef = @"
using System;
using System.Runtime.InteropServices;
public static class AvaConsoleCtrl {
    public delegate bool HandlerRoutine(int dwCtrlType);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool SetConsoleCtrlHandler(HandlerRoutine Handler, bool Add);
}
"@
try {
    Add-Type -TypeDefinition $ctrlTypeDef -ErrorAction SilentlyContinue
    $script:CtrlHandler = [AvaConsoleCtrl+HandlerRoutine]{
        param($ctrlType)
        # 0=CTRL_C, 1=CTRL_BREAK, 2=CTRL_CLOSE, 5=CTRL_LOGOFF, 6=CTRL_SHUTDOWN
        if ($ctrlType -in 0, 1, 2, 5, 6) {
            Invoke-AvaCleanupAndRestore
        }
        return $false
    }
    [AvaConsoleCtrl]::SetConsoleCtrlHandler($script:CtrlHandler, $true) | Out-Null
} catch {}

Register-EngineEvent -SourceIdentifier PowerShell.Exiting -Action {
    Invoke-AvaCleanupAndRestore
} | Out-Null

try {
    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host "  AVA Smart Building Voice Gateway (Elevated Manager)" -ForegroundColor Cyan
    Write-Host "  Project Folder : $projectRoot" -ForegroundColor Gray
    Write-Host "  Reset Script   : $(Join-Path $projectRoot 'Reset-AVA.bat')" -ForegroundColor Gray
    Write-Host "==========================================================" -ForegroundColor Cyan

    # 1. Check for unclean shutdown from a previous crash/forced close
    try {
        Recover-IfUncleanShutdown | Out-Null
    } catch {
        Write-Host "[!] Non-fatal recovery warning: $($_.Exception.Message)" -ForegroundColor Yellow
    }

    # 2. Run First-Run-Setup automatically if needed (non-fatal warnings do not abort startup)
    $markerPath = Join-Path $projectRoot "storage\.ava_first_run_done.json"
    if ($RunSetup -or (-not (Test-Path $markerPath))) {
        Write-Host "[+] Running First-Run-Setup..." -ForegroundColor Cyan
        try {
            & (Join-Path $scriptDir "First-Run-Setup.ps1")
        } catch {
            Write-Host "[!] First-Run-Setup warning (continuing startup): $($_.Exception.Message)" -ForegroundColor Yellow
        }
    } elseif (-not (Get-NetFirewallRule -Name "AVA_Gateway_TCP_8000" -ErrorAction SilentlyContinue)) {
        Write-Host "[+] Missing AVA firewall rules detected; configuring Windows Firewall..." -ForegroundColor Cyan
        try {
            Ensure-FirewallRules
        } catch {
            Write-Host "[!] Firewall setup warning (continuing startup): $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }

    $cfg = Get-AvaNetworkConfig

    # 3. Backup current adapter settings & apply configured static IPs with 30s safety rollback
    Write-Host "[+] Backing up current network settings & applying AVA static IP config..." -ForegroundColor Cyan
    try {
        $applied = Apply-AvaNetworkConfig -SkipPrompts:$AutoStart
    } catch {
        Write-Host "[!] Network static IP warning (continuing with current adapter IP): $($_.Exception.Message)" -ForegroundColor Yellow
    }

    # 4. Stop any stale uvicorn process listening on server port
    $port = if ($cfg.server_port) { [int]$cfg.server_port } else { 8000 }
    $stale = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -ExpandProperty OwningProcess -Unique
    foreach ($spid in $stale) {
        if ($spid -gt 4) {
            Write-Host "[i] Stopping previous process on port $port (PID $spid)..." -ForegroundColor Yellow
            Stop-Process -Id $spid -Force -ErrorAction SilentlyContinue
        }
    }
    Start-Sleep -Milliseconds 500

    # 5. Start Docker Home Assistant containers if Docker daemon is ready (non-fatal)
    $dockerCmd = Get-Command docker -ErrorAction SilentlyContinue
    $composeFile = Join-Path $projectRoot "docker\docker-compose.yml"
    if ($dockerCmd -and (Test-Path $composeFile)) {
        $dockerReady = $false
        try {
            & cmd.exe /c "docker info >nul 2>&1"
            $dockerReady = ($LASTEXITCODE -eq 0)
        } catch {
            $dockerReady = $false
        }
        if ($dockerReady) {
            Write-Host "[+] Starting Home Assistant Docker containers..." -ForegroundColor Cyan
            try {
                & docker compose -f $composeFile up -d
            } catch {
                Write-Host "[!] Docker compose warning (non-fatal): $($_.Exception.Message)" -ForegroundColor Yellow
            }
        } else {
            Write-Host "[i] Docker daemon is not running yet; skipping HA containers." -ForegroundColor Yellow
        }
    }

    # 6. Start AVA FastAPI Server (.venv)
    $venvPython = Join-Path $projectRoot ".venv\Scripts\python.exe"
    $serverOutLog = Join-Path $projectRoot "logs\ava-server.log"
    $serverErrLog = Join-Path $projectRoot "logs\ava-server.err.log"
    Write-Host "[+] Starting AVA FastAPI Server on 0.0.0.0:$port..." -ForegroundColor Cyan
    $script:ServerProc = Start-Process -FilePath $venvPython `
        -ArgumentList "-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "$port" `
        -WorkingDirectory $projectRoot `
        -RedirectStandardOutput $serverOutLog `
        -RedirectStandardError $serverErrLog `
        -WindowStyle Hidden `
        -PassThru

    # 7. Start Cloudflare Tunnel if enabled
    if ($cfg.start_cloudflare_tunnel -ne $false) {
        $cfScript = Join-Path $scriptDir "start_cloudflare_tunnel.ps1"
        if (Test-Path $cfScript) {
            Write-Host "[+] Starting Cloudflare Tunnel watchdog..." -ForegroundColor Cyan
            $script:TunnelProc = Start-Process -FilePath "powershell.exe" `
                -ArgumentList "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$cfScript`"" `
                -WorkingDirectory $projectRoot `
                -WindowStyle Minimized `
                -PassThru
        }
    }

    # 8. Verify local /api/health
    $healthOk = $false
    for ($try = 1; $try -le 12; $try++) {
        Start-Sleep -Seconds 1
        if ($script:ServerProc.HasExited) {
            Write-Host "[!] AVA server exited prematurely. Check logs\ava-server.err.log" -ForegroundColor Red
            break
        }
        try {
            $resp = Invoke-RestMethod -Uri "http://127.0.0.1:$port/api/health" -TimeoutSec 2
            if ($resp.status -eq "healthy") {
                $healthOk = $true
                Write-Host "[OK] AVA Server healthy! LAN IPs: $($resp.lan_ips -join ', ') | Admin: http://$($resp.lan_ip):$port/admin" -ForegroundColor Green
                break
            }
        } catch {}
    }
    if (-not $healthOk) {
        Write-Host "[!] Server health endpoint did not respond yet; check logs\ava-server.err.log" -ForegroundColor Yellow
    }

    if ($NoWait) {
        Write-Host "[i] -NoWait specified; leaving server running (use Reset-AVA.bat to restore later)." -ForegroundColor Yellow
        $script:CleanupDone = $true
        exit 0
    }

    Write-Host "`n==========================================================" -ForegroundColor Green
    Write-Host "  AVA is RUNNING. Press Ctrl+C or close window to stop" -ForegroundColor Green
    Write-Host "  and automatically restore original IP/DNS/DHCP settings." -ForegroundColor Green
    Write-Host "==========================================================" -ForegroundColor Green

    while (-not $script:ServerProc.HasExited) {
        if ([Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq [ConsoleKey]::Q) {
                break
            }
        }
        Start-Sleep -Milliseconds 500
    }
} finally {
    Invoke-AvaCleanupAndRestore
}
