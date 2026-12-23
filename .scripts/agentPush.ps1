#requires -Version 7.0
# For the agent-push skill, which also decides how the message in buildNotes.txt is written.
param([switch]$Context, [switch]$Quick, [string]$ApprovedRange, [Alias('h')][switch]$Help)
if ($Help) {
    Write-Host @'
agentPush.ps1 -Context            Shows what would be pushed. Run this first.
agentPush.ps1 -Quick              Commits and pushes. The version has to stay the same.
agentPush.ps1                     Runs prePush.ps1, commits and pushes a new version, then runs pushRelease.ps1.
-ApprovedRange <base..tip>        The commits the owner agreed to push, when -Context asks for that.
'@
    return
}
. "$PSScriptRoot\scriptHelper.ps1"

$branch = invokeGit symbolic-ref --short HEAD
invokeGit fetch --quiet origin
# A branch that was never pushed is compared to main.
git show-ref --verify --quiet "refs/remotes/origin/$branch"
$base = $LASTEXITCODE ? (invokeGit merge-base origin/main HEAD) : (invokeGit rev-parse "origin/$branch")
$tip = invokeGit rev-parse HEAD
if ((invokeGit merge-base $base $tip) -ne $base) { throw "$branch is behind origin/$branch or has split from it." }

$range = "$base..$tip"
$unpushed = @(invokeGit log --reverse --format='%h %s' $range)
$changes = @(invokeGit status --short --untracked-files=all)
if (-not $unpushed -and -not $changes) { throw 'Nothing to commit or push.' }
$version = getVersion
$pushedVersion = getVersion ((invokeGit show "${base}:Cargo.toml") -join "`n")
$format = $Quick ? '[label > summary]' : "v$version firstSecond [label > summary]"

if ($Context) {
    Write-Host "branch: $branch, version: $version, pushed version: $pushedVersion"
    if ($unpushed) {
        Write-Host "--- ask the owner before pushing these commits, then pass -ApprovedRange $range"
        $unpushed
    }
    if ($changes) {
        Write-Host '--- changes'
        $changes
        Write-Host "--- write buildNotes.txt: $format, a blank line, the body. Last subjects:"
        invokeGit log -5 --format=%s
    }
    return
}

if ($unpushed -and $ApprovedRange -cne $range) { throw 'There are commits nobody approved yet. Run -Context.' }
if ($Quick -and $version -ne $pushedVersion) { throw "The version changed ($pushedVersion to $version), so this is a release." }
if (-not $Quick -and $version -eq $pushedVersion) { throw 'A release needs a new version. Run newVersion.ps1, or use -Quick.' }
if ($changes) {
    $notes = readBuildNotes
    if (-not $notes.Body) { throw 'Write a new subject, a blank line and a body in buildNotes.txt first.' }
    $pattern = ($Quick ? '^' : "^$([regex]::Escape("v$version")) [a-z]+[A-Z][a-z]+ ") + '\[[^\[\]]+ > [^\[\]]+\]$'
    if ($notes.Subject -cnotmatch $pattern -or $notes.Subject.Length -gt 72 -or $notes.Subject -match '[^\x20-\x7E]') {
        throw "The subject has to be $format, in 72 plain characters or fewer: $($notes.Subject)"
    }
}

if (-not $Quick) { & "$PSScriptRoot\prePush.ps1" }
if ((invokeGit rev-parse HEAD) -ne $tip -or (Compare-Object $changes @(invokeGit status --short --untracked-files=all))) {
    throw 'The branch or the changed files are different now. Run -Context again.'
}
& "$PSScriptRoot\push.ps1"
assertPushed
Write-Host "--- pushed to origin/$branch"
invokeGit log --reverse --format='%h %s' --stat "$base..HEAD"
if (-not $Quick) { & "$PSScriptRoot\pushRelease.ps1" }
