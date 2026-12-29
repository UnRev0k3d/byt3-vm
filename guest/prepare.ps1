<#
Prepare a Windows 10 VM for malware analysis: checks, updates off, Defender off,
bloatware removal and analyst-friendly settings.

  .\prepare.ps1 -DryRun            show what would change
  .\prepare.ps1                    do it all, then reboot yourself
  .\prepare.ps1 -Only Debloat      Updates, Defender, Debloat, Privacy, Settings
  .\prepare.ps1 -Force             continue although a check failed

Results go to report.md on the desktop. After the reboot run verify.ps1.

Only for an isolated analysis VM. There is no undo: take a snapshot first.
#>
param(
    [ValidateSet('Updates','Defender','Debloat','Privacy','Settings')][string[]]$Only,
    [switch]$DryRun,
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$script:Failed = @()
$script:Stage = 'Checks'
$script:NoSave = [bool]$DryRun
. (Join-Path $PSScriptRoot 'common.ps1')
Get-Local
if (-not $DryRun) { Enter-Single }

function Reg([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord') {
    if (-not (Test-Path $Path)) { New-Item $Path -Force | Out-Null }
    New-ItemProperty $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}
function Wanted([string]$Name) { (-not $Only) -or ($Only -contains $Name) }

# ---------------------------------------------------------------- checks
Write-Output '[Checks]'
$problems = @()
$problems += @(Test-Environment)
$build = [Environment]::OSVersion.Version.Build
if ($build -lt 17763 -or $build -ge 22000) { $problems += "Windows build $build is not tested (written for Windows 10)." }
if ($env:USERNAME -match '\s') { $problems += 'The user name contains spaces, some tools break.' }
$tamper = $false
try { $tamper = [bool](Get-MpComputerStatus).IsTamperProtected } catch { }
if ($tamper -and (Wanted 'Defender')) {
    $problems += 'Tamper Protection is on. Turn it off by hand: Windows Security > Virus & threat protection > Manage settings.'
}
foreach ($p in $problems) { Write-Output "  problem: $p" }
if (-not $problems) { Write-Output '  all good' }
if ($problems -and -not $Force -and -not $DryRun) { throw 'Fix the problems above, or use -Force.' }
foreach ($p in $problems) { Add-Result 'Checks' $p 'warning' 'continued with -Force' }

# --------------------------------------------------------------- updates
if (Wanted 'Updates') {
    Write-Output '[Updates]'
    $script:Stage = 'Updates'
    $au = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
    Step 'turn off automatic Windows updates' { Reg $au 'NoAutoUpdate' 1; Reg $au 'NoAutoRebootWithLoggedOnUsers' 1 }
    Step 'turn off Store app updates' { Reg 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore' 'AutoDownload' 2 }
    # WaaSMedicSvc turns the update services back on. Windows only lets its registry value be changed.
    Step 'disable the service that repairs Windows Update' { Reg 'HKLM:\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc' 'Start' 4 }
    # The Store's installer starts minutes after boot, turns wuauserv back on and brings removed apps back
    Step 'disable the Store installer services' {
        foreach ($s in 'InstallService','PushToInstall') {
            $k = "HKLM:\SYSTEM\CurrentControlSet\Services\$s"
            if (Test-Path $k) { Reg $k 'Start' 4; Stop-Service $s -Force -ErrorAction SilentlyContinue }
        }
    }
    # Second barrier: Windows protects its update tasks from changes, so if one of them
    # ever starts the service again, it has no server to ask. The Store stops working too.
    Step 'point Windows Update at no server' {
        $wu = Split-Path -Parent $au
        Reg $wu 'WUServer' 'http://127.0.0.1:9' 'String'; Reg $wu 'WUStatusServer' 'http://127.0.0.1:9' 'String'
        Reg $wu 'DoNotConnectToWindowsUpdateInternetLocations' 1; Reg $au 'UseWUServer' 1
    }
    # Windows fetches language parts by itself, and that also turns wuauserv back on
    Step 'stop Windows from downloading language and optional parts' {
        Get-ScheduledTask -TaskPath '\Microsoft\Windows\LanguageComponentsInstaller\' -ErrorAction SilentlyContinue | Disable-ScheduledTask
        Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Servicing' 'UseWindowsUpdate' 2
    }
    foreach ($s in 'UsoSvc','wuauserv') {
        Step "disable service $s" { Stop-Service $s -Force; Set-Service $s -StartupType Disabled }
    }
}

# -------------------------------------------------------------- defender
if (Wanted 'Defender') {
    Write-Output '[Defender]'
    $script:Stage = 'Defender'
    if ($tamper) { Write-Output '  skipped: Tamper Protection is on'; Add-Result 'Defender' 'turn off Defender' 'failed' 'Tamper Protection is on'; $script:Failed += 'Defender (Tamper Protection is on)' }
    else {
        $wd = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'
        Step 'turn off real-time protection and cloud checks' {
            Set-MpPreference -DisableRealtimeMonitoring $true -DisableBehaviorMonitoring $true -DisableIOAVProtection $true `
                -DisableScriptScanning $true -MAPSReporting 0 -SubmitSamplesConsent 2 -PUAProtection 0
        }
        Step 'keep it off after a reboot (policy)' {
            Reg $wd 'DisableAntiSpyware' 1
            Reg "$wd\Real-Time Protection" 'DisableRealtimeMonitoring' 1
            Reg "$wd\Real-Time Protection" 'DisableBehaviorMonitoring' 1
            Reg "$wd\Real-Time Protection" 'DisableIOAVProtection' 1
            Reg "$wd\Spynet" 'SpynetReporting' 0
            Reg "$wd\Spynet" 'SubmitSamplesConsent' 2
        }
        Step 'disable Defender scheduled scans' { Get-ScheduledTask -TaskPath '\Microsoft\Windows\Windows Defender\' -ErrorAction SilentlyContinue | Disable-ScheduledTask }
        Step 'turn off SmartScreen' {
            Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableSmartScreen' 0
            Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'SmartScreenEnabled' 0
            Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer' 'SmartScreenEnabled' 'Off' 'String'
        }
        Step 'hide security notifications' { Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications' 'DisableNotifications' 1 }
    }
}

# --------------------------------------------------------------- debloat
if (Wanted 'Debloat') {
    Write-Output '[Debloat]'
    $script:Stage = 'Debloat'
    # Kept on purpose: Store, Photos, Calculator, Paint, Snip & Sketch, App Installer, codecs, Edge.
    $apps = @(
        'Microsoft.549981C3F5F10'            # Cortana
        'Microsoft.Copilot', 'Microsoft.Windows.Ai.Copilot.Provider'
        'Microsoft.BingWeather', 'Microsoft.BingNews', 'Microsoft.BingSearch'
        'Microsoft.GetHelp', 'Microsoft.Getstarted', 'Microsoft.Microsoft3DViewer'
        'Microsoft.MicrosoftOfficeHub', 'Microsoft.MicrosoftSolitaireCollection'
        'Microsoft.MicrosoftStickyNotes', 'Microsoft.MixedReality.Portal', 'Microsoft.Office.OneNote'
        'Microsoft.OutlookForWindows', 'Microsoft.People', 'Microsoft.SkypeApp', 'Microsoft.Wallet'
        'Microsoft.WindowsAlarms', 'Microsoft.WindowsCamera', 'microsoft.windowscommunicationsapps'
        'Microsoft.WindowsFeedbackHub', 'Microsoft.WindowsMaps', 'Microsoft.WindowsSoundRecorder'
        'Microsoft.Xbox.TCUI', 'Microsoft.XboxApp', 'Microsoft.XboxGameOverlay', 'Microsoft.XboxGamingOverlay'
        'Microsoft.XboxIdentityProvider', 'Microsoft.XboxSpeechToTextOverlay', 'Microsoft.YourPhone'
        'Microsoft.ZuneMusic', 'Microsoft.ZuneVideo', 'Clipchamp.Clipchamp', 'MicrosoftTeams', 'MSTeams'
        'SpotifyAB.SpotifyMusic', 'Disney.37853FC22B2CE', 'king.com.*', 'Facebook.*', '*.TikTok', '*.Twitter'
    )
    $installed = @(Get-AppxPackage -AllUsers | Where-Object { -not $_.NonRemovable })
    $staged = @(Get-AppxProvisionedPackage -Online)
    foreach ($a in $apps) {
        $prov = @($staged | Where-Object DisplayName -like $a)
        $inst = @($installed | Where-Object Name -like $a)
        if (-not $prov -and -not $inst) { continue }
        Step "remove app $a" {
            foreach ($x in $prov) { Remove-AppxProvisionedPackage -Online -PackageName $x.PackageName }
            foreach ($x in $inst) {
                if (Get-AppxPackage -AllUsers -Name $x.Name) { Remove-AppxPackage -AllUsers -Package $x.PackageFullName }
            }
        }
    }
    $setup = Join-Path $env:SystemRoot 'SysWOW64\OneDriveSetup.exe'
    if ((Test-Path $setup) -and (Test-Path "$env:LOCALAPPDATA\Microsoft\OneDrive")) {
        Step 'uninstall OneDrive' {
            Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force
            $p = Start-Process $setup '/uninstall' -PassThru
            if (-not $p.WaitForExit(240000)) { throw 'the uninstaller did not finish in 4 minutes' }
        }
    }
    # Edge also installs Copilot as an ordinary program, which the app list above does not cover
    $copilot = "${env:ProgramFiles(x86)}\Microsoft\Copilot\Application"
    if (Test-Path "$copilot\copilotapp.exe") {
        Step 'uninstall Copilot' {
            $setup = Get-ChildItem "$copilot\*\Installer\copilot_setup.exe" | Select-Object -Last 1
            if (-not $setup) { throw 'its uninstaller was not found' }
            $p = Start-Process $setup.FullName '--uninstall --mscopilot --channel=stable --system-level --force-uninstall' -PassThru
            if (-not $p.WaitForExit(60000)) { throw 'the uninstaller did not finish in 60 seconds' }
            for ($i = 0; $i -lt 10 -and (Test-Path "$copilot\copilotapp.exe"); $i++) { Start-Sleep 1 }
            if (Test-Path "$copilot\copilotapp.exe") { throw "Copilot is still there, exit code $($p.ExitCode)" }
        }
    }
    Step 'block OneDrive and Copilot from coming back' {
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' 'DisableFileSyncNGSC' 1
        Remove-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' 'OneDrive' -ErrorAction SilentlyContinue
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
        Reg 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'HubsSidebarEnabled' 0
    }
}

# --------------------------------------------------------------- privacy
# Also keeps Microsoft's own background traffic out of your packet captures.
if (Wanted 'Privacy') {
    Write-Output '[Privacy]'
    $script:Stage = 'Privacy'
    Step 'telemetry off' {
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 0
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'DoNotShowFeedbackNotifications' 1
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1
    }
    foreach ($s in 'DiagTrack','dmwappushservice','MapsBroker','XblAuthManager','XblGameSave','XboxNetApiSvc','XboxGipSvc') {
        if (Get-Service $s -ErrorAction SilentlyContinue) {
            Step "disable service $s" { Stop-Service $s -Force -ErrorAction SilentlyContinue; Set-Service $s -StartupType Disabled }
        }
    }
    foreach ($t in '\Microsoft\Windows\Application Experience\', '\Microsoft\Windows\Customer Experience Improvement Program\',
                   '\Microsoft\Windows\Feedback\Siuf\', '\Microsoft\Windows\Maps\') {
        if (Get-ScheduledTask -TaskPath $t -ErrorAction SilentlyContinue) {
            Step "disable tasks $t" { Get-ScheduledTask -TaskPath $t | Disable-ScheduledTask }
        }
    }
    Step 'ads, suggestions, news and web search off' {
        $cdm = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
        foreach ($n in 'SilentInstalledAppsEnabled','SystemPaneSuggestionsEnabled','SoftLandingEnabled','PreInstalledAppsEnabled',
                       'OemPreInstalledAppsEnabled','ContentDeliveryAllowed','SubscribedContent-338388Enabled',
                       'SubscribedContent-338389Enabled','SubscribedContent-310093Enabled') { Reg $cdm $n 0 }
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures' 1
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds' 'EnableFeeds' 0
        $ws = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'
        Reg $ws 'AllowCortana' 0; Reg $ws 'DisableWebSearch' 1; Reg $ws 'ConnectedSearchUseWeb' 0; Reg $ws 'EnableDynamicContentInWSB' 0
        Reg 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1
    }
    Step 'stop Edge from starting with Windows' {
        $run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
        foreach ($n in @((Get-Item $run).Property | Where-Object { $_ -like 'MicrosoftEdgeAutoLaunch*' })) { Remove-ItemProperty $run -Name $n }
    }
    Step 'stop background apps, and Edge running in the background' {
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' 'LetAppsRunInBackground' 2
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'StartupBoostEnabled' 0
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'BackgroundModeEnabled' 0
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'HideFirstRunExperience' 1
    }
    Step 'Delivery Optimization off' { Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0 }
}

# -------------------------------------------------------------- settings
if (Wanted 'Settings') {
    Write-Output '[Settings]'
    $script:Stage = 'Settings'
    Step 'show extensions, hidden files and full paths' {
        $e = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'
        Reg "$e\Advanced" 'HideFileExt' 0; Reg "$e\Advanced" 'Hidden' 1; Reg "$e\Advanced" 'ShowSuperHidden' 1
        Reg "$e\CabinetState" 'FullPath' 1
    }
    Step 'dark mode' {
        $t = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        Reg $t 'SystemUsesLightTheme' 0; Reg $t 'AppsUseLightTheme' 0
    }
    Step 'never sleep or turn off the screen' {
        foreach ($x in 'monitor','disk','standby','hibernate') { powercfg -change "-$x-timeout-ac" 0; powercfg -change "-$x-timeout-dc" 0 }
        powercfg -h off
    }
    Step 'Windows firewall off (the isolated network is the barrier; samples and fake servers must connect freely)' {
        Set-NetFirewallProfile -All -Enabled False
    }
    Step 'stop services that touch samples or add noise (search index, SysMain, discovery, file sharing)' {
        foreach ($s in 'WSearch','SysMain','SSDPSRV','FDResPub','fdPHost','LanmanServer','WerSvc') {
            if (Get-Service $s -ErrorAction SilentlyContinue) { Stop-Service $s -Force -ErrorAction SilentlyContinue; Set-Service $s -StartupType Disabled }
        }
    }
    Step 'stop Edge updates' {
        foreach ($s in 'edgeupdate','edgeupdatem') { if (Get-Service $s -ErrorAction SilentlyContinue) { Set-Service $s -StartupType Disabled } }
        Get-ScheduledTask -TaskName 'MicrosoftEdgeUpdate*' -ErrorAction SilentlyContinue | Disable-ScheduledTask
    }
    Step 'automatic maintenance, defragmentation and restore points off' {
        Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\Maintenance' 'MaintenanceDisabled' 1
        Get-ScheduledTask -TaskPath '\Microsoft\Windows\Defrag\' -ErrorAction SilentlyContinue | Disable-ScheduledTask
        Get-ScheduledTask -TaskPath '\Microsoft\Windows\SystemRestore\' -ErrorAction SilentlyContinue | Disable-ScheduledTask
        Disable-ComputerRestore -Drive 'C:\'
    }
    Step 'no AutoPlay, and no cloud clipboard' {
        Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'NoDriveTypeAutoRun' 255
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'AllowCrossDeviceClipboard' 0
    }
    Step 'less network noise in captures (LLMNR, connectivity probe)' {
        Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' 'EnableMulticast' 0
        Reg 'HKLM:\SYSTEM\CurrentControlSet\Services\NlaSvc\Parameters\Internet' 'EnableActiveProbing' 0
    }
    $part = Get-Partition -DriveLetter C
    $max = (Get-PartitionSupportedSize -DriveLetter C).SizeMax
    if ($max -gt $part.Size + 1GB) { Step 'grow C: to fill the disk' { Resize-Partition -DriveLetter C -Size $max } }
    Step 'allow long paths' { Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' 1 }
}

Write-Output ''
if ($DryRun) { Write-Output 'Dry run, nothing was changed.' }
elseif ($script:Failed) { Write-Output "Finished with $($script:Failed.Count) failed step(s):"; $script:Failed | ForEach-Object { "  - $_" }; Write-Output 'Reboot to apply the rest.' }
else { Write-Output 'Done. Reboot, then run install.ps1.' }
if (-not $DryRun) { Write-Report }
