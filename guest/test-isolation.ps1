<#
Test from inside Windows that nothing real can be reached. Changes nothing. Exit code 0 = isolated.
Run it before every first start of a sample, after isolation.sh check on the host.
The strictest test is with the fake internet off (sudo lab stop) and -NoServer: then nothing at all may answer.

  .\test-isolation.ps1
  .\test-isolation.ps1 -NoServer     the fake internet server is off on purpose
#>
param([string]$Server = '10.10.10.1', [switch]$NoServer)
$ErrorActionPreference = 'SilentlyContinue'
$script:Bad = 0
function Ok($t) { Write-Output "  ok: $t" }
function Bad($t) { Write-Output "  FAILED: $t"; $script:Bad++ }
function Open($ip, $port, $ms = 1500) {
    $t = New-Object Net.Sockets.TcpClient
    try { return ($t.ConnectAsync($ip, $port).Wait($ms) -and $t.Connected) } catch { return $false } finally { $t.Close() }
}
# With the lab running every address answers, so look at who answers: only a real
# server on the internet can show a trusted certificate for its own name.
function Genuine($name, $ip) {
    $t = New-Object Net.Sockets.TcpClient
    try {
        if (-not $t.ConnectAsync($ip, 443).Wait(2500)) { return $false }
        $s = New-Object Net.Security.SslStream $t.GetStream()
        $s.ReadTimeout = 2500; $s.WriteTimeout = 2500
        $s.AuthenticateAsClient($name); return $true
    } catch { return $false } finally { $t.Close() }
}

Write-Output '[Way out]'
$cards = @(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'Loopback' })
if ($cards.Count -eq 1) { Ok 'one network card' } else { Bad "$($cards.Count) network cards are up" }
$v4 = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' } | ForEach-Object IPAddress)
$net = $Server -replace '\.\d+$', '.'
$foreign = @($v4 | Where-Object { -not $_.StartsWith($net) })
if ($v4 -and -not $foreign) { Ok "address $($v4 -join ', ')" } else { Bad "address outside the lab network: $($foreign -join ', ')" }
$gw = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0', '::/0' | Where-Object { $_.NextHop -notin $Server, '0.0.0.0', '::' } | ForEach-Object NextHop)
if ($gw) { Bad "gateway $($gw -join ', ')" } else { Ok 'no gateway except the lab server' }
$dns = @(Get-DnsClientServerAddress | ForEach-Object ServerAddresses | Where-Object { $_ -ne $Server -and $_ -notlike 'fec0:*' } | Select-Object -Unique)
if ($dns) { Bad "DNS server $($dns -join ', ')" } else { Ok 'no DNS server except the lab server' }
$v6 = @(Get-NetIPAddress -AddressFamily IPv6 | Where-Object { $_.IPAddress -match '^[23]' })
if ($v6) { Bad "public IPv6 address $($v6[0].IPAddress)" } else { Ok 'no public IPv6 address' }

Write-Output '[Real servers]'
$real = @{ 'one.one.one.one' = '1.1.1.1'; 'dns.google' = '8.8.8.8'; 'dns.quad9.net' = '9.9.9.9' }
$hit = @($real.Keys | Where-Object { Genuine $_ $real[$_] })
if ($hit) { Bad "reached the real internet: $($hit -join ', ')" } else { Ok 'no real server on the internet answered' }
$proxy = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings')
if ($proxy.ProxyEnable -eq 1) { Bad "a proxy is set: $($proxy.ProxyServer)" } else { Ok 'no proxy' }

Write-Output '[Your computer]'
# 10.0.2.2 is the host as seen from VirtualBox NAT, 192.168.56.1 from a host-only network
if (Open $Server 80) { Write-Output '  note: host not tested, the fake internet answers for every address. Stop it and use -NoServer to test this' }
else {
    $reply = @('10.0.2.2', '10.0.3.2', '192.168.56.1' | Where-Object { Test-Connection $_ -Count 1 -Quiet })
    if ($reply) { Bad "the host answers on $($reply -join ', ')" } else { Ok 'the host does not answer' }
}
$drives = @(Get-CimInstance Win32_LogicalDisk | Where-Object DriveType -eq 4 | ForEach-Object { $_.DeviceID })
if ($drives) { Bad "network drives: $($drives -join ', ')" } else { Ok 'no network drives or shared folders' }
if (Get-Service VBoxService) { Bad 'Guest Additions are installed (clipboard and shared folders become possible)' } else { Ok 'no Guest Additions' }

if (-not $NoServer) {
    Write-Output '[Fake internet]'
    $name = "check-$(Get-Random).example.com"
    $a = @(Resolve-DnsName $name -Type A -DnsOnly | Where-Object IPAddress | ForEach-Object IPAddress)
    if ($a -contains $Server) { Ok "DNS sends any name to $Server" } else { Bad 'DNS does not answer: on the server run "sudo lab start"' }
    try { $r = Invoke-WebRequest "http://$name/" -UseBasicParsing -TimeoutSec 8; Ok "HTTP answers ($($r.StatusCode))" } catch { Bad "HTTP: $($_.Exception.Message)" }
    if (Open '203.0.113.77' 4444) { Ok 'a fixed address on an unusual port is caught too' } else { Write-Output '  note: port 4444 on a fixed address is not answered (normal unless a listener runs on the server)' }
}
Write-Output ''
if ($script:Bad) { Write-Output "NOT ISOLATED OR NOT READY: $script:Bad problem(s). Do not run a sample."; exit 1 }
Write-Output 'ISOLATED.'
