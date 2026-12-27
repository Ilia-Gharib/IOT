# ==============================================================================
# scripts/AvaNetworkHelper.ps1
# Core Windows network management, backup/restore, conflict check, 30s safety
# rollback, firewall, profile, VPN LAN bypass, and Scheduled Task registration.
# Compatible with Windows PowerShell 5.1+.
# ==============================================================================

param(
    [ValidateSet("Status", "Backup", "ApplyConfig", "Restore", "RecoverUnclean", "CheckConflict", "SetupTasks", "RemoveTasks", "SetupFirewall", "RemoveFirewall")]
    [string]$Action = "Status",
    [string]$Mode = "",
    [string]$WifiIp = "",
    [string]$EthernetIp = "",
    [switch]$NonInteractive
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Stop"

$scriptDir = $PSScriptRoot
$projectRoot = Split-Path -Parent $scriptDir
$configPath = Join-Path $projectRoot "config\network_config.json"
$backupDir = Join-Path $projectRoot "backups"
$storageDir = Join-Path $projectRoot "storage"
$logsDir = Join-Path $projectRoot "logs"
$backupPath = Join-Path $backupDir "network_backup.json"
$statePath = Join-Path $storageDir "ava_network_state.json"

$TaskAutostartName = "AVA_SmartBuilding_Autostart"
$TaskNetApplyName = "AVA_Network_Apply"

function Ensure-Dirs {
    foreach ($d in @($backupDir, $storageDir, $logsDir, (Split-Path -Parent $configPath))) {
        if (-not (Test-Path $d)) {
            New-Item -ItemType Directory -Path $d -Force | Out-Null
        }
    }
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function PrefixLength-ToMask([int]$prefix) {
    if ($prefix -le 0 -or $prefix -gt 32) { return "255.255.255.0" }
    $maskInt = ([uint32]::MaxValue) -shl (32 - $prefix)
    $bytes = [BitConverter]::GetBytes([uint32]$maskInt)
    [Array]::Reverse($bytes)
    return ($bytes -join ".")
}

function Get-AvaNetworkConfig {
    Ensure-Dirs
    if (-not (Test-Path $configPath)) {
        $defaultCfg = [ordered]@{
            wifi_adapter = "Wi-Fi"
            ethernet_adapter = "Ethernet"
            wifi_static_ip = "192.168.1.230"
            ethernet_static_ip = "192.168.1.231"
            prefix_length = 24
            fallback_gateway = "192.168.1.1"
            fallback_dns = @("192.168.1.1", "1.1.1.1")
            verify_timeout_seconds = 30
            network_mode = "auto"
            set_private_profile = $true
            start_cloudflare_tunnel = $true
            server_port = 8000
        }
        $defaultCfg | ConvertTo-Json -Depth 5 | Set-Content -Path $configPath -Encoding UTF8
    }
    return (Get-Content -Path $configPath -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Get-PhysicalLanAdapters {
    $all = Get-NetAdapter -ErrorAction SilentlyContinue
    $out = @()
    foreach ($a in $all) {
        $desc = ($a.InterfaceDescription + " " + $a.Name).ToLowerInvariant()
        if ($desc -match "bluetooth|vethernet|hyper-v|vmware|virtualbox|arman|wintun|wireguard|windscribe|tunnel|tap|wsl|loopback|wi-fi direct") {
            continue
        }
        $kind = "other"
        if ($a.Name -match "Wi-Fi|WiFi|WLAN" -or $desc -match "wireless|wi-fi|802\.11") {
            $kind = "wifi"
        } elseif ($a.Name -match "Ethernet" -or $desc -match "ethernet|gbe|lan|realtek pcie|intel\(r\) ethernet") {
            $kind = "ethernet"
        }
        if ($kind -eq "other") { continue }
        $out += [PSCustomObject]@{
            Name = $a.Name
            InterfaceIndex = $a.InterfaceIndex
            Status = [string]$a.Status
            MacAddress = [string]$a.MacAddress
            Kind = $kind
            Description = [string]$a.InterfaceDescription
        }
    }
    return $out
}

function Capture-AdapterSnapshot($adapter) {
    $idx = $adapter.InterfaceIndex
    $ipIf = Get-NetIPInterface -InterfaceIndex $idx -AddressFamily IPv4 -ErrorAction SilentlyContinue
    $ips = @(Get-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notlike "169.254.*" -and $_.IPAddress -ne "127.0.0.1" } |
        ForEach-Object {
            [ordered]@{
                ip = $_.IPAddress
                prefix_length = [int]$_.PrefixLength
                prefix_origin = [string]$_.PrefixOrigin
            }
        })
    $gw = @(Get-NetRoute -InterfaceIndex $idx -DestinationPrefix "0.0.0.0/0" -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Sort-Object RouteMetric |
        Select-Object -ExpandProperty NextHop)
    $dns = @((Get-DnsClientServerAddress -InterfaceIndex $idx -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses)
    $profile = Get-NetConnectionProfile -InterfaceIndex $idx -ErrorAction SilentlyContinue

    return [ordered]@{
        name = $adapter.Name
        interface_index = [int]$idx
        kind = $adapter.Kind
        status = $adapter.Status
        mac = $adapter.MacAddress
        dhcp_enabled = if ($ipIf) { ([string]$ipIf.Dhcp -eq "Enabled") } else { $true }
        ipv4_addresses = $ips
        default_gateway = if ($gw.Count -gt 0 -and $gw[0] -ne "0.0.0.0") { [string]$gw[0] } else { "" }
        dns_servers = $dns
        network_category = if ($profile) { [string]$profile.NetworkCategory } else { "" }
    }
}

function Backup-NetworkState {
    param([switch]$ForceOverwrite)
    Ensure-Dirs
    if ((Test-Path $statePath) -and (-not $ForceOverwrite)) {
        try {
            $st = Get-Content -Path $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($st.active -eq $true -and (Test-Path $backupPath)) {
                Write-Host "[!] Active session state detected; preserving existing clean backup." -ForegroundColor Yellow
                return $backupPath
            }
        } catch {}
    }

    $adapters = Get-PhysicalLanAdapters
    $snapshots = @()
    foreach ($ad in $adapters) {
        $snapshots += (Capture-AdapterSnapshot $ad)
    }
    $payload = [ordered]@{
        captured_at = (Get-Date).ToString("o")
        hostname = $env:COMPUTERNAME
        adapters = $snapshots
    }
    $payload | ConvertTo-Json -Depth 6 | Set-Content -Path $backupPath -Encoding UTF8
    Write-Host "[OK] Saved network backup ($($snapshots.Count) adapters) -> $backupPath" -ForegroundColor Green
    return $backupPath
}

function Write-ActiveState([bool]$active, [string]$mode, [hashtable]$applied) {
    Ensure-Dirs
    if (-not $active) {
        if (Test-Path $statePath) {
            Remove-Item -Path $statePath -Force -ErrorAction SilentlyContinue
        }
        return
    }
    $st = [ordered]@{
        active = $true
        started_at = (Get-Date).ToString("o")
        mode = $mode
        applied = $applied
        backup_path = $backupPath
    }
    $st | ConvertTo-Json -Depth 6 | Set-Content -Path $statePath -Encoding UTF8
}

function Test-IpConflict {
    param(
        [string]$TargetIp,
        [int]$TargetIfIndex = -1
    )
    if ([string]::IsNullOrWhiteSpace($TargetIp)) {
        return [PSCustomObject]@{ Conflict = $false; Reason = ""; Suggestion = "" }
    }

    # If the target IP is already on this same adapter, it's not a conflict
    if ($TargetIfIndex -gt 0) {
        $ownIps = @(Get-NetIPAddress -InterfaceIndex $TargetIfIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty IPAddress)
        if ($ownIps -contains $TargetIp) {
            return [PSCustomObject]@{ Conflict = $false; Reason = "already_assigned"; Suggestion = $TargetIp }
        }
    }

    # Check if another local adapter on this PC holds the same IP
    $otherLocal = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -eq $TargetIp -and $_.InterfaceIndex -ne $TargetIfIndex }
    if ($otherLocal) {
        $alias = ($otherLocal | Select-Object -First 1).InterfaceAlias
        return [PSCustomObject]@{
            Conflict = $true
            Reason = "IP $TargetIp is already assigned locally to '$alias'"
            Suggestion = (Find-FreeLanIp -BaseIp $TargetIp -ExcludeIp $TargetIp)
        }
    }

    # Fast ICMP ping check (500ms)
    $pingOk = $false
    try {
        $pinger = New-Object System.Net.NetworkInformation.Ping
        $reply = $pinger.Send($TargetIp, 500)
        if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
            $pingOk = $true
        }
    } catch {}

    # ARP / Neighbor cache check
    $arpHit = $null
    try {
        $ownMacs = @(Get-NetAdapter -ErrorAction SilentlyContinue | ForEach-Object { ($_.MacAddress -replace "[:-]", "").ToUpperInvariant() })
        $neighbors = Get-NetNeighbor -IPAddress $TargetIp -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.State -in @("Reachable", "Stale", "Delay", "Probe") -and $_.LinkLayerAddress }
        foreach ($nb in $neighbors) {
            $mac = ($nb.LinkLayerAddress -replace "[:-]", "").ToUpperInvariant()
            if ($mac -and $mac -ne "000000000000" -and $mac -ne "FFFFFFFFFFFF" -and ($ownMacs -notcontains $mac)) {
                $arpHit = $nb.LinkLayerAddress
                break
            }
        }
    } catch {}

    if ($pingOk -or $arpHit) {
        $why = if ($pingOk -and $arpHit) { "Ping & ARP ($arpHit) responded" } elseif ($pingOk) { "Host responded to ICMP ping" } else { "ARP neighbor exists ($arpHit)" }
        return [PSCustomObject]@{
            Conflict = $true
            Reason = "IP $TargetIp conflict detected: $why"
            Suggestion = (Find-FreeLanIp -BaseIp $TargetIp -ExcludeIp $TargetIp)
        }
    }

    return [PSCustomObject]@{ Conflict = $false; Reason = "free"; Suggestion = $TargetIp }
}

function Find-FreeLanIp {
    param(
        [string]$BaseIp = "192.168.1.230",
        [string]$ExcludeIp = ""
    )
    $parts = $BaseIp.Split(".")
    if ($parts.Length -ne 4) { return "192.168.1.235" }
    $prefix = "$($parts[0]).$($parts[1]).$($parts[2])"
    $reserved = @("192.168.1.230", "192.168.1.231", "192.168.1.241", "192.168.1.242", $ExcludeIp)
    $candidates = @()
    $tasks = @()
    for ($last = 232; $last -le 249; $last++) {
        $cand = "$prefix.$last"
        if ($reserved -contains $cand) { continue }
        $candidates += $cand
        $p = New-Object System.Net.NetworkInformation.Ping
        $tasks += [PSCustomObject]@{ Ip = $cand; Pinger = $p; Task = $p.SendPingAsync($cand, 250) }
    }
    try {
        [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($tasks.Task), 450) | Out-Null
    } catch {}
    foreach ($item in $tasks) {
        try {
            if (-not $item.Task.IsCompleted -or $item.Task.Result.Status -ne [System.Net.NetworkInformation.IPStatus]::Success) {
                return $item.Ip
            }
        } catch {
            return $item.Ip
        } finally {
            $item.Pinger.Dispose()
        }
    }
    return "$prefix.239"
}

function Test-PrivateIpv4 {
    param([string]$IpStr)
    $ipObj = $null
    if ([string]::IsNullOrWhiteSpace($IpStr) -or -not [ipaddress]::TryParse($IpStr.Trim(), [ref]$ipObj)) {
        return $false
    }
    if ($ipObj.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) {
        return $false
    }
    $bytes = $ipObj.GetAddressBytes()
    return ($bytes[0] -eq 10) -or ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) -or ($bytes[0] -eq 192 -and $bytes[1] -eq 168)
}

