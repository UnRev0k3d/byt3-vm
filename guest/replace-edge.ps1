<#
Optional: remove Microsoft Edge once Helium is installed (install.ps1 does that).

  .\replace-edge.ps1 -DryRun
  .\replace-edge.ps1

It stops if Helium is missing, so Windows is never left without a browser. The WebView2
runtime stays, because other programs use it.
#>
param([switch]$DryRun, [switch]$Force)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$script:Failed = @()
$script:Stage = 'Browser'
$script:NoSave = [bool]$DryRun
. (Join-Path $PSScriptRoot 'common.ps1')
Get-Local
if (-not $DryRun) { Enter-Single }

Write-Output '[Checks]'
$problems = @(Test-Environment)
$helium = "$env:ProgramFiles\imput\Helium\Application\chrome.exe", "$env:LOCALAPPDATA\imput\Helium\Application\chrome.exe" |
    Where-Object { Test-Path $_ } | Select-Object -First 1
foreach ($p in $problems) { Write-Output "  problem: $p" }
if ($problems -and -not $Force -and -not $DryRun) { throw 'Fix the problems above, or use -Force.' }
if (-not $helium) { throw 'Helium is not installed. Run install.ps1 first.' }
Write-Output "  Helium: $helium"

Write-Output '[Browser]'
$edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application"
Step 'remove Microsoft Edge' {
    if (Test-Path "$edge\msedge.exe") {
        # The uninstaller only agrees when this value is set and the old Edge app seems to be present
        $dev = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdateDev'
        if (-not (Test-Path $dev)) { New-Item $dev -Force | Out-Null }
        New-ItemProperty $dev -Name AllowUninstall -Value 1 -PropertyType DWord -Force | Out-Null
        $old = "$env:SystemRoot\SystemApps\Microsoft.MicrosoftEdge_8wekyb3d8bbwe"
        $madeDir = -not (Test-Path $old); $madeFile = -not (Test-Path "$old\MicrosoftEdge.exe")
        if ($madeFile) { New-Item "$old\MicrosoftEdge.exe" -ItemType File -Force | Out-Null }
        $setup = Get-ChildItem "$edge\*\Installer\setup.exe" | Sort-Object LastWriteTime | Select-Object -Last 1
        if (-not $setup) { throw 'the Edge uninstaller was not found' }
        $p = Start-Process $setup.FullName -ArgumentList '--uninstall --system-level --force-uninstall --delete-profile' -PassThru
        $done = $p.WaitForExit(60000)
        if ($madeDir) { Remove-Item $old -Recurse -Force } elseif ($madeFile) { Remove-Item "$old\MicrosoftEdge.exe" -Force }
        if (-not $done) { throw 'the Edge uninstaller did not finish within a minute' }
        for ($i = 0; $i -lt 10 -and (Test-Path "$edge\msedge.exe"); $i++) { Start-Sleep 1 }
        if (Test-Path "$edge\msedge.exe") { throw "Edge is still there, uninstaller exit code $($p.ExitCode)" }
    }
}
Step 'keep Edge from being installed again' {
    $k = 'HKLM:\SOFTWARE\Microsoft\EdgeUpdate'
    if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
    New-ItemProperty $k -Name DoNotUpdateToEdgeWithChromium -Value 1 -PropertyType DWord -Force | Out-Null
}
Step 'remove Edge shortcuts' {
    "$env:PUBLIC\Desktop\Microsoft Edge.lnk", "$HOME\Desktop\Microsoft Edge.lnk", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk" |
        Where-Object { Test-Path $_ } | Remove-Item -Force
}

Write-Output ''
if ($DryRun) { Write-Output 'Dry run, nothing was changed.' }
else {
    if ($script:Failed) { Write-Output "Finished with $($script:Failed.Count) failed step(s), see the report." } else { Write-Output 'Done. Windows asks once which browser to use: choose Helium.' }
    Write-Report
}
