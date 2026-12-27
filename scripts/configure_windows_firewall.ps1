# ==============================================================================
# scripts/configure_windows_firewall.ps1
# Ensures Windows Defender Firewall allows AVA Gateway TCP 8000, UDP 8001,
# and mDNS UDP 5353 across Domain, Private, and Public profiles.
# Run as Administrator if creating/updating rules.
# ==============================================================================

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[!] Elevating to Administrator to configure Windows Firewall..." -ForegroundColor Yellow
    $scriptPath = $MyInvocation.MyCommand.Path
    $proc = Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`"" -PassThru -Wait
    exit $proc.ExitCode
}

$rules = @(
    @{ Name = "AVA_Gateway_TCP_8000"; DisplayName = "AVA Gateway TCP 8000 (Private/Domain)"; Protocol = "TCP"; LocalPort = 8000; Direction = "Inbound"; Profile = @("Domain", "Private"); RemoteAddress = "Any" },
    @{ Name = "AVA_Gateway_TCP_8000_LocalSubnet"; DisplayName = "AVA Gateway TCP 8000 (Hotspot/LocalSubnet)"; Protocol = "TCP"; LocalPort = 8000; Direction = "Inbound"; Profile = @("Public"); RemoteAddress = "LocalSubnet" },
    @{ Name = "AVA_Gateway_UDP_8001"; DisplayName = "AVA Gateway UDP 8001 (Private/Domain)"; Protocol = "UDP"; LocalPort = 8001; Direction = "Inbound"; Profile = @("Domain", "Private"); RemoteAddress = "Any" },
    @{ Name = "AVA_Gateway_UDP_8001_LocalSubnet"; DisplayName = "AVA Gateway UDP 8001 (Hotspot/LocalSubnet)"; Protocol = "UDP"; LocalPort = 8001; Direction = "Inbound"; Profile = @("Public"); RemoteAddress = "LocalSubnet" },
    @{ Name = "AVA_Gateway_mDNS_UDP_5353_In"; DisplayName = "AVA Gateway mDNS (UDP 5353 In)"; Protocol = "UDP"; LocalPort = 5353; Direction = "Inbound"; Profile = @("Domain", "Private"); RemoteAddress = "LocalSubnet" },
    @{ Name = "AVA_Gateway_mDNS_UDP_5353_Out"; DisplayName = "AVA Gateway mDNS (UDP 5353 Out)"; Protocol = "UDP"; LocalPort = 5353; Direction = "Outbound"; Profile = @("Domain", "Private"); RemoteAddress = "LocalSubnet" }
)

foreach ($r in $rules) {
    try {
        $existing = Get-NetFirewallRule -Name $r.Name -ErrorAction SilentlyContinue
        if ($existing) {
            Remove-NetFirewallRule -Name $r.Name -ErrorAction SilentlyContinue
        }
        New-NetFirewallRule -Name $r.Name `
            -DisplayName $r.DisplayName `
            -Direction $r.Direction `
            -Action Allow `
            -Protocol $r.Protocol `
            -LocalPort $r.LocalPort `
            -RemoteAddress $r.RemoteAddress `
            -Profile $r.Profile `
            -Enabled True `
            -ErrorAction Stop | Out-Null
        Write-Host "[OK] Ensured firewall rule: $($r.DisplayName)" -ForegroundColor Green
    } catch {
        Write-Host "[!] Warning: could not configure firewall rule '$($r.DisplayName)': $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

# Remove overly broad legacy all-port Python rules if present
Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "AVA_Python_*" } | ForEach-Object {
    Remove-NetFirewallRule -Name $_.Name -ErrorAction SilentlyContinue
}

Write-Host "`n--- Active Network Profiles ---" -ForegroundColor Cyan
Get-NetConnectionProfile | Select-Object Name, InterfaceAlias, NetworkCategory | Format-Table -AutoSize

Write-Host "--- AVA Firewall Rules ---" -ForegroundColor Cyan
Get-NetFirewallRule | Where-Object { $_.Name -like "AVA_*" -or $_.DisplayName -like "*AVA*" } | ForEach-Object {
    $r = $_
    $pf = $r | Get-NetFirewallPortFilter
    [PSCustomObject]@{Name=$r.DisplayName; Enabled=$r.Enabled; Dir=$r.Direction; Action=$r.Action; Profile=$r.Profile; Proto=$pf.Protocol; Port=$pf.LocalPort}
} | Format-Table -AutoSize
