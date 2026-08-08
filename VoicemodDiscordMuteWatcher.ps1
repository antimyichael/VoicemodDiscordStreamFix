<#
.SYNOPSIS
    Watches for Discord's audio session on the Voicemod virtual line and
    auto-mutes it, so "Share Stream Audio" doesn't double-broadcast your mic.

.NOTES
    Requires svcl.exe (console version of NirSoft's SoundVolumeView).
    Download: https://www.nirsoft.net/utils/sound_volume_command_line.html

    This version looks up the target session dynamically every poll cycle
    instead of relying on a hardcoded Item ID. Discord's raw Item ID embeds
    its install path AND process ID, so it changes on every Discord update
    AND every Discord restart -- a hardcoded ID silently stops matching
    the moment either happens. Dynamic lookup avoids that entirely.

.SETUP
    1. Download svcl.exe and update $SvclPath below.
    2. Update $DiscordProcessNamePattern / $VoicemodDeviceNamePattern below
       if your setup differs (e.g. you use Discord Stable instead of PTB).
    3. IMPORTANT: if you downloaded this file, run this once before first use:
           Unblock-File -Path "<path to this file>"
       Otherwise Windows will silently refuse to load the script (it will
       NOT show as running, and the log file will stay empty).
    4. Run this script once manually to confirm it logs correctly.
    5. Set it up as a Scheduled Task (see bottom of this file) to run
       hidden at logon.
#>

# ---------------- CONFIG ----------------
$SvclPath                    = "C:\Tools\svcl.exe"
$DiscordProcessNamePattern   = "*Discord*"      # matches DiscordPTB.exe, Discord.exe, etc.
$VoicemodDeviceNamePattern   = "*Voicemod*"     # matches the Voicemod virtual device name
$PollIntervalSeconds         = 2
$LogPath                     = "$env:LOCALAPPDATA\VoicemodMuteWatcher\watcher.log"
$LockPath                    = "$env:LOCALAPPDATA\VoicemodMuteWatcher\watcher.lock"
# -----------------------------------------

function Write-Log {
    param([string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Add-Content -Path $LogPath -Value "[$timestamp] $Message"
}

function Get-TargetSession {
    # Dynamically finds the current Discord render session on the Voicemod
    # device. Returns the matching row (with its live Item ID) or $null.
    $csv = & $SvclPath /scomma "" 2>$null
    if ([string]::IsNullOrWhiteSpace($csv)) { return $null }

    $rows = $csv | ConvertFrom-Csv
    $match = $rows | Where-Object {
        $_.Type -eq "Application" -and
        $_.Direction -eq "Render" -and
        $_.Name -like $DiscordProcessNamePattern -and
        $_."Device Name" -like $VoicemodDeviceNamePattern
    } | Select-Object -First 1

    return $match
}

function Mute-Session {
    param($Session)
    & $SvclPath /Mute $Session."Item ID" | Out-Null
    Write-Log "Muted '$($Session.Name)' on '$($Session."Device Name")' (was unmuted)."
}

# ---------------- STARTUP ----------------
$logDir = Split-Path $LogPath -Parent
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }

if (Test-Path $LockPath) {
    $lockedPid = Get-Content -Path $LockPath -ErrorAction SilentlyContinue
    $stillRunning = $false

    if ($lockedPid -match '^\d+$') {
        $existingProcess = Get-Process -Id ([int]$lockedPid) -ErrorAction SilentlyContinue
        if ($existingProcess -and $existingProcess.ProcessName -eq "powershell") {
            $stillRunning = $true
        }
    }

    if ($stillRunning) {
        Write-Log "Lock file present and PID $lockedPid is still running. Exiting."
        exit
    }
    else {
        Write-Log "Stale lock file found (PID $lockedPid not running). Clearing and continuing."
        Remove-Item $LockPath -Force -ErrorAction SilentlyContinue
    }
}
Set-Content -Path $LockPath -Value $PID

if (-not (Test-Path $SvclPath)) {
    Write-Log "ERROR: svcl.exe not found at $SvclPath. Update `$SvclPath and retry."
    Remove-Item $LockPath -Force
    exit 1
}

Write-Log "Watcher started (dynamic lookup mode)."

try {
    # ---------------- MAIN LOOP ----------------
    while ($true) {
        $session = Get-TargetSession

        if ($null -eq $session) {
            # No matching session right now (not screensharing with audio) - do nothing
        }
        elseif ($session.Muted -eq "No" -or $session.Muted -eq "0") {
            Mute-Session -Session $session
        }
        # if already muted, no action needed

        Start-Sleep -Seconds $PollIntervalSeconds
    }
}
finally {
    Write-Log "Watcher stopped."
    Remove-Item $LockPath -Force -ErrorAction SilentlyContinue
}

<#
.SCHEDULED TASK SETUP (run once in an elevated PowerShell prompt)

    $action    = New-ScheduledTaskAction -Execute "powershell.exe" `
                    -Argument "-WindowStyle Hidden -ExecutionPolicy Bypass -File `"C:\Path\To\VoicemodDiscordMuteWatcher.ps1`""
    $trigger   = New-ScheduledTaskTrigger -AtLogOn
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName "VoicemodDiscordMuteWatcher" `
        -Action $action -Trigger $trigger -Settings $settings -RunLevel Limited
#>