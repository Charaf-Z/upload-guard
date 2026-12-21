#Requires -RunAsAdministrator
# Undoes install.ps1. Keeps the logs folder; delete it by hand if you don't need it.
$ErrorActionPreference = 'Stop'
$dest   = Join-Path $env:ProgramFiles 'UploadGuard'
$policy = 'HKLM:\SOFTWARE\Policies\Google\Chrome\ExtensionInstallForcelist'
$id     = (Get-Content (Join-Path $PSScriptRoot 'extension-id.txt') -Raw).Trim()

if (Test-Path $policy) {
    $key = Get-Item $policy
    foreach ($name in $key.GetValueNames()) {
        if ("$($key.GetValue($name))" -like "$id;*") { Remove-ItemProperty -Path $policy -Name $name }
    }
    $key = Get-Item $policy
    if ($key.ValueCount -eq 0 -and $key.SubKeyCount -eq 0) { Remove-Item $policy }
}

if (Get-ScheduledTask -TaskName UploadGuard -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName UploadGuard
    Unregister-ScheduledTask -TaskName UploadGuard -Confirm:$false
}

foreach ($f in 'server.ps1', 'upload-guard.crx', 'update.xml', 'extension-id.txt') {
    $p = Join-Path $dest $f
    if (Test-Path $p) { Remove-Item $p }
}
Write-Host "Removed. Restart Chrome. Logs kept in $(Join-Path $dest 'logs')" -ForegroundColor Green
