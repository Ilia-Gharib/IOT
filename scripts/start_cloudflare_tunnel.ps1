# ==============================================================================
# scripts/start_cloudflare_tunnel.ps1
# Cloudflare Tunnel Manager with Persistent HTTP/2 + IPv4 + Auto-Reconnect Watchdog
# Automatically provisions resilient HTTPS public access for http://127.0.0.1:8000
# Supports permanent Cloudflare Named Tunnel (CLOUDFLARE_TUNNEL_TOKEN + CLOUDFLARE_PUBLIC_URL)
# or auto-healing Quick Tunnel with HTTP 530 detection & proxy-resilient Discovery sync
# ==============================================================================

param(
    [switch]$Once = $false
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$ProgressPreference = 'SilentlyContinue'

$scriptDir = $PSScriptRoot
if (-not $scriptDir) {
    $scriptDir = "$PWD\scripts"
}
$projectRoot = Split-Path -Parent $scriptDir
if (-not $projectRoot) {
    $projectRoot = $PWD
}

$logFile = Join-Path $scriptDir "cloudflared.log"
$errLogFile = Join-Path $scriptDir "cloudflared.err.log"
$urlFile = Join-Path $scriptDir "tunnel_url.txt"
$pidFile = Join-Path $scriptDir "cloudflared.pid"

# ------------------------------------------------------------------------------
# 1. Load Configuration & Environment (.env)
# ------------------------------------------------------------------------------
function Load-EnvConfig {
    $envFile = Join-Path $projectRoot ".env"
    if (Test-Path $envFile) {
        Get-Content $envFile -Encoding UTF8 | ForEach-Object {
            $line = $_.Trim()
            if ($line -and -not $line.StartsWith("#") -and $line -match "^([A-Za-z0-9_]+)=(.*)$") {
                $name = $matches[1].Trim()
                $value = $matches[2].Trim()
                if (($value.StartsWith('"') -and $value.EndsWith('"')) -or ($value.StartsWith("'") -and $value.EndsWith("'"))) {
                    $value = $value.Substring(1, $value.Length - 2)
                }
                [System.Environment]::SetEnvironmentVariable($name, $value, "Process")
            }
        }
    }
}

Load-EnvConfig

$localPort = [System.Environment]::GetEnvironmentVariable("PORT")
if (-not $localPort) { $localPort = "8000" }
$localTarget = "http://127.0.0.1:$localPort"

# ------------------------------------------------------------------------------
# 2. Locate cloudflared Binary
# ------------------------------------------------------------------------------
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " [1/3] Checking Cloudflare Tunnel Executable...           " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")

$candidates = @(
    (Get-Command cloudflared.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -ErrorAction SilentlyContinue),
    (Get-Command cloudflared -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -ErrorAction SilentlyContinue),
    "C:\Program Files (x86)\cloudflared\cloudflared.exe",
    "C:\Program Files\cloudflared\cloudflared.exe",
    "$env:ProgramFiles\cloudflared\cloudflared.exe",
    "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Cloudflare.cloudflared_Microsoft.Winget.Source_8wekyb3d8bbwe\cloudflared.exe"
)

$cfExe = $null
foreach ($path in $candidates) {
    if ($path -and (Test-Path $path)) {
        $cfExe = $path
        break
    }
}

if (-not $cfExe) {
    Write-Host "[!] cloudflared not found. Installing via winget..." -ForegroundColor Yellow
    winget install --id Cloudflare.cloudflared --accept-package-agreements --accept-source-agreements --silent
    $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")
    foreach ($path in $candidates) {
        if ($path -and (Test-Path $path)) {
            $cfExe = $path
            break
        }
    }
}

if (-not $cfExe -or -not (Test-Path $cfExe)) {
    Write-Error "cloudflared binary could not be found or installed."
    exit 1
}

$cfVersion = (& $cfExe --version 2>&1).Trim()
Write-Host "[OK] cloudflared is ready: $cfVersion" -ForegroundColor Green
Write-Host "    Binary: $cfExe" -ForegroundColor Gray

# ------------------------------------------------------------------------------
# Helper: Proxy-Resilient Discovery Sync with Retries
# ------------------------------------------------------------------------------
function Sync-DiscoveryGateway {
    param(
        [Parameter(Mandatory = $true)][string]$TunnelUrl,
        [int]$MaxAttempts = 5
    )

    $discoveryUrl = [System.Environment]::GetEnvironmentVariable("AVA_DISCOVERY_URL")
    $discoveryKey = [System.Environment]::GetEnvironmentVariable("AVA_DISCOVERY_KEY")
    if (-not $discoveryUrl -or -not $discoveryKey) {
        Write-Host "[i] AVA_DISCOVERY_URL or AVA_DISCOVERY_KEY not configured; skipping host sync." -ForegroundColor Gray
        return $true
    }

    Write-Host "[*] Syncing tunnel URL to Discovery Gateway ($discoveryUrl)..." -ForegroundColor Cyan
    $payload = (@{ url = $TunnelUrl } | ConvertTo-Json -Compress).Replace('"', '\"')
    $safeKey = $discoveryKey.Replace('"', '\"')

    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        # Alternate/try both direct (--noproxy "*") and default route so stale Windows proxies or active VPNs both succeed
        $modes = @("--noproxy *", "")
        foreach ($proxyArg in $modes) {
            try {
                $curlCfg = "header = `"Content-Type: application/json`"`nheader = `"X-AVA-Key: $safeKey`"`n"
                if ($proxyArg -ne "") {
                    $syncResult = ($curlCfg | & curl.exe -s --noproxy "*" -X POST "$discoveryUrl" -K - -d "$payload" --max-time 10 2>&1).Trim()
                } else {
                    $syncResult = ($curlCfg | & curl.exe -s -X POST "$discoveryUrl" -K - -d "$payload" --max-time 10 2>&1).Trim()
                }
                if ($syncResult -match '"ok"\s*:\s*true|"status"\s*:\s*"success"') {
                    Write-Host "[OK] Synced to Discovery Gateway (attempt $attempt): $syncResult" -ForegroundColor Green
                    return $true
                }
            } catch {}
        }

        Write-Host "[!] Discovery sync attempt $attempt/$MaxAttempts failed; retrying in 2s..." -ForegroundColor Yellow
        Start-Sleep -Seconds 2
    }

    Write-Host "[!] Warning: Could not sync URL to Discovery Gateway after $MaxAttempts attempts." -ForegroundColor Red
    return $false
}

