# Stop data leaks: Windows 11 Pro laptop (Lenovo 83GW)

Goal: ~~user can send files, but gets a warning, must give a reason, and it is logged~~ → user is **not blocked or warned**; USB + Bluetooth off, every file an app may send is logged for the admin (client comfort, scope change 2026-12-22). No subscription.

**Current scope: Phase 4 (USB, Bluetooth: done), Phase 5, Phase 6, Phase 7 (logger).** ~~Phases 1-3~~ → dropped: no extension, no Chrome lock, no AppLocker.

**Do the phases in order. Stop at Phase 1 if the test fails.** Run commands in PowerShell **as admin**.

## Before you start
- [ ] Back up the laptop's important files
- [ ] Create a restore point
- [ ] Have 2 accounts: **admin** (you, password secret) and **standard** (the user)
- [ ] Sign in once as the user, so the account exists fully

## ~~Phase 1: Test the extension~~ (dropped)
1. [ ] Copy only the `deploy` folder to the laptop, e.g. `C:\Temp\deploy`. **Never copy `private`**: it holds the signing key.
2. [ ] Install:
   ```powershell
   cd C:\Temp\deploy
   powershell -ExecutionPolicy Bypass -File .\install.ps1
   ```
3. [ ] Close Chrome fully, reopen, wait 1 minute, open `chrome://extensions`

| What you see | Meaning | Do |
|---|---|---|
| "Upload Guard", no Remove button | Works, **no Google admin account needed** | Go to step 4 |
| Nothing | Chrome may have refused it | Open `chrome://policy`, reload, read the error beside `ExtensionInstallForcelist`. See "If Chrome refuses" |

4. [ ] Sign in as the **standard user** and test:

| Test | Expected |
|---|---|
| Attach a file in Gmail / Outlook web, press Cancel | File not attached |
| Same, type a reason, OK | File attached |
| OK with empty reason | Asks again |
| Drag a file into the page | Warning |
| Paste a screenshot (Ctrl+V) | Warning |
| Try to remove the extension | Not possible |
| Open `C:\Program Files\UploadGuard\logs` | Access denied |
| Reboot, attach again | Still warns |

5. [ ] Test every site they really use: Google Drive, WhatsApp Web, WeTransfer...
6. [ ] As admin, read the log:
   ```powershell
   Get-Content 'C:\Program Files\UploadGuard\logs\uploads.jsonl' -Encoding UTF8
   ```

Undo any time: `powershell -ExecutionPolicy Bypass -File .\uninstall.ps1` (keeps logs).

### If Chrome refuses
**Tested on the laptop (Win 11 Pro, no domain): refused**, "not detected as enterprise managed". ~~Maybe no Google admin account needed~~ → enrollment or a store listing is required.

Pick one:
- **Chrome Enterprise Core**: create the Google admin account, generate an enrollment token, then:
  ```powershell
  # No New-Item -Force here: on an existing key it wipes the policies already set
  Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Google\Chrome' CloudManagementEnrollmentToken 'YOUR-TOKEN'
  ```
  Restart Chrome, check `chrome://policy` again.
- **Chrome Web Store, unlisted**: ~$5 once, no admin account.

## ~~Demo now (no Google account, not locked)~~ (dropped)
For showing the manager only: the user **can** remove it this way.

1. [ ] Copy the `extension` folder to the laptop, e.g. `C:\Temp\extension`. Keep it there: Chrome runs it from that folder
2. [ ] `install.ps1` already run? Good, logging works. If not, run it (Phase 1, step 2)
3. [ ] Open `chrome://extensions`, turn on **Developer mode** (top right)
4. [ ] **Load unpacked** > choose `C:\Temp\extension`
5. [ ] Reload any tab that was already open, then attach a file

Before the real rollout: click **Remove** on it and turn Developer mode off.

## ~~Phase 2: Lock Chrome~~ (dropped)
1. [ ] Set the policies:
   ```powershell
   $c = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
   if (-not (Test-Path $c)) { New-Item $c -Force | Out-Null }
   $p = @{
     IncognitoModeAvailability = 1   # no incognito
     BrowserGuestModeEnabled   = 0   # no guest mode
     BrowserAddPersonEnabled   = 0   # no new profiles
     DeveloperToolsAvailability = 2  # no dev tools
     RemoteDebuggingAllowed    = 0
     SyncDisabled              = 1   # no sync to a personal account
   }
   $p.GetEnumerator() | % { Set-ItemProperty $c $_.Key $_.Value -Type DWord }
   # Block all other extensions (force-installed ones still work)
   New-Item "$c\ExtensionInstallBlocklist" -Force | Out-Null
   Set-ItemProperty "$c\ExtensionInstallBlocklist" '1' '*'
   ```
