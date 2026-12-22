# Upload logger: steps and commands

Logs which client files any app may send (browser, WhatsApp, Telegram...). Blocks nothing, warns no one. Only admins can read the log.

Run every command in **PowerShell as administrator** (right-click > Run as administrator).

## 1. Prepare (any PC)
1. Download Sysmon from Microsoft: https://learn.microsoft.com/sysinternals/downloads/sysmon
2. Unzip, put `Sysmon64.exe` in the `winlogger` folder
3. Copy the `winlogger` folder to the laptop, e.g. `Downloads`

## 2. Create the test account (on the laptop, as admin)
In the copied `winlogger` folder:
```powershell
powershell -ExecutionPolicy Bypass -File .\new-test-user.ps1                # Standard account "client", no password
powershell -ExecutionPolicy Bypass -File .\new-test-user.ps1 -AskPassword   # same, with a password
powershell -ExecutionPolicy Bypass -File .\new-test-user.ps1 -Name tester   # other name
```
Then: sign out, sign in as `client` **once** (creates its folders), sign out, sign back in as admin.

## 3. Install
Same folder:
```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1 -User client -RemoveSource
```
- Copies the kit to `C:\Program Files\UploadGuard\kit` (admins only), installs, deletes the download (`-RemoveSource`)
- Data in another folder too? Add `-Watch 'D:\Data'`
- Watched by default: `C:\Users\client\` Desktop, Documents, Downloads, Pictures, Videos, Music, plus `C:\Users\Public` and other drives (`D:\`...). Folders a watched file gets copied to are added automatically

Setup also makes Chrome, Edge, Brave and Firefox use Windows DNS, so the log shows site names, not IPs (blocks nothing). **Restart the browsers after setup** (close all windows). Check: `chrome://policy` / `edge://policy` / `brave://policy` show `BuiltInDnsClientEnabled` = false, `DnsOverHttpsMode` = off; Firefox `about:policies` shows `DNSOverHTTPS`.

Any app or browser that reads a client file is logged. Opera, Vivaldi, Yandex may still show IPs (no policy). Tor Browser always shows IPs: a `file` row by `firefox.exe` with only IPs is likely Tor.

## 4. Test
Sign in as `client`:
- Double-click a PDF (expect `opened`, no alert)
- Attach a file in Gmail, Chrome or Edge (expect `file`, alert)
- Send a file in WhatsApp/Telegram desktop, if installed (expect `file`, alert)
- Right-click a folder > Compress to ZIP (expect `archive`, alert)
- Copy a file from Documents to `C:\Users\Public` or another drive (expect `copied`), then attach that copy in Gmail (expect `file`, alert)

## 5. Read the log
Sign in as admin, wait 30 s:
```powershell
cd 'C:\Program Files\UploadGuard\kit'
powershell -ExecutionPolicy Bypass -File .\show-log.ps1 -Days 1           # window, sort/filter
powershell -ExecutionPolicy Bypass -File .\show-log.ps1 -Alerts           # only alerts, last 7 days
powershell -ExecutionPolicy Bypass -File .\show-log.ps1 -Days 1 -Table    # in the console
```

| Kind | Meaning | Alert |
|---|---|---|
| `file` | App read a file picked inside it (attach, upload). **Where** = sites it talks to (browser: sites used in the 30 min before, background noise hidden; the upload site is likely one of them, usually near the top) | Yes, if the app is online |
| `opened` | User opened the file (double-click) | No |
| `net` | App contacted a new site within 10 min of picking a file. **What** = those files | Yes |
| `archive` | Zip/7z/rar created | Yes |
| `copied` | A watched file was copied outside the watched folders. **Where** = the original. The copy is watched too, so sending it shows as `file` | Yes |
| `service` | Logger started (e.g. reboot), or an event log was cleared | Cleared = yes |

Alert = **may have sent**, not proof. No file content, no byte count.

## 6. Clear the log and retest
Close the apps used before, then:
```powershell
Stop-ScheduledTask UploadGuardApps
Remove-Item C:\ProgramData\UploadGuard\logs\* -Force
Start-ScheduledTask UploadGuardApps
```
Wait 5 s, test again.

## 7. If nothing shows
```powershell
Get-ScheduledTask UploadGuardApps | Select State                  # should be Running
Get-Content C:\ProgramData\UploadGuard\logs\errors.txt
Get-ChildItem C:\ProgramData\UploadGuard\logs
Get-Service Sysmon64                                              # should be Running
```

## 8. Before giving the laptop to the client
```powershell
net user client *                                                  # set a password
cd 'C:\Program Files\UploadGuard\kit'
powershell -ExecutionPolicy Bypass -File .\make-standard.ps1 -User client   # make sure not admin, shows BitLocker
```
- Clear the test log (step 6)
- Tell the client in writing that file activity is logged; get a signature

## Other commands
```powershell
cd 'C:\Program Files\UploadGuard\kit'
powershell -ExecutionPolicy Bypass -File .\setup.ps1 -User <name>          # watch another account instead
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1                   # remove logger, keep logs
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveSysmon     # also remove Sysmon
Remove-LocalUser client                                                    # delete test account (then C:\Users\client by hand)
```

**Update to a new version:** copy the new `winlogger` (with `Sysmon64.exe`) to the laptop, run `setup.ps1 -User client -RemoveSource` from it.

## Where things are
| Path | What |
|---|---|
| `C:\Program Files\UploadGuard\kit` | Scripts + Sysmon64.exe (admins only) |
| `C:\Program Files\UploadGuard\winlogger` | Running logger + config + `watched-extra.txt` (folders added by copies) (admins only) |
| `C:\ProgramData\UploadGuard\logs` | `activity-YYYY-MM-DD.jsonl`, `errors.txt`. Kept 90 days (admins only) |
| Task Scheduler > `UploadGuardApps` | Runs the logger at boot as SYSTEM |