function Set-SingleStaticIp {
    param(
        [Parameter(Mandatory=$true)]$Adapter,
        [Parameter(Mandatory=$true)][string]$StaticIp,
        [int]$PrefixLength = 24,
        [string]$Gateway = "",
        [string[]]$DnsServers = @(),
        [bool]$SetPrivateProfile = $true
    )
    if (-not (Test-PrivateIpv4 $StaticIp)) {
        throw "Invalid or non-private IPv4 address for static IP: '$StaticIp'"
    }
    if (-not [string]::IsNullOrWhiteSpace($Gateway) -and $Gateway -ne "0.0.0.0" -and -not (Test-PrivateIpv4 $Gateway)) {
        throw "Invalid gateway IPv4 address: '$Gateway'"
    }
    $alias = $Adapter.Name
    $idx = [int]$Adapter.InterfaceIndex
    $mask = PrefixLength-ToMask $PrefixLength

    # Read current gateway/DNS if not provided
    $snap = Capture-AdapterSnapshot $Adapter
    if ([string]::IsNullOrWhiteSpace($Gateway)) {
        $Gateway = $snap.default_gateway
    }
    if (($null -eq $DnsServers) -or ($DnsServers.Count -eq 0)) {
        $DnsServers = @($snap.dns_servers)
    }

    # Remove existing IPv4 addresses on this interface so we never leave a 2nd IP
    $existing = Get-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -ne "127.0.0.1" -and $_.IPAddress -notlike "169.254.*" }
    foreach ($e in $existing) {
        try {
            Remove-NetIPAddress -InterfaceIndex $idx -IPAddress $e.IPAddress -Confirm:$false -ErrorAction SilentlyContinue
        } catch {}
    }

    if (-not [string]::IsNullOrWhiteSpace($Gateway) -and $Gateway -ne "0.0.0.0") {
        $cmdArgs = @("interface", "ipv4", "set", "address", "name=`"$alias`"", "source=static", "address=$StaticIp", "mask=$mask", "gateway=$Gateway", "gwmetric=1")
    } else {
        $cmdArgs = @("interface", "ipv4", "set", "address", "name=`"$alias`"", "source=static", "address=$StaticIp", "mask=$mask")
    }
    $proc = Start-Process -FilePath "netsh.exe" -ArgumentList $cmdArgs -NoNewWindow -Wait -PassThru
    if ($proc.ExitCode -ne 0) {
        # Fallback to New-NetIPAddress
        Set-NetIPInterface -InterfaceIndex $idx -AddressFamily IPv4 -Dhcp Disabled -ErrorAction SilentlyContinue
        if (-not [string]::IsNullOrWhiteSpace($Gateway)) {
            New-NetIPAddress -InterfaceIndex $idx -IPAddress $StaticIp -PrefixLength $PrefixLength -DefaultGateway $Gateway -ErrorAction Stop | Out-Null
        } else {
            New-NetIPAddress -InterfaceIndex $idx -IPAddress $StaticIp -PrefixLength $PrefixLength -ErrorAction Stop | Out-Null
        }
    }

    # Apply DNS servers read from current config / fallback
    $cleanDns = @($DnsServers | Where-Object { $_ -and $_ -notmatch "^198\.18\." } | Select-Object -Unique)
    if ($cleanDns.Count -gt 0) {
        try {
            Set-DnsClientServerAddress -InterfaceIndex $idx -ServerAddresses $cleanDns -ErrorAction Stop
        } catch {
            & netsh.exe interface ipv4 set dnsservers name="$alias" static $cleanDns[0] primary | Out-Null
        }
    }

    if ($SetPrivateProfile -and $Adapter.Status -eq "Up") {
        try {
            Set-NetConnectionProfile -InterfaceIndex $idx -NetworkCategory Private -ErrorAction SilentlyContinue
        } catch {}
    }

    Write-Host "[OK] Static IP applied on '$alias' ($($Adapter.Status)): $StaticIp/$PrefixLength GW=$Gateway DNS=$($cleanDns -join ',')" -ForegroundColor Green
}

