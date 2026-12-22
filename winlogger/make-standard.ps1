#Requires -RunAsAdministrator
# Makes the client's account Standard, so they can't stop or read the logger.
#   powershell -ExecutionPolicy Bypass -File .\make-standard.ps1 -User client
# Undo: Add-LocalGroupMember -SID S-1-5-32-544 -Member client
param([Parameter(Mandatory)][string]$User)
$ErrorActionPreference = 'Stop'
$admins = 'S-1-5-32-544'
$users  = 'S-1-5-32-545'

if ($User -eq $env:USERNAME) { throw "You are signed in as $User. Run this from the admin account." }
$sid = (New-Object Security.Principal.NTAccount($User)).Translate([Security.Principal.SecurityIdentifier]).Value

# Never remove the last working admin: you would lose control of the laptop.
$others = @(Get-LocalGroupMember -SID $admins | Where-Object {
    $_.SID.Value -ne $sid -and $_.PrincipalSource -eq 'Local' -and (Get-LocalUser -SID $_.SID).Enabled
})
if (-not $others) { throw 'No other enabled local admin. Create one first.' }

if (Get-LocalGroupMember -SID $admins | Where-Object { $_.SID.Value -eq $sid }) {
    Remove-LocalGroupMember -SID $admins -Member $sid
    Write-Host "$User removed from Administrators."
}
if (-not (Get-LocalGroupMember -SID $users | Where-Object { $_.SID.Value -eq $sid })) {
    Add-LocalGroupMember -SID $users -Member $sid
}
Write-Host "$User is Standard. They must sign out and in again." -ForegroundColor Green
Write-Host "Admins left: $(($others | ForEach-Object Name) -join ', ')"

# Check only: BitLocker on C: (turn it on by hand, save the key OFF the laptop)
try {
    $bl = Get-BitLockerVolume -MountPoint 'C:'
    Write-Host "BitLocker C: $($bl.ProtectionStatus)"
} catch { Write-Host 'BitLocker: could not check.' }
