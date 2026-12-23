#requires -Version 7.0
# builds the portable exe to publish\ihateborders.exe
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$publishFolder = Join-Path $repoRoot 'publish'
Push-Location -LiteralPath $repoRoot
try {
    & cargo build --release --locked --target-dir target
    if ($LASTEXITCODE) { throw "cargo build failed (exit $LASTEXITCODE)" }
    New-Item -ItemType Directory -Path $publishFolder -Force | Out-Null
    Copy-Item -LiteralPath 'target\release\ihateborders.exe' -Destination $publishFolder -Force
    Write-Host "Portable exe: $(Join-Path $publishFolder 'ihateborders.exe')"
}
finally { Pop-Location }
