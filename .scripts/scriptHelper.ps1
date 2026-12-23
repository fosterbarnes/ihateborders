#requires -Version 7.0
# Shared by the other scripts, which dot source it.
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$projectName = 'ihateborders'
$ghRepo = "fosterbarnes/$projectName"
$appURL = "https://github.com/$ghRepo"

$publishFolder = "$repoRoot\publish"
$portable = "$publishFolder\$projectName.exe"
# What a terminal runs, so it waits for the app and gets its output.
$console = "$publishFolder\$projectName.com"
$installer = "$publishFolder\${projectName}_installer.exe"
$buildNotes = "$repoRoot\buildNotes.txt"

# The version line of this app looks the same in Cargo.toml and Cargo.lock.
$versionPattern = "(?<=name = `"$projectName`"\r?\nversion = `")[^`"]+"

function getVersion {
    param([string]$CargoToml = [IO.File]::ReadAllText("$repoRoot\Cargo.toml"))
    $found = [regex]::Match($CargoToml, $versionPattern).Value
    if ($found -notmatch '^\d+\.\d+\.\d+$') { throw "No x.y.z version in Cargo.toml: '$found'" }
    $found
}

function runNativeCommand {
    param([Parameter(Mandatory)][string]$FilePath, [string[]]$Arguments = @())
    & $FilePath @Arguments
    if ($LASTEXITCODE) { throw "$FilePath $($Arguments | Select-Object -First 1) failed (exit $LASTEXITCODE)." }
}

function invokeGit { runNativeCommand git $args }

# Only one copy of the app runs at a time. This stops it, or only the copy at $Path, and returns where it was.
function stopApp {
    param([string]$Path)
    $running = @(Get-Process -Name $projectName -ErrorAction SilentlyContinue | Where-Object { -not $Path -or $_.Path -eq $Path })
    if (-not $running) { return }
    $stopped = $running[0].Path
    $running | Stop-Process -Force
    $running | Wait-Process -Timeout 10
    # The pipe a new copy looks for can outlive the old one for a moment, and the new copy would quit.
    $deadline = [DateTime]::Now.AddSeconds(5)
    while ([IO.Directory]::GetFiles('\\.\pipe\') -contains "\\.\pipe\$projectName-$env:USERNAME" -and [DateTime]::Now -lt $deadline) {
        Start-Sleep -Milliseconds 20
    }
    $stopped
}

# buildNotes.txt is the next commit message: a subject, a blank line, the body.
# After a push it still holds that push's message, so it only counts once the subject differs.
function readBuildNotes {
    $lines = @(if (Test-Path -LiteralPath $buildNotes) { [IO.File]::ReadAllLines($buildNotes) })
    $subject = "$($lines | Select-Object -First 1)".Trim()
    if (-not $subject -or $subject -ceq (invokeGit log -1 --format=%s)) { return }
    if ($lines.Count -gt 1 -and $lines[1].Trim()) { throw 'buildNotes.txt needs a blank line after the subject.' }
    @{ Subject = $subject; Body = (($lines | Select-Object -Skip 2) -join "`n").Trim() }
}

function assertPushed {
    $branch = invokeGit symbolic-ref --short HEAD
    $remote = "$(invokeGit ls-remote origin "refs/heads/$branch")" -split '\s' | Select-Object -First 1
    if ($remote -ne (invokeGit rev-parse HEAD)) { throw "origin/$branch doesn't have your latest commit. Run push.ps1 first." }
}

# "Run with pwsh" in Explorer closes the window when the script ends. This keeps it readable:
# a few seconds after success, or until Enter when there is an error. Does nothing in a terminal.
function closeOut {
    param($Failure)
    if ($MyInvocation.PSCommandPath -notin [Environment]::GetCommandLineArgs()) { return }
    if ((Get-Process -Id $PID).Parent.ProcessName -ne 'explorer') { return }
    if (-not $Failure) { Write-Host "`nClosing in 5 seconds..."; Start-Sleep -Seconds 5; return }
    $Failure | Out-Host
    Read-Host "`nFailed. Press Enter to close" | Out-Null
}

Set-Location -LiteralPath $repoRoot