function Restore-AdapterFromSnapshot($snap) {
    $alias = $snap.name
    $idx = [int]$snap.interface_index
    $ad = Get-NetAdapter -Name $alias -ErrorAction SilentlyContinue
    if (-not $ad) {
        $ad = Get-NetAdapter -InterfaceIndex $idx -ErrorAction SilentlyContinue
    }
    if (-not $ad) {
        Write-Host "[!] Adapter '$alias' (#$idx) not found; skipping." -ForegroundColor Yellow
        return $false
    }
    $alias = $ad.Name
    $idx = [int]$ad.InterfaceIndex

    # Clear manually assigned IPs first
    $curIps = Get-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -ne "127.0.0.1" -and $_.IPAddress -notlike "169.254.*" }
    foreach ($ci in $curIps) {
        try {
            Remove-NetIPAddress -InterfaceIndex $idx -IPAddress $ci.IPAddress -Confirm:$false -ErrorAction SilentlyContinue
        } catch {}
    }

    if ($snap.dhcp_enabled) {
        & netsh.exe interface ipv4 set address name="$alias" source=dhcp | Out-Null
        & netsh.exe interface ipv4 set dnsservers name="$alias" source=dhcp | Out-Null
        Write-Host "[OK] Restored '$alias' to DHCP (automatic IP + DNS)" -ForegroundColor Green
    } else {
        $ipObj = $snap.ipv4_addresses | Select-Object -First 1
        if ($ipObj -and $ipObj.ip) {
            $mask = PrefixLength-ToMask ([int]$ipObj.prefix_length)
            $gw = $snap.default_gateway
            if ($gw) {
                & netsh.exe interface ipv4 set address name="$alias" source=static address=$($ipObj.ip) mask=$mask gateway=$gw gwmetric=1 | Out-Null
            } else {
                & netsh.exe interface ipv4 set address name="$alias" source=static address=$($ipObj.ip) mask=$mask | Out-Null
            }
        }
        $dns = @($snap.dns_servers | Where-Object { $_ })
        if ($dns.Count -gt 0) {
            Set-DnsClientServerAddress -InterfaceIndex $idx -ServerAddresses $dns -ErrorAction SilentlyContinue
        } else {
            & netsh.exe interface ipv4 set dnsservers name="$alias" source=dhcp | Out-Null
        }
        Write-Host "[OK] Restored '$alias' to previous static config" -ForegroundColor Green
    }

    if ($snap.network_category -and $ad.Status -eq "Up") {
        try {
            Set-NetConnectionProfile -InterfaceIndex $idx -NetworkCategory $snap.network_category -ErrorAction SilentlyContinue
        } catch {}
    }
    return $true
}

