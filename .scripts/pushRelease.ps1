#requires -Version 7.0
param([Alias('n')][switch]$DryRun, [Alias('h')][switch]$Help, [switch]$Agent, [string]$AmendCommit)
if ($Help) {
    Write-Host 'pushRelease.ps1 [-DryRun]: publish the clean, pushed version using release.md.
Build, tag, upload and verify a draft before publication. Repeat to resume.
Use agentPush.ps1 -Release for agent commits, checks and build corrections.'
    return
}
. "$PSScriptRoot/scriptHelper.ps1"
. "$PSScriptRoot/releaseHelper.ps1"
trap { closeOut $_; break }
assertIgnored
$branch = invokeGit symbolic-ref --short HEAD
$head = invokeGit rev-parse HEAD
$remote = getRemoteHead $branch
$pending = @(invokeGit --no-optional-locks status --porcelain --untracked-files=all)
$dirty = $pending.Count -gt 0
$version = getVersion
$tag = "v$version"
if ((getVersion ([IO.File]::ReadAllText("$repoRoot/Cargo.lock"))) -ne $version) { throw 'Cargo versions differ.' }
if (!$Agent -and ($dirty -or $remote -ne $head -or $AmendCommit)) { throw 'Push a clean commit first.' }
if ($remote) { assertAncestor $remote }
$origin = invokeGit config --get remote.origin.url
if ($origin -notin @($appURL, "$appURL.git", "git@github.com:$ghRepo.git", "ssh://git@github.com/$ghRepo.git")) {
    throw "Expected origin to be $ghRepo."
}

# Only a saved draft ID permits edits. A matching tag alone proves nothing.
$resuming = Test-Path $stateFile
if ($resuming) {
    $state = Get-Content -Raw $stateFile | ConvertFrom-Json -AsHashtable
    if ($state.version -ne $version -or $state.branch -cne $branch -or
        ($state.commit ?? $state.base) -ne $head) { throw 'Release state does not match this checkout.' }
}
$all = @(runNativeCommand gh @('api', $releases, '--paginate', '--jq', '.[] | @json') |
    ForEach-Object { $_ | ConvertFrom-Json })
$matching = @($all | Where-Object tag_name -CEQ $tag)
if ($matching.Count -gt 1) { throw "Multiple releases for $tag." }
$item = $matching[0]
if ($item -and !$resuming) { throw "Existing release or draft for $tag. No matching release state." }
if (!$resuming) {
    $state = @{
        version = $version; branch = $branch; base = $head; previousTag = previousTag $all
        commit = if (!$dirty) { $head }; artifacts = @{}; draftId = $null
    }
}
if ($item) {
    checkIdentity $item
    if ($remote -ne $head) { throw 'Published branch moved. Inspect before continuing.' }
}
if (!$item -and $state.draftId) { throw 'Recorded draft missing from GitHub.' }
$previous = $state.previousTag
if ($previous) {
    $ancestor = remoteTag $previous
    if (!$ancestor -or $previous -eq $tag) { throw 'Invalid previous release tag.' }
    assertAncestor $ancestor
}
$tagged = remoteTag $tag
if ($tagged -and ($tagged -ne $head -or $dirty)) { throw "Conflicting tag $tag." }
if ($item -and !$tagged) { throw 'Release tag missing.' }

$localTag = git rev-parse --quiet --verify "refs/tags/$tag^{commit}"
if ($localTag -and ($localTag -ne $head -or $dirty)) { throw "Conflicting local tag $tag." }

# Only an explicit correction to the unpublished commit may replace HEAD.
$amend = [bool]$AmendCommit
if ($amend) {
    if (!$dirty -or !$state.canAmend -or $state.commit -cne $AmendCommit -or
        $remote -eq $head -or $tagged -or $item -or $state.artifacts.Count) {
        throw 'Only the failed, unpublished build commit from this operation can be amended.'
    }
} elseif ($dirty -and $state.commit) { throw 'Pending release has new changes. Inspect before continuing.' }
if (!$dirty -and !$state.commit) { throw 'Unfinished commit. Check release state.' }
if ($dirty -and (!$amend -or (Test-Path $commitFile))) {
    $notes = readCommit
    if (!$notes) { throw 'Missing commit.md.' }
} else {
    $notes = @{ Subject = invokeGit log -1 --format=%s; Body = (invokeGit log -1 --format=%b) -join "`n" }
}
if ($Agent) {
    checkSubject $notes.Subject $version
    if ($remote -and ($remote -ne $head -or $dirty)) {
        $pushed = getVersion ((invokeGit show "${remote}:Cargo.toml") -join "`n")
        if ([version]$version -le [version]$pushed) { throw 'Prepare a newer version before releasing.' }
    }
}
$title = "$projectName $tag"
if ($notes.Subject -cmatch "^$([regex]::Escape($tag)) ([a-z]{2,10}[A-Z][a-z]{1,9}) ") {
    $title += " $($Matches[1])"
    if ($state.codename -and $state.codename -cne $Matches[1]) { throw 'Release codename changed.' }
    $state.codename = $Matches[1]
}
$body = releaseBody $notes.Body $previous
Write-Host "Commit: $($notes.Subject)`n$($notes.Body)`nRelease: $title`n$body`nAssets: $assets"
# If publication succeeded but the response was lost, only verify.
if ($item -and !$item.draft) {
    verifyPublished
} else {
    $reuse = sameHashes (artifactHashes)
    if (!$reuse) { checkBuildTools }
    if ($DryRun) {
        if ($dirty) { Write-Host ($amend ? 'Would check and amend.' : 'Would check and commit.') }
        Write-Host ($reuse ? 'Reuse verified assets.' : 'Build application and installer.')
        if ($dirty -or $remote -ne $head) { Write-Host "Push to origin/$branch." }
        if (!$tagged) { Write-Host "Create tag $tag." }
        Write-Host ($item ? 'Resume, verify and publish draft.' : 'Create, verify and publish draft.')
        return
    }
    if ($Agent -and ($dirty -or !$state.artifacts.Count)) {
        & "$PSScriptRoot/prePush.ps1" -ChecksOnly
    }
    if ($dirty) {
        $current = @(invokeGit --no-optional-locks status --porcelain --untracked-files=all)
        if ((invokeGit rev-parse HEAD) -ne $head -or (getRemoteHead $branch) -ne $remote -or
            (invokeGit symbolic-ref --short HEAD) -cne $branch -or (Compare-Object $pending $current)) {
            throw 'Branch or files changed during checks.'
        }
        saveState
        saveCommit $notes -Amend:$amend
        $state.commit = invokeGit rev-parse HEAD
        $state.canAmend = $true
        saveState
        if (Test-Path $commitFile) { Remove-Item -LiteralPath $commitFile }
    } else { saveState }
    buildRelease
    $state.canAmend = $false
    saveState
    checkSource
    if ($remote -ne $state.commit) { pushBranch }
    assertPushed
    if (!$tagged) { invokeGit push origin "$($state.commit):refs/tags/$tag" }
    if ((remoteTag $tag) -ne $state.commit) { throw 'Tag verification failed.' }
    publishDraft
    verifyPublished
}
if (!$DryRun) {
    if ((releaseBody $notes.Body $previous) -cne $body) { throw 'Notes changed during publication. Inspect release.md.' }
    Remove-Item -LiteralPath $releaseFile
    Remove-Item -LiteralPath $stateFile
}
closeOut