2. [ ] Restart Chrome, check `chrome://policy`: no errors

## ~~Phase 3: Block other browsers and apps (AppLocker)~~ (dropped)
**Careful: wrong rules can lock people out.** Apply every Deny to the **standard user only**, never "Everyone".

1. [ ] Open `secpol.msc` > Application Control Policies > AppLocker
2. [ ] Executable Rules: right-click > **Create Default Rules**. Same for Windows Installer, Script and Packaged app Rules
3. [ ] Executable Rules: add **Deny** rules, user = the standard user, type = Path:

| Block | Path |
|---|---|
| Edge | `%PROGRAMFILES%\Microsoft\Edge\Application\*` |
| Firefox (if installed) | `%PROGRAMFILES%\Mozilla Firefox\*` |
| Outlook classic | `*\OUTLOOK.EXE` |
| OneDrive | `*\OneDrive.exe` |
| Command-line transfer | `%SYSTEM32%\curl.exe`, `%SYSTEM32%\ftp.exe`, `%SYSTEM32%\OpenSSH\*`, `%SYSTEM32%\bitsadmin.exe` |
| PowerShell | `*\powershell.exe`, `*\powershell_ise.exe`, `*\pwsh.exe` |
| Remote Desktop | `%SYSTEM32%\mstsc.exe` |

   Do **not** block `EdgeWebView`: other apps need it.
4. [ ] Packaged app Rules: **Deny** for the user: new Outlook, Microsoft Store, Phone Link, WhatsApp, Telegram, Copilot (those installed)
5. [ ] AppLocker > Properties: tick all 4, set **Audit only**
6. [ ] Start the service, then reboot:
   ```powershell
   sc.exe config appidsvc start= auto
   sc.exe start appidsvc
   ```
7. [ ] Use the laptop as the user for a day. Check Event Viewer > Applications and Services Logs > Microsoft > Windows > AppLocker
8. [ ] All good? Change to **Enforce rules**. Test the user, **and** that admin still works

The default rules also stop apps run from Downloads, Desktop or a portable folder.

## Phase 4: USB, Bluetooth, sharing
Disabled drivers are not enough; use policy too.

1. [ ] `gpedit.msc` > Computer Configuration > Administrative Templates > System > Removable Storage Access > **All Removable Storage classes: Deny all access** = Enabled
2. [ ] Keep Bluetooth disabled in Device Manager. If the BIOS has a Bluetooth switch, turn it off there too
3. [ ] Block Windows file sharing out:
   ```powershell
   New-NetFirewallRule -DisplayName 'Block SMB out' -Direction Outbound -Protocol TCP -RemotePort 445 -Action Block
   ```
   Skip this if they use a company file server or shared printer.
4. [ ] Test: USB key, phone by cable, SD card. None should open

## Phase 5: Protect the laptop itself
1. [ ] User account is **Standard**: ~~Settings > Accounts > Other users~~ → `winlogger\make-standard.ps1 -User client` (run as admin, from the admin account)
2. [ ] BitLocker on for C:. Save the recovery key **off** the laptop, **before** changing the BIOS
3. [ ] BIOS (F1 at boot, or Fn+F1): set supervisor password, turn off USB boot, keep Secure Boot on. **Losing this password can mean replacing the motherboard**
4. [ ] Windows Update and Defender on

## Phase 6: People
1. [ ] Tell the user in writing that uploads are logged, have them sign. Check local privacy law
2. [ ] Decide who reads the log, and how often (weekly?)

## Phase 7: Log all apps (winlogger)
**All steps and commands: [winlogger/README.md](winlogger/README.md)**

Logs, for the standard user: ~~apps started~~, which of their files each app reads (opened or picked), hosts an app contacts right after a file is picked, zips created. Blocks nothing. Admin only. (App starts dropped from the log: too noisy, 2026-12-22.)

