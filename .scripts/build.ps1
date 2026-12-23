#requires -Version 7.0
param([Alias('h')][switch]$Help)
if ($Help) { Write-Host 'build.ps1: release build, copied to publish\ihateborders.exe'; return }
. "$PSScriptRoot\scriptHelper.ps1"
trap { closeOut $_; break }

Write-Host "=== building $projectName $(getVersion) ==="
$previousFlags = $env:CARGO_ENCODED_RUSTFLAGS
try {
    # Runs without the Visual C++ runtime, and keeps the home folder (and so the user name) out of the exe.
    $env:CARGO_ENCODED_RUSTFLAGS = @('-C', 'target-feature=+crt-static', "--remap-path-prefix=$HOME=~") -join [char]0x1f
    runNativeCommand cargo @('build', '--release', '--locked', '--target-dir', 'target')
} finally {
    $env:CARGO_ENCODED_RUSTFLAGS = $previousFlags
}

New-Item -ItemType Directory -Path $publishFolder -Force | Out-Null
$running = stopApp $portable
Copy-Item -LiteralPath "target\release\$projectName.exe" -Destination $portable -Force
if ($running) { Start-Process -FilePath $portable -ArgumentList '--hidden' }
Write-Host "Built $portable"
closeOut
