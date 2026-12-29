<#
Warn when something this kit turned off comes back and could spoil your work: Defender deletes
or uploads samples, updates restart the VM and fill the captures.

  .\watch.ps1             install the watcher (setup.ps1 does this)
  .\watch.ps1 -Remove     take it out

It looks 8 minutes after sign-in, because Windows turns some things back on late, then once an
hour. It shows a message only when there is a problem, once per start for the same problem.
It changes nothing, uses no network and stays after verify.ps1 -Cleanup.
#>
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
Get-Local
Enter-Single
$Stage = 'Watcher'; $Failed = @(); $DryRun = $false
if (-not $script:Local.Watch) { $script:Local.Watch = (New-Word) + '.ps1'; $script:Local.WatchTask = (New-Title) + ' ' + (New-Title); Save-Local }
$file = Join-Path $script:Local.Root $script:Local.Watch

if ($Remove) {
    Step 'remove the watcher' {
        Get-ScheduledTask -TaskName $script:Local.WatchTask -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false
        Remove-Item -LiteralPath $file, "$file.txt" -Force -ErrorAction SilentlyContinue
    }
} else {
    Step 'warn when Defender, updates or removed programs come back' {
        $code = @'
$ErrorActionPreference = 'SilentlyContinue'
$bad = @()
if ((Get-Service WinDefend).Status -eq 'Running') {
    $m = Get-MpComputerStatus
    if ($m.RealTimeProtectionEnabled) { $bad += 'Defender is on: it can delete or upload your samples and tools.' }
    if ($m.IsTamperProtected) { $bad += 'Tamper Protection is on: Defender cannot be kept off.' }
}
foreach ($n in 'wuauserv', 'UsoSvc') {
    $s = Get-Service $n
    if ($s -and ($s.Status -eq 'Running' -or $s.StartType -ne 'Disabled')) { $bad += "Windows Update is back ($n): it can restart the VM and adds traffic to your captures." }
}
if (Get-NetFirewallProfile | Where-Object Enabled) { $bad += 'The Windows firewall is on: it can block a sample and change what you see.' }
if (Get-Process OneDrive) { $bad += 'OneDrive is running: it can copy your files to the cloud.' }
if (EDGEGONE -and (Test-Path "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe")) { $bad += 'Microsoft Edge was installed again: it adds traffic to your captures.' }
$seen = "$PSCommandPath.txt"
if (-not $bad) { Remove-Item $seen; exit }
$now = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('s') + ' ' + ($bad -join ' ')
if ((Get-Content $seen -Raw) -and (Get-Content $seen -Raw).Trim() -eq $now) { exit }
Set-Content $seen $now
$text = "Something that was turned off is on again:`n`n- " + ($bad -join "`n- ") + "`n`nDo not start a sample now. Go back to your clean snapshot, or run prepare.ps1 again and restart."
$null = (New-Object -ComObject WScript.Shell).Popup($text, 0, 'Analysis VM: check before you continue', 4144)
'@
        $edgeGone = -not (Test-Path "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe")
        $code = $code.Replace('EDGEGONE', $(if ($edgeGone) { '$true' } else { '$false' }))
        New-Item -ItemType Directory -Path $script:Local.Root -Force
        Set-Content -LiteralPath $file $code -Encoding ASCII
        # It runs with administrator rights, so ordinary users must not be able to change it
        icacls $file /inheritance:r /grant '*S-1-5-18:F' '*S-1-5-32-544:F'
        if ($LASTEXITCODE) { throw 'could not protect the watcher' }
        $a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$file`""
        $t = New-ScheduledTaskTrigger -AtLogOn
        $t.Delay = 'PT8M'
        $t.Repetition = (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Hours 1)).Repetition
        # The group instead of a name: hide-vm.ps1 may rename the computer
        $p = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-544' -RunLevel Highest
        Register-ScheduledTask -TaskName $script:Local.WatchTask -Action $a -Trigger $t -Principal $p -Force `
            -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew)
    }
}
Write-Report
if ($Failed) { exit 1 }
