# Shows a Windows notification when Ahoge was last signed over 5 days ago, or when the signing date can't be read.
# push-to-phone.sh re-signs from day 3, so 5 days means it has been failing. Needs Windows PowerShell 5.1.
# Usage: .\Scripts\warn-expiry.ps1 [-Print]      -Print writes the message instead of showing it
#        .\Scripts\warn-expiry.ps1 -Install      registers the AhogeExpiry task, daily at 12:00 and 19:00
# The task runs a copy in ~\.ahoge-push, so it still runs if the repo is moved. Run -Install again after an edit.
# Do not embed the script with -EncodedCommand: Windows Defender blocks that as malware.
param(
    [string]$SignedAt = '\\wsl.localhost\Ubuntu-24.04\home\*\.ahoge-push\installed-at',
    [switch]$Print,
    [switch]$Install
)
$ErrorActionPreference = 'Stop'

if ($Install) {
    $copy = Join-Path (New-Item -ItemType Directory -Force (Join-Path $HOME '.ahoge-push')) 'warn-expiry.ps1'
    Copy-Item $PSCommandPath $copy -Force
    $action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$copy`""
    $triggers = '12:00', '19:00' | ForEach-Object { New-ScheduledTaskTrigger -Daily -At $_ }
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
    Register-ScheduledTask -TaskName 'AhogeExpiry' -Action $action -Trigger $triggers -Settings $settings -Force | Out-Null
    'AhogeExpiry checks the signature daily at 12:00 and 19:00. Remove it with: Unregister-ScheduledTask AhogeExpiry'
    return
}

$fix = 'Open Apple Devices, then plug in and unlock the iPhone.'
try {
    $signed = [DateTimeOffset]::FromUnixTimeSeconds([long](Get-Content $SignedAt | Select-Object -First 1)).LocalDateTime
    if ($signed.Year -lt 2020) { throw 'no signing date' }
    $expires = $signed.AddDays(7)
    if ((Get-Date) -ge $expires) { $title = 'Ahoge has expired' }
    elseif ((Get-Date) -ge $signed.AddDays(5)) { $title = "Ahoge expires $($expires.ToString('ddd d MMM, h:mm tt'))" }
    else { if ($Print) { "ok until $expires" }; return }
    $body = "It was last signed on $($signed.ToString('d MMM')). $fix"
}
catch {
    $title = 'Ahoge signature check failed'
    $body = 'The last signing date could not be read from WSL, so Ahoge may expire without a warning.'
}
if ($Print) { "$title | $body"; return }

[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
[void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom, ContentType = WindowsRuntime]
$xml = [Windows.Data.Xml.Dom.XmlDocument]::new()
# A reminder stays on screen until it is dismissed.
$xml.LoadXml("<toast scenario=`"reminder`"><visual><binding template=`"ToastGeneric`"><text>$title</text><text>$body</text></binding></visual><actions><action activationType=`"system`" arguments=`"dismiss`" content=`"`"/></actions></toast>")
$app = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($app).Show([Windows.UI.Notifications.ToastNotification]::new($xml))
