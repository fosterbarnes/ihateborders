#requires -Version 7.0
param([switch]$ChecksOnly, [Alias('h')][switch]$Help)
if ($Help) { Write-Host 'prePush.ps1: format, lint and test. Unless -ChecksOnly, also build the app and installer. Commits and pushes nothing.'; return }
. "$PSScriptRoot\scriptHelper.ps1"
trap { closeOut $_; break }

Write-Host '=== checking ==='
runNativeCommand cargo @('fmt', '--all', '--check')
runNativeCommand cargo @('clippy', '--locked', '--all-targets', '--target-dir', 'target', '--', '-D', 'warnings')
runNativeCommand cargo @('test', '--locked', '--target-dir', 'target')
if ($ChecksOnly) { return }
& "$PSScriptRoot\buildInstaller.ps1"
Write-Host "$projectName $(getVersion) is ready to push."
closeOut
