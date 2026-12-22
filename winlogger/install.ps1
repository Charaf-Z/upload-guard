#Requires -RunAsAdministrator
# Installs the app logger: logs which apps the user runs, which of their files
# each app reads, and where each app connects. Undo with uninstall.ps1.
#
#   powershell -ExecutionPolicy Bypass -File .\install.ps1 -User client
#   powershell -ExecutionPolicy Bypass -File .\install.ps1 -User client -Watch 'D:\TestData'
param(
    [Parameter(Mandatory)][string]$User,   # the standard account the client uses
    [string[]]$Watch = @()                 # extra folders holding the data
)
$ErrorActionPreference = 'Stop'
$dest   = Join-Path $env:ProgramFiles 'UploadGuard\winlogger'
$logDir = Join-Path $env:ProgramData 'UploadGuard\logs'
$sysmon = Join-Path $PSScriptRoot 'Sysmon64.exe'

# 0. Checks
if (-not (Test-Path $sysmon)) {
    throw 'Sysmon64.exe missing. Download Sysmon from https://learn.microsoft.com/sysinternals/downloads/sysmon, unzip, put Sysmon64.exe next to this script.'
}
$sid = (New-Object Security.Principal.NTAccount($User)).Translate([Security.Principal.SecurityIdentifier]).Value
$userDir = (Get-CimInstance Win32_UserProfile | Where-Object SID -eq $sid).LocalPath
if (-not $userDir) {   # fallback: same info, read from the registry
    $reg = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid"
    if (Test-Path $reg) { $userDir = [Environment]::ExpandEnvironmentVariables((Get-ItemProperty $reg).ProfileImagePath) }
}
if (-not $userDir -or -not (Test-Path $userDir)) {
    throw "$User has never signed in, so C:\Users\$User doesn't exist yet. Sign in as $User once (wait for the desktop), sign out, then rerun."
}
# Get-LocalGroupMember can fail on orphaned members; skip the check then
$admins = try { @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop) } catch { @() }
if ($admins | Where-Object { $_.SID.Value -eq $sid }) {
    Write-Warning "$User is an administrator: fine for a test, but run make-standard.ps1 before giving the laptop."
}

$folders = @('Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music') | ForEach-Object { Join-Path $userDir $_ }
# Also places any user can save to that stay quiet: Public, and other fixed drives (D:\ ...).
$folders += $env:PUBLIC
$folders += @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object DeviceID -ne $env:SystemDrive | ForEach-Object { $_.DeviceID + '\' })
$folders = @($folders + $Watch | Where-Object { Test-Path -LiteralPath $_ -PathType Container })
Write-Host 'Watching:'
$folders | ForEach-Object { Write-Host "  $_" }

# Reinstall (e.g. admin test -> client): remove the audit from the old folders first
$oldCfg = Join-Path $dest 'config.json'
if (Test-Path $oldCfg) {
    $old = Get-Content $oldCfg -Raw | ConvertFrom-Json
    $oldSid = New-Object Security.Principal.SecurityIdentifier($old.sid)
    $extra = Join-Path $dest 'watched-extra.txt'
    $oldAll = @($old.watch) + @(if (Test-Path $extra) { Get-Content $extra | Where-Object { $_ } })
    if (Test-Path $extra) { Remove-Item $extra }
    foreach ($f in $oldAll) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        $item = Get-Item -LiteralPath $f
        $acl = $item.GetAccessControl('Audit')
        $acl.PurgeAuditRules($oldSid)
        $item.SetAccessControl($acl)
    }
    Write-Host "Stopped watching the old user ($($old.user))."
}

# 1. Protected log folder (SYSTEM + Administrators only)
& (Join-Path $PSScriptRoot 'setup-log.ps1') -Dir $logDir | Out-Null

