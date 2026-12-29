<#
  install.ps1 - installs the lab tools listed in manifest.json (same folder) into a randomly named folder.

  powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Level basic -DryRun
  powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Only Ghidra,capa

  Levels, each one includes the levels before it (order of the book Practical Malware Analysis):
    basic         basic static and basic dynamic analysis
    intermediate  adds advanced static analysis: disassemblers
    advanced      adds advanced dynamic analysis: debuggers
  Without -Level or -Only it asks. A higher level can be added later by running it again.

  Layout:  <root>\<category>\<tool>, <root> is random per machine (see report.md)   Downloads: <root>\dl    Log: <root>\dl\install.log
  Manual tools: download them in a browser, leave the file in Downloads and run this again.
  A tool with its own licence question (Binary Ninja) is installed only if you agree, or with -AcceptLicenses.
  This script does not change Defender, the firewall, Windows Update or other system settings,
  apart from what the vendor installers do themselves.
  Exit code: 0 = nothing failed, 1 = at least one tool failed, 2 = bad arguments or environment.
#>
[CmdletBinding()]
param(
    [ValidateSet('basic', 'intermediate', 'advanced')][string]$Level,
    [string[]]$Only,
    [switch]$AcceptLicenses,
    [switch]$DryRun,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$script:NoSave = [bool]$DryRun
. (Join-Path $PSScriptRoot 'common.ps1')
Get-Local
if (-not $DryRun) { Enter-Single }
$Root      = $script:Local.Root
$DlDir     = Join-Path $Root 'dl'
$StageRoot = Join-Path $Root 'tmp'
$LogFile   = Join-Path $DlDir 'install.log'
$UserAgent = 'curl/8.0'
$UserDl    = Join-Path $env:USERPROFILE 'Downloads'
$TimeoutMs = 20 * 60 * 1000

function Write-Log {
    param([string]$Text)
    $line = '{0}  {1}' -f (Get-Date -Format 's'), $Text
    Write-Host $line
    if (-not $DryRun) { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 }
}

function Get-ToolDir {
    param($Tool)
    return (Join-Path (Join-Path $Root $Tool.category) $Tool.name)
}

# Returns the first existing path from a ';' separated list, or $null.
function Resolve-Check {
    param([string]$Dir, [string]$Check)
    foreach ($item in $Check.Split(';')) {
        if (-not $item) { continue }
        $path = [Environment]::ExpandEnvironmentVariables($item)
        if (-not [IO.Path]::IsPathRooted($path)) { $path = Join-Path $Dir $path }
        if (Test-Path -LiteralPath $path) { return $path }
        $alias = $script:Local.Aliases["$(Split-Path -Leaf $Dir)|$item"]
        if ($alias) { $path = Join-Path $Dir $alias; if (Test-Path -LiteralPath $path) { return $path } }
    }
    return $null
}

# Samples look for running programs by file name. Give the usual suspects a random one.
function Rename-Program {
    param($Tool)
    $dir = Get-ToolDir $Tool
    foreach ($item in $Tool.rename) {
        $path = Join-Path $dir $item
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $new = (New-Word) + '.exe'
        $file = $new
        $parent = Split-Path -Parent $item
        if ($parent) { $new = Join-Path $parent $new }
        # Recorded first, so an interruption cannot leave a renamed file nobody knows about
        $script:Local.Aliases["$($Tool.name)|$item"] = $new
        Save-Local
        Rename-Item -LiteralPath $path -NewName $file
        Write-Log "  renamed: $item -> $new"
    }
}

function Find-ManualFile {
    param([string]$Patterns)
    $list = $Patterns.Split(';')
    $places = @($DlDir, $UserDl | Where-Object { Test-Path -LiteralPath $_ })
    if (-not $places) { return $null }
    $found = Get-ChildItem -LiteralPath $places | Where-Object {
        $file = $_
        (-not $file.PSIsContainer) -and (@($list | Where-Object { $file.Name -like $_ }).Count -gt 0)
    } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($found) { return $found.FullName }
    return $null
}

function Get-RemoteFile {
    param([string]$Url, [string]$Destination)
    $part = "$Destination.part"
    if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path -LiteralPath $curl) {
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        & $curl --fail --location --silent --show-error --retry 3 --connect-timeout 30 --speed-limit 1024 --speed-time 120 --user-agent $UserAgent --output $part $Url
        $code = $LASTEXITCODE
        $ErrorActionPreference = $previous
        if ($code -ne 0) { throw "download failed (curl exit code $code)" }
    } else {
        $client = New-Object Net.WebClient
        try {
            $client.Headers.Add('User-Agent', $UserAgent)
            $client.DownloadFile($Url, $part)
        } finally {
            $client.Dispose()
        }
    }
    Move-Item -LiteralPath $part -Destination $Destination -Force
}

