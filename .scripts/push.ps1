#requires -Version 7.0
param([Parameter(Position = 0)][string]$Message, [Alias('n')][switch]$DryRun, [Alias('h')][switch]$Help)
if ($Help) {
    Write-Host @'
push.ps1 [message] [-DryRun]: commits everything and pushes the current branch to your fork.
Without a message it uses buildNotes.txt, or asks. With nothing to commit it only pushes.
'@
    return
}
. "$PSScriptRoot\scriptHelper.ps1"
trap { closeOut $_; break }

$branch = invokeGit symbolic-ref --short HEAD
if (invokeGit status --porcelain) {
    $notes = $Message.Trim() ? @{ Subject = $Message.Trim() } : (readBuildNotes)
    if ($DryRun) {
        invokeGit status --short
        Write-Host "Would commit all of this as: $($notes ? $notes.Subject : '(asks for a message)')"
    } else {
        $notes ??= @{ Subject = (Read-Host 'Commit message').Trim() }
        if (-not $notes.Subject) { throw 'A commit message is needed.' }
        invokeGit add --all
        $commit = @('commit', '-m', $notes.Subject; if ($notes.Body) { '-m', $notes.Body })
        invokeGit @commit
    }
}
if ($DryRun) { Write-Host "Would push $branch to origin"; return }
invokeGit push --set-upstream origin $branch
closeOut
