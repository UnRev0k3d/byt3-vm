<#
Optional: make it harder for a sample to notice that it runs in an analysis VM.
Run host/new-identity.sh on the host first (VM off), then this inside the VM, then reboot.

  .\hide-vm.ps1 -DryRun
  .\hide-vm.ps1                       new computer name, ordinary-looking files, VM traces removed
  .\hide-vm.ps1 -KeepName             or -ComputerName NAME

Check the result with verify.ps1. It defeats simple checks for names and strings. Timing
checks and VirtualBox's PCI devices remain visible. There is no undo: take a snapshot first.
#>
param([string]$ComputerName, [switch]$KeepName, [switch]$DryRun, [switch]$Force)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$script:Failed = @()
$script:Stage = 'Hide VM'
$script:NoSave = [bool]$DryRun
. (Join-Path $PSScriptRoot 'common.ps1')
Get-Local
if (-not $DryRun) { Enter-Single }

Write-Output '[Checks]'
$problems = @(Test-Environment)
foreach ($p in $problems) { Write-Output "  problem: $p" }
if (-not $problems) { Write-Output '  all good' }
if ($problems -and -not $Force -and -not $DryRun) { throw 'Fix the problems above, or use -Force.' }
if ((Get-CimInstance Win32_BIOS).Manufacturer -match 'innotek|VirtualBox') {
    Write-Output '  note: the BIOS still says VirtualBox. Run host/new-identity.sh on the host with the VM off.'
    if (-not $DryRun) { Add-Result $script:Stage 'hardware identity from the host' 'manual' 'run host/new-identity.sh with the VM off' }
}

Write-Output '[Hide VM]'
if (-not $KeepName) {
    if (-not $ComputerName) {
        # Same pattern Windows Setup uses for a fresh installation
        $ComputerName = 'DESKTOP-' + (-join (1..7 | ForEach-Object { '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ'[(Get-Random -Maximum 36)] }))
    }
    Step "rename the computer from $env:COMPUTERNAME to $ComputerName" { Rename-Computer -NewName $ComputerName -Force -WarningAction SilentlyContinue }
}
$docs = [Environment]::GetFolderPath('MyDocuments')
if (@(Get-ChildItem $docs -File -ErrorAction SilentlyContinue).Count -lt 5) {
    Step 'add ordinary-looking files to Documents and Pictures' {
        $subject = 'budget','shopping','meeting','travel','insurance','recipes','invoice','contacts','rent','course','books','gym','birthday',
                   'garden','kitchen','car','school','wedding','doctor','bank','photos','moving','camera','phone','holiday','tax','music','bike'
        $kind = 'list','notes','plan','draft','copy','final','new','old','ideas','details','summary','2','info'
        $words = @(1..60 | ForEach-Object { New-Word }) + $subject + $kind
        $names = @($subject | Get-Random -Count (Get-Random -Minimum 7 -Maximum 20) | ForEach-Object { "$_ $($kind | Get-Random)" })
        foreach ($n in $names) {
            $ext = Get-Random -InputObject 'txt','csv','rtf'
            $lines = 1..(Get-Random -Minimum 8 -Maximum 60) | ForEach-Object { ($words | Get-Random -Count 6) -join $(if ($ext -eq 'csv') { ',' } else { ' ' }) }
            if ($ext -eq 'rtf') { $lines = @('{\rtf1\ansi') + ($lines | ForEach-Object { "$_\par" }) + '}' }
            $f = Join-Path $docs "$n.$ext"
            if (Test-Path $f) { continue }
            Set-Content $f $lines -Encoding ASCII
            $d = (Get-Date).AddDays(-(Get-Random -Minimum 5 -Maximum 400)).AddMinutes(-(Get-Random -Maximum 1440))
            $i = Get-Item $f; $i.CreationTime = $d; $i.LastWriteTime = $d.AddHours((Get-Random -Maximum 90))
        }
        Add-Type -AssemblyName System.Drawing
        $pics = [Environment]::GetFolderPath('MyPictures')
        foreach ($k in 1..(Get-Random -Minimum 4 -Maximum 14)) {
            $d = (Get-Date).AddDays(-(Get-Random -Minimum 5 -Maximum 400))
            $f = Join-Path $pics ('IMG_{0:yyyyMMdd_HHmmss}.jpg' -f $d)
            $bmp = New-Object Drawing.Bitmap 1280, 960; $g = [Drawing.Graphics]::FromImage($bmp)
            foreach ($q in 1..40) {
                $c = [Drawing.Color]::FromArgb((Get-Random -Maximum 256), (Get-Random -Maximum 256), (Get-Random -Maximum 256))
                $br = New-Object Drawing.SolidBrush $c
                $g.FillEllipse($br, (Get-Random -Maximum 1280), (Get-Random -Maximum 960), (Get-Random -Minimum 50 -Maximum 600), (Get-Random -Minimum 50 -Maximum 600))
                $br.Dispose()
            }
            $g.Dispose(); $bmp.Save($f, [Drawing.Imaging.ImageFormat]::Jpeg); $bmp.Dispose()
            (Get-Item $f).CreationTime = $d; (Get-Item $f).LastWriteTime = $d
        }
    }
}

