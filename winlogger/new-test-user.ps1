#Requires -RunAsAdministrator
# Creates a Standard (non-admin) local account to test as the client.
#   powershell -ExecutionPolicy Bypass -File .\new-test-user.ps1                 # account "client"
#   powershell -ExecutionPolicy Bypass -File .\new-test-user.ps1 -Name tester
#   powershell -ExecutionPolicy Bypass -File .\new-test-user.ps1 -AskPassword   # set a password (do this before giving the laptop)
# No password by default: sign-in is just a click. Add one later: net user client *
# Delete later: Remove-LocalUser client  (then delete C:\Users\client by hand)
param(
    [string]$Name = 'client',
    [string]$FullName = 'Client (test)',
    [switch]$AskPassword
)
$ErrorActionPreference = 'Stop'

if (Get-LocalUser -Name $Name -ErrorAction SilentlyContinue) { throw "Account $Name already exists." }
$info = @{ Name = $Name; FullName = $FullName; Description = 'Standard account, uploads logged' }
if ($AskPassword) { New-LocalUser @info -Password (Read-Host "Password for $Name" -AsSecureString) -PasswordNeverExpires | Out-Null }
else { New-LocalUser @info -NoPassword | Out-Null }
Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $Name   # Users only, not Administrators

Write-Host "Created Standard account: $Name" -ForegroundColor Green
Write-Host 'Next:'
Write-Host "  1. Sign out, sign in as $Name once (creates its folders), sign out"
Write-Host '  2. Sign in as admin, PowerShell as admin, in this folder:'
Write-Host "     powershell -ExecutionPolicy Bypass -File .\setup.ps1 -User $Name"
