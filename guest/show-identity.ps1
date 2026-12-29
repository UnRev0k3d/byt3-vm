# Shows the hardware identity that software inside the VM can see. Changes nothing.
$ProgressPreference='SilentlyContinue'
$b=Get-CimInstance Win32_BIOS; $c=Get-CimInstance Win32_ComputerSystem; $m=Get-CimInstance Win32_BaseBoard; $u=Get-CimInstance Win32_ComputerSystemProduct
"BIOS: $($b.Manufacturer) | $($b.SMBIOSBIOSVersion) | serial $($b.SerialNumber)"
"System: $($c.Manufacturer) | $($c.Model) | UUID $($u.UUID)"
"Board: $($m.Manufacturer) | $($m.Product)"
"Disk: " + ((Get-CimInstance Win32_DiskDrive | % { "$($_.Model) / $($_.SerialNumber)" }) -join '; ')
"DVD: " + ((Get-CimInstance Win32_CDROMDrive).Name -join '; ')
"GPU: " + ((Get-CimInstance Win32_VideoController).Name -join '; ')
"MAC: " + ((Get-NetAdapter).MacAddress -join '; ')
"Reg: " + ((Get-ItemProperty HKLM:\HARDWARE\DESCRIPTION\System).SystemBiosVersion -join ',') + ' | ' + ((Get-ItemProperty HKLM:\HARDWARE\DESCRIPTION\System).VideoBiosVersion -join ',')
foreach($t in 'DSDT','FADT','RSDT'){ "ACPI ${t}: " + ((Get-ChildItem "HKLM:\HARDWARE\ACPI\$t" -EA SilentlyContinue).PSChildName -join ',') }
"Hypervisor present: $($c.HypervisorPresent)"
"VBox devices: " + ((Get-CimInstance Win32_PnPEntity | ? { $_.DeviceID -match 'VEN_80EE|VBOX' }).Name -join '; ')
"GuestAdditions: " + (Test-Path 'C:\Program Files\Oracle\VirtualBox Guest Additions')
$d=Get-MpComputerStatus; "Tamper $($d.IsTamperProtected) RealTime $($d.RealTimeProtectionEnabled)"