function Restore-AllNetworkSettings {
    Ensure-Dirs
    $restored = @()
    if (Test-Path $backupPath) {
        $bak = Get-Content -Path $backupPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($snap in $bak.adapters) {
            if (Restore-AdapterFromSnapshot $snap) {
                $restored += "$($snap.name) -> $(if ($snap.dhcp_enabled) { 'DHCP' } else { 'Static' })"
            }
        }
    } else {
        Write-Host "[!] No backup file found; resetting physical adapters to DHCP." -ForegroundColor Yellow
        foreach ($ad in (Get-PhysicalLanAdapters)) {
            & netsh.exe interface ipv4 set address name="$($ad.Name)" source=dhcp | Out-Null
            & netsh.exe interface ipv4 set dnsservers name="$($ad.Name)" source=dhcp | Out-Null
            $restored += "$($ad.Name) -> DHCP (fallback)"
        }
    }
    Write-ActiveState -active $false -mode "" -applied @{}
    return $restored
}

function Verify-NetworkConnectivity {
    param(
        [string[]]$ExpectedIps = @(),
        [string]$Gateway = "",
        [int]$TimeoutSeconds = 30
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $allUp = $true
        foreach ($ip in $ExpectedIps) {
            if ([string]::IsNullOrWhiteSpace($ip)) { continue }
            $found = Get-NetIPAddress -IPAddress $ip -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if (-not $found) {
                $allUp = $false
                break
            }
        }
        if ($allUp) {
            if ([string]::IsNullOrWhiteSpace($Gateway)) {
                return $true
            }
            try {
                $pinger = New-Object System.Net.NetworkInformation.Ping
                $reply = $pinger.Send($Gateway, 1000)
                if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    return $true
                }
            } catch {}
            # Even if gateway ping is blocked by router ICMP policy, check active interface Up + IP bound
            $upLan = Get-PhysicalLanAdapters | Where-Object { $_.Status -eq "Up" }
            if ($upLan) {
                return $true
            }
        }
        Start-Sleep -Seconds 2
    }
    return $false
}

