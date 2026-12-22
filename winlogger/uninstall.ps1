#Requires -RunAsAdministrator
# Undoes install.ps1. Keeps the logs. -RemoveSysmon also removes Sysmon.
param([switch]$RemoveSysmon)
$ErrorActionPreference = 'Stop'
$dest = Join-Path $env:ProgramFiles 'UploadGuard\winlogger'
$cfgPath = Join-Path $dest 'config.json'

if (Get-ScheduledTask -TaskName UploadGuardApps -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName UploadGuardApps
    Unregister-ScheduledTask -TaskName UploadGuardApps -Confirm:$false
}

if (Test-Path $cfgPath) {
    $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
    $sid = New-Object Security.Principal.SecurityIdentifier($cfg.sid)
    $extra = Join-Path $dest 'watched-extra.txt'
    $all = @($cfg.watch) + @(if (Test-Path $extra) { Get-Content $extra | Where-Object { $_ } })
    foreach ($f in $all) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        $item = Get-Item -LiteralPath $f
        $acl = $item.GetAccessControl('Audit')
        $acl.PurgeAuditRules($sid)
        $item.SetAccessControl($acl)
    }
}
foreach ($k in 'HKLM:\SOFTWARE\Policies\Google\Chrome', 'HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave') {
    if (Test-Path $k) { Remove-ItemProperty $k DnsOverHttpsMode, BuiltInDnsClientEnabled -ErrorAction SilentlyContinue }
}
$ff = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS'
if (Test-Path $ff) { Remove-Item $ff }
auditpol /set /subcategory:'{0CCE921D-69AE-11D9-BED3-505054503030}' /success:disable | Out-Null

if ($RemoveSysmon) {
    $exe = Join-Path $PSScriptRoot 'Sysmon64.exe'
    if (Test-Path $exe) { & $exe -u } else { Write-Warning 'Sysmon64.exe not here; run "Sysmon64.exe -u" yourself.' }
}

foreach ($f in 'collector.ps1', 'config.json', 'watched-extra.txt') {
    $p = Join-Path $dest $f
    if (Test-Path $p) { Remove-Item $p }
}
Write-Host "Removed. Logs kept in $(Join-Path $env:ProgramData 'UploadGuard\logs')" -ForegroundColor Green
