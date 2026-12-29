<#
  setup-shell.ps1 - shell integration for the tools installed by install.ps1.

  powershell -NoProfile -ExecutionPolicy Bypass -File .\setup-shell.ps1          (add or refresh)
  powershell -NoProfile -ExecutionPolicy Bypass -File .\setup-shell.ps1 -Undo    (remove what it added)

  Adds: a right-click submenu on .exe .dll .sys .scr (default action unchanged),
  <root>\bin with .cmd wrappers on the machine PATH, a folder of shortcuts on the desktop,
  and a copy of tools-guide.html on the desktop. What was added is recorded in
  shell-state.json next to this script. Needs an elevated session. Safe to run again.
#>
[CmdletBinding()]
param(
    [switch]$Undo
)

$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'common.ps1')
Get-Local
Enter-Single
$Root      = $script:Local.Root
$BinDir    = Join-Path $Root 'bin'
$StateFile = Join-Path $PSScriptRoot 'shell-state.json'
$MenuName  = $script:Local.Menu
$ClassBase = 'Software\Classes\SystemFileAssociations'
$EnvKey    = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
$Exts      = '.exe', '.dll', '.sys', '.scr'
$Cmd       = Join-Path $env:SystemRoot 'System32\cmd.exe'

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Run this from an elevated (administrator) session.'
    exit 2
}
if (-not [Environment]::Is64BitProcess) {
    Write-Host 'Run this from 64-bit PowerShell.'
    exit 2
}

$Hklm = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')

# ---- state ----
$script:State = @{ PathSuffix = ''; PathBefore = ''; Files = @(); Dirs = @(); RegKeys = @() }
if (Test-Path -LiteralPath $StateFile) {
    $saved = ConvertFrom-Json (Get-Content -LiteralPath $StateFile -Raw)
    $script:State.PathSuffix = [string]$saved.PathSuffix
    $script:State.PathBefore = [string]$saved.PathBefore
    $script:State.Files = @($saved.Files | Where-Object { $_ })
    $script:State.Dirs = @($saved.Dirs | Where-Object { $_ })
    $script:State.RegKeys = @($saved.RegKeys | Where-Object { $_ })
} elseif ($Undo) {
    Write-Host "Nothing to undo: $StateFile not found."
    exit 0
}

function Save-State {
    New-Item -ItemType Directory -Path $Root -Force | Out-Null
    ConvertTo-Json -InputObject $script:State -Depth 3 | Set-Content -LiteralPath $StateFile -Encoding UTF8
}

function Add-Folder {
    param([string]$Path)
    if (Test-Path -LiteralPath $Path) { return }
    $parent = Split-Path -Parent $Path
    if ($parent) { Add-Folder $parent }
    New-Item -ItemType Directory -Path $Path | Out-Null
    $script:State.Dirs += $Path
}

# Returns $false, and leaves the file alone, when a file we did not create is already there.
function Test-CanWrite {
    param([string]$Path)
    if ((Test-Path -LiteralPath $Path) -and ($script:State.Files -notcontains $Path)) {
        Write-Host "  left as is (not created by this script): $Path"
        return $false
    }
    return $true
}

function Add-FileRecord {
    param([string]$Path)
    if ($script:State.Files -notcontains $Path) { $script:State.Files += $Path }
    Save-State
}

function Remove-Added {
    # Menu keys: our own verb keys, then parent keys we created, only if they are still empty.
    foreach ($ext in $Exts) {
        $Hklm.DeleteSubKeyTree("$ClassBase\$ext\shell\$MenuName", $false)
    }
    foreach ($path in @($script:State.RegKeys | Sort-Object { $_.Length } -Descending)) {
        $key = $Hklm.OpenSubKey($path)
        if ($key) {
            $empty = ($key.SubKeyCount -eq 0 -and $key.ValueCount -eq 0)
            $key.Close()
            if ($empty) { $Hklm.DeleteSubKey($path, $false) }
        }
    }
    foreach ($file in $script:State.Files) {
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
    }
    foreach ($dir in @($script:State.Dirs | Sort-Object { $_.Length } -Descending)) {
        if ($dir -eq $Root) { continue }
        if ((Test-Path -LiteralPath $dir) -and (@(Get-ChildItem -LiteralPath $dir -Force).Count -eq 0)) {
            Remove-Item -LiteralPath $dir -Force
        }
    }
    $script:State.RegKeys = @()
    $script:State.Files = @()
    $script:State.Dirs = @()
}

