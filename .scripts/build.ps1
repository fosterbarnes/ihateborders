#requires -Version 7.0
param([Alias('h')][switch]$Help)
if ($Help) { Write-Host 'build.ps1: release build, copied to publish\ihateborders.exe and .com'; return }
. "$PSScriptRoot\scriptHelper.ps1"
trap { closeOut $_; break }

Write-Host "=== building $projectName $(getVersion) ==="
$previousFlags = $env:CARGO_ENCODED_RUSTFLAGS
try {
    # Keeps the home folder (and so the user name) out of the exe.
    # Skia only comes ready made for the shared Visual C++ runtime, so the app needs that installed.
    $env:CARGO_ENCODED_RUSTFLAGS = "--remap-path-prefix=$HOME=~"
    runNativeCommand cargo @('build', '--release', '--locked', '--target-dir', 'target')
} finally {
    $env:CARGO_ENCODED_RUSTFLAGS = $previousFlags
}

New-Item -ItemType Directory -Path $publishFolder -Force | Out-Null
$running = stopApp $portable
Copy-Item -LiteralPath "target\release\$projectName.exe" -Destination $portable -Force
Copy-Item -LiteralPath "target\release\$projectName-console.exe" -Destination $console -Force
if ($running) { Start-Process -FilePath $portable -ArgumentList '--hidden' }
Write-Host "Built $portable"
closeOut
