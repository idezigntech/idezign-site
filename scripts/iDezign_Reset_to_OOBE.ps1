# ============================================================================
#  iDezign_Reset_to_OOBE.ps1
#
#  Resets a Windows machine to the "Out Of Box Experience" - the first-run
#  setup screen a new PC shows. Used when redeploying a machine to a different
#  client, decommissioning, or preparing for a fresh image capture.
#
#  WHAT THIS DOES (under the hood, via sysprep):
#    - Removes all user profiles except built-in accounts
#    - Strips machine-specific identifiers (SID, hostname history, etc.)
#    - Resets activation grace state where applicable
#    - Shuts the machine down
#    - On NEXT boot, Windows runs OOBE: language, region, keyboard, user
#      account creation, EULA, network, telemetry choices, etc.
#
#  WHAT THIS DOES NOT DO:
#    - It does NOT wipe data drives. Files in C:\Users\<old user> and other
#      user-data locations may be REMOVED by generalize, but data on D:\ etc.
#      is untouched. If you need a full disk wipe, use DBAN, manufacturer
#      utilities, or Windows Reset This PC with the "remove everything +
#      clean drive" option instead.
#    - It does NOT remove installed applications. Chrome, Office, Dentrix,
#      etc. remain installed and will be available to the next user.
#    - It does NOT unjoin the machine from a domain. You must unjoin BEFORE
#      running this script (sysprep generalize fails on domain-joined boxes).
#
#  GOTCHAS:
#    - Sysprep can only be run 3-8 times per OS install before the rearm
#      counter exhausts. This script checks first.
#    - Microsoft Store apps and provisioned AppX packages frequently cause
#      sysprep to fail. We do best-effort cleanup of common offenders.
#    - On a server, sysprep is supported but uncommon; we gate it.
#    - On a Domain Controller, this script REFUSES to run.
#
#  Run as Administrator. Triggers immediate shutdown when complete.
# ============================================================================

#region --- Safety checks ----------------------------------------------------

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]'Administrator')) {
    Write-Host "ERROR: This script must be run as Administrator." -ForegroundColor Red
    # v3.7: there is no Run-Reset-to-OOBE.bat - the Toolkit menu is the launcher.
    Write-Host "Launch it from the iDezign Toolkit menu (which auto-elevates) or right-click -> Run as Administrator." -ForegroundColor Yellow
    Pause
    exit 1
}

$ErrorActionPreference = 'Continue'

# Version stamp - bumped when behavior changes. Shown in console banner.
$ScriptVersion = '2026.12.03-reset-v1.4-prescan-apps'

$ScriptPath = $MyInvocation.MyCommand.Path

# Load shared module if present
$ModulePath = Join-Path $PSScriptRoot 'iDezign_Common.psm1'
if (Test-Path $ModulePath) {
    Import-Module $ModulePath -Force -ErrorAction SilentlyContinue
}

#endregion

#region --- Self-stage to local disk -----------------------------------------
# Sysprep takes 10-30 min and reboots the machine. If we're running from a
# NAS or removable media, that gets pulled mid-flight. Stage locally first.

$StagingDir = 'C:\iDezign_Reset_to_OOBE'
$StagedPath = Join-Path $StagingDir (Split-Path $ScriptPath -Leaf)

