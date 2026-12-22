# App logger: turns Windows events into one readable activity log.
# Runs as SYSTEM from the "UploadGuardApps" scheduled task.
#
# Sources:
#   Security 4663       an app read a file in a watched folder (folder audit set by install.ps1)
#   Sysmon 1/5          app started / ended
#   Sysmon 3/22         app connected to a host / looked up a name
#   Sysmon 11           archive created
#
# Log lines (activity-YYYY-MM-DD.jsonl), alert=true when worth a look:
#   opened   user opened a file (double-click etc.): its path was in a command line just before. no alert
#   file     app read a user file it was NOT started with (picked inside the app). alert if that app talks to the internet.
#            Browsers: hosts = sites used in the 30 min before, minus background noise; the site is likely one of them
#   net      app contacted a new host within 10 min of picking a user file (always an alert)
# Program starts and other connections are tracked in memory only, to keep the log short.
#   archive  user created a zip/7z/rar
#   copied   user copied a watched file outside the watched folders. The copy gets the same
#            audit, so an upload from there is still logged as "file"
#   service  logger started, or an event log was cleared
$ErrorActionPreference = 'Stop'
$cfg       = Get-Content (Join-Path $PSScriptRoot 'config.json') -Raw | ConvertFrom-Json
$logDir    = $cfg.logDir
$user      = $cfg.user.ToLower()
$watch     = @($cfg.watch | ForEach-Object { $_.TrimEnd('\').ToLower() + '\' })
$ignore    = @($cfg.ignoreApps | ForEach-Object { $_.ToLower() })
$browsers  = @($cfg.browsers | ForEach-Object { $_.ToLower() })
$statePath = Join-Path $logDir 'state.json'
$extraPath = Join-Path $PSScriptRoot 'watched-extra.txt'   # folders watched later (copies landed there); uninstall cleans them
if (Test-Path $extraPath) { $watch += @(Get-Content $extraPath | Where-Object { $_ } | ForEach-Object { $_.ToLower() + '\' }) }
$sysmon    = 'Microsoft-Windows-Sysmon/Operational'
$windowMin = 10
$keepDays  = 90

$procs  = @{}   # "pid|image" -> what that process did
$ipName = @{}   # ip -> host name, from DNS answers
$appHosts = @{} # browser exe -> host -> time. Browsers read files in one process and connect from another
                # (Chrome/Edge "network service", Firefox socket process), so sites are pooled per browser.
$cmds   = New-Object System.Collections.Generic.List[object]   # recent user command lines, for "opened"
$reads  = New-Object System.Collections.Generic.List[object]   # recent reads of audited files, to spot copies
$taint  = New-Object System.Collections.Generic.List[object]   # copies still waiting for their audit (file busy)
$sid    = New-Object Security.Principal.SecurityIdentifier($cfg.sid)
$skipDirs = @([Environment]::GetFolderPath('Windows'), [Environment]::GetFolderPath('ProgramFiles'),
              [Environment]::GetFolderPath('ProgramFilesX86')) | Where-Object { $_ } | ForEach-Object { $_.ToLower() + '\' }

function Fmt($t) { $t.ToString('yyyy-MM-ddTHH:mm:sszzz') }

function Write-Line($entry) {
    $file = Join-Path $logDir ('activity-{0:yyyy-MM-dd}.jsonl' -f (Get-Date))
    [IO.File]::AppendAllText($file, ($entry | ConvertTo-Json -Compress -Depth 4) + [Environment]::NewLine)
}

function Write-Err($msg) {
    try { [IO.File]::AppendAllText((Join-Path $logDir 'errors.txt'), "$(Get-Date -Format s) $msg" + [Environment]::NewLine) } catch {}
}

# --- Bookmarks: last event read per log, so nothing is read twice.
$state = @{}
foreach ($log in 'Security', $sysmon) { $state[$log] = -1 }
if (Test-Path $statePath) {
    $saved = Get-Content $statePath -Raw | ConvertFrom-Json
    foreach ($log in @($state.Keys)) { if ($null -ne $saved.$log) { $state[$log] = [long]$saved.$log } }
}

function Get-Latest([string]$log) {
    try { (Get-WinEvent -LogName $log -MaxEvents 1 -ErrorAction Stop).RecordId }
    catch { 0 }   # log empty or missing
}

function Read-New([string]$log, [int[]]$ids) {
    $latest = Get-Latest $log
    if ($state[$log] -lt 0) { $state[$log] = $latest; return }   # first run: start from now
    if ($latest -lt $state[$log]) {
        # Record numbers went back: the log was cleared.
        Write-Line ([ordered]@{ time = Fmt (Get-Date); kind = 'service'; alert = $true; app = ''; what = "event log cleared: $log" })
        $state[$log] = 0
    }
    $match = ($ids | ForEach-Object { "EventID=$_" }) -join ' or '
    $xpath = "*[System[($match) and EventRecordID>$($state[$log])]]"
    try { $found = @(Get-WinEvent -LogName $log -FilterXPath $xpath -MaxEvents 3000 -Oldest -ErrorAction Stop) }
    catch {
        if ($_.FullyQualifiedErrorId -match '^NoMatching(Events|Logs)Found') { return }
        throw
    }
    if ($found.Count) { $state[$log] = $found[-1].RecordId }
    $found
}

function Get-Data($e) {
    $h = @{}
    foreach ($d in ([xml]$e.ToXml()).Event.EventData.Data) { $h[$d.Name] = [string]$d.'#text' }
    $h
}

function Test-User([string]$account) { ($account -split '\\')[-1].ToLower() -eq $user }

function Get-Proc([int]$id, [string]$image) {
    $key = "$id|$($image.ToLower())"
    if (-not $procs.ContainsKey($key)) {
        $procs[$key] = @{ app = Split-Path $image -Leaf; pid = $id; files = @{}; logged = @{}; hosts = @{}; seen = Get-Date }
    }
    $procs[$key].seen = Get-Date
    $procs[$key]
}

# Keys of a name->time table, newest first, optionally only those after $since.
function Get-Recent($table, $since) {
    @($table.GetEnumerator() |
        Where-Object { $null -eq $since -or $_.Value -ge $since } |
        Sort-Object Value -Descending | Select-Object -First 10 | ForEach-Object { $_.Key })
}

# Home/office network, multicast: browsers scan these on their own (cast, printers). Not websites.
function Test-Private([string]$ip) { $ip -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|22[4-9]\.|23\d\.|255\.|f[cd]|ff)' }

# Browser background traffic (news feed, telemetry, CDNs, ads): never where a user uploads.
# Not here on purpose: live.com (Outlook), googleapis.com (Drive uploads), sharepoint.com (OneDrive).
$noise = '(^|\.)(msn\.com|bing\.com|microsoft\.com|msedge\.net|azureedge\.net|trafficmanager\.net|footprintdns\.com|' +
         'cloudapp\.azure\.com|windows\.com|windowsupdate\.com|gstatic\.com|gvt1\.com|gvt2\.com|google-analytics\.com|' +
         'googletagmanager\.com|doubleclick\.net|googlesyndication\.com|mozilla\.(com|net|org)|brave\.com|' +
         'local|in-addr\.arpa)$'

# Hosts for the Where column: names first, then IPs, newest first, at most 10. Browsers: no background noise.
function Get-Hosts($table, $since, [bool]$quiet) {
    $recent = @($table.GetEnumerator() | Where-Object { $null -eq $since -or $_.Value -ge $since } |
        Sort-Object Value -Descending | ForEach-Object { $_.Key } | Where-Object { -not $quiet -or $_ -notmatch $noise })
    $isIp = '^[\d.]+$|:'
    @(@($recent | Where-Object { $_ -notmatch $isIp }) + @($recent | Where-Object { $_ -match $isIp }) | Select-Object -First 10)
}

function Test-Local([string]$ip) { $ip -match '^(127\.|169\.254\.|::1$|fe80:|0\.0\.0\.0$)' }

function Add-Host($p, [string]$name, $at) {
    $isNew = -not $p.hosts.ContainsKey($name)
    $p.hosts[$name] = $at
    $app = $p.app.ToLower()
    if ($browsers -contains $app) {
        if (-not $appHosts.ContainsKey($app)) { $appHosts[$app] = @{} }
        $appHosts[$app][$name] = $at
        if ($appHosts[$app].Count -gt 5000) { $appHosts[$app].Clear() }
    }
    if (-not $isNew -or $browsers -contains $app -or $ignore -contains $app) { return }
    $files = Get-Recent $p.files $at.AddMinutes(-$windowMin)
    if (-not $files.Count) { return }
    Write-Line ([ordered]@{ time = Fmt $at; kind = 'net'; alert = $true; app = $p.app; pid = $p.pid; host = $name; recentFiles = $files })
}

# Double-click starts the app with the file path in its command line. It may hand off to a
# process already running (Chrome does), so match any recent command line, not only this process.
# List.RemoveAll with a script block fails in Windows PowerShell 5.1 ("argument types do not match").
function Remove-Old($list, [datetime]$before) {
    for ($i = $list.Count - 1; $i -ge 0; $i--) { if ($list[$i].at -lt $before) { $list.RemoveAt($i) } }
}

function Test-Opened([string]$low, $at) {
    Remove-Old $cmds (Get-Date).AddMinutes(-5)
    $slash = $low.Replace('\', '/')
    foreach ($c in $cmds) {
        if ($c.at -ge $at.AddSeconds(-60) -and $c.at -le $at.AddSeconds(5) -and
            ($c.cmd.Contains($low) -or $c.cmd.Contains($slash) -or
             # relative path, e.g. "-file .\x.ps1" started in the file's folder
             ($c.cwd -eq (Split-Path $low -Parent) + '\' -and $c.cmd.Contains((Split-Path $low -Leaf))))) { return $true }
    }
    $false
}

function Test-Watched([string]$low) { [bool]($watch | Where-Object { $low.StartsWith($_) }) }

function Get-Size([string]$path) { try { (New-Object IO.FileInfo($path)).Length } catch { -1 } }

# Only this logger sets read audits (watched folders, copies), so any read event is relevant,
# wherever the file is now: a file moved out of a watched folder keeps its audit.
function On-FileRead($d, $at) {
    if (-not (Test-User $d.SubjectUserName)) { return }
    $path = $d.ObjectName
    $low  = $path.ToLower()
    if ($skipDirs | Where-Object { $low.StartsWith($_) }) { return }
    if ($low -match '\\(desktop\.ini|thumbs\.db)$' -or $low.EndsWith('.lnk')) { return }
    if (Test-Path -LiteralPath $path -PathType Container) { return }
    # Remember every read, Explorer's too: a copy starts with one.
    $reads.Add(@{ at = $at; path = $path; name = (Split-Path $low -Leaf); size = (Get-Size $path) })
    $app = Split-Path $d.ProcessName -Leaf
    if ($ignore -contains $app.ToLower()) { return }
    $p = Get-Proc ([Convert]::ToInt32($d.ProcessId, 16)) $d.ProcessName
    # Same file, same app: log again only after a gap. An opened file read again later
    # (e.g. picked for upload in the same browser) is a new event, so its gap is short.
    $last = $p.logged[$low]
    if ($last) {
        $gap = if ($last.kind -eq 'opened') { 120 } else { 600 }
        if (($at - $last.at).TotalSeconds -lt $gap) { return }
    }
    if (Test-Opened $low $at) {
        $p.logged[$low] = @{ at = $at; kind = 'opened' }
        Write-Line ([ordered]@{ time = Fmt $at; kind = 'opened'; alert = $false; app = $app; pid = $p.pid; file = $path })
        return
    }
    $p.logged[$low] = @{ at = $at; kind = 'file' }
    $p.files[$low] = $at   # only picked files count as "recentFiles" for net alerts
    $isBrowser = $browsers -contains $app.ToLower()
    # Browsers talk to everything: keep sites used in the last 30 min (an upload reuses the open
    # connection, so the site was often looked up when the page was opened), minus background noise.
    $since = if ($isBrowser) { $at.AddMinutes(-30) } else { $null }
    $table = if ($isBrowser -and $appHosts.ContainsKey($app.ToLower())) { $appHosts[$app.ToLower()] } else { $p.hosts }
    $hosts = Get-Hosts $table $since $isBrowser
    Write-Line ([ordered]@{ time = Fmt $at; kind = 'file'; alert = ($isBrowser -or $hosts.Count -gt 0); app = $app; pid = $p.pid; file = $path; hosts = $hosts })
}

function On-Sysmon($e, $d, $at) {
    if ($e.Id -eq 22) {
        # Map answers to the name, for later connections. "QueryResults" mixes IPs and type records.
        foreach ($r in ($d.QueryResults -split ';')) {
            $ip = $r.Trim() -replace '^::ffff:', ''
            if ($ip -match '^[\d.]+$|^[0-9a-f:]+$') { $ipName[$ip] = $d.QueryName }
        }
        if ($ipName.Count -gt 50000) { $ipName.Clear() }
    }
    if (-not (Test-User $d.User)) { return }
    switch ($e.Id) {
        1 {
            # Decoded, so file:///C:/My%20Docs/x.pdf matches C:\My Docs\x.pdf
            if ($d.CommandLine) {
                $cmds.Add(@{ at = $at; cmd = [Uri]::UnescapeDataString($d.CommandLine).ToLower(); cwd = $d.CurrentDirectory.TrimEnd('\').ToLower() + '\' })
            }
            Get-Proc ([int]$d.ProcessId) $d.Image | Out-Null
        }
        5 { $procs.Remove("$($d.ProcessId)|$($d.Image.ToLower())") }
        3 {
            if (Test-Local $d.DestinationIp) { return }
            # Browsers: skip the local network, it hides the real sites. Other apps: keep (could send to a PC nearby).
            if ((Test-Private $d.DestinationIp) -and $browsers -contains (Split-Path $d.Image -Leaf).ToLower()) { return }
            $name = $ipName[$d.DestinationIp]
            if (-not $name) { $name = $d.DestinationIp }
            Add-Host (Get-Proc ([int]$d.ProcessId) $d.Image) $name $at
        }
        22 { if ($d.QueryName) { Add-Host (Get-Proc ([int]$d.ProcessId) $d.Image) $d.QueryName $at } }
        11 {
            $path = $d.TargetFilename
            $low  = $path.ToLower()
            $app  = Split-Path $d.Image -Leaf
            if ($low -match '\.(zip|7z|rar|tar|gz)$') {
                Write-Line ([ordered]@{ time = Fmt $at; kind = 'archive'; alert = $true; app = $app; pid = [int]$d.ProcessId; file = $path })
                if (-not (Test-Watched $low)) { $taint.Add(@{ path = $path; tries = 0 }) }   # so sending the zip is logged
                return
            }
            if (Test-Watched $low) { return }   # its folder already audits it
            # A copy: same name, or same size (over 1 KB, fewer false matches), as an audited file read in the last 3 min.
            $name = Split-Path $low -Leaf
            $size = Get-Size $path
            $src = $reads | Where-Object { $_.at -ge $at.AddMinutes(-3) -and ($_.name -eq $name -or ($size -gt 1024 -and $_.size -eq $size)) } |
                Select-Object -Last 1
            if (-not $src) { return }
            Write-Line ([ordered]@{ time = Fmt $at; kind = 'copied'; alert = $true; app = $app; pid = [int]$d.ProcessId; file = $path; from = $src.path })
            $taint.Add(@{ path = $path; tries = 0 })
            # Watch the folder too, so the next copies into it are watched the moment they appear.
            # Not app-data folders (Temp...): apps read files there all day.
            $dir = Split-Path $path -Parent
            if ($low -notmatch '\\appdata\\' -and $dir.Length -gt 3) { $taint.Add(@{ path = $dir; tries = 0; folder = $true }) }
        }
    }
}

Write-Line ([ordered]@{ time = Fmt (Get-Date); kind = 'service'; alert = $false; app = ''; what = 'logger started' })
$lastCleanup = [datetime]::MinValue

while ($true) {
    try {
        $events = @(Read-New 'Security' 4663) + @(Read-New $sysmon 1, 3, 5, 11, 22)
        foreach ($e in ($events | Sort-Object TimeCreated, RecordId)) {
            try {
                $d = Get-Data $e
                if ($e.LogName -eq 'Security') { On-FileRead $d $e.TimeCreated }
                else { On-Sysmon $e $d $e.TimeCreated }
            }
            catch { Write-Err "event $($e.LogName) $($e.RecordId): $_" }
        }
        $state | ConvertTo-Json | Set-Content $statePath -Encoding UTF8
        Remove-Old $reads (Get-Date).AddMinutes(-5)

        # Audit the copies (and their folders), like the watched folders. Retry while a copy is still being written.
        foreach ($t in @($taint)) {
            try {
                $item = Get-Item -LiteralPath $t.path -Force
                $inherit = if ($t.folder) { 'ContainerInherit,ObjectInherit' } else { 'None' }
                $acl = $item.GetAccessControl('Audit')
                $acl.AddAuditRule((New-Object Security.AccessControl.FileSystemAuditRule($sid, 'ReadData', $inherit, 'None', 'Success')))
                $item.SetAccessControl($acl)
                $taint.Remove($t) | Out-Null
                if ($t.folder -and -not (Test-Watched ($t.path.ToLower() + '\'))) {
                    $watch += $t.path.ToLower() + '\'
                    Add-Content -Path $extraPath -Value $t.path -Encoding UTF8
                }
            }
            catch {
                $t.tries++
                if ($t.tries -ge 20 -or -not (Test-Path -LiteralPath $t.path)) {
                    $taint.Remove($t) | Out-Null
                    Write-Err "could not audit copy $($t.path): $_"
                }
            }
        }

        if ((Get-Date) - $lastCleanup -gt [timespan]::FromHours(1)) {
            $lastCleanup = Get-Date
            $old = (Get-Date).AddDays(-1)
            foreach ($k in @($procs.Keys)) { if ($procs[$k].seen -lt $old) { $procs.Remove($k) } }
            Get-ChildItem $logDir -Filter 'activity-*.jsonl' |
                Where-Object LastWriteTime -lt (Get-Date).AddDays(-$keepDays) | Remove-Item
        }
    }
    catch { Write-Err "line $($_.InvocationInfo.ScriptLineNumber): $_" }
    Start-Sleep -Seconds 3   # short: a copy is only watched once seen
}
