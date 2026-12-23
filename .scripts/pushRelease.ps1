#requires -Version 7.0
param([Alias('n')][switch]$DryRun, [Alias('h')][switch]$Help)
if ($Help) {
    Write-Host @'
pushRelease.ps1 [-DryRun]: builds the commit you pushed, tags it and publishes a GitHub release on your fork.
The release text is that commit's message. -DryRun builds nothing and publishes nothing.
'@
    return
}
. "$PSScriptRoot\scriptHelper.ps1"
trap { closeOut $_; break }

$tag = "v$(getVersion)"
$head = invokeGit rev-parse HEAD
if (invokeGit status --porcelain) { throw 'Push your changes first.' }
assertPushed
# Upstream's tags are here too, so this also catches a version they already used.
$tagged = git rev-parse --quiet --verify "refs/tags/$tag^{commit}"
if ($tagged -and $tagged -ne $head) { throw "$tag is already another commit. Run newVersion.ps1 and push first." }

$title = "$projectName $tag"
if ((invokeGit log -1 --format=%s) -cmatch "^$([regex]::Escape($tag)) ([A-Za-z]+) ") { $title += " $($Matches[1])" }
$body = (invokeGit log -1 --format=%b) -join "`n"
if ($DryRun) { Write-Host "Would build and publish '$title' at $tag`n`n$body"; return }

# Built again here, so the release always matches the commit it is tagged with.
& "$PSScriptRoot\buildInstaller.ps1"
if ((invokeGit rev-parse HEAD) -ne $head -or (invokeGit status --porcelain)) { throw 'The code changed during the build. Try again.' }
invokeGit push origin "${head}:refs/tags/$tag"
runNativeCommand gh @('release', 'create', $tag, $portable, $installer, '--repo', $ghRepo, '--verify-tag', '--title', $title, '--notes', $body)
closeOut
