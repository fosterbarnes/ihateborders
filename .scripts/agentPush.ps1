#requires -Version 7.0
param([switch]$Release, [Alias('n')][switch]$DryRun, [string]$AmendCommit, [Alias('h')][switch]$Help)
if ($Help) {
    Write-Host 'agentPush.ps1 [-Release] [-DryRun]: commit all changes using commit.md and push.
-Release requires a prepared version and release.md. Check, commit, build, push and publish.
Repeat to resume. -DryRun only previews. -AmendCommit <full hash> corrects a failed build.'
    return
}
. "$PSScriptRoot/scriptHelper.ps1"
assertIgnored
if ($AmendCommit -and !$Release) { throw 'Amendment requires -Release.' }
$branch = invokeGit symbolic-ref --short HEAD
$head = invokeGit rev-parse HEAD
$base = getRemoteHead $branch
if ($base) { assertAncestor $base } else { $base = invokeGit merge-base origin/main HEAD }
$changes = @(invokeGit --no-optional-locks status --short --untracked-files=all)
Write-Host "Branch $branch -> origin, outgoing commits and changes:"
invokeGit log --reverse --format='%h %s' "$base..HEAD"
$changes
if ($Release) {
    & "$PSScriptRoot/pushRelease.ps1" -Agent -DryRun:$DryRun -AmendCommit $AmendCommit
    return
}
if (Test-Path $stateFile) { throw 'Resume the pending release with -Release.' }
if ((getVersion) -ne (getVersion ([IO.File]::ReadAllText("$repoRoot/Cargo.lock")))) { throw 'Cargo versions differ.' }
if ((getVersion) -ne (getVersion ((invokeGit show "${base}:Cargo.toml") -join "`n"))) {
    throw 'Version changed. Use -Release.'
}
if (!$changes -and $head -eq $base) { throw 'Nothing to commit or push.' }
if ($changes) {
    $notes = readCommit
    if (!$notes) { throw 'Missing commit.md.' }
    checkSubject $notes.Subject
    Write-Host "$($notes.Subject)`n$($notes.Body)"
    if (!$DryRun) {
        saveCommit $notes
        Remove-Item -LiteralPath $commitFile
    }
}
if ($DryRun) { Write-Host "Would push to origin/$branch"; return }
pushBranch