1. [ ] Download Sysmon from Microsoft (learn.microsoft.com/sysinternals/downloads/sysmon), put `Sysmon64.exe` in `winlogger`
2. [ ] Copy `winlogger` to the laptop, e.g. `C:\Temp\winlogger`
3. [ ] Install (use the user's account name; add `-Watch` for any other data folder):
   ```powershell
   cd C:\Temp\winlogger
   powershell -ExecutionPolicy Bypass -File .\install.ps1 -User client -Watch 'D:\TestData'
   ```
4. [ ] As the user: open a file from Documents in Notepad, attach a file in Gmail (Chrome and Edge), send one in WhatsApp/Telegram desktop, zip a folder
5. [ ] As admin, wait 30 s, then:
   ```powershell
   .\show-log.ps1 -Days 1          # window, sortable
   .\show-log.ps1 -Alerts -Table   # only what matters, in the console
   ```
   Errors: `C:\ProgramData\UploadGuard\logs\errors.txt`

How to read it: `Alert` = an app that uses the internet read a user file, or a zip was made. It means **"may have sent"**, not "sent". Files the user just opened (double-click) show as `opened`, no alert. Opening via an app's File > Open still alerts For browsers, `Where` lists sites looked up in the 2 min before: the upload site is likely one of them.

6. [ ] ~~Keep browser site names visible (a setting, blocks nothing). Chrome and Edge both:~~ → setup.ps1 does this now, plus `BuiltInDnsClientEnabled` = 0 (else only IPs show). Manual version, for reference:
   ```powershell
   foreach ($k in 'HKLM:\SOFTWARE\Policies\Google\Chrome', 'HKLM:\SOFTWARE\Policies\Microsoft\Edge') {
     if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
     Set-ItemProperty $k DnsOverHttpsMode 'off'
   }
   ```

**Shortest way (test account + safe install):**
1. Put `Sysmon64.exe` in `winlogger`, copy `winlogger` to the laptop (e.g. Downloads)
2. PowerShell as admin, in that folder: `powershell -ExecutionPolicy Bypass -File .\new-test-user.ps1` (makes Standard account `client`, ~~asks a password~~ → no password for testing; add one before handing over: `net user client *`)
3. Sign in as `client` once, sign out, back to admin
4. `powershell -ExecutionPolicy Bypass -File .\setup.ps1 -User client -RemoveSource`: copies the kit to `C:\Program Files\UploadGuard\kit` (admin only), installs, deletes the download
5. Sign in as `client`, test. Back as admin: `cd 'C:\Program Files\UploadGuard\kit'`, `.\show-log.ps1`

**Test as admin first, then switch to the client:**
- Test: `.\install.ps1 -User <your admin name>` (warning about admin is expected)
- Client: just rerun `.\install.ps1 -User client`. It stops watching the admin folders and watches `C:\Users\client\Desktop`, `Documents`, `Downloads`... by itself. Sign in once as client before
- Then `.\make-standard.ps1 -User client`

Undo: `.\uninstall.ps1` (add `-RemoveSysmon` to remove Sysmon too). Logs kept.

## Limits: tell the boss
- **It warns, it does not stop.** The user can type any reason and send
- It does not know if a file is sensitive
- Not covered: pasted **text**, typed text, phone photos of the screen, printing
- Some sites may upload in a way the extension misses. Test each one
- If the local service is down, the warning still shows but **nothing is logged**
- Want real blocking? Allow uploads only on approved sites. Needs a change to the extension
- winlogger: no file **content**, no **byte count**. It shows "app X read file Y and talks to host Z", not proof it was sent
- winlogger: only watched folders (Desktop, Documents, Downloads, Pictures, Videos, Music, plus `-Watch`). Files elsewhere are missed
- winlogger: browser secure DNS can hide host names. Phase 7 step 6 turns it off
- winlogger: browser upload site is a best guess (sites looked up just before), not certain
- winlogger: copies out of watched folders are caught by same name or size. ~~Copy to an unwatched folder then upload: missed~~ → caught (2026-12-22). Still missed: "Save as" under a new name with changed content
- Nothing is blocked: the user **can** send. The log tells you after
- ~~Limits above about the warning/extension~~ → no longer apply (extension dropped)

## Folder
| Path | What |
|---|---|
| `deploy/` | Copy this to the laptop |
| `extension/` | Source. Warning text is at the top of `guard.js` |
| `build.sh` | Repack after a change. Raise `version` in `manifest.json` first, then rerun `install.ps1` |
| `winlogger/` | App logger (Phase 7). Copy to the laptop with `Sysmon64.exe` |
| `private/` | Signing key. Keep secret, back it up. Lost key = new extension ID |