function Send-EnvironmentChange {
    if (-not ('LabTools.Native' -as [type])) {
        Add-Type -Namespace LabTools -Name Native -MemberDefinition '[DllImport("user32.dll", SetLastError=true, CharSet=CharSet.Unicode)] public static extern System.IntPtr SendMessageTimeout(System.IntPtr hWnd, uint Msg, System.UIntPtr wParam, string lParam, uint flags, uint timeout, out System.UIntPtr result);'
    }
    $result = [UIntPtr]::Zero
    [void][LabTools.Native]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$result)
}

function Get-MachinePath {
    $key = $Hklm.OpenSubKey($EnvKey)
    $value = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $kind = $key.GetValueKind('Path')
    $key.Close()
    return (New-Object PSObject -Property @{ Value = $value; Kind = $kind })
}

function Set-MachinePath {
    param([string]$Value, $Kind)
    $key = $Hklm.OpenSubKey($EnvKey, $true)
    $key.SetValue('Path', $Value, $Kind)
    $key.Close()
    Send-EnvironmentChange
}

function Test-IsBinEntry {
    param([string]$Entry)
    return ([Environment]::ExpandEnvironmentVariables($Entry.Trim().Trim('"')).TrimEnd('\') -ieq $BinDir)
}

# ---- undo ----
if ($Undo) {
    Remove-Added
    if ($script:State.PathSuffix) {
        $current = Get-MachinePath
        $value = $current.Value
        if ($value.EndsWith($script:State.PathSuffix)) {
            $value = $value.Substring(0, $value.Length - $script:State.PathSuffix.Length)
        } else {
            $value = (@($value.Split(';') | Where-Object { -not (Test-IsBinEntry $_) }) -join ';')
        }
        if ($value -ne $current.Value) { Set-MachinePath -Value $value -Kind $current.Kind }
    }
    Remove-Item -LiteralPath $StateFile -Force
    Write-Host 'Removed the menu, wrappers, PATH entry, shortcuts and guide copy added by this script.'
    exit 0
}

# ---- tool locations (same layout and names as install.ps1, read from manifest.json) ----
$manifest = ConvertFrom-Json (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'manifest.json') -Raw)
$ByName = @{}
foreach ($tool in $manifest) { $ByName[$tool.name] = $tool }

# Returns the full path of a tool's program, or $null. Without -Exe it uses the manifest "check" list.
# With -Exe it looks in the tool's folder first, then beside the program found by "check".
function Get-ToolExe {
    param([string]$Name, [string]$Exe)
    $tool = $ByName[$Name]
    if (-not $tool) { return $null }
    $dir = Join-Path (Join-Path $Root $tool.category) $tool.name
    $main = $null
    foreach ($item in ([string]$tool.check).Split(';')) {
        if (-not $item) { continue }
        $path = [Environment]::ExpandEnvironmentVariables($item)
        if (-not [IO.Path]::IsPathRooted($path)) { $path = Join-Path $dir $path }
        if (Test-Path -LiteralPath $path) { $main = $path; break }
        $alias = $script:Local.Aliases["$Name|$item"]
        if ($alias -and (Test-Path -LiteralPath (Join-Path $dir $alias))) { $main = Join-Path $dir $alias; break }
    }
    if (-not $Exe) { return $main }
    $alias = $script:Local.Aliases["$Name|$Exe"]
    if ($alias) { $Exe = $alias }
    $candidate = Join-Path $dir $Exe
    if (Test-Path -LiteralPath $candidate) { return $candidate }
    if ($main) {
        $candidate = Join-Path (Split-Path -Parent $main) $Exe
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    return $null
}

$problems = @(Test-Environment)
if ($problems) { $problems | ForEach-Object { Write-Host "  problem: $_"; Add-Result 'Checks' $_ 'warning' 'seen by setup-shell.ps1' } }
if ($problems -match 'virtual machine') { exit 2 }

# Start clean on a re-run so renamed or removed items do not stay behind.
Remove-Added

try {
    # ---- wrappers ----
    Add-Folder $BinDir
    $wrappers = @(
        @{ Cmd = 'floss';     Tool = 'FLOSS' },
        @{ Cmd = 'capa';      Tool = 'capa' },
        @{ Cmd = 'diec';      Tool = 'DetectItEasy';    Exe = 'diec.exe' },
        @{ Cmd = 'strings';   Tool = 'Strings' },
        @{ Cmd = '7z';        Tool = '7-Zip';           Exe = '7z.exe' },
        @{ Cmd = 'python';    Tool = 'Python3' },
        @{ Cmd = 'tshark';    Tool = 'Wireshark';       Exe = 'tshark.exe' },
        @{ Cmd = 'fakenet';   Tool = 'FakeNet-NG' },
        @{ Cmd = 'autorunsc'; Tool = 'Autoruns';        Exe = 'autorunsc64.exe' }
    )
    foreach ($w in $wrappers) {
        $exe = Get-ToolExe -Name $w.Tool -Exe $w.Exe
        if (-not $exe) { Write-Host "  no wrapper for $($w.Cmd): not installed"; continue }
        $target = Join-Path $BinDir ($w.Cmd + '.cmd')
        if (-not (Test-CanWrite $target)) { continue }
        Set-Content -LiteralPath $target -Encoding ASCII -Value @('@echo off', ('"{0}" %*' -f $exe))
        Add-FileRecord $target
    }

    # Ghidra needs JAVA_HOME. It is set for this process only, not machine wide.
    $ghidra = Get-ToolExe -Name 'Ghidra'
    $java = Get-ToolExe -Name 'JDK'
    $ghidraCmd = $null
    if ($ghidra -and $java) {
        $target = Join-Path $BinDir 'ghidra.cmd'
        if (Test-CanWrite $target) {
            $javaHome = Split-Path -Parent (Split-Path -Parent $java)
            Set-Content -LiteralPath $target -Encoding ASCII -Value @(
                '@echo off',
                'setlocal',
                ('set "JAVA_HOME={0}"' -f $javaHome),
                ('call "{0}" %*' -f $ghidra)
            )
            Add-FileRecord $target
            $ghidraCmd = $target
        }
    } else {
        Write-Host '  no wrapper for ghidra: Ghidra or JDK not installed'
    }

    # ---- machine PATH: append one entry, keep the value type, never reorder ----
    $current = Get-MachinePath
    if (-not $current.Value) { throw 'machine PATH read as empty; not touching it' }
    if (@($current.Value.Split(';') | Where-Object { Test-IsBinEntry $_ }).Count -eq 0) {
        if ($current.Value.EndsWith(';')) { $suffix = $BinDir } else { $suffix = ';' + $BinDir }
        $script:State.PathSuffix = $suffix
        $script:State.PathBefore = $current.Value
        Save-State
        Set-MachinePath -Value ($current.Value + $suffix) -Kind $current.Kind
        Write-Host "  added $BinDir to the machine PATH (sign out and in to pick it up)"
    } else {
        Write-Host "  $BinDir is already on the machine PATH"
    }

    # ---- right-click menu ----
    # Group = category; a separator is drawn where the group changes.
    # Kind: gui = "exe" "file" | open = "exe" -open "file" | console = window that stays open | ghidra = no file
    $menu = @(
        @{ Id = '01_pestudio';  Label = 'PEStudio';        Group = 1; Kind = 'gui';     Tool = 'PEStudio' },
        @{ Id = '02_pebear';    Label = 'PE-bear';         Group = 1; Kind = 'gui';     Tool = 'PE-bear' },
        @{ Id = '03_die';       Label = 'Detect It Easy';  Group = 2; Kind = 'gui';     Tool = 'DetectItEasy' },
        @{ Id = '04_floss';     Label = 'FLOSS';           Group = 2; Kind = 'console'; Tool = 'FLOSS' },
        @{ Id = '05_capa';      Label = 'capa';            Group = 2; Kind = 'console'; Tool = 'capa' },
        @{ Id = '06_ghidra';    Label = 'Ghidra';          Group = 3; Kind = 'ghidra';  Tool = 'Ghidra' },
        @{ Id = '07_binja';     Label = 'Binary Ninja';    Group = 3; Kind = 'gui';     Tool = 'BinaryNinja' },
        @{ Id = '08_x64dbg';    Label = 'x64dbg';          Group = 4; Kind = 'gui';     Tool = 'x64dbg' },
        @{ Id = '09_x32dbg';    Label = 'x32dbg';          Group = 4; Kind = 'gui';     Tool = 'x64dbg'; Exe = 'release\x32\x32dbg.exe' },
        @{ Id = '10_dnspy';     Label = 'dnSpyEx';         Group = 4; Kind = 'gui';     Tool = 'dnSpyEx' },
        @{ Id = '11_imhex';     Label = 'ImHex';           Group = 8; Kind = 'gui';     Tool = 'ImHex' },
        @{ Id = '11_hxd';       Label = 'HxD';             Group = 8; Kind = 'gui';     Tool = 'HxD' },
        @{ Id = '12_reshacker'; Label = 'Resource Hacker'; Group = 8; Kind = 'open';    Tool = 'ResourceHacker' }
    )

    $items = @()
    foreach ($m in $menu) {
        $exe = Get-ToolExe -Name $m.Tool -Exe $m.Exe
        if (-not $exe) { Write-Host "  no menu item for $($m.Label): not installed"; continue }
        $command = $null
        switch ($m.Kind) {
            'gui'     { $command = '"{0}" "%1"' -f $exe }
            'open'    { $command = '"{0}" -open "%1"' -f $exe }
            'console' { $command = '"{0}" /d /k ""{1}" "%1""' -f $Cmd, $exe }
            'ghidra'  { if ($ghidraCmd) { $command = '"{0}" /d /c ""{1}""' -f $Cmd, $ghidraCmd } }
        }
        if (-not $command) { continue }
        $items += New-Object PSObject -Property @{ Id = $m.Id; Label = $m.Label; Group = $m.Group; Exe = $exe; Command = $command }
    }

    if ($items.Count -gt 0) {
        foreach ($ext in $Exts) {
            # Remember which parent keys are new so that -Undo can remove them.
            foreach ($parent in $ClassBase, "$ClassBase\$ext", "$ClassBase\$ext\shell") {
                $probe = $Hklm.OpenSubKey($parent)
                if ($probe) { $probe.Close() }
                elseif ($script:State.RegKeys -notcontains $parent) { $script:State.RegKeys += $parent }
            }
            Save-State
            $verbPath = "$ClassBase\$ext\shell\$MenuName"
            $verb = $Hklm.CreateSubKey($verbPath)
            $verb.SetValue('MUIVerb', $script:Local.Label)
            $verb.SetValue('SubCommands', '')
            $verb.Close()
            $lastGroup = $null
            foreach ($item in $items) {
                $sub = $Hklm.CreateSubKey("$verbPath\shell\$($item.Id)")
                $sub.SetValue('MUIVerb', $item.Label)
                $sub.SetValue('Icon', ('"{0}",0' -f $item.Exe))
                if ($null -ne $lastGroup -and $item.Group -ne $lastGroup) {
                    $sub.SetValue('CommandFlags', 0x20, [Microsoft.Win32.RegistryValueKind]::DWord)
                }
                $lastGroup = $item.Group
                $commandKey = $sub.CreateSubKey('command')
                $commandKey.SetValue('', $item.Command)
                $commandKey.Close()
                $sub.Close()
            }
        }
        Write-Host "  menu '$($script:Local.Label)': $($items.Count) item(s) on $($Exts -join ' ')"
    }

    # ---- shortcuts ----
    $desktop = [Environment]::GetFolderPath('Desktop')
    if (-not $desktop) { $desktop = Join-Path $env:USERPROFILE 'Desktop' }
    $shell = New-Object -ComObject WScript.Shell

    function Add-Shortcut {
        param([string]$Folder, [string]$Name, [string]$Target, [string]$Arguments, [string]$Icon)
        Add-Folder $Folder
        $link = Join-Path $Folder ($Name + '.lnk')
        if (-not (Test-CanWrite $link)) { return }
        $s = $shell.CreateShortcut($link)
        $s.TargetPath = $Target
        $s.Arguments = $Arguments
        $s.WorkingDirectory = Split-Path -Parent $Icon
        $s.IconLocation = "$Icon,0"
        $s.Save()
        Add-FileRecord $link
    }

    # Cli = arguments for a command-line tool: the shortcut opens a window showing its help.
    $shortcuts = @(
        @{ Name = 'PEStudio';         Tool = 'PEStudio' },
        @{ Name = 'PE-bear';          Tool = 'PE-bear' },
        @{ Name = 'Detect It Easy';   Tool = 'DetectItEasy' },
        @{ Name = 'FLOSS';            Tool = 'FLOSS';           Cli = '-h' },
        @{ Name = 'capa';             Tool = 'capa';            Cli = '-h' },
        @{ Name = 'Ghidra';           Tool = 'Ghidra' },
        @{ Name = 'Binary Ninja';     Tool = 'BinaryNinja' },
        @{ Name = 'x64dbg';           Tool = 'x64dbg' },
        @{ Name = 'x32dbg';           Tool = 'x64dbg';          Exe = 'release\x32\x32dbg.exe' },
        @{ Name = 'dnSpyEx';          Tool = 'dnSpyEx' },
        @{ Name = 'dnSpyEx 32-bit';   Tool = 'dnSpyEx';         Exe = 'dnSpy-x86.exe' },
        @{ Name = 'Process Monitor';  Tool = 'ProcessMonitor' },
        @{ Name = 'System Informer';  Tool = 'SystemInformer' },
        @{ Name = 'Process Explorer'; Tool = 'ProcessExplorer' },
        @{ Name = 'Regshot';          Tool = 'Regshot' },
        @{ Name = 'Autoruns';         Tool = 'Autoruns' },
        @{ Name = 'Wireshark';        Tool = 'Wireshark' },
        @{ Name = 'FakeNet-NG';       Tool = 'FakeNet-NG';      Cli = '-h' },
        @{ Name = 'ImHex';            Tool = 'ImHex' },
        @{ Name = 'HxD';              Tool = 'HxD' },
        @{ Name = 'Resource Hacker';  Tool = 'ResourceHacker' },
        @{ Name = '7-Zip';            Tool = '7-Zip';           Exe = '7zFM.exe' },
        @{ Name = 'Python 3';         Tool = 'Python3' },
        @{ Name = 'Strings';          Tool = 'Strings';         Cli = '-?' }
    )
    foreach ($entry in $shortcuts) {
        $exe = Get-ToolExe -Name $entry.Tool -Exe $entry.Exe
        if (-not $exe) { continue }
        $category = $ByName[$entry.Tool].category
        $target = $exe
        $arguments = ''
        if ($entry.Cli) {
            $target = $Cmd
            $arguments = '/d /k ""{0}" {1}"' -f $exe, $entry.Cli
        } elseif ($entry.Tool -eq 'Ghidra') {
            if (-not $ghidraCmd) { continue }
            $target = $Cmd
            $arguments = '/d /c ""{0}""' -f $ghidraCmd
        }
        Add-Shortcut -Folder (Join-Path (Join-Path $desktop $script:Local.Desktop) $category) -Name $entry.Name -Target $target -Arguments $arguments -Icon $exe
        # Tools installed outside the root folder also get a shortcut in their category folder.
        if (-not $exe.StartsWith("$Root\", [StringComparison]::OrdinalIgnoreCase)) {
            Add-Shortcut -Folder (Join-Path $Root $category) -Name $entry.Name -Target $target -Arguments $arguments -Icon $exe
        }
    }

    # ---- guide ----
    $guide = Join-Path $PSScriptRoot 'tools-guide.html'
    $copy = Join-Path $desktop $script:Local.Guide
    if (-not (Test-Path -LiteralPath $guide)) {
        Write-Host '  tools-guide.html not found next to this script'
    } elseif (Test-CanWrite $copy) {
        Copy-Item -LiteralPath $guide -Destination $copy -Force
        Add-FileRecord $copy
    }
} finally {
    Save-State
}

Add-Result 'Menu and PATH' 'right-click menu' $(if ($items.Count) { 'ok' } else { 'failed' }) "$($items.Count) of $($menu.Count) tools"
Add-Result 'Menu and PATH' 'commands on PATH' $(if (Test-Path $BinDir) { 'ok' } else { 'failed' }) ((Get-ChildItem $BinDir -Filter *.cmd | ForEach-Object { $_.BaseName }) -join ', ')
Add-Result 'Menu and PATH' 'desktop shortcuts and guide' $(if (Test-Path $copy) { 'ok' } else { 'failed' }) $script:Local.Desktop
Write-Report
Write-Host 'Done.'
exit 0