function Apply-AvaNetworkConfig {
    param(
        [string]$OverrideMode = "",
        [string]$OverrideWifiIp = "",
        [string]$OverrideEthernetIp = "",
        [switch]$SkipPrompts
    )
    if (-not (Test-IsAdmin)) {
        throw "Administrator privileges required to modify Windows network settings."
    }
    $cfg = Get-AvaNetworkConfig
    Backup-NetworkState | Out-Null

    $effectiveMode = if ($OverrideMode) { $OverrideMode } else { [string]$cfg.network_mode }
    $targetWifiIp = if ($OverrideWifiIp) { $OverrideWifiIp } else { [string]$cfg.wifi_static_ip }
    $targetEthIp = if ($OverrideEthernetIp) { $OverrideEthernetIp } else { [string]$cfg.ethernet_static_ip }
    $prefix = if ($cfg.prefix_length) { [int]$cfg.prefix_length } else { 24 }
    $verifySec = if ($cfg.verify_timeout_seconds) { [int]$cfg.verify_timeout_seconds } else { 30 }

    $adapters = Get-PhysicalLanAdapters
    $wifiAd = $adapters | Where-Object { $_.Name -eq $cfg.wifi_adapter -or $_.Kind -eq "wifi" } | Select-Object -First 1
    $ethAd = $adapters | Where-Object { $_.Name -eq $cfg.ethernet_adapter -or $_.Kind -eq "ethernet" } | Select-Object -First 1

    # Detect current active gateway & DNS before changing anything
    $activeGw = ""
    $activeDns = @()
    foreach ($cand in @($wifiAd, $ethAd)) {
        if ($null -eq $cand) { continue }
        $snap = Capture-AdapterSnapshot $cand
        if (-not $activeGw -and $snap.default_gateway) { $activeGw = $snap.default_gateway }
        if ($activeDns.Count -eq 0 -and $snap.dns_servers.Count -gt 0) { $activeDns = @($snap.dns_servers) }
    }
    if (-not $activeGw) { $activeGw = [string]$cfg.fallback_gateway }
    if ($activeDns.Count -eq 0) { $activeDns = @($cfg.fallback_dns) }

    $applyWifi = $false
    $applyEth = $false
    switch ($effectiveMode) {
        "wifi_only" { $applyWifi = ($null -ne $wifiAd) }
        "lan_only"  { $applyEth = ($null -ne $ethAd) }
        "both"      { $applyWifi = ($null -ne $wifiAd); $applyEth = ($null -ne $ethAd) }
        default {
            # auto: configure static IP on all UP adapters (and pre-configure Ethernet if present)
            $applyWifi = ($null -ne $wifiAd)
            $applyEth = ($null -ne $ethAd)
        }
    }

    $appliedInfo = @{}
    $expectedActiveIps = @()

    if ($applyWifi -and $wifiAd) {
        $chk = Test-IpConflict -TargetIp $targetWifiIp -TargetIfIndex $wifiAd.InterfaceIndex
        if ($chk.Conflict) {
            Write-Host "[!] WARNING: $($chk.Reason)" -ForegroundColor Yellow
            Write-Host "[!] Suggested free IP for Wi-Fi: $($chk.Suggestion)" -ForegroundColor Yellow
            if ($SkipPrompts) {
                $targetWifiIp = $chk.Suggestion
                Write-Host "[i] Auto-selecting free IP $targetWifiIp for Wi-Fi." -ForegroundColor Cyan
            } else {
                $ans = Read-Host "Press Enter to use suggested IP [$($chk.Suggestion)] or type custom IP"
                if ([string]::IsNullOrWhiteSpace($ans)) { $targetWifiIp = $chk.Suggestion } else { $targetWifiIp = $ans.Trim() }
            }
        }
        Set-SingleStaticIp -Adapter $wifiAd -StaticIp $targetWifiIp -PrefixLength $prefix -Gateway $activeGw -DnsServers $activeDns -SetPrivateProfile ([bool]$cfg.set_private_profile)
        $appliedInfo["wifi"] = $targetWifiIp
        if ($wifiAd.Status -eq "Up") { $expectedActiveIps += $targetWifiIp }
    }

    if ($applyEth -and $ethAd) {
        $chkEth = Test-IpConflict -TargetIp $targetEthIp -TargetIfIndex $ethAd.InterfaceIndex
        if ($chkEth.Conflict) {
            Write-Host "[!] WARNING: $($chkEth.Reason)" -ForegroundColor Yellow
            Write-Host "[!] Suggested free IP for Ethernet: $($chkEth.Suggestion)" -ForegroundColor Yellow
            if ($SkipPrompts) {
                $targetEthIp = $chkEth.Suggestion
                Write-Host "[i] Auto-selecting free IP $targetEthIp for Ethernet." -ForegroundColor Cyan
            } else {
                $ans = Read-Host "Press Enter to use suggested IP [$($chkEth.Suggestion)] or type custom IP"
                if ([string]::IsNullOrWhiteSpace($ans)) { $targetEthIp = $chkEth.Suggestion } else { $targetEthIp = $ans.Trim() }
            }
        }
        Set-SingleStaticIp -Adapter $ethAd -StaticIp $targetEthIp -PrefixLength $prefix -Gateway $activeGw -DnsServers $activeDns -SetPrivateProfile ([bool]$cfg.set_private_profile)
        $appliedInfo["ethernet"] = $targetEthIp
        if ($ethAd.Status -eq "Up") { $expectedActiveIps += $targetEthIp }
    }

    Write-ActiveState -active $true -mode $effectiveMode -applied $appliedInfo

    if ($expectedActiveIps.Count -gt 0) {
        Write-Host "[+] Verifying network connectivity within ${verifySec}s..." -ForegroundColor Cyan
        $ok = Verify-NetworkConnectivity -ExpectedIps $expectedActiveIps -Gateway $activeGw -TimeoutSeconds $verifySec
        if (-not $ok) {
            Write-Host "[!] Connectivity verification FAILED within ${verifySec}s! Rolling back automatically..." -ForegroundColor Red
            Restore-AllNetworkSettings | Out-Null
            throw "Network verification failed; automatically rolled back to previous settings."
        }
        Write-Host "[OK] Network connectivity verified: $($expectedActiveIps -join ', ')" -ForegroundColor Green
    } else {
        Write-Host "[i] Static IPs staged; no active UP adapter check needed." -ForegroundColor Yellow
    }

    return $appliedInfo
}

