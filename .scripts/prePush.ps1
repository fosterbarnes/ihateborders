#requires -Version 7.0
param([Alias('h')][switch]$Help)
if ($Help) { Write-Host 'prePush.ps1: formatting and lint checks, then the app and installer. Commits and pushes nothing.'; return }
. "$PSScriptRoot\scriptHelper.ps1"
trap { closeOut $_; break }

# The same checks as upstream's CI.
Write-Host '=== checking ==='
runNativeCommand cargo @('fmt', '--all', '--check')
runNativeCommand cargo @('clippy', '--locked', '--all-targets', '--target-dir', 'target', '--', '-D', 'warnings')
& "$PSScriptRoot\buildInstaller.ps1"
Write-Host "$projectName $(getVersion) is ready to push."
closeOut
