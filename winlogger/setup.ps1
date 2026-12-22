#Requires -RunAsAdministrator
# One step: copies this kit (with Sysmon64.exe) to a safe place, then installs the logger.
#   powershell -ExecutionPolicy Bypass -File .\setup.ps1 -User client
#   powershell -ExecutionPolicy Bypass -File .\setup.ps1 -User client -RemoveSource   # also deletes this download
# Safe place: C:\Program Files\UploadGuard\kit, SYSTEM + Administrators only (the user can't read it).
# Later (switch user, reinstall): run setup.ps1 from the kit folder, it skips the copy.
param(
    [Parameter(Mandatory)][string]$User,
    [string[]]$Watch = @(),
    [switch]$RemoveSource
)
$ErrorActionPreference = 'Stop'
$src = $PSScriptRoot.TrimEnd('\')
$kit = Join-Path $env:ProgramFiles 'UploadGuard\kit'
$fromKit = $src -ieq $kit

if (-not $fromKit) {
    if (-not (Test-Path (Join-Path $src 'Sysmon64.exe'))) {
        throw 'Sysmon64.exe missing. Download Sysmon from https://learn.microsoft.com/sysinternals/downloads/sysmon, put Sysmon64.exe next to this script.'
    }
    & (Join-Path $src 'setup-log.ps1') -Dir $kit | Out-Null   # admin-only folder
    Copy-Item (Join-Path $src '*') $kit -Force
    Get-ChildItem $kit | Unblock-File
    Write-Host "Kit copied to $kit"
}

& (Join-Path $kit 'install.ps1') -User $User -Watch $Watch

if ($RemoveSource -and -not $fromKit) {
    Set-Location $env:SystemRoot   # can't delete the folder we're in
    Remove-Item $src -Recurse -Force
    Write-Host "Deleted the download: $src"
}
Write-Host ''
Write-Host 'From now on use the kit folder:' -ForegroundColor Green
Write-Host "  cd '$kit'"
Write-Host '  .\show-log.ps1             read the log'
Write-Host '  .\setup.ps1 -User <name>   switch user'
Write-Host '  .\uninstall.ps1            remove'
