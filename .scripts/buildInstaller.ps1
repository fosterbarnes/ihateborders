#requires -Version 7.0
param([Alias('h')][switch]$Help)
if ($Help) { Write-Host 'buildInstaller.ps1: build.ps1, then the installer in publish\ihateborders_installer.exe. Needs Inno Setup 6.'; return }
. "$PSScriptRoot\scriptHelper.ps1"
trap { closeOut $_; break }

$iscc = (Get-Command ISCC.exe -ErrorAction SilentlyContinue)?.Source ?? "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
if (-not (Test-Path -LiteralPath $iscc)) { throw "Inno Setup 6 was not found. Get it from https://jrsoftware.org/isdl.php" }

& "$PSScriptRoot\build.ps1"
Write-Host '=== building the installer ==='
runNativeCommand $iscc @('/Q', "/DAppVersion=$(getVersion)", "/DAppURL=$appURL", '.installer\ihateborders.iss')
Write-Host "Built $installer"
closeOut
