#requires -Version 7.0
param([Parameter(Position = 0)][string]$Message, [Alias('n')][switch]$DryRun, [Alias('h')][switch]$Help)
if ($Help) {
    Write-Host @'
push.ps1 [message] [-DryRun]: commits everything and pushes the current branch to your fork.
Without a message it uses commit.md, or asks. With nothing to commit it only pushes.
'@
    return
}
. "$PSScriptRoot\scriptHelper.ps1"
trap { closeOut $_; break }
assertIgnored
if (Test-Path $stateFile) { throw 'Resume the pending release first.' }

$branch = invokeGit symbolic-ref --short HEAD
if (invokeGit --no-optional-locks status --porcelain) {
    $notes = $Message.Trim() ? @{ Subject = $Message.Trim() } : (readCommit)
    if ($DryRun) {
        invokeGit --no-optional-locks status --short
        Write-Host "Would commit all of this as: $($notes ? $notes.Subject : '(asks for a message)')"
    } else {
        $notes ??= @{ Subject = (Read-Host 'Commit message').Trim() }
        if (-not $notes.Subject) { throw 'A commit message is needed.' }
        saveCommit $notes
        if (!$Message.Trim() -and (Test-Path $commitFile)) { Remove-Item -LiteralPath $commitFile }
    }
}
if ($DryRun) { Write-Host "Would push $branch to origin"; return }
pushBranch
closeOut