# 2. Collector + config. Program Files: standard users can't change them.
if (Get-ScheduledTask -TaskName UploadGuardApps -ErrorAction SilentlyContinue) { Stop-ScheduledTask -TaskName UploadGuardApps }
& (Join-Path $PSScriptRoot 'setup-log.ps1') -Dir $dest | Out-Null   # admin-only folder
Copy-Item (Join-Path $PSScriptRoot 'collector.ps1') $dest -Force
Unblock-File (Join-Path $dest 'collector.ps1')
[ordered]@{
    user       = $User
    sid        = $sid
    logDir     = $logDir
    watch      = $folders
    # firefox.exe = also Tor Browser; opera.exe = also Opera GX; browser.exe = Yandex
    browsers   = 'chrome.exe', 'msedge.exe', 'firefox.exe', 'brave.exe', 'opera.exe', 'vivaldi.exe', 'browser.exe',
                 'chromium.exe', 'librewolf.exe', 'waterfox.exe', 'thorium.exe', 'arc.exe',
                 'msedgewebview2.exe'   # Edge engine inside apps: new WhatsApp, Widgets
    # Windows parts that read files all day for previews, search, thumbnails
    ignoreApps = 'explorer.exe', 'SearchProtocolHost.exe', 'SearchFilterHost.exe', 'SearchIndexer.exe', 'SearchHost.exe',
                 'dllhost.exe', 'RuntimeBroker.exe', 'StartMenuExperienceHost.exe', 'ShellExperienceHost.exe',
                 'TextInputHost.exe', 'svchost.exe', 'backgroundTaskHost.exe', 'smartscreen.exe', 'conhost.exe',
                 'ctfmon.exe', 'sihost.exe', 'taskhostw.exe', 'MsMpEng.exe', 'consent.exe', 'prevhost.exe'
} | ConvertTo-Json | Set-Content (Join-Path $dest 'config.json') -Encoding UTF8

# 3. Sysmon (Microsoft): app starts, connections, DNS names, archives
if (Get-Service Sysmon64 -ErrorAction SilentlyContinue) { & $sysmon -c (Join-Path $PSScriptRoot 'sysmon.xml') }
else { & $sysmon -accepteula -i (Join-Path $PSScriptRoot 'sysmon.xml') }
if ($LASTEXITCODE -ne 0) { throw "Sysmon failed (exit $LASTEXITCODE)." }

# 4. Bigger logs, so a busy day doesn't overwrite events before they're read
wevtutil sl Security /ms:1073741824
wevtutil sl Microsoft-Windows-Sysmon/Operational /ms:536870912

# 5. Audit file reads. GUID = "File System" (the name changes with the Windows language)
auditpol /set /subcategory:'{0CCE921D-69AE-11D9-BED3-505054503030}' /success:enable | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'auditpol failed.' }
$rule = New-Object Security.AccessControl.FileSystemAuditRule(
    (New-Object Security.Principal.SecurityIdentifier($sid)), 'ReadData', 'ContainerInherit,ObjectInherit', 'None', 'Success')
foreach ($f in $folders) {
    $item = Get-Item -LiteralPath $f
    $acl = $item.GetAccessControl('Audit')
    $acl.AddAuditRule($rule)
    $item.SetAccessControl($acl)   # writes only the audit part; permissions untouched
}

# 6. Browsers: use Windows DNS, so Sysmon sees site names (else the log shows only IPs).
#    Blocks nothing. Browsers must be restarted to apply. No New-Item -Force on an existing key: it wipes its policies.
foreach ($k in 'HKLM:\SOFTWARE\Policies\Google\Chrome', 'HKLM:\SOFTWARE\Policies\Microsoft\Edge', 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave') {
    if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
    Set-ItemProperty $k DnsOverHttpsMode 'off'                 # no secure DNS
    Set-ItemProperty $k BuiltInDnsClientEnabled 0 -Type DWord  # no built-in resolver
}
$ff = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS'   # Firefox: no secure DNS, user can't turn it back on
if (-not (Test-Path $ff)) { New-Item $ff -Force | Out-Null }
Set-ItemProperty $ff Enabled 0 -Type DWord
Set-ItemProperty $ff Locked 1 -Type DWord

# 7. Collector task, started at boot as SYSTEM
$ps   = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$task = @{
    TaskName  = 'UploadGuardApps'
    Action    = New-ScheduledTaskAction -Execute $ps -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $dest 'collector.ps1'))
    Trigger   = New-ScheduledTaskTrigger -AtStartup
    Principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 10 -RestartInterval (New-TimeSpan -Minutes 1)
}
Register-ScheduledTask @task -Force | Out-Null
Start-ScheduledTask -TaskName UploadGuardApps

Write-Host 'Installed. Read the log as admin with: .\show-log.ps1' -ForegroundColor Green
Write-Host "Log folder: $logDir"