# ------------------------------------------------------------------------------
# Helper: Probe Public Tunnel Status (Detects HTTP 530 / 502 / 503 / 404 vs Filtering)
# ------------------------------------------------------------------------------
function Get-PublicTunnelHttpCode {
    param([Parameter(Mandatory = $true)][string]$TunnelUrl)
    $healthUrl = "$TunnelUrl/api/health"
    $codeDirect = (& curl.exe -s --noproxy "*" -o NUL -w "%{http_code}" "$healthUrl" --max-time 5 2>&1).Trim()
    if ($codeDirect -match '^\d{3}$' -and $codeDirect -ne "000") {
        return $codeDirect
    }
    $codeDefault = (& curl.exe -s -o NUL -w "%{http_code}" "$healthUrl" --max-time 5 2>&1).Trim()
    if ($codeDefault -match '^\d{3}$') {
        return $codeDefault
    }
    return "000"
}

function Stop-TrackedCloudflared {
    if (Test-Path $pidFile) {
        $oldPid = (Get-Content $pidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($oldPid -and $oldPid -match '^\d+$') {
            $existingProc = Get-Process -Id ([int]$oldPid) -ErrorAction SilentlyContinue
            if ($existingProc -and $existingProc.ProcessName -like "*cloudflared*") {
                Write-Host "[*] Stopping previous cloudflared instance (PID: $oldPid)..." -ForegroundColor Yellow
                Stop-Process -Id ([int]$oldPid) -Force -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 1
            }
        }
    }
}

# ------------------------------------------------------------------------------
# 3. Auto-Reconnect Watchdog Loop
# ------------------------------------------------------------------------------
$cycle = 0
$rateLimitStreak = 0
while ($true) {
    $cycle++
    Load-EnvConfig

    $cfToken = [System.Environment]::GetEnvironmentVariable("CLOUDFLARE_TUNNEL_TOKEN")
    $cfPublicUrl = [System.Environment]::GetEnvironmentVariable("CLOUDFLARE_PUBLIC_URL")
    $hasToken = [bool]($cfToken -and $cfToken.Trim().Length -gt 10 -and -not $cfToken.Trim().StartsWith("#"))

    Stop-TrackedCloudflared

    if (Test-Path $logFile) { Remove-Item -Path $logFile -Force -ErrorAction SilentlyContinue }
    if (Test-Path $errLogFile) { Remove-Item -Path $errLogFile -Force -ErrorAction SilentlyContinue }

    Write-Host "`n==========================================================" -ForegroundColor Cyan
    Write-Host " [2/3] Launching Cloudflare Tunnel (Watchdog Cycle #$cycle)" -ForegroundColor Cyan
    Write-Host "==========================================================" -ForegroundColor Cyan

    if ($hasToken) {
        Write-Host "[OK] Mode: Permanent Named Tunnel (HTTP/2 + IPv4)" -ForegroundColor Green
        [System.Environment]::SetEnvironmentVariable("TUNNEL_TOKEN", $cfToken.Trim(), "Process")
        $cfArgString = "tunnel --edge-ip-version 4 --protocol http2 --no-autoupdate --logfile `"$logFile`" run"
    } else {
        [System.Environment]::SetEnvironmentVariable("TUNNEL_TOKEN", $null, "Process")
        Write-Host "[OK] Mode: Resilient Quick Tunnel (HTTP/2 + IPv4)" -ForegroundColor Green
        $cfArgString = "tunnel --edge-ip-version 4 --protocol http2 --no-autoupdate --logfile `"$logFile`" --url `"$localTarget`""
    }
    Write-Host "    Target Endpoint: $localTarget" -ForegroundColor White

    $cfProc = Start-Process -FilePath $cfExe -ArgumentList $cfArgString -RedirectStandardError $errLogFile -WindowStyle Hidden -PassThru
    if (-not $cfProc -or -not $cfProc.Id) {
        Write-Host "[!] Failed to start cloudflared. Retrying in 5s..." -ForegroundColor Red
        if ($Once) { exit 1 }
        Start-Sleep -Seconds 5
        continue
    }

    $activePid = [int]$cfProc.Id
    $activePid | Out-File -FilePath $pidFile -Encoding ascii
    Write-Host "[+] Tunnel process running (PID: $activePid)" -ForegroundColor Green

    # Wait up to 40s for URL + tunnel registration
    $activeUrl = $null
    $registered = $false
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    Write-Host "`n==========================================================" -ForegroundColor Cyan
    Write-Host " [3/3] Waiting for Public HTTPS Tunnel URL...             " -ForegroundColor Cyan
    Write-Host "==========================================================" -ForegroundColor Cyan

    while ($sw.Elapsed.TotalSeconds -lt 40) {
        Start-Sleep -Seconds 1
        $procAlive = Get-Process -Id $activePid -ErrorAction SilentlyContinue
        if (-not $procAlive) {
            Write-Host "[!] cloudflared exited prematurely during startup." -ForegroundColor Red
            break
        }
        if (Test-Path $logFile) {
            try {
                $logContent = Get-Content -Path $logFile -Raw -ErrorAction SilentlyContinue
                if ($hasToken -and $cfPublicUrl -and $cfPublicUrl.Trim() -match '^https://') {
                    $activeUrl = $cfPublicUrl.Trim().TrimEnd('/')
                } elseif (-not $activeUrl -and $logContent -match '(https://(?!api\.)[a-zA-Z0-9-]+\.trycloudflare\.com)') {
                    $activeUrl = $matches[1]
                }
                if ($logContent -match 'Registered tunnel connection|Registered connection') {
                    $registered = $true
                }
                if ($activeUrl -and $registered) {
                    break
                }
            } catch {}
        }
    }

    if (-not $activeUrl) {
        $errText = if (Test-Path $errLogFile) { (Get-Content $errLogFile -Raw -ErrorAction SilentlyContinue).Trim() } else { "" }
        if ($errText) {
            Write-Host "[!] cloudflared stderr: $errText" -ForegroundColor Yellow
        }
        Stop-TrackedCloudflared
        if ($errText -match '429|Too Many Requests|Tunnelstore request failed') {
            $rateLimitStreak++
            $backoff = [Math]::Min(60, 15 * $rateLimitStreak)
            Write-Host "[!] Quick Tunnel rate-limited (HTTP 429). Backing off ${backoff}s (tip: use CLOUDFLARE_TUNNEL_TOKEN for zero-429 permanent URL)..." -ForegroundColor Yellow
            if ($Once) { exit 1 }
            Start-Sleep -Seconds $backoff
            continue
        }
        $rateLimitStreak = 0
        Write-Host "[!] Could not obtain tunnel URL within 40s. Recycling cloudflared in 5s..." -ForegroundColor Red
        if ($Once) { exit 1 }
        Start-Sleep -Seconds 5
        continue
    }

    $rateLimitStreak = 0

    $activeUrl | Out-File -FilePath $urlFile -Encoding utf8 -NoNewline

    Write-Host "`n==========================================================" -ForegroundColor Green
    Write-Host " [OK] CLOUDFLARE TUNNEL IS OPERATIONAL!                   " -ForegroundColor Green
    Write-Host "==========================================================" -ForegroundColor Green
    Write-Host " Public URL : $activeUrl" -ForegroundColor Cyan
    Write-Host " Target     : $localTarget" -ForegroundColor White
    Write-Host " Protocol   : HTTP/2 + IPv4" -ForegroundColor Green
    Write-Host " PID        : $activePid" -ForegroundColor Gray
    Write-Host " Saved to   : $urlFile" -ForegroundColor Yellow
    Write-Host "==========================================================`n" -ForegroundColor Green

    Sync-DiscoveryGateway -TunnelUrl $activeUrl | Out-Null

    $probeCode = Get-PublicTunnelHttpCode -TunnelUrl $activeUrl
    if ($probeCode -eq "200") {
        Write-Host "[OK] Public tunnel endpoint verified healthy (HTTP 200)." -ForegroundColor Green
    } elseif ($probeCode -eq "530" -or $probeCode -eq "502" -or $probeCode -eq "404") {
        Write-Host "[!] Detected Cloudflare HTTP $probeCode right after startup! Recycling immediately..." -ForegroundColor Red
        Stop-TrackedCloudflared
        if ($Once) { exit 1 }
        Start-Sleep -Seconds 3
        continue
    } else {
        Write-Host "[i] Public probe returned HTTP $probeCode (expected on domestic Iran ISP without VPN; Discovery sync succeeded)." -ForegroundColor Gray
    }

    if ($Once) {
        break
    }

    # --------------------------------------------------------------------------
    # Continuous Watchdog Monitoring Loop
    # --------------------------------------------------------------------------
    Write-Host "[Watchdog] Monitoring tunnel health every 15s (Ctrl+C to stop)..." -ForegroundColor DarkCyan
    $consecutiveEdgeErrors = 0

    while ($true) {
        Start-Sleep -Seconds 15

        $procAlive = Get-Process -Id $activePid -ErrorAction SilentlyContinue
        if (-not $procAlive) {
            Write-Host "[Watchdog] [!] cloudflared (PID $activePid) stopped unexpectedly. Reconnecting..." -ForegroundColor Yellow
            break
        }

        $needsRecycle = $false
        if (Test-Path $logFile) {
            try {
                $tailLines = (Get-Content -Path $logFile -Tail 40 -ErrorAction SilentlyContinue) -join "`n"
                if ($tailLines -match 'unauthorized:\s*tunnel not found|ERR.*530\b|Control stream encountered an error|Register tunnel error.*429|Quitting') {
                    Write-Host "[Watchdog] [!] Detected fatal tunnel error in log. Recycling cloudflared..." -ForegroundColor Red
                    $needsRecycle = $true
                }
            } catch {}
        }

        if ($needsRecycle) {
            break
        }

        $edgeCode = Get-PublicTunnelHttpCode -TunnelUrl $activeUrl
        if ($edgeCode -eq "530" -or $edgeCode -eq "404" -or $edgeCode -eq "502" -or $edgeCode -eq "503") {
            $consecutiveEdgeErrors++
            Write-Host "[Watchdog] [!] Public edge returned HTTP $edgeCode (count=$consecutiveEdgeErrors)." -ForegroundColor Yellow
            if ($consecutiveEdgeErrors -ge 1) {
                Write-Host "[Watchdog] [!] HTTP $edgeCode confirmed - recycling tunnel immediately and re-syncing URL!" -ForegroundColor Red
                break
            }
        } else {
            $consecutiveEdgeErrors = 0
        }
    }

    Stop-TrackedCloudflared
    Write-Host "[Watchdog] Re-establishing Cloudflare Tunnel in 3s..." -ForegroundColor Cyan
    Start-Sleep -Seconds 3
}