function Get-Sha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

# Used when there is no published hash, or when a signer is required.
function Test-Signature {
    param([string]$Path, [string]$Signer)
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    $status = [string]$sig.Status
    $subject = ''
    if ($sig.SignerCertificate) { $subject = $sig.SignerCertificate.Subject }
    $leaf = Split-Path -Leaf $Path
    if ($status -eq 'HashMismatch' -or $status -eq 'NotTrusted') {
        throw "bad Authenticode signature ($status) on $leaf"
    }
    if ($Signer) {
        $pattern = 'O=' + [regex]::Escape($Signer) + '(,|$)'
        if ($status -ne 'Valid' -or $subject -notmatch $pattern) {
            throw "$leaf is not validly signed by $Signer (status $status)"
        }
    }
    if ($status -eq 'NotSigned') { Write-Log "  signature: $leaf is not signed" }
    else { Write-Log "  signature: $leaf $status $subject" }
}

# Checks the file against the manifest. Throws when it must not be installed.
function Test-Download {
    param($Tool, [string]$Path)
    $actual = Get-Sha256 $Path
    if ($Tool.sha256) {
        if ($actual -ne $Tool.sha256.ToLowerInvariant()) {
            throw "SHA256 mismatch, refused. expected $($Tool.sha256) got $actual"
        }
        Write-Log "  sha256 verified: $actual"
    } else {
        Write-Log "  no published hash. computed sha256: $actual"
    }
    $extension = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    if (($extension -eq '.exe' -or $extension -eq '.msi') -and ((-not $Tool.sha256) -or $Tool.signer)) {
        Test-Signature -Path $Path -Signer $Tool.signer
    }
}

function Expand-ToStage {
    param($Tool, [string]$Archive)
    $stage = Join-Path $StageRoot $Tool.name
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    if ([IO.Path]::GetExtension($Archive).ToLowerInvariant() -eq '.7z') {
        $sevenZip = Resolve-Check (Get-ToolDir $script:ByName['7-Zip']) $script:ByName['7-Zip'].check
        if (-not $sevenZip) { throw '7-Zip is needed to extract this file and is not installed' }
        $console = Join-Path (Split-Path -Parent $sevenZip) '7z.exe'
        & $console x "-o$stage" -y $Archive | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "7z extraction failed (exit code $LASTEXITCODE)" }
    } else {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($Archive, $stage)
    }
    return $stage
}