function Ensure-FirewallRules {
    if (-not (Test-IsAdmin)) {
        throw "Administrator privileges required for firewall setup."
    }
    $fwScript = Join-Path $scriptDir "configure_windows_firewall.ps1"
    if (Test-Path $fwScript) {
        & $fwScript
    }
}

function Remove-AvaFirewallRules {
    if (-not (Test-IsAdmin)) {
        throw "Administrator privileges required to remove firewall rules."
    }
    $removed = @()
    $rules = Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "AVA_*" -or $_.DisplayName -like "*AVA Gateway*" }
    foreach ($r in $rules) {
        Remove-NetFirewallRule -Name $r.Name -ErrorAction SilentlyContinue
        $removed += $r.DisplayName
    }
    return $removed
}

function Ensure-ScheduledTasks {
    if (-not (Test-IsAdmin)) {
        throw "Administrator privileges required to register Scheduled Tasks."
    }
    $managerScript = Join-Path $scriptDir "Start-AVA-Manager.ps1"
    $helperScript = Join-Path $scriptDir "AvaNetworkHelper.ps1"
    $userId = [Security.Principal.WindowsIdentity]::GetCurrent().Name

    # 1) Autostart task on logon with Highest privileges (no UAC prompt on reboot/autostart)
    $actionAuto = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$managerScript`" -AutoStart" -WorkingDirectory $projectRoot
    $triggerLogon = New-ScheduledTaskTrigger -AtLogOn -User $userId
    $principalAuto = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
    $settingsAuto = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 0) -RestartCount 2 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $TaskAutostartName -Action $actionAuto -Trigger $triggerLogon -Principal $principalAuto -Settings $settingsAuto -Description "AVA Smart Building Gateway Autostart (Elevated)" -Force | Out-Null

    # 2) Elevated helper task for Stage 2 on-demand network switching from admin panel
    $actionNet = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$helperScript`" -Action ApplyConfig -NonInteractive" -WorkingDirectory $projectRoot
    $principalNet = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
    $settingsNet = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
    Register-ScheduledTask -TaskName $TaskNetApplyName -Action $actionNet -Principal $principalNet -Settings $settingsNet -Description "AVA Elevated Network Apply Helper" -Force | Out-Null

    Write-Host "[OK] Registered Scheduled Tasks: $TaskAutostartName, $TaskNetApplyName (RunLevel=Highest)" -ForegroundColor Green
}