if (Get-Command Invoke-iDezignSelfStage -ErrorAction SilentlyContinue) {
    # Preferred path: module helper does freshness check + stages module too.
    # OOBE has no -ResumeAfterUpdate flag (it's a one-shot destructive op),
    # so we never claim resume; check runs every launch.
    $stageResult = Invoke-iDezignSelfStage `
        -ScriptPath $ScriptPath `
        -StagingDir $StagingDir

    if ($stageResult.Error) {
        Write-Host "ERROR staging script: $($stageResult.Error)" -ForegroundColor Red
        Pause
        exit 1
    }
    if ($stageResult.NeedsRestage) {
        Write-Host "Re-launching from local copy..." -ForegroundColor Cyan
        Start-Process -FilePath 'powershell.exe' -ArgumentList @(
            '-NoProfile',
            '-ExecutionPolicy','Bypass',
            '-File', "`"$($stageResult.StagedPath)`""
        )
        exit 0
    }
} elseif ($ScriptPath -ne $StagedPath) {
    # Fallback: module didn't load. Use simple always-stage logic without
    # freshness checks - loses auto-update but still functions.
    Write-Host ""
    Write-Host "Launched from : $ScriptPath" -ForegroundColor DarkGray
    Write-Host "Staging to    : $StagedPath" -ForegroundColor Cyan
    Write-Host "(Sysprep reboots the machine - script must run from local disk.)" -ForegroundColor DarkGray
    Write-Host "(Module not loaded - using fallback staging.)" -ForegroundColor DarkYellow
    Write-Host ""

    try {
        if (-not (Test-Path $StagingDir)) {
            New-Item -Path $StagingDir -ItemType Directory -Force | Out-Null
        }
        Copy-Item -Path $ScriptPath -Destination $StagedPath -Force -ErrorAction Stop
    } catch {
        Write-Host "ERROR staging script: $($_.Exception.Message)" -ForegroundColor Red
        Pause
        exit 1
    }

    Write-Host "Re-launching from local copy..." -ForegroundColor Cyan
    Start-Process -FilePath 'powershell.exe' -ArgumentList @(
        '-NoProfile',
        '-ExecutionPolicy','Bypass',
        '-File', "`"$StagedPath`""
    )
    exit 0
}

#endregion

#region --- Banner + danger warnings -----------------------------------------

Clear-Host
Write-Host ""
Write-Host "############################################################" -ForegroundColor Red
Write-Host "##                                                        ##" -ForegroundColor Red
Write-Host "##         !!  RESET TO OOBE  -  DESTRUCTIVE  !!          ##" -ForegroundColor Red
Write-Host "##                                                        ##" -ForegroundColor Red
Write-Host "############################################################" -ForegroundColor Red
Write-Host ""
Write-Host "  This will run Microsoft's sysprep tool with these flags:" -ForegroundColor Yellow
Write-Host "    sysprep.exe /oobe /generalize /shutdown /quiet" -ForegroundColor Yellow
Write-Host ""
Write-Host "  Result:" -ForegroundColor Yellow
Write-Host "    - All local user profiles will be REMOVED" -ForegroundColor Yellow
Write-Host "    - The machine SID will be regenerated" -ForegroundColor Yellow
Write-Host "    - Hostname history will be wiped" -ForegroundColor Yellow
Write-Host "    - The machine will SHUT DOWN when complete" -ForegroundColor Yellow
Write-Host "    - Next boot will show the Windows OOBE setup wizard" -ForegroundColor Yellow
Write-Host ""
Write-Host "  Survives this process:" -ForegroundColor DarkGray
Write-Host "    - Installed applications (Chrome, Office, etc.)" -ForegroundColor DarkGray
Write-Host "    - Files on data drives (D:, E:, etc.)" -ForegroundColor DarkGray
Write-Host "    - Drivers, Windows activation, OS install" -ForegroundColor DarkGray
Write-Host ""
Write-Host "  Computer : $env:COMPUTERNAME" -ForegroundColor Cyan
Write-Host "  User now : $env:USERNAME" -ForegroundColor Cyan
Write-Host "  Version  : $ScriptVersion$(if(Get-Command Get-iDezignCommonVersion -EA SilentlyContinue){"  |  module: $(Get-iDezignCommonVersion)"})" -ForegroundColor DarkGray
Write-Host ""

#endregion

#region --- Pre-flight: domain controller refusal ---------------------------

try {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    if ($os.ProductType -eq 2) {
        Write-Host "  REFUSING TO RUN - this is a Domain Controller." -ForegroundColor Red
        Write-Host "  Sysprep is not supported on DCs. Demote first via dcpromo or" -ForegroundColor Red
        Write-Host "  Uninstall-ADDSDomainController, then re-run this script." -ForegroundColor Red
        Write-Host ""
        Pause
        exit 1
    }
} catch { }

#endregion

#region --- Pre-flight: domain-joined refusal --------------------------------

try {
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    if ($cs.PartOfDomain) {
        Write-Host "  REFUSING TO RUN - this machine is joined to domain: $($cs.Domain)" -ForegroundColor Red
        Write-Host "  Sysprep /generalize fails on domain-joined machines." -ForegroundColor Red
        Write-Host ""
        Write-Host "  To unjoin first, run (as admin):" -ForegroundColor Yellow
        Write-Host "    Remove-Computer -UnjoinDomainCredential <DOMAIN\admin> -PassThru -Force -Restart" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "  After the machine restarts in a workgroup, re-run this script." -ForegroundColor Yellow
        Write-Host ""
        Pause
        exit 1
    }
} catch { }

#endregion

#region --- Pre-flight: sysprep rearm counter --------------------------------
# Windows allows a limited number of sysprep /generalize runs per install.
# Default is 3 on consumer Windows, can be checked via slmgr.

Write-Host "  Checking sysprep rearm counter..." -ForegroundColor DarkGray
try {
    $rearmOutput = & cscript //nologo "$env:SystemRoot\System32\slmgr.vbs" /dlv 2>&1 | Out-String
    if ($rearmOutput -match 'Remaining Windows rearm count\s*:\s*(\d+)') {
        $rearmCount = [int]$Matches[1]
        Write-Host "  Remaining rearm count: $rearmCount" -ForegroundColor DarkGray
        if ($rearmCount -le 0) {
            Write-Host ""
            Write-Host "  WARNING: Rearm counter is exhausted ($rearmCount)." -ForegroundColor Red
            Write-Host "  sysprep /generalize will likely fail." -ForegroundColor Red
            Write-Host ""
            Write-Host "  Alternatives:" -ForegroundColor Yellow
            Write-Host "    - Use 'Reset this PC' from Settings (Windows GUI)" -ForegroundColor Yellow
            Write-Host "    - Reinstall Windows from scratch" -ForegroundColor Yellow
            Write-Host "    - Run without /generalize (loses SID rotation, profiles still wiped)" -ForegroundColor Yellow
            Write-Host ""
            $cont = Read-Host "  Continue anyway? (Y/N)"
            if ($cont -notmatch '^(y|yes)$') { exit 0 }
        }
    } else {
        Write-Host "  Rearm count unavailable - continuing." -ForegroundColor DarkYellow
    }
} catch {
    Write-Host "  Rearm check failed: $($_.Exception.Message)" -ForegroundColor DarkYellow
}

#endregion

#region --- Pre-flight: pending operations -----------------------------------
# Sysprep fails if Windows is mid-update. Check for the usual signals.

if (Get-Command Test-PendingReboot -ErrorAction SilentlyContinue) {
    Write-Host "  Checking for pending operations..." -ForegroundColor DarkGray
    $pending = Test-PendingReboot
    if ($pending.Count -gt 0) {
        Write-Host ""
        Write-Host "  Pending operations detected:" -ForegroundColor Red
        $pending | ForEach-Object { Write-Host "    - $_" -ForegroundColor Red }
        Write-Host ""
        Write-Host "  Sysprep will likely fail with one of these in progress." -ForegroundColor Red
        Write-Host "  Reboot the machine first, then re-run this script." -ForegroundColor Yellow

        if (Get-Command Invoke-RebootChoice -ErrorAction SilentlyContinue) {
            $rebooted = Invoke-RebootChoice `
                -Reason "Clear pending operations before sysprep" `
                -CountdownSeconds 30 `
                -DeferMessage "Re-run this script after you reboot manually."
            if ($rebooted) { exit 0 }
        } else {
            $cont = Read-Host "  Reboot now and abort sysprep? (Y/N)"
            if ($cont -match '^(y|yes)$') {
                shutdown /r /t 30 /c "Reboot required before sysprep OOBE reset."
                exit 0
            }
        }
        $cont = Read-Host "  Reboot deferred. Continue with sysprep anyway? (Y/N)"
        if ($cont -notmatch '^(y|yes)$') { exit 0 }
    } else {
        Write-Host "  No pending operations." -ForegroundColor DarkGray
    }
}

#endregion

#region --- Pre-flight: BitLocker / Device Encryption ------------------------
# v3.7: sysprep /generalize refuses to run while the OS volume is encrypted
# (or still decrypting). Windows 11 24H2+ turns Device Encryption ON by
# default during OOBE on almost any modern laptop, so this now bites on most
# client machines. Get-BitLockerVolume may be missing on Home SKUs without
# the module - that's a try/catch, not a failure.

Write-Host "  Checking BitLocker / Device Encryption on $env:SystemDrive..." -ForegroundColor DarkGray
$blv = $null
try {
    if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
        $blv = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop
    } else {
        Write-Host "  BitLocker cmdlets not available on this edition - cannot check. If sysprep" -ForegroundColor DarkYellow
        Write-Host "  fails with an encryption error, run 'manage-bde -off $env:SystemDrive' and wait." -ForegroundColor DarkYellow
    }
} catch {
    Write-Host "  BitLocker check failed: $($_.Exception.Message)" -ForegroundColor DarkYellow
}

if ($blv) {
    $blProt   = [string]$blv.ProtectionStatus
    $blStatus = [string]$blv.VolumeStatus
    Write-Host "  Protection: $blProt   Volume: $blStatus   Encrypted: $($blv.EncryptionPercentage)%" -ForegroundColor DarkGray

    if ($blProt -eq 'On' -or $blStatus -ne 'FullyDecrypted') {
        Write-Host ""
        Write-Host "  STOP - $env:SystemDrive is BitLocker / Device Encryption protected." -ForegroundColor Red
        Write-Host "  sysprep /generalize FAILS on an encrypted OS volume. Device Encryption is ON" -ForegroundColor Yellow
        Write-Host "  by default on Windows 11 24H2 and later, so this is normal on newer machines." -ForegroundColor Yellow
        Write-Host ""
        Write-Host "  The volume must be fully decrypted first. Decryption runs in the background" -ForegroundColor Yellow
        Write-Host "  and can take 20 minutes to a few hours depending on disk size." -ForegroundColor Yellow
        Write-Host ""
        Write-Host "  NOTE: the existing recovery key stays tied to the OLD owner's Microsoft/AAD" -ForegroundColor DarkYellow
        Write-Host "  account. After OOBE the new owner gets a fresh key when encryption re-enables." -ForegroundColor DarkYellow
        Write-Host ""
        Write-Host "    (D) Decrypt now and wait for it to finish" -ForegroundColor White
        Write-Host "    (A) Abort - do nothing" -ForegroundColor White
        $blAns = (Read-Host "  Choose D or A").Trim().ToUpper()
        if ($blAns -ne 'D') {
            Write-Host "  Aborted - volume left as-is. Decrypt it (Settings > Privacy & security > Device" -ForegroundColor Yellow
            Write-Host "  encryption, or 'manage-bde -off $env:SystemDrive') and re-run." -ForegroundColor Yellow
            Pause
            exit 0
        }

        try {
            Write-Host "  Starting decryption (Disable-BitLocker -MountPoint $env:SystemDrive)..." -ForegroundColor Cyan
            Disable-BitLocker -MountPoint $env:SystemDrive -ErrorAction Stop | Out-Null
        } catch {
            # Already decrypting is not an error - just fall through to the poll.
            Write-Host "  Disable-BitLocker: $($_.Exception.Message)" -ForegroundColor DarkYellow
        }

        # Poll every 30s, cap at 4 hours. Percentage counts DOWN to 0 while
        # decrypting; VolumeStatus flips to FullyDecrypted when done.
        $blStart   = Get-Date
        $blCapMin  = 240
        $blDone    = $false
        while (-not $blDone) {
            Start-Sleep -Seconds 30
            try {
                $blNow = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop
            } catch {
                Write-Host "  (poll failed: $($_.Exception.Message))" -ForegroundColor DarkYellow
                continue
            }
            $blElapsed = (Get-Date) - $blStart
            Write-Host ("  ...decrypting  {0}% encrypted remaining   status: {1}   ({2:hh\:mm\:ss} elapsed)" -f $blNow.EncryptionPercentage, $blNow.VolumeStatus, $blElapsed) -ForegroundColor DarkGray
            if ([string]$blNow.VolumeStatus -eq 'FullyDecrypted') { $blDone = $true; break }
            if ($blElapsed.TotalMinutes -ge $blCapMin) {
                Write-Host ""
                Write-Host "  Decryption still not finished after $blCapMin minutes - giving up on waiting." -ForegroundColor Red
                Write-Host "  Let it finish (check 'manage-bde -status $env:SystemDrive'), then re-run this script." -ForegroundColor Yellow
                Pause
                exit 1
            }
        }
        Write-Host "  $env:SystemDrive is fully decrypted. Continuing." -ForegroundColor Green
        Write-Host ""
    } else {
        Write-Host "  Not encrypted - OK for sysprep." -ForegroundColor DarkGray
    }
}

#endregion

#region --- Triple confirmation ----------------------------------------------
# This is destructive enough that we want the operator to deliberately commit.
# Step 1: Y/N. Step 2: type the computer name. Step 3: type RESET.

Write-Host ""
Write-Host "============================================================" -ForegroundColor Red
Write-Host "  CONFIRMATION REQUIRED (3 STEPS)" -ForegroundColor Red
Write-Host "============================================================" -ForegroundColor Red
Write-Host ""

$ans = Read-Host "  Step 1/3 - Do you really want to reset this machine to OOBE? (Y/N)"
if ($ans -notmatch '^(y|yes)$') {
    Write-Host "  Aborted at step 1." -ForegroundColor Yellow
    exit 0
}

Write-Host ""
$typed = Read-Host "  Step 2/3 - Type the computer name EXACTLY ($env:COMPUTERNAME)"
if ($typed -ne $env:COMPUTERNAME) {
    Write-Host "  Computer name did not match. Aborted at step 2." -ForegroundColor Yellow
    Write-Host "  (Typed: '$typed'  Expected: '$env:COMPUTERNAME')" -ForegroundColor DarkGray
    exit 0
}

Write-Host ""
$typed = Read-Host "  Step 3/3 - Type 'RESET' (all caps) to proceed"
if ($typed -ne 'RESET') {
    Write-Host "  Aborted at step 3." -ForegroundColor Yellow
    exit 0
}

Write-Host ""
Write-Host "  All confirmations received. Proceeding with OOBE reset..." -ForegroundColor Cyan
Write-Host ""

#endregion

#region --- AppX cleanup (best-effort) ---------------------------------------
# Provisioned AppX packages are the #1 cause of "sysprep failed in CleanupSysprep
# phase" errors. We do a best-effort removal of the most common offenders.
# This won't catch every possible AppX issue but covers ~80% of real-world cases.

Write-Host "[1/3] Cleaning up known problematic AppX packages..." -ForegroundColor Green

# Common culprits - apps that are per-user-installed but block generalize
$problemApps = @(
    'Microsoft.MicrosoftOfficeHub',
    'Microsoft.MicrosoftSolitaireCollection',
    'Microsoft.SkypeApp',
    'Microsoft.GetHelp',
    'Microsoft.Getstarted',
    'Microsoft.OneConnect',
    'Microsoft.YourPhone',
    'Microsoft.WindowsFeedbackHub',
    'Microsoft.XboxGamingOverlay',
    'Microsoft.XboxIdentityProvider',
    'Microsoft.Xbox.TCUI'
)

$removed = 0
foreach ($app in $problemApps) {
    try {
        $appx = Get-AppxPackage -AllUsers -Name $app -ErrorAction SilentlyContinue
        if ($appx) {
            Remove-AppxPackage -Package $appx.PackageFullName -AllUsers -ErrorAction SilentlyContinue
            $removed++
        }
        $prov = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -eq $app }
        if ($prov) {
            Remove-AppxProvisionedPackage -Online -PackageName $prov.PackageName -ErrorAction SilentlyContinue | Out-Null
        }
    } catch { }
}
Write-Host "  Removed/deprovisioned $removed problem app(s)." -ForegroundColor DarkGray

#endregion

#region --- Disable OneDrive ------------------------------------------------
# OneDrive user-mode setup interferes with generalize. Kill the process and
# disable its scheduled tasks.

Write-Host ""
Write-Host "[2/3] Stopping OneDrive to prevent sysprep interference..." -ForegroundColor Green
try {
    Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Get-ScheduledTask -TaskName 'OneDrive*' -ErrorAction SilentlyContinue |
        Disable-ScheduledTask -ErrorAction SilentlyContinue | Out-Null
    Write-Host "  OneDrive stopped and tasks disabled (if present)." -ForegroundColor DarkGray
} catch {
    Write-Host "  (non-fatal) OneDrive cleanup: $($_.Exception.Message)" -ForegroundColor DarkYellow
}

#endregion

#region --- Run sysprep ------------------------------------------------------

Write-Host ""
Write-Host "[3/3] Running sysprep /oobe /generalize /shutdown /quiet..." -ForegroundColor Green
Write-Host "  This typically takes 5-20 minutes." -ForegroundColor DarkGray
Write-Host "  The machine will SHUT DOWN automatically when complete." -ForegroundColor DarkGray
Write-Host "  Next boot will start the Windows OOBE wizard." -ForegroundColor DarkGray
Write-Host ""
Write-Host "  If sysprep fails:" -ForegroundColor DarkGray
Write-Host "    - Log file: C:\Windows\System32\Sysprep\Panther\setupact.log" -ForegroundColor DarkGray
Write-Host "    - Error log: C:\Windows\System32\Sysprep\Panther\setuperr.log" -ForegroundColor DarkGray
Write-Host ""

$sysprepExe = "$env:SystemRoot\System32\Sysprep\sysprep.exe"
if (-not (Test-Path $sysprepExe)) {
    Write-Host "  ERROR: sysprep.exe not found at $sysprepExe" -ForegroundColor Red
    Pause
    exit 1
}

# v3.8: record the reset in the run history BEFORE sysprep takes the machine
# down (no popup - the triple confirm already happened). The record lives in
# ProgramData/HKLM, so the next owner's first Diagnostics run shows that this
# box was reset with the toolkit, and when.
try {
    if (Get-Command Write-iDezignRunRecord -ErrorAction SilentlyContinue) {
        [void](Write-iDezignRunRecord -Tool 'Reset to OOBE' -Version $ScriptVersion -Status 'OK' -Summary 'sysprep /oobe /generalize /shutdown launched')
    }
} catch { }

# v4.3: sysprep /quiet exits with code 0 even when it FAILS (the error only
# goes to setuperr.log), so the old "exit code 0 = success" check told the
# tech "completed successfully" on a machine that was never reset. Success is
# now judged by Windows' own image state, and the usual failure - an app
# installed for one user but not provisioned for all users - is fixed and
# sysprep retried automatically.
$idzErrLog   = "$env:SystemRoot\System32\Sysprep\Panther\setuperr.log"
$idzStateKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State'
function Get-IdzImageState {
    try { return [string](Get-ItemProperty -Path $idzStateKey -Name ImageState -ErrorAction Stop).ImageState } catch { return '' }
}
function Get-IdzNewErrLines {
    param([int]$SkipLines)
    try {
        if (-not (Test-Path -LiteralPath $idzErrLog)) { return @() }
        $all = @(Get-Content -LiteralPath $idzErrLog -ErrorAction Stop)
        if ($all.Count -le $SkipLines) { return @() }
        return @($all[$SkipLines..($all.Count - 1)])
    } catch { return @() }
}

$rc = $null
$idzReset = $false          # true once Windows reports the image as generalized
$idzMaxTries = 20           # v4.4: was 8; sysprep names ONE app per attempt
$idzRemovedPkgs = @()

# v4.4: clear the known blocker up front. Sysprep refuses when an app is
# installed for a user but not provisioned for all users, and it only names
# one such app per attempt (a real Windows 10 POS machine needed 6 attempts:
# Lexmark Printer Home, Winget source, Cross Device, new Outlook, HP Printer
# Control). Find every app that is installed for somebody but is not in the
# provisioned list at all, and remove them in one pass. Frameworks, resource
# packages, system-signed and non-removable packages are left alone. The
# profiles are about to be wiped anyway, so nothing a user keeps is lost.
# Apps that ARE provisioned but were updated for one user are not touched
# here - the retry loop below still handles those one at a time.
try {
    Write-Host "  Looking for apps installed for one user only (sysprep blockers)..." -ForegroundColor DarkGray
    $idzProvNames = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | ForEach-Object { [string]$_.DisplayName })
    $idzOneUser = @(Get-AppxPackage -AllUsers -ErrorAction Stop | Where-Object {
        -not $_.IsFramework -and -not $_.IsResourcePackage -and -not $_.NonRemovable -and
        ([string]$_.SignatureKind -ne 'System') -and ($idzProvNames -notcontains [string]$_.Name)
    })
    if ($idzOneUser.Count -eq 0) {
        Write-Host "  None found." -ForegroundColor DarkGray
    } else {
        Write-Host "  Removing $($idzOneUser.Count) app(s) before sysprep:" -ForegroundColor Yellow
        foreach ($pkg in $idzOneUser) {
            try {
                Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop
                Write-Host "    - removed $($pkg.Name)" -ForegroundColor DarkGray
            } catch {
                Write-Host "    ! could not remove $($pkg.Name) - $($_.Exception.Message)" -ForegroundColor DarkYellow
            }
        }
    }
} catch {
    Write-Host "  (could not pre-scan apps: $($_.Exception.Message) - sysprep will name them one at a time)" -ForegroundColor DarkYellow
}
for ($idzTry = 1; $idzTry -le $idzMaxTries; $idzTry++) {
    $idzSkip = 0
    try { if (Test-Path -LiteralPath $idzErrLog) { $idzSkip = @(Get-Content -LiteralPath $idzErrLog -ErrorAction Stop).Count } } catch { }

    if (Get-Command Start-ProcessWithTimeout -ErrorAction SilentlyContinue) {
        Write-Host "  Launching sysprep (attempt $idzTry, 60-minute timeout)..." -ForegroundColor Yellow
        $rc = Start-ProcessWithTimeout -FilePath $sysprepExe `
                -ArgumentList @('/oobe','/generalize','/shutdown','/quiet') `
                -TimeoutMinutes 60 -Label 'sysprep' -NoNewWindow $false
    } else {
        Write-Host "  Launching sysprep (attempt $idzTry, no timeout protection)..." -ForegroundColor Yellow
        try {
            $p = Start-Process -FilePath $sysprepExe `
                    -ArgumentList '/oobe','/generalize','/shutdown','/quiet' `
                    -Wait -PassThru
            $rc = $p.ExitCode
        } catch {
            Write-Host "  ERROR launching sysprep: $($_.Exception.Message)" -ForegroundColor Red
            $rc = -2
        }
    }
    if ($rc -eq -1 -or $rc -eq -2) { break }

    # Did Windows actually get generalized? A normal running install reads
    # IMAGE_STATE_COMPLETE; a successful /generalize /oobe leaves
    # IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE. Anything else is not success.
    Start-Sleep -Seconds 3
    $idzState = Get-IdzImageState
    if ($idzState -eq 'IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE') { $idzReset = $true; break }
    if ($idzState -eq 'IMAGE_STATE_UNDEPLOYABLE') {
        Write-Host ""
        Write-Host "  sysprep FAILED part-way through (image state: UNDEPLOYABLE)." -ForegroundColor Red
        Write-Host "  Windows is half-generalized; re-running usually will not fix this. Check setuperr.log." -ForegroundColor Yellow
        Get-IdzNewErrLines -SkipLines $idzSkip | Select-Object -Last 12 | ForEach-Object { Write-Host "    $_" -ForegroundColor Yellow }
        $rc = -3
        break
    }

    # Not reset. Read what sysprep wrote and try to fix it.
    $idzNew = @(Get-IdzNewErrLines -SkipLines $idzSkip)
    $idzPkgs = @()
    foreach ($ln in $idzNew) {
        if ($ln -match 'Package\s+(\S+)\s+was installed for a user, but not provisioned for all users') { $idzPkgs += $Matches[1] }
    }
    $idzPkgs = @($idzPkgs | Select-Object -Unique | Where-Object { $idzRemovedPkgs -notcontains $_ })
    if ($idzPkgs.Count -eq 0) {
        Write-Host ""
        Write-Host "  sysprep did NOT reset this machine (image state: $idzState)." -ForegroundColor Red
        if ($idzNew.Count -gt 0) {
            Write-Host "  What sysprep reported:" -ForegroundColor Yellow
            $idzNew | Select-Object -Last 12 | ForEach-Object { Write-Host "    $_" -ForegroundColor Yellow }
        } else {
            Write-Host "  sysprep wrote nothing new to $idzErrLog." -ForegroundColor Yellow
        }
        $rc = -3
        break
    }
    Write-Host "  sysprep refused: $($idzPkgs.Count) app(s) installed for one user only. Removing and retrying..." -ForegroundColor Yellow
    foreach ($pk in $idzPkgs) {
        $idzRemovedPkgs += $pk
        try {
            Remove-AppxPackage -Package $pk -AllUsers -ErrorAction Stop
            Write-Host "    - removed $pk" -ForegroundColor DarkGray
        } catch {
            try { Get-AppxPackage -AllUsers | Where-Object { $_.PackageFullName -eq $pk } | Remove-AppxPackage -AllUsers -ErrorAction Stop; Write-Host "    - removed $pk" -ForegroundColor DarkGray }
            catch { Write-Host "    ! could not remove $pk - $($_.Exception.Message)" -ForegroundColor DarkYellow }
        }
    }
    if ($idzTry -eq $idzMaxTries) {
        Write-Host "  Still failing after $idzMaxTries attempts - stopping." -ForegroundColor Red
        $rc = -3
    }
}

if (-not $idzReset -and $rc -ne -1) {
    try {
        if (Get-Command Write-iDezignRunRecord -ErrorAction SilentlyContinue) {
            [void](Write-iDezignRunRecord -Tool 'Reset to OOBE' -Version $ScriptVersion -Status 'Failed' -Summary 'sysprep did not generalize the machine - see setuperr.log')
        }
    } catch { }
}

if ($idzReset) {
    Write-Host ""
    Write-Host "  sysprep finished and Windows reports the image as reset. Machine should be shutting down now." -ForegroundColor Green
    Write-Host "  If it's still on in 60 seconds, force a shutdown." -ForegroundColor DarkGray
} elseif ($rc -eq -3) {
    Write-Host ""
    Write-Host "  THIS MACHINE WAS NOT RESET. It will boot normally with its users intact." -ForegroundColor Red
    Write-Host "  Full logs:" -ForegroundColor Yellow
    Write-Host "    C:\Windows\System32\Sysprep\Panther\setuperr.log" -ForegroundColor Yellow
    Write-Host "    C:\Windows\System32\Sysprep\Panther\setupact.log" -ForegroundColor Yellow
} elseif ($rc -eq -1) {
    Write-Host ""
    Write-Host "  sysprep TIMED OUT after 60 minutes." -ForegroundColor Red
    Write-Host "  Something is wedged. Check C:\Windows\System32\Sysprep\Panther\setuperr.log" -ForegroundColor Yellow
} else {
    Write-Host ""
    Write-Host "  sysprep returned exit code $rc - likely failed." -ForegroundColor Red
    Write-Host "  Open these logs to diagnose:" -ForegroundColor Yellow
    Write-Host "    C:\Windows\System32\Sysprep\Panther\setuperr.log" -ForegroundColor Yellow
    Write-Host "    C:\Windows\System32\Sysprep\Panther\setupact.log" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Most common cause: a per-user AppX package we didn't catch." -ForegroundColor DarkGray
    Write-Host "  setuperr.log will name the package - remove it and re-run." -ForegroundColor DarkGray
}

#endregion

Write-Host ""
Write-Host "  REMINDER: delete the staging directory before image capture:" -ForegroundColor Yellow
Write-Host "    Remove-Item C:\iDezign_Reset_to_OOBE -Recurse -Force" -ForegroundColor Yellow
Write-Host ""
Pause
