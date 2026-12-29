<#
Switch Windows between the isolated lab network and a normal one. Run as administrator.

  .\network.ps1 -Lab       fixed address, the fake internet server is gateway and DNS
  .\network.ps1 -Online    automatic address (DHCP)

This only sets addresses. The isolation itself is done on the host with isolation.sh.
#>
param([switch]$Lab, [switch]$Online, [string]$Address = '10.10.10.10', [string]$Server = '10.10.10.1')
$ErrorActionPreference = 'Stop'
if ($Lab -eq $Online) { throw 'Use -Lab or -Online.' }
$card = @(Get-NetAdapter -Physical | Where-Object { $_.InterfaceDescription -notmatch 'Loopback|Npcap' })
if ($card.Count -ne 1) { throw "Expected one network card, found $($card.Count)." }
$i = $card[0].ifIndex
Remove-NetRoute -InterfaceIndex $i -DestinationPrefix '0.0.0.0/0' -Confirm:$false -ErrorAction SilentlyContinue
if ($Lab) {
    Set-NetIPInterface -InterfaceIndex $i -AddressFamily IPv4 -Dhcp Disabled
    Get-NetIPAddress -InterfaceIndex $i -AddressFamily IPv4 -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false
    New-NetIPAddress -InterfaceIndex $i -IPAddress $Address -PrefixLength 24 -DefaultGateway $Server | Out-Null
    Set-DnsClientServerAddress -InterfaceIndex $i -ServerAddresses $Server
    # IPv6 would be a second way out that the lab server does not see
    Disable-NetAdapterBinding -Name $card[0].Name -ComponentID ms_tcpip6
} else {
    Get-NetIPAddress -InterfaceIndex $i -AddressFamily IPv4 -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false
    Set-NetIPInterface -InterfaceIndex $i -AddressFamily IPv4 -Dhcp Enabled
    Set-DnsClientServerAddress -InterfaceIndex $i -ResetServerAddresses
    Enable-NetAdapterBinding -Name $card[0].Name -ComponentID ms_tcpip6
    ipconfig /renew | Out-Null
}
Clear-DnsClientCache
Write-Output "Done: $(if ($Lab) { "$Address, server $Server" } else { 'automatic address' })"
