# Shared by the other scripts (dot-sourced): per-machine random names and the report.
$KitDir    = $PSScriptRoot
$LocalFile = Join-Path $KitDir 'local.json'

function New-Word {
    # Pronounceable random word, so no fixed list ends up as a signature
    $c = 'bcdfglmnprstv'; $v = 'aeiou'; $w = ''
    foreach ($i in 1..(Get-Random -Minimum 2 -Maximum 5)) { $w += $c[(Get-Random -Maximum $c.Length)]; $w += $v[(Get-Random -Maximum $v.Length)] }
    if ((Get-Random -Maximum 2) -eq 1) { $w += $c[(Get-Random -Maximum $c.Length)] }
    return $w
}
function New-Title { $w = New-Word; return $w.Substring(0, 1).ToUpper() + $w.Substring(1) }

function Save-Local { ConvertTo-Json -InputObject $script:Local -Depth 5 | Set-Content -LiteralPath $LocalFile -Encoding UTF8 }

# Names chosen once per machine, and results so far. Delete local.json only before the first run.
function Get-Local {
    if (Test-Path -LiteralPath $LocalFile) {
        $j = ConvertFrom-Json (Get-Content -LiteralPath $LocalFile -Raw)
        $aliases = @{}
        if ($j.Aliases) { foreach ($p in $j.Aliases.PSObject.Properties) { $aliases[$p.Name] = [string]$p.Value } }
        $script:Local = @{ Root = [string]$j.Root; Menu = [string]$j.Menu; Label = [string]$j.Label; Desktop = [string]$j.Desktop
                           Guide = [string]$j.Guide; Task = [string]$j.Task; Script = [string]$j.Script
                           Watch = [string]$j.Watch; WatchTask = [string]$j.WatchTask
                           Aliases = $aliases; Results = @($j.Results | Where-Object { $_ }) }
    } else {
        do { $root = 'C:\' + (New-Title) } while (Test-Path -LiteralPath $root)
        $script:Local = @{ Root = $root; Menu = (New-Title); Label = 'Open in'; Desktop = (New-Title); Guide = (New-Word) + '.html'
                           Task = (New-Title) + ' ' + (New-Title); Script = (New-Word) + '.ps1'
                           Watch = (New-Word) + '.ps1'; WatchTask = (New-Title) + ' ' + (New-Title); Aliases = @{}; Results = @() }
        if (-not $script:NoSave) { Save-Local }
    }
}

# Status: ok, failed, manual, skipped, warning. A new result for the same item replaces the old one.
function Add-Result([string]$Stage, [string]$Item, [string]$Status, [string]$Detail) {
    $script:Local.Results = @($script:Local.Results | Where-Object { -not ($_.Stage -eq $Stage -and $_.Item -eq $Item) })
    $script:Local.Results += New-Object PSObject -Property @{
        Stage = $Stage; Item = $Item; Status = $Status; Detail = $Detail; Time = (Get-Date -Format 's') }
}

function Write-Report {
    Save-Local
    $r = @($script:Local.Results)
    $clean = { param($t) ([string]$t -replace '\s+', ' ' -replace '\|', '/').Trim() }
    $md = @('# Setup report', '', "Updated: $(Get-Date -Format 'yyyy-MM-dd HH:mm')", '', '## Summary', '', '| Result | Count |', '|---|---|')
    foreach ($s in 'ok', 'failed', 'warning', 'manual', 'skipped') { $md += "| $s | $(@($r | Where-Object Status -eq $s).Count) |" }
    $todo = @($r | Where-Object { 'failed', 'warning', 'manual' -contains $_.Status })
    $md += '', '## Needs attention', ''
    if ($todo) { foreach ($x in $todo) { $md += "- [ ] **$($x.Stage) / $(& $clean $x.Item)** ($($x.Status)): $(& $clean $x.Detail)" } } else { $md += 'Nothing.' }
    $md += '', '## Names on this machine', '', '| What | Value |', '|---|---|',
        "| Tools folder | ``$($script:Local.Root)`` |", "| Desktop shortcuts | ``$($script:Local.Desktop)`` |",
        "| Right-click menu | $($script:Local.Label) |", "| Tools guide | ``$($script:Local.Guide)`` |"
    if ($script:Local.Aliases.Count) {
        $md += '', '### Renamed programs', '', '| Tool | File name here |', '|---|---|'
        foreach ($k in ($script:Local.Aliases.Keys | Sort-Object)) { $md += "| $($k -replace '\|.*\\', ' / ' -replace '\|', ' / ') | ``$(Split-Path -Leaf $script:Local.Aliases[$k])`` |" }
    }
    foreach ($stage in @($r | ForEach-Object { $_.Stage } | Select-Object -Unique)) {
        $md += '', "## $stage", '', '| Result | Item | Detail |', '|---|---|---|'
        foreach ($x in @($r | Where-Object Stage -eq $stage)) { $md += "| $($x.Status) | $(& $clean $x.Item) | $(& $clean $x.Detail) |" }
    }
    $desk = [Environment]::GetFolderPath('Desktop'); if (-not $desk) { $desk = Join-Path $env:USERPROFILE 'Desktop' }
    $file = Join-Path $desk 'report.md'
    [IO.File]::WriteAllText($file, (($md -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding $true))
    Write-Output "Report: $file"
}

# Two scripts at once would overwrite each other's results. The lock ends with the process.
function Enter-Single {
    $script:Lock = New-Object Threading.Mutex($false, "Global\$($script:Local.Menu)")
    $mine = $false
    try { $mine = $script:Lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $mine = $true }
    if (-not $mine) { throw 'Another script of this kit is still running. Wait for it to finish.' }
    Get-Local
}

# Runs one change, prints the outcome and records it. Uses $DryRun, $Failed and $Stage of the calling script.
function Step([string]$Text, [scriptblock]$Do) {
    if ($DryRun) { Write-Output "  would: $Text"; return }
    try { & $Do | Out-Null; Add-Result $script:Stage $Text 'ok' ''; Write-Output "  ok: $Text" }
    catch { $script:Failed += $Text; Add-Result $script:Stage $Text 'failed' $_.Exception.Message; Write-Output "  FAILED: $Text ($($_.Exception.Message))" }
}
# Looks at the machine before any work starts. Returns the list of problems.
# Need: Online (downloads), DefenderOff (tools get deleted otherwise)
function Test-Environment([string[]]$Need, [string[]]$ToolFiles) {
    $out = @()
    $me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run as administrator.' }
    if ($PSVersionTable.PSVersion -lt [version]'5.1') { throw 'PowerShell 5.1 or later is required.' }
    if (-not [Environment]::Is64BitProcess) { throw 'Run this from 64-bit PowerShell.' }

    # A hidden hypervisor is fine as long as virtual devices are present
    $devices = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.DeviceID -match 'VEN_(80EE|15AD|1AF4|1B36|5853)|VMBUS' }).Count
    if (-not $devices -and -not (Get-CimInstance Win32_ComputerSystem).HypervisorPresent) {
        $out += 'This does not look like a virtual machine. Never run this on a real PC.'
    }
    $shares = @(Get-CimInstance Win32_LogicalDisk | Where-Object DriveType -eq 4 | ForEach-Object { $_.DeviceID })
    if ($shares) { $out += "Shared or network folders are connected ($($shares -join ', ')). Remove them in the VM settings." }

    # Work in progress
    $busy = 'chrome', 'msedge', 'firefox', 'opera', 'brave', 'notepad', 'notepad++', 'wordpad', 'winword', 'excel', 'powerpnt', 'mspaint', 'code', 'devenv'
    $names = $busy + @($ToolFiles | Where-Object { $_ } | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) }) +
             @($script:Local.Aliases.Values | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) })
    # Edge keeps a hidden background process; only sessions with a tab open have a renderer
    $open = @(Get-CimInstance Win32_Process | Where-Object {
            $n = [IO.Path]::GetFileNameWithoutExtension($_.Name)
            ($names -contains $n) -and ($n -ne 'msedge' -or $_.CommandLine -match '--type=renderer')
        } | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_.Name) } | Select-Object -Unique)
    if ($open) { $out += "Close these programs first: $($open -join ', ') (no window open? restart Windows, prepare.ps1 needs that too)" }
    # TiWorker stays loaded for a while after its work is done, so count it only while it uses the processor
    $idle = @()
    $ti = Get-Process TiWorker -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($ti) { $cpu = $ti.CPU; Start-Sleep 3; $ti.Refresh(); if ($ti.HasExited -or $ti.CPU - $cpu -lt 0.05) { $idle += 'TiWorker' } }
    $setup = @(Get-Process msiexec, TiWorker, OneDriveSetup, wusa -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -ne 0 -or $_.ProcessName -ne 'msiexec' } | ForEach-Object { $_.ProcessName } | Where-Object { $_ -notin $idle } | Select-Object -Unique)
    if ($setup) { $out += "Another installation is running: $($setup -join ', ')" }
    if ((Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) { $out += 'A reboot is pending. Restart first.' }

    $free = [math]::Round((Get-PSDrive C).Free / 1GB)
    if ($free -lt 25) { $out += "Only $free GB free on C:, 25 GB or more is recommended." }

    if ($Need -contains 'DefenderOff') {
        $m = $null; try { $m = Get-MpComputerStatus } catch { }
        if ($m -and $m.RealTimeProtectionEnabled) { $out += 'Defender real-time protection is on and would delete tools. Run prepare.ps1 first.' }
    }
    if ($Need -contains 'Online') {
        # A valid certificate also tells the real internet from the fake one
        $ok = $false
        $t = New-Object Net.Sockets.TcpClient
        try { if ($t.ConnectAsync('github.com', 443).Wait(8000)) { $s = New-Object Net.Security.SslStream $t.GetStream(); $s.AuthenticateAsClient('github.com'); $ok = $true } } catch { } finally { $t.Close() }
        if (-not $ok) { $out += 'No internet connection, downloads will fail.' }
    }
    return $out
}
