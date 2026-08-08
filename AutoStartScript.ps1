$action   = New-ScheduledTaskAction -Execute "powershell.exe" `
                -Argument "-WindowStyle Hidden -ExecutionPolicy Bypass -File `"C:\Tools\VoicemodDiscordMuteWatcher.ps1`""
$trigger  = New-ScheduledTaskTrigger -AtLogOn
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -Hidden
Register-ScheduledTask -TaskName "VoicemodDiscordMuteWatcher" `
    -Action $action -Trigger $trigger -Settings $settings -RunLevel Limited