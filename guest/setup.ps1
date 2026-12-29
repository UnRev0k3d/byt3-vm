<#
Do everything with one command, in PowerShell as administrator, inside a fresh Windows 10 VM.
Take a snapshot first: this turns off protection and updates and has no undo.

  Set-ExecutionPolicy -Scope Process Bypass -Force
  .\setup.ps1                                 asks for the level
  .\setup.ps1 -Level basic -AcceptLicenses    no questions
  .\setup.ps1 -KeepEdge -NoHide -NoWatch      leave out the optional parts
  .\setup.ps1 -Stop                           do not continue after the next restart

Order: prepare, restart, install, shortcuts, Helium instead of Edge, hide the VM, watcher, restart, check.
It continues by itself after each restart, once you are signed in. If a step stops, fix what
it says and run .\setup.ps1 again: it goes on from the same step. Result: report.md on the desktop.
#>
param(
    [ValidateSet('basic', 'intermediate', 'advanced')][string]$Level,
    [switch]$AcceptLicenses, [switch]$KeepEdge, [switch]$NoHide, [switch]$KeepName, [switch]$NoWatch, [switch]$Stop
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'common.ps1')
Get-Local
$StateFile = Join-Path $KitDir 'setup-state.json'
$TaskName = "$($script:Local.Menu) $($script:Local.Desktop)"

function Say([string]$Text) { Write-Host "`n=== $Text" -ForegroundColor Cyan }
function Save-State { $script:State | ConvertTo-Json | Set-Content -LiteralPath $StateFile -Encoding UTF8 }
function Remove-Task { Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false }

# Every step runs in its own process, so its lock and its exit code stay its own
function Run([string]$File, [string[]]$More) {
    Say $File
    & "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot $File) @More | Out-Host
    return $LASTEXITCODE
}

# Windows is often busy right after a start. Wait for it instead of failing.
function Wait-Ready {
    $end = (Get-Date).AddMinutes(15); $told = ''
    while ($true) {
        $wait = @(Test-Environment | Where-Object { $_ -match 'Close these programs|installation is running' })
        if (-not $wait) { return }
        if ((Get-Date) -gt $end) { throw "Still not ready after 15 minutes: $($wait -join '; ')" }
        if ("$wait" -ne $told) { Write-Host "  waiting: $($wait -join '; ')"; $told = "$wait" }
        Start-Sleep 10
    }
}

function Restart-Later([int]$Next) {
    $script:State.Step = $Next; Save-State
    # "start" lets the task end at once. Changing or removing a task that still runs would end this script too.
    $line = "/c start `"`" `"$PSHOME\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -NoExit -File `"$(Join-Path $PSScriptRoot 'setup.ps1')`""
    $do = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\cmd.exe" -Argument $line
    $who = New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\$env:USERNAME" -LogonType Interactive -RunLevel Highest
    $how = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 4)
    # No user in the trigger: hide-vm.ps1 renames the computer, which would make the name invalid
    Register-ScheduledTask -TaskName $TaskName -Action $do -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Principal $who -Settings $how -Force | Out-Null
    Say 'Restarting in 15 seconds. Sign in again and it continues by itself.'
    shutdown /r /t 15 | Out-Null
    if ($LASTEXITCODE -notin 0, 1190) { throw "Windows refused to restart (code $LASTEXITCODE). Restart it yourself." }
    exit 0
}

function Restart-IfPending([int]$Step) {
    if (-not (@(Test-Environment) -match 'reboot is pending')) { return }
    if ($script:State.Extra -ge 2) { throw 'Windows still asks for a restart after two of them. Look at Windows Update, then run setup.ps1 again.' }
    $script:State.Extra++
    Say 'Windows needs a restart first'
    Restart-Later $Step
}

if ($Stop) { Remove-Task; Remove-Item $StateFile -Force -ErrorAction SilentlyContinue; Write-Host 'Stopped. What is done stays done.'; exit 0 }

if (Test-Path -LiteralPath $StateFile) {
    $j = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
    $script:State = @{ Step = [int]$j.Step; Level = $j.Level; Accept = [bool]$j.Accept; KeepEdge = [bool]$j.KeepEdge; NoHide = [bool]$j.NoHide; KeepName = [bool]$j.KeepName; NoWatch = [bool]$j.NoWatch; Extra = [int]$j.Extra }
    Say "Continuing at step $($script:State.Step) of 3, level $($script:State.Level)"
} else {
    $hard = @(Test-Environment -Need Online | Where-Object { $_ -notmatch 'Close these programs|installation is running' })
    if ([Environment]::OSVersion.Version.Build -ge 22000) { $hard += 'This is Windows 11. The scripts are written for Windows 10.' }
    try { if ((Get-MpComputerStatus).IsTamperProtected) { $hard += 'Tamper Protection is on. Turn it off by hand: Windows Security > Virus & threat protection > Manage settings.' } } catch { }
    if ($hard) { $hard | ForEach-Object { Write-Host "  problem: $_" -ForegroundColor Red }; Write-Host 'Nothing was changed.'; exit 2 }
    if (-not $Level) {
        Write-Host "`n  1) basic         first look at a file and its behaviour`n  2) intermediate  + disassemblers (Ghidra, Binary Ninja)`n  3) advanced      + debuggers (x64dbg, dnSpyEx)"
        $n = Read-Host 'Level 1, 2 or 3'
        if ($n -notin '1', '2', '3') { Write-Host 'No level chosen, nothing was changed.'; exit 2 }
        $Level = ('basic', 'intermediate', 'advanced')[[int]$n - 1]
    }
    if ($Level -ne 'basic' -and -not $AcceptLicenses) {
        $AcceptLicenses = (Read-Host "Binary Ninja Free is for evaluation and non-commercial use only`n(https://docs.binary.ninja/about/license/free.html). Accept and install it? (y/n)") -match '^(y|yes)$'
    }
    $script:State = @{ Step = 1; Level = $Level; Accept = [bool]$AcceptLicenses; KeepEdge = [bool]$KeepEdge; NoHide = [bool]$NoHide; KeepName = [bool]$KeepName; NoWatch = [bool]$NoWatch; Extra = 0 }
    Save-State
}

switch ($script:State.Step) {
    1 {
        Wait-Ready
        Restart-IfPending 1
        if ((Run 'prepare.ps1') -ne 0) { throw 'prepare.ps1 stopped, see above. Fix it and run setup.ps1 again.' }
        Restart-Later 2
    }
    2 {
        Wait-Ready
        Restart-IfPending 2
        # Until the first restart Windows still runs the service that repairs Windows Update,
        # and it can undo step 1. It is gone now, so this time it stays off.
        if ((Run 'prepare.ps1' @('-Only', 'Updates')) -ne 0) { throw 'Windows Update could not be turned off, see above.' }
        $more = @('-Level', $script:State.Level); if ($script:State.Accept) { $more += '-AcceptLicenses' }
        $code = Run 'install.ps1' $more
        if ($code -eq 2) { throw 'install.ps1 stopped, see above. Fix it and run setup.ps1 again.' }
        if ($code) { Write-Host '  Some tools failed. Run install.ps1 again later, it only fetches what is missing.' -ForegroundColor Yellow }
        Wait-Ready
        if (-not $script:State.KeepEdge) { $null = Run 'replace-edge.ps1' }
        $null = Run 'setup-shell.ps1'
        if (-not $script:State.NoHide) { $null = Run 'hide-vm.ps1' $(if ($script:State.KeepName) { , '-KeepName' }) }
        if (-not $script:State.NoWatch) { $null = Run 'watch.ps1' }
        Restart-Later 3
    }
    3 {
        Remove-Task
        # Windows turns some things back on minutes after a start, so an early check proves nothing
        Say 'Waiting until Windows has been up for 7 minutes, then checking'
        while (((Get-Date) - (Get-CimInstance Win32_OperatingSystem).LastBootUpTime).TotalMinutes -lt 7) { Start-Sleep 10 }
        $null = Run 'verify.ps1'
        Remove-Item $StateFile -Force
        Say 'Finished. Read "Needs attention" in report.md on the desktop.'
        Write-Host 'Then isolate the network on the host (isolation.sh) and take a clean snapshot.'
    }
}
