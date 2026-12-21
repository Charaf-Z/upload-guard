#Requires -RunAsAdministrator
# Installs the Upload Guard test. Undo with uninstall.ps1.
$ErrorActionPreference = 'Stop'
$dest   = Join-Path $env:ProgramFiles 'UploadGuard'
$base   = 'http://127.0.0.1:47821'
$policy = 'HKLM:\SOFTWARE\Policies\Google\Chrome\ExtensionInstallForcelist'
$id     = (Get-Content (Join-Path $PSScriptRoot 'extension-id.txt') -Raw).Trim()

# 1. Copy files. Standard users can't write to Program Files.
if (Get-ScheduledTask -TaskName UploadGuard -ErrorAction SilentlyContinue) { Stop-ScheduledTask -TaskName UploadGuard }
New-Item -ItemType Directory -Force -Path (Join-Path $dest 'logs') | Out-Null
foreach ($f in 'server.ps1', 'upload-guard.crx', 'update.xml', 'extension-id.txt') {
    Copy-Item (Join-Path $PSScriptRoot $f) $dest -Force
    Unblock-File (Join-Path $dest $f)
}

# 2. Logs: SYSTEM and Administrators only.
& icacls.exe (Join-Path $dest 'logs') /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Could not lock the logs folder.' }

# 3. Local service, started at boot as SYSTEM.
$ps       = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$taskArgs = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $dest 'server.ps1')
$task = @{
    TaskName  = 'UploadGuard'
    Action    = New-ScheduledTaskAction -Execute $ps -Argument $taskArgs
    Trigger   = New-ScheduledTaskTrigger -AtStartup
    Principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 10 -RestartInterval (New-TimeSpan -Minutes 1)
}
Register-ScheduledTask @task -Force | Out-Null
Start-ScheduledTask -TaskName UploadGuard

$ok = $false
foreach ($i in 1..15) {
    try { Invoke-WebRequest "$base/update.xml" -UseBasicParsing -TimeoutSec 3 | Out-Null; $ok = $true; break }
    catch { Start-Sleep -Seconds 1 }
}
if (-not $ok) { throw 'Local service did not start. Chrome policy NOT set.' }

# 4. Chrome policy: force-install. Keeps any entries already there.
if (-not (Test-Path $policy)) { New-Item -Path $policy -Force | Out-Null }
$key = Get-Item $policy
$mine = $key.GetValueNames() | Where-Object { "$($key.GetValue($_))" -like "$id;*" } | Select-Object -First 1
if (-not $mine) {
    $n = 1
    while ($key.GetValueNames() -contains "$n") { $n++ }
    $mine = "$n"
}
New-ItemProperty -Path $policy -Name $mine -Value "$id;$base/update.xml" -PropertyType String -Force | Out-Null

Write-Host 'Installed. Close Chrome fully, reopen it, then check chrome://extensions' -ForegroundColor Green
Write-Host "Extension ID: $id"
Write-Host "Log file:     $(Join-Path $dest 'logs\uploads.jsonl')"
