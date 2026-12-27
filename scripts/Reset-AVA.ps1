# ==============================================================================
# scripts/Reset-AVA.ps1
# Restores all network adapters from backup (or resets to DHCP), removes AVA
# firewall rules and Scheduled Tasks, stops AVA processes, and prints a report.
# ==============================================================================

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Continue"

$scriptDir = $PSScriptRoot
$projectRoot = Split-Path -Parent $scriptDir
. (Join-Path $scriptDir "AvaNetworkHelper.ps1")

if (-not (Test-IsAdmin)) {
    Write-Host "[!] Requesting Administrator privileges (UAC) for Reset-AVA..." -ForegroundColor Yellow
    $proc = Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -PassThru -Wait
    exit $proc.ExitCode
}

Write-Host "==========================================================" -ForegroundColor Yellow
Write-Host "  AVA Smart Building - Full Network & System Reset" -ForegroundColor Yellow
Write-Host "==========================================================" -ForegroundColor Yellow

# 1. Stop running AVA FastAPI / Cloudflare processes
$stoppedProcs = @()
$cfg = Get-AvaNetworkConfig
$port = if ($cfg.server_port) { [int]$cfg.server_port } else { 8000 }
$pids = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -ExpandProperty OwningProcess -Unique
foreach ($p in $pids) {
    if ($p -gt 4) {
        Stop-Process -Id $p -Force -ErrorAction SilentlyContinue
        $stoppedProcs += "Port $port PID=$p"
    }
}
$cfPidFile = Join-Path $scriptDir "cloudflared.pid"
if (Test-Path $cfPidFile) {
    try {
        $cfPid = [int](Get-Content $cfPidFile -Raw).Trim()
        Stop-Process -Id $cfPid -Force -ErrorAction SilentlyContinue
        $stoppedProcs += "cloudflared PID=$cfPid"
    } catch {}
}

# 2. Restore IP, DNS, DHCP, and Network Profiles from backup (or fallback to DHCP)
$restoredAdapters = Restore-AllNetworkSettings

# 3. Remove AVA Windows Firewall rules
$removedFirewall = Remove-AvaFirewallRules

# 4. Unregister AVA Scheduled Tasks
$removedTasks = Remove-AvaScheduledTasks

# 5. Clear first-run marker? Keep config/backups readable, clear active state only
$stateFile = Join-Path $projectRoot "storage\ava_network_state.json"
if (Test-Path $stateFile) { Remove-Item $stateFile -Force -ErrorAction SilentlyContinue }

Write-Host "`n==================== RESET REPORT ====================" -ForegroundColor Cyan
Write-Host ("Stopped Processes : " + ($(if ($stoppedProcs.Count) { $stoppedProcs -join ", " } else { "None running" })))
Write-Host ("Restored Adapters : " + ($(if ($restoredAdapters.Count) { $restoredAdapters -join ", " } else { "None" })))
Write-Host ("Removed Firewall  : " + ($(if ($removedFirewall.Count) { $removedFirewall -join ", " } else { "None found" })))
Write-Host ("Removed Tasks     : " + ($(if ($removedTasks.Count) { $removedTasks -join ", " } else { "None found" })))
Write-Host "======================================================`n" -ForegroundColor Cyan