function Remove-AvaScheduledTasks {
    if (-not (Test-IsAdmin)) {
        throw "Administrator privileges required to remove Scheduled Tasks."
    }
    $removed = @()
    foreach ($tn in @($TaskAutostartName, $TaskNetApplyName)) {
        if (Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $tn -Confirm:$false -ErrorAction SilentlyContinue
            $removed += $tn
        }
    }
    return $removed
}

function Recover-IfUncleanShutdown {
    Ensure-Dirs
    if (-not (Test-Path $statePath)) {
        return $false
    }
    try {
        $st = Get-Content -Path $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($st.active -eq $true) {
            Write-Host "[!] Detected unclean shutdown from previous session ($($st.started_at)). Restoring clean network state first..." -ForegroundColor Yellow
            Restore-AllNetworkSettings | Out-Null
            return $true
        }
    } catch {
        Write-Host "[!] Corrupted state file detected; restoring clean network backup..." -ForegroundColor Yellow
        Restore-AllNetworkSettings | Out-Null
        return $true
    }
    return $false
}

# Only execute CLI dispatcher when invoked directly (not dot-sourced)
if ($MyInvocation.InvocationName -ne '.') {
    switch ($Action) {
        "Status" {
            $adapters = Get-PhysicalLanAdapters
            $rows = @()
            foreach ($ad in $adapters) {
                $rows += (Capture-AdapterSnapshot $ad)
            }
            $rows | ConvertTo-Json -Depth 5
        }
        "Backup" {
            Backup-NetworkState | Out-Null
        }
        "RecoverUnclean" {
            Recover-IfUncleanShutdown | Out-Null
        }
        "CheckConflict" {
            $ipToCheck = if ($WifiIp) { $WifiIp } elseif ($EthernetIp) { $EthernetIp } else { "192.168.1.230" }
            Test-IpConflict -TargetIp $ipToCheck | ConvertTo-Json -Depth 3
        }
        "ApplyConfig" {
            $reqPath = Join-Path $storageDir "network_switch_request.json"
            $resPath = Join-Path $storageDir "network_switch_result.json"
            $reqMode = $Mode
            $reqWifi = $WifiIp
            $reqEth = $EthernetIp
            $reqId = ""
            if (Test-Path $reqPath) {
                try {
                    $rq = Get-Content -Path $reqPath -Raw -Encoding UTF8 | ConvertFrom-Json
                    if (-not $reqMode -and $rq.mode -and @("auto","wifi_only","lan_only","both") -contains [string]$rq.mode) { $reqMode = [string]$rq.mode }
                    if (-not $reqWifi -and $rq.wifi_ip) {
                        if (-not (Test-PrivateIpv4 ([string]$rq.wifi_ip))) { throw "Invalid wifi_ip in request JSON" }
                        $reqWifi = ([string]$rq.wifi_ip).Trim()
                    }
                    if (-not $reqEth -and $rq.ethernet_ip) {
                        if (-not (Test-PrivateIpv4 ([string]$rq.ethernet_ip))) { throw "Invalid ethernet_ip in request JSON" }
                        $reqEth = ([string]$rq.ethernet_ip).Trim()
                    }
                    if ($rq.request_id) { $reqId = [string]$rq.request_id }
                } catch {}
            }
            try {
                $applied = Apply-AvaNetworkConfig -OverrideMode $reqMode -OverrideWifiIp $reqWifi -OverrideEthernetIp $reqEth -SkipPrompts:$NonInteractive
                ([ordered]@{
                    ok = $true
                    request_id = $reqId
                    mode = $reqMode
                    applied = $applied
                    error = ""
                    finished_at = (Get-Date).ToString("o")
                } | ConvertTo-Json -Depth 5) | Set-Content -Path $resPath -Encoding UTF8
            } catch {
                ([ordered]@{
                    ok = $false
                    request_id = $reqId
                    mode = $reqMode
                    applied = @{}
                    error = $_.Exception.Message
                    finished_at = (Get-Date).ToString("o")
                } | ConvertTo-Json -Depth 5) | Set-Content -Path $resPath -Encoding UTF8
                throw
            }
        }
        "Restore" {
            Restore-AllNetworkSettings | Out-Null
        }
        "SetupFirewall" {
            Ensure-FirewallRules
        }
        "RemoveFirewall" {
            Remove-AvaFirewallRules | Out-Null
        }
        "SetupTasks" {
            Ensure-ScheduledTasks
        }
        "RemoveTasks" {
            Remove-AvaScheduledTasks | Out-Null
        }
    }
}