function Install-Archive {
    param($Tool, [string]$Archive)
    $stage = Expand-ToStage $Tool $Archive
    if (-not $Tool.sha256) {
        foreach ($exe in @(Get-ChildItem -LiteralPath $stage -Recurse -Filter '*.exe')) {
            Test-Signature -Path $exe.FullName -Signer $Tool.signer
        }
    }
    # Drop a single wrapping folder such as ghidra_x.y_PUBLIC.
    $source = $stage
    $items = @(Get-ChildItem -LiteralPath $stage -Force)
    if ($items.Count -eq 1 -and $items[0].PSIsContainer) { $source = $items[0].FullName }
    $destination = Get-ToolDir $Tool
    if (Test-Path -LiteralPath $destination) {
        if (@(Get-ChildItem -LiteralPath $destination -Force).Count -gt 0) {
            # An interrupted run left it incomplete. Keep it aside, it may hold settings or projects.
            $aside = "$destination.old-$(Get-Date -Format 'yyyyMMddHHmmss')"
            Rename-Item -LiteralPath $destination -NewName (Split-Path -Leaf $aside)
            Write-Log "  incomplete copy moved to $aside"
        } else { Remove-Item -LiteralPath $destination -Force }
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
    Move-Item -LiteralPath $source -Destination $destination
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}

function Install-Package {
    param($Tool, [string]$File)
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'this installer needs an elevated (administrator) session'
    }
    $setup = $File
    if ([IO.Path]::GetExtension($File).ToLowerInvariant() -eq '.zip') {
        $stage = Expand-ToStage $Tool $File
        $inner = Get-ChildItem -LiteralPath $stage -Recurse -Filter '*.exe' | Select-Object -First 1
        if (-not $inner) { throw 'no setup program found inside the zip' }
        $setup = $inner.FullName
        if (-not $Tool.sha256) { Test-Signature -Path $setup -Signer $Tool.signer }
    }
    $arguments = $Tool.silent_args.Replace('{dir}', (Get-ToolDir $Tool))
    # Browser downloads carry a zone mark that can open a warning dialog. Remove it from this one file.
    Unblock-File -LiteralPath $setup
    if ($Tool.type -eq 'msi') {
        $msiLog = Join-Path $DlDir ($Tool.name + '.msi.log')
        $program = Join-Path $env:SystemRoot 'System32\msiexec.exe'
        $arguments = "/i `"$setup`" $arguments /L*v `"$msiLog`""
    } else {
        $program = $setup
    }
    Write-Log "  running: $(Split-Path -Leaf $program) $arguments"
    $process = Start-Process -FilePath $program -ArgumentList $arguments -PassThru
    $null = $process.Handle
    if (-not $process.WaitForExit($TimeoutMs)) {
        throw 'installer is still running after 20 minutes (it may be waiting on a window). Finish or close it in the VM.'
    }
    $code = $process.ExitCode
    Write-Log "  installer exit code: $code"
    if (@(0, 1638, 1641, 3010) -notcontains $code) { throw "installer failed with exit code $code" }
    if ($code -eq 3010 -or $code -eq 1641) { Write-Log '  a reboot is needed to finish this install' }
}

function New-Result {
    param([string]$Name, [string]$Status, [string]$Detail)
    Write-Log "  result: $Status - $Detail"
    return (New-Object PSObject -Property @{ Name = $Name; Status = $Status; Detail = $Detail })
}

