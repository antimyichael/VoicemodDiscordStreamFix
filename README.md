# Voicemod Discord Mute Watcher

A lightweight PowerShell background watcher that fixes a common Voicemod + Discord
screensharing issue: when **Share Stream Audio** is enabled, Discord captures a
second audio session from Voicemod's virtual output line, which duplicates your
mic audio into the stream on top of your normal voice audio. This script detects
that session and automatically mutes it so there's no manual trip into the Windows Volume
Mixer required, every time you stream.

## The problem

Voicemod creates a virtual audio device (`Voicemod Virtual Audio Device (WDM)`)
used as your microphone input into Discord. When you screenshare with **Share
Stream Audio** turned on, Discord *also* opens a **render** session on that same
virtual device to capture it for the stream separate from the **capture**
session used for your actual mic. That render session is not muted by default,
so viewers hear your voice doubled (once through your live mic, once through the
captured stream audio).

The standard fix is manual: Volume Mixer → find the Voicemod Line device → mute
the Discord entry there every single time you start a stream. This script
automates that.

## How it works

The script polls (every 2 seconds by default) using [NirSoft's SoundVolumeView](https://www.nirsoft.net/utils/sound_volume_command_line.html)
console tool (`svcl.exe`) to:

1. Enumerate all active audio sessions.
2. Filter for an **Application** session where:
   - `Direction = Render`
   - `Device Name` matches `*Voicemod*`
   - `Name` matches `*Discord*`
3. If that session exists and is not muted, mute it.
4. If it doesn't exist (you're not currently screensharing with audio), do nothing.

The lookup is **dynamic** which means it does not hardcode a session ID. Windows' raw audio
session identifiers embed the process's install path *and* process ID, both of
which change on every Discord update and every Discord restart. A hardcoded ID
would silently stop matching the moment either happened. Filtering live by
device/direction/name avoids that entirely and requires no maintenance.

It runs as a Windows Scheduled Task at logon, fully in the background so there's no
console window, nothing to remember to launch.

## Requirements

