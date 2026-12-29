<#
Check the real state of the VM, not what the other scripts tried to do. Changes nothing.

  .\verify.ps1              after the reboot, while still online
  .\verify.ps1 -Isolated    after switching to the isolated network, before the first sample
  .\verify.ps1 -Cleanup     when everything is ready: delete this kit and the downloads (keeps report.md)
#>
param([switch]$Isolated, [switch]$Cleanup, [string]$FakeInternet = '10.10.10.1')
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'common.ps1')
Get-Local

function Check([string]$Stage, [string]$Item, [scriptblock]$Test, [string]$Bad = 'warning') {
    # The test returns an empty value when all is well, otherwise the reason
    try { $why = (& $Test) -join '; ' } catch { $why = "could not check: $($_.Exception.Message)" }
    if ($why) { Add-Result $Stage $Item $Bad $why; Write-Output "  $($Bad.ToUpper()): $Item - $why" }
    else { Add-Result $Stage $Item 'ok' ''; Write-Output "  ok: $Item" }
}
function RegVal($Path, $Name) { (Get-ItemProperty $Path -Name $Name -ErrorAction SilentlyContinue).$Name }

$S = 'Protection really off'
Write-Output "[$S]"
Check $S 'Defender does not delete or upload samples' {
    if ((Get-Service WinDefend -ErrorAction SilentlyContinue).Status -eq 'Running') {
        $m = Get-MpComputerStatus; $p = Get-MpPreference
        if ($m.IsTamperProtected) { 'Tamper Protection is on' }
        if ($m.RealTimeProtectionEnabled) { 'real-time protection is on' }
        if ($p.MAPSReporting -ne 0) { 'cloud checks are on' }
        if ($p.SubmitSamplesConsent -ne 2) { 'samples can be submitted to Microsoft' }
    }
} 'failed'
Check $S 'Windows Update is off' {
    foreach ($n in 'wuauserv', 'UsoSvc') { $x = Get-Service $n; if ($x.Status -ne 'Stopped' -or $x.StartType -ne 'Disabled') { "$n is $($x.Status)/$($x.StartType)" } }
    foreach ($n in 'WaaSMedicSvc', 'InstallService') { if ((RegVal "HKLM:\SYSTEM\CurrentControlSet\Services\$n" 'Start') -ne 4) { "$n can turn updates back on" } }
    if ((RegVal 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'UseWUServer') -ne 1) { 'the update server is still reachable' }
} 'failed'
Check $S 'SmartScreen is off' { if ((RegVal 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableSmartScreen') -ne 0) { 'still on' } }
Check $S 'Error reporting and telemetry are off' {
    if ((RegVal 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' 'Disabled') -ne 1) { 'crash reports can be uploaded' }
    if ((Get-Service DiagTrack -ErrorAction SilentlyContinue).Status -eq 'Running') { 'DiagTrack is running' }
}
Check $S 'No cloud sync' { if (Get-Process OneDrive -ErrorAction SilentlyContinue) { 'OneDrive is running' } }
Check $S 'Windows firewall does not block samples' { Get-NetFirewallProfile | Where-Object Enabled | ForEach-Object { "$($_.Name) profile is on" } }
Check $S 'No virtualization-based security' {
    $v = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard Win32_DeviceGuard -ErrorAction SilentlyContinue
    if ($v.VirtualizationBasedSecurityStatus -eq 2) { 'running, it breaks some debuggers and drivers' }
}

$S = 'Detectable traces'
Write-Output "[$S]"
$vm = 'VBOX|VirtualBox|innotek|Oracle|QEMU|VMware|Bochs'
Check $S 'BIOS, system and board names' {
    foreach ($c in 'Win32_BIOS', 'Win32_ComputerSystem', 'Win32_BaseBoard', 'Win32_ComputerSystemProduct') {
        $o = Get-CimInstance $c
        foreach ($p in 'Manufacturer', 'Model', 'Product', 'Name', 'Vendor', 'SerialNumber', 'SMBIOSBIOSVersion', 'Version') { if ("$($o.$p)" -match $vm) { "$c.$p = $($o.$p)" } }
    }
}
Check $S 'Disk and DVD names' { @(Get-CimInstance Win32_DiskDrive) + @(Get-CimInstance Win32_CDROMDrive) | ForEach-Object { "$($_.Model)$($_.Name)" } | Where-Object { $_ -match $vm } }
Check $S 'Firmware strings in the registry' {
    $k = Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System'
    if ("$($k.SystemBiosVersion) $($k.VideoBiosVersion)" -match $vm) { 'BIOS version strings' }
    foreach ($t in 'DSDT', 'FADT', 'RSDT', 'SSDT') { if (Get-ChildItem "HKLM:\HARDWARE\ACPI\$t" -ErrorAction SilentlyContinue | Where-Object PSChildName -match 'VBOX') { "ACPI $t" } }
}
Check $S 'Old virtual disk records' { Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\SCSI', 'HKLM:\SYSTEM\CurrentControlSet\Enum\IDE' -ErrorAction SilentlyContinue | Where-Object PSChildName -match $vm | ForEach-Object { $_.PSChildName } }
Check $S 'Hypervisor flag' { if ((Get-CimInstance Win32_ComputerSystem).HypervisorPresent) { 'visible, run host/new-identity.sh with the VM off' } }
Check $S 'Guest Additions' { if ((Get-Service 'VBox*' -ErrorAction SilentlyContinue) -or (Test-Path 'C:\Program Files\Oracle\VirtualBox Guest Additions')) { 'installed' } }
Check $S 'Network card prefix' { Get-NetAdapter | Where-Object { $_.MacAddress -match '^(08-00-27|0A-00-27|00-0C-29|00-50-56|00-05-69|52-54-00)' } | ForEach-Object { $_.MacAddress } }
Check $S 'Machine size looks ordinary' {
    $c = Get-CimInstance Win32_ComputerSystem
    if ($c.NumberOfLogicalProcessors -lt 2) { 'fewer than 2 processors' }
    if ($c.TotalPhysicalMemory -lt 3.7GB) { 'less than 4 GB of memory' }
    if ((Get-Disk | Measure-Object Size -Maximum).Maximum -lt 80GB) { 'disk smaller than 80 GB, a common check' }
}
Check $S 'Computer and user names' {
    foreach ($n in $env:COMPUTERNAME, $env:USERNAME) { if ($n -match 'flare|malware|sandbox|virus|analys|cuckoo|remnux|^(vm|lab|test|sample|vboxuser)') { $n } }
}
Check $S 'Virtual PCI devices (cannot be hidden from inside)' {
    Get-CimInstance Win32_PnPEntity | Where-Object DeviceID -match 'VEN_(80EE|15AD)' | ForEach-Object { ($_.DeviceID -split '&SUBSYS')[0] }
}

if ($Isolated) {
    $S = 'Isolation'
    Write-Output "[$S]"
    # With the redirect rule of the fake internet active every address answers, so look at who answered:
    # a real server on the internet proves its identity with a trusted certificate, the fake one cannot.
    Check $S 'No real internet' {
        foreach ($h in 'www.microsoft.com', 'www.cloudflare.com', 'www.google.com') {
            $t = New-Object Net.Sockets.TcpClient
            try {
                if ($t.ConnectAsync($h, 443).Wait(3000)) { $ssl = New-Object Net.Security.SslStream $t.GetStream(); $ssl.AuthenticateAsClient($h); "$h was reached with a genuine certificate" }
            } catch { } finally { $t.Close() }
        }
    } 'failed'
    Check $S 'Only the fake internet as gateway and DNS' {
        $gw = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | ForEach-Object NextHop | Where-Object { $_ -ne $FakeInternet })
        if ($gw) { "gateway $($gw -join ', ')" }
        $dns = @(Get-NetAdapter | Where-Object Status -eq 'Up' | Get-DnsClientServerAddress -AddressFamily IPv4 | ForEach-Object ServerAddresses | Where-Object { $_ -ne $FakeInternet })
        if ($dns) { "DNS $($dns -join ', ')" }
    } 'failed'
    Check $S 'One network card' { $n = @(Get-NetAdapter | Where-Object Status -eq 'Up').Count; if ($n -gt 1) { "$n cards are up" } } 'failed'
    Check $S 'No shared folders' {
        Get-CimInstance Win32_LogicalDisk | Where-Object DriveType -eq 4 | ForEach-Object { "$($_.DeviceID) $($_.ProviderName)" }
    } 'failed'
    Check $S 'Remote access is off' { if ((Get-Service sshd -ErrorAction SilentlyContinue).StartType -notin $null, 'Disabled') { 'OpenSSH Server is enabled: Set-Service sshd -StartupType Disabled; Stop-Service sshd' } }
}
Write-Output ''
Write-Report

if ($Cleanup) {
    foreach ($d in 'dl', 'tmp') { $p = Join-Path $script:Local.Root $d; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force } }
    foreach ($f in 'common.ps1', 'prepare.ps1', 'install.ps1', 'setup-shell.ps1', 'hide-vm.ps1', 'replace-edge.ps1', 'show-identity.ps1', 'verify.ps1', 'manifest.json', 'tools-guide.html', 'local.json', 'shell-state.json', 'setup.ps1', 'setup-state.json', 'network.ps1', 'test-isolation.ps1', 'watch.ps1') {
        Remove-Item -LiteralPath (Join-Path $KitDir $f) -Force -ErrorAction SilentlyContinue
    }
    if (-not (Get-ChildItem -LiteralPath $KitDir -Force)) { Set-Location $env:SystemDrive\; Remove-Item -LiteralPath $KitDir -Force -ErrorAction SilentlyContinue }
    Clear-Content (Join-Path $env:APPDATA 'Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt') -ErrorAction SilentlyContinue
    Write-Output 'Kit removed. Take the clean snapshot now.'
}
