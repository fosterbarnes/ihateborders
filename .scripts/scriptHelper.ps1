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
$commitFile = "$repoRoot\commit.md"
$releaseFile = "$repoRoot\release.md"
$stateFile = "$PSScriptRoot\releaseState.json"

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

function assertIgnored {
    $files = @('commit.md', 'release.md', '.scripts/releaseState.json', '.scripts/releaseState.json.tmp')
    if (invokeGit ls-files -- @files) { throw 'A draft or release state file is staged or tracked.' }
    foreach ($file in $files) {
        git check-ignore -q -- $file
        if ($LASTEXITCODE) { throw "Missing ignore rule for $file." }
    }
}

function readCommit {
    if (!(Test-Path $commitFile)) { return }
    $lines = [IO.File]::ReadAllLines($commitFile)
    if (!$lines.Count -or !$lines[0].Trim()) { throw 'Empty commit.md.' }
    if ($lines.Count -gt 1 -and $lines[1].Trim()) { throw 'Separate subject and body with a blank line.' }
    @{ Subject = $lines[0]; Body = ($lines | Select-Object -Skip 2) -join "`n" }
}

function saveCommit($Notes, [switch]$Amend) {
    assertIgnored
    invokeGit add --all
    assertIgnored
    $command = @('commit'; if ($Amend) { '--amend' }
        '-m', $Notes.Subject
        if ($Notes.Body) { '-m', $Notes.Body })
    invokeGit @command
}

function pushBranch {
    $branch = invokeGit symbolic-ref --short HEAD
    invokeGit push --set-upstream origin $branch
    assertPushed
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

function getRemoteHead($Branch) {
    $ref = invokeGit ls-remote origin "refs/heads/$Branch"
    if ($ref) { ($ref -split '\s')[0] }
}

function assertAncestor($Hash) {
    git merge-base --is-ancestor $Hash HEAD
    if ($LASTEXITCODE) { throw "$Hash isn't a known ancestor. Check the branch and fetch before retrying." }
}

function checkSubject([string]$Subject, [string]$Version) {
    $prefix = if ($Version) { "^v$([regex]::Escape($Version)) [a-z]{2,10}[A-Z][a-z]{1,9} " } else { '^' }
    $part = '[a-z]+\.? > (?! )[^\[\]>;]+(?<! )'
    if ($Subject.Length -gt 100 -or $Subject -match '[^\x20-\x7E]' -or
        $Subject -cnotmatch "$prefix\[$part(?:; $part)?\]$") {
        throw 'Invalid subject. Use [label > summary], up to two labels and 100 ASCII characters. Releases require vX.Y.Z firstSecond before the brackets.'
    }
}

Set-Location -LiteralPath $repoRoot