- Windows 10/11
- [Voicemod](https://www.voicemod.net/)
- Discord (any channel/build like PTB, Stable, Canary all work, the name match is
  generic)
- [SoundVolumeCommandLine (`svcl.exe`)](https://www.nirsoft.net/utils/sound_volume_command_line.html) -
  console tool, does the actual muting
- [SoundVolumeView (`SoundVolumeView.exe`)](https://www.nirsoft.net/utils/sound_volume_view.html) -
  GUI tool, **optional**, only needed once for troubleshooting/inspection (see
  below). Not required for normal operation.

## Setup

### 1. Download svcl.exe

If you don't want to use the svcl.exe from this repo, grab the 64-bit build from NirSoft and place it somewhere permanent, e.g.
`C:\Tools\svcl.exe`. (I would suggest making this exact folder just so you don't have to change the script)

### 2. Download this script

Place `VoicemodDiscordMuteWatcher.ps1` in the same folder (or anywhere you like, just note the path).

### 3. Unblock the script file

Windows flags downloaded files with a "Mark of the Web" tag that blocks
unsigned scripts from running. Unblock it once:

```powershell
Unblock-File -Path "C:\Tools\VoicemodDiscordMuteWatcher.ps1"
```

Without this step the script will fail to load with an `UnauthorizedAccess` /
"not digitally signed" error, and it will fail **silently** if launched via a
Scheduled Task (no console window to show the error).

### 4. Edit the config block

Open the script and check the top config section:

```powershell
$SvclPath                    = "C:\Tools\svcl.exe"
$DiscordProcessNamePattern   = "*Discord*"
$VoicemodDeviceNamePattern   = "*Voicemod*"
$PollIntervalSeconds         = 2
```

Update `$SvclPath` to match wherever you placed `svcl.exe`. The name patterns
are broad by default and shouldn't need changes unless you've renamed your
Voicemod device or run a Discord build with an unusual process name.

### 5. Test it manually first

Run the VoicemodDiscordMuteWatcher.ps1 by right-clicking on it and selecting "Run with Powershell"

or...

Run it directly in a normal PowerShell window before automating anything:

```powershell
powershell.exe -NoExit -File "C:\Tools\VoicemodDiscordMuteWatcher.ps1"
```

Start a screenshare with Share Stream Audio enabled, and watch for a
`Muted 'Discord PTB' on 'Voicemod Virtual Audio Device (WDM)' (was unmuted)`
line to appear in the log within a couple seconds. The log lives at:

```
%LOCALAPPDATA%\VoicemodMuteWatcher\watcher.log
```

If nothing happens, see **Troubleshooting** below.

### 6. Register it as a Scheduled Task (background autostart)
(If you used the AutoStartScript.ps1, skip this because it'll mess things up...? I think)
Once confirmed working, run this **once**, in an elevated PowerShell window,
to make it start automatically and invisibly every time you log in:

```powershell
$action   = New-ScheduledTaskAction -Execute "powershell.exe" `
                -Argument "-WindowStyle Hidden -ExecutionPolicy Bypass -File `"C:\Tools\VoicemodDiscordMuteWatcher.ps1`""
$trigger  = New-ScheduledTaskTrigger -AtLogOn
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -Hidden
Register-ScheduledTask -TaskName "VoicemodDiscordMuteWatcher" `
    -Action $action -Trigger $trigger -Settings $settings -RunLevel Limited
```

**Use `-AtLogOn`, not `-AtStartup`.** `AtStartup` runs under the SYSTEM account,
which is a different Windows logon session than your interactive desktop.
Audio session visibility is scoped per logon session, so a SYSTEM-context task
will not see your Discord/Voicemod sessions at all. `AtLogOn` runs in your own
session and is required for this to work.

To verify it's set up correctly:

```powershell
(Get-ScheduledTask -TaskName "VoicemodDiscordMuteWatcher").Triggers[0].CimClass.CimClassName
# Expect: MSFT_TaskLogonTrigger

(Get-ScheduledTask -TaskName "VoicemodDiscordMuteWatcher").Principal
# UserId should be your own account, not SYSTEM
```

Log off and back on (or reboot) to confirm it starts automatically without
any manual command.

## Usage

Once the Scheduled Task is registered, there's nothing to do. it runs
silently in the background from login onward. Just stream as normal; the
Discord render session on your Voicemod line will be muted automatically
within a couple seconds of the session appearing, and it re-corrects itself
if manually unmuted while a stream is still active.

### Manually starting/stopping

```powershell
Start-ScheduledTask -TaskName "VoicemodDiscordMuteWatcher"
```

To stop it, find and kill the running process (there's no window to close):

```powershell
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like "*VoicemodDiscordMuteWatcher*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
```

### Removing the Scheduled Task entirely

```powershell
Unregister-ScheduledTask -TaskName "VoicemodDiscordMuteWatcher" -Confirm:$false
```

## Troubleshooting

**Log stays empty after starting the task.**
Almost always the "unsigned script" issue. See Setup step 3. Run `Unblock-File`
on the script and confirm the Scheduled Task action includes
`-ExecutionPolicy Bypass`.

**Log shows "Lock file present... Exiting" every time.**
A previous run didn't shut down cleanly (crash, forced kill, power loss) and
left a stale lock behind. The script's lock file is PID-aware. On startup it
checks whether the PID inside the lock file is actually still a running
`powershell` process, and clears the lock automatically if not. If you're on
an older copy of the script without this check, delete the lock manually:

```powershell
Remove-Item "$env:LOCALAPPDATA\VoicemodMuteWatcher\watcher.lock" -Force
```

**It mutes the wrong thing / mutes your mic too.**
This should not happen with the dynamic `Direction -eq "Render"` filter used in
this version, but if you're troubleshooting a variant of the script, confirm
with:

```powershell
& "C:\Tools\svcl.exe" /scomma "" | ConvertFrom-Csv |
    Where-Object { $_.Name -like "*Discord*" } |
    Select-Object Name, Direction, "Device Name", Muted
```

You should see separate rows for `Capture` (your mic) and `Render` on the
Voicemod device - only the `Render` row should ever be targeted.

**Task exists and runs, but never finds a session.**
Confirm the task's Principal is your own user account and not SYSTEM (see
Setup step 6) - audio session visibility won't cross logon session boundaries.

**Multiple stray `powershell.exe` processes running.**
Usually leftover manual test runs (e.g. closing a `-NoExit` window with the X
instead of letting the script exit cleanly). Identify and clear them with:

```powershell
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Select-Object ProcessId, CommandLine
```

## Known limitations

- Polling-based (default 2-second interval), not event-driven - there's a
  small window between the session appearing and it getting muted. Lowering
  `$PollIntervalSeconds` trades faster reaction for more frequent `svcl.exe`
  calls.
- Windows-only (uses the Windows Core Audio session model via SoundVolumeView).
- Requires the Scheduled Task to run in your interactive logon session, not as
  a service or under SYSTEM.
- Depends on a third-party tool (`svcl.exe`) rather than a signed/first-party
  API - review NirSoft's tool before deploying if that's a concern in your
  environment.

## License

MIT - do whatever you want with it.