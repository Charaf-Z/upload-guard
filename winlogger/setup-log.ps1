#requires -RunAsAdministrator
# Creates the protected upload log dir. Standard user: cannot read, write, or delete.
# Only SYSTEM + Administrators have access. The logger runs as SYSTEM to write here.
param([string]$Dir = 'C:\ProgramData\UploadGuard\logs')

New-Item -ItemType Directory -Force -Path $Dir | Out-Null

# Rebuild the ACL from scratch (no inheritance), so a standard user has nothing.
$acl = New-Object System.Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)   # kill inheritance
foreach ($who in 'NT AUTHORITY\SYSTEM','BUILTIN\Administrators') {
  $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
    $who,'FullControl','ContainerInherit,ObjectInherit','None','Allow')))
}
$acl.SetOwner((New-Object System.Security.Principal.NTAccount('BUILTIN\Administrators')))
Set-Acl -Path $Dir -AclObject $acl

Write-Host "Protected log dir ready: $Dir"
(Get-Acl $Dir).Access | Format-Table IdentityReference,FileSystemRights,AccessControlType -AutoSize