function Install-Tool {
    param($Tool)
    $name = $Tool.name
    Write-Log "== $name $($Tool.version)"
    try {
        $dir = Get-ToolDir $Tool
        $present = Resolve-Check $dir $Tool.check
        if ($present) { return (New-Result $name 'skipped' "already installed: $present") }

        foreach ($need in $Tool.requires) {
            if ($script:Status[$need] -eq 'failed') { return (New-Result $name 'failed' "needs $need, which failed") }
        }

        if ($Tool.license -and -not $AcceptLicenses -and -not $DryRun) {
            $say = $null
            try { $say = Read-Host "  $($Tool.license)`n  Do you accept? (y/n)" } catch { }
            if ($say -notmatch '^(y|yes)$') { return (New-Result $name 'manual' "licence not accepted. Run again and answer y, or use -AcceptLicenses. $($Tool.license)") }
        }

        if ($Tool.manual) {
            $file = Find-ManualFile $Tool.file
        } else {
            $file = Join-Path $DlDir $Tool.file
        }

        if ($DryRun) {
            if (($Tool.type -eq 'installer' -or $Tool.type -eq 'msi') -and -not $Tool.silent_args) {
                return (New-Result $name 'manual' "dry run: get $($Tool.file) from $($Tool.url) and run it yourself")
            }
            if ($Tool.manual -and -not $file) {
                return (New-Result $name 'manual' "download $($Tool.file) from $($Tool.url) and leave it in Downloads")
            }
            if ($Tool.manual) { $what = "use $file" }
            elseif (Test-Path -LiteralPath $file) { $what = "use cached $file" }
            else { $what = "download $($Tool.url)" }
            return (New-Result $name 'skipped' "dry run: would $what and install ($($Tool.type))")
        }

        if ($Tool.manual) {
            if (-not $file) {
                return (New-Result $name 'manual' "download $($Tool.file) from $($Tool.url) and leave it in Downloads, then run again")
            }
            Write-Log "  found manual download: $file"
        } else {
            $need = -not (Test-Path -LiteralPath $file)
            if (-not $need -and $Tool.sha256) { $need = (Get-Sha256 $file) -ne $Tool.sha256.ToLowerInvariant() }
            if ($need) {
                Write-Log "  downloading $($Tool.url)"
                Get-RemoteFile -Url $Tool.url -Destination $file
            } else {
                Write-Log "  using cached $file"
            }
        }

        try {
            Test-Download $Tool $file
        } catch {
            # Remove a bad automatic download so the next run fetches it again. Keep the user's own files.
            if (-not $Tool.manual) { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
            throw
        }

        switch ($Tool.type) {
            'zip' { Install-Archive $Tool $file }
            '7z'  { Install-Archive $Tool $file }
            'exe-portable' {
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                Copy-Item -LiteralPath $file -Destination $dir -Force
            }
            default {
                if (-not $Tool.silent_args) {
                    return (New-Result $name 'manual' "no silent install: run $file yourself inside the VM")
                }
                Install-Package $Tool $file
            }
        }

        if ($Tool.rename) { Rename-Program $Tool }
        $present = Resolve-Check $dir $Tool.check
        if (-not $present) {
            throw "installed, but the expected file is missing ($($Tool.check)). Antivirus may have removed it."
        }
        return (New-Result $name 'ok' $present)
    } catch {
        return (New-Result $name 'failed' $_.Exception.Message)
    }
}

# ---- main ----
$manifestPath = Join-Path $PSScriptRoot 'manifest.json'
$manifest = ConvertFrom-Json (Get-Content -LiteralPath $manifestPath -Raw)
$script:ByName = @{}
foreach ($tool in $manifest) { $script:ByName[$tool.name] = $tool }

$levels = 'basic', 'intermediate', 'advanced'
if (-not $Only -and -not $Level) {
    Write-Host ''
    foreach ($n in 1..3) {
        $names = @($manifest | Where-Object { $_.level -eq $levels[$n - 1] } | ForEach-Object { $_.name }) -join ', '
        Write-Host ("  {0}) {1,-13} {2}{3}" -f $n, $levels[$n - 1], $(if ($n -gt 1) { '+ ' } else { '' }), $names)
    }
    $answer = $null
    try { $answer = Read-Host 'Level 1, 2 or 3' } catch { }
    if ($answer -notin '1', '2', '3') { Write-Host 'No level chosen. Use -Level basic, intermediate or advanced.'; exit 2 }
    $Level = $levels[[int]$answer - 1]
}

Write-Host 'Checking the environment...'
$files = @($manifest | ForEach-Object { "$($_.check);$($_.rename -join ';')".Split(';') } | Where-Object { $_ -like '*.exe' -and $_ -notmatch 'python|java' } | ForEach-Object { Split-Path -Leaf $_ })
$problems = @(Test-Environment -Need Online, DefenderOff -ToolFiles $files)
foreach ($p in $problems) { Write-Host "  problem: $p" }
if (-not $problems) { Write-Host '  all good' }
elseif (-not $DryRun) {
    if (-not $Force) { Write-Host 'Nothing was installed. Fix the problems above, or use -Force.'; exit 2 }
    foreach ($p in $problems) { Add-Result 'Checks' $p 'warning' 'continued with -Force' }
}

$wanted = @()
if ($Only) {
    # With "powershell -File", a comma list arrives as one string.
    $wanted = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $unknown = @($wanted | Where-Object { -not $script:ByName.ContainsKey($_) })
    if ($unknown.Count -gt 0) {
        Write-Host ('Unknown tool name(s): ' + ($unknown -join ', '))
        Write-Host ('Known names: ' + (($manifest | ForEach-Object { $_.name }) -join ', '))
        exit 2
    }
} else {
    $allowed = $levels[0..([array]::IndexOf($levels, $Level))]
    $wanted = @($manifest | Where-Object { $allowed -contains $_.level -and -not $_.optional } | ForEach-Object { $_.name })
    Write-Host "Level: $Level"
}

# Order the tools so that anything listed in "requires" comes first.
$script:Ordered = New-Object System.Collections.ArrayList
$script:Seen = @{}
function Add-WithRequirements {
    param([string]$Name)
    if ($script:Seen.ContainsKey($Name)) { return }
    $script:Seen[$Name] = $true
    foreach ($need in $script:ByName[$Name].requires) { Add-WithRequirements $need }
    [void]$script:Ordered.Add($script:ByName[$Name])
}
foreach ($name in $wanted) { Add-WithRequirements $name }

# What is here already, and what is missing? Only the missing part is downloaded, so the
# script can be run again to finish a level or to move on to the next one.
Write-Host ''
$missing = @()
foreach ($tool in $script:Ordered) {
    $here = Resolve-Check (Get-ToolDir $tool) $tool.check
    if (-not $here) { $missing += $tool }
    $why = @($script:Ordered | Where-Object { $_.requires -contains $tool.name } | ForEach-Object { $_.name })
    Write-Host ('  [{0}] {1}{2}' -f $(if ($here) { 'have' } else { 'need' }), $tool.name, $(if ($why) { " (required by $($why -join ', '))" } else { '' }))
}
$auto = @($missing | Where-Object { -not $_.manual })
Write-Host ("{0} already installed, {1} missing, about {2:N0} MB to download`n" -f ($script:Ordered.Count - $missing.Count), $missing.Count, ($auto | Measure-Object size_mb -Sum).Sum)

if (-not $DryRun) {
    New-Item -ItemType Directory -Path $DlDir -Force | Out-Null
    New-Item -ItemType Directory -Path $StageRoot -Force | Out-Null
}
Write-Log ("start: {0} tool(s), DryRun={1}" -f $script:Ordered.Count, [bool]$DryRun)

$script:Status = @{}
$results = @()
foreach ($tool in $script:Ordered) {
    $result = Install-Tool $tool
    $script:Status[$tool.name] = $result.Status
    $results += $result
}

if (-not $DryRun -and (Test-Path -LiteralPath $StageRoot)) {
    Remove-Item -LiteralPath $StageRoot -Recurse -Force -ErrorAction SilentlyContinue
}

$table = $results | Format-Table -Property Name, Status, Detail -AutoSize -Wrap | Out-String -Width 160
Write-Host $table
if (-not $DryRun) { Add-Content -LiteralPath $LogFile -Value $table -Encoding UTF8 }

if (-not $DryRun) {
    foreach ($r in $results) {
        $known = @($script:Local.Results | Where-Object { $_.Stage -eq 'Tools' -and $_.Item -eq $r.Name -and $_.Status -eq 'ok' })
        if ($r.Status -eq 'skipped' -and $known) { continue }
        Add-Result 'Tools' $r.Name $r.Status $r.Detail
    }
    Write-Report
}

$counts = foreach ($state in 'ok', 'skipped', 'failed', 'manual') {
    '{0}={1}' -f $state, @($results | Where-Object { $_.Status -eq $state }).Count
}
Write-Log ('done: ' + ($counts -join ' '))
if (@($results | Where-Object { $_.Status -eq 'failed' }).Count -gt 0) { exit 1 }
exit 0