# Leftovers of VirtualBox unattended setup. unattend.xml can also hold the account password.
foreach ($f in 'C:\Windows\Panther\unattend.xml','C:\Windows\Panther\Unattend\unattend.xml','C:\vboxpostinstall.log','C:\VBOXPOST.CMD') {
    if (Test-Path -LiteralPath $f) { Step "delete setup leftover $f" { Remove-Item -LiteralPath $f -Force } }
}
Step 'remove records of old virtual disks that are no longer connected' {
    $gone = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { -not $_.Present -and $_.InstanceId -match 'VBOX|VMWARE|QEMU' })
    foreach ($d in $gone) { pnputil /remove-device "$($d.InstanceId)"; if ($LASTEXITCODE -notin 0, 3010) { throw "pnputil exit code $LASTEXITCODE" } }
}
# HKLM\HARDWARE is rebuilt at every boot, so this has to run at every boot. Random names on purpose.
Step 'rewrite firmware strings in the registry at each start' {
    $code = @'
$ErrorActionPreference = 'SilentlyContinue'
$b = Get-CimInstance Win32_BIOS
if ($b.Manufacturer -match 'innotek|Oracle|VirtualBox|VBOX') { exit }
$oem = (Get-ChildItem 'HKLM:\HARDWARE\ACPI\FADT' | Select-Object -First 1).PSChildName
if (-not $oem -or $oem -match 'VBOX') { $oem = (($b.Manufacturer -replace '[^A-Za-z]', '').ToUpper() + '______').Substring(0, 6) }
$k = 'HKLM:\HARDWARE\DESCRIPTION\System'
Set-ItemProperty $k SystemBiosVersion ([string[]]("$oem - 1072009", $b.SMBIOSBIOSVersion)) -Type MultiString
Set-ItemProperty $k VideoBiosVersion ([string[]]('Hardware Version 0.0')) -Type MultiString
Set-ItemProperty $k SystemBiosDate ('{0:MM/dd/yy}' -f $b.ReleaseDate)
foreach ($t in 'DSDT', 'FADT', 'RSDT', 'SSDT') {
    foreach ($s in Get-ChildItem "HKLM:\HARDWARE\ACPI\$t") {
        if ($s.PSChildName -notmatch 'VBOX') { continue }
        reg copy "HKLM\HARDWARE\ACPI\$t\$($s.PSChildName)" "HKLM\HARDWARE\ACPI\$t\$oem" /s /f
        if ($LASTEXITCODE -eq 0) { reg delete "HKLM\HARDWARE\ACPI\$t\$($s.PSChildName)" /f }
    }
}
'@
    $dir = $script:Local.Root
    New-Item -ItemType Directory -Path $dir -Force
    $file = Join-Path $dir $script:Local.Script
    Set-Content -LiteralPath $file $code -Encoding ASCII
    # SYSTEM runs this file, so ordinary users must not be able to change it
    icacls $file /inheritance:r /grant '*S-1-5-18:F' '*S-1-5-32-544:F'
    if ($LASTEXITCODE) { throw 'could not protect the startup script' }
    $a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$file`""
    $p = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -RunLevel Highest
    Register-ScheduledTask -TaskName $script:Local.Task -Action $a -Principal $p -Trigger (New-ScheduledTaskTrigger -AtStartup) -Force `
        -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -Priority 1)
    Start-ScheduledTask -TaskName $script:Local.Task
}

Write-Output ''
if ($DryRun) { Write-Output 'Dry run, nothing was changed.' }
else {
    if ($script:Failed) { Write-Output "Finished with $($script:Failed.Count) failed step(s), see the report." } else { Write-Output 'Done. Reboot, then run verify.ps1.' }
    Write-Report
}
