#Requires -RunAsAdministrator
# Shows the upload log. Admin only. (Also shows the old Chrome extension log if present.)
#   .\show-log.ps1                 last 7 days, in a window you can sort and filter
#   .\show-log.ps1 -Alerts         only lines worth a look
#   .\show-log.ps1 -Days 1 -Table  today, in the console
param([int]$Days = 7, [switch]$Alerts, [switch]$Table)
$dir     = Join-Path $env:ProgramData 'UploadGuard\logs'
$chrome  = Join-Path $env:ProgramFiles 'UploadGuard\logs\uploads.jsonl'
$since   = (Get-Date).Date.AddDays(1 - $Days)

function Read-Jsonl($path) {
    Get-Content -LiteralPath $path -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json }
}

$rows = @(
    Get-ChildItem $dir -Filter 'activity-*.jsonl' | Where-Object LastWriteTime -ge $since | ForEach-Object {
        foreach ($r in (Read-Jsonl $_.FullName)) {
            $what, $where = switch ($r.kind) {
                'file'    { $r.file, (@($r.hosts) -join ', ') }
                'net'     { (@($r.recentFiles) -join ', '), $r.host }
                'archive' { $r.file, '' }
                'opened'  { $r.file, '' }
                'copied'  { $r.file, "from $($r.from)" }
                default   { $r.what, '' }
            }
            [pscustomobject]@{ Time = [datetime]$r.time; Alert = [bool]$r.alert; Kind = $r.kind; App = $r.app; What = $what; Where = $where; Reason = '' }
        }
    }
    if (Test-Path $chrome) {
        foreach ($r in (Read-Jsonl $chrome)) {
            [pscustomobject]@{ Time = [datetime]$r.time; Alert = ($r.action -eq 'sent'); Kind = "chrome-$($r.action)"; App = 'chrome.exe'
                               What = (@($r.files) -join ', '); Where = $r.site; Reason = $r.reason }
        }
    }
) | Where-Object { $_.Time -ge $since -and (-not $Alerts -or $_.Alert) } | Sort-Object Time

if (-not $rows) { Write-Host 'Nothing logged in that period.'; return }
if ($Table) { $rows | Format-Table Time, Alert, Kind, App, What, Where, Reason -AutoSize -Wrap }
else { $rows | Out-GridView -Title "Upload log, last $Days day(s)" -Wait }
