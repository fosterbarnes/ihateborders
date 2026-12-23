# Dot sourced by pushRelease.ps1. Git and GitHub determine progress.
$releases = "repos/$ghRepo/releases"
$assets = @($portable, $installer)

function github($Path, $Method = 'GET', $Fields, $File) {
    $options = @('api', $Path, '--method', $Method)
    if ($File) {
        $options += @('--input', $File, '-H', 'Content-Type: application/octet-stream')
    } elseif ($Fields) {
        $options += '--input', '-'
    }
    if ($Fields) {
        $OutputEncoding = [Text.UTF8Encoding]::new($false)
        $json = $Fields | ConvertTo-Json -Compress | gh @options
    } else {
        $json = gh @options
    }
    if ($LASTEXITCODE) { throw "GitHub $Method $Path failed." }
    if ($json) { ($json -join "`n") | ConvertFrom-Json }
}

function saveState {
    $json = $state | ConvertTo-Json -Depth 5
    [IO.File]::WriteAllText("$stateFile.tmp", $json)
    [IO.File]::Move("$stateFile.tmp", $stateFile, $true)
}

function remoteTag($Name) {
    $refs = @(invokeGit ls-remote origin "refs/tags/$Name" "refs/tags/$Name^{}")
    if ($refs.Count) { ($refs[-1] -split '\s')[0] }
}

function previousTag($All) {
    # An empty release list is different from a failed API request.
    if ($All | Where-Object { !$_.draft -and !$_.prerelease }) {
        $latest = github "$releases/latest"
        if (!$latest.tag_name) { throw 'Cannot determine latest release.' }
        $latest.tag_name
    }
}

function releaseBody($CommitBody, $Previous) {
    if (!(Test-Path $releaseFile -PathType Leaf)) { throw 'Missing release.md.' }
    $text = [IO.File]::ReadAllText($releaseFile).Replace("`r",'').Trim()
    if (!$text -or ($text -replace '\s+',' ') -eq ("$CommitBody".Trim() -replace '\s+',' ')) {
        throw 'Write independent, nonempty notes in release.md.'
    }
    if ($Previous) {
        $range = "$Previous...$tag"
        $text += "`n`n**Full changelog:** [$range]($appURL/compare/$range)"
    }
    $text
}

function checkBuildTools {
    Get-Command cargo -ErrorAction Stop | Out-Null
    $iscc = (Get-Command ISCC.exe -ErrorAction SilentlyContinue)?.Source ?? "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
    if (!(Test-Path $iscc)) { throw 'Inno Setup 6 is required.' }
}

function checkSource {
    if ((invokeGit rev-parse HEAD) -ne $state.commit -or
        (invokeGit symbolic-ref --short HEAD) -cne $state.branch -or
        (invokeGit --no-optional-locks status --porcelain)) { throw 'Release source changed.' }
}

function artifactHashes {
    $hashes = @{}
    foreach ($file in $assets) {
        if (Test-Path $file -PathType Leaf) {
            $hashes[(Split-Path $file -Leaf)] = 'sha256:' + (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }
    $hashes
}

function sameHashes($Actual) {
    if (!$state.artifacts -or $Actual.Count -ne $assets.Count) { return $false }
    foreach ($key in $Actual.Keys) {
        if ($Actual[$key] -ne $state.artifacts[$key]) { return $false }
    }
    $true
}

function buildRelease {
    checkSource
    if (sameHashes (artifactHashes)) { return }
    & "$PSScriptRoot/buildInstaller.ps1"
    checkSource
    $hashes = artifactHashes
    if ($hashes.Count -ne $assets.Count) { throw 'Missing build artifacts.' }
    $state.artifacts = $hashes
    saveState
}

function checkIdentity($Item) {
    if (!$state.draftId -or $Item.id -ne $state.draftId -or $Item.tag_name -cne $tag) {
        throw "Unrelated release or draft for $tag. Inspect GitHub before continuing."
    }
}

function checkRelease($Item) {
    checkIdentity $Item
    if ($Item.name -cne $title -or "$($Item.body)".Replace("`r",'').Trim() -cne $body -or
        $Item.prerelease -or $Item.assets.Count -ne $assets.Count) { throw 'Release details differ.' }
    foreach ($file in $assets) {
        $name = Split-Path $file -Leaf
        $asset = $Item.assets | Where-Object name -CEQ $name
        if (!$state.artifacts[$name] -or $asset.digest -ne $state.artifacts[$name] -or $asset.state -ne 'uploaded') {
            throw "Release asset mismatch: $name"
        }
    }
}

function ownedDraft {
    $item = github "$releases/$($state.draftId)"
    checkIdentity $item
    if (!$item.draft) { throw 'Release already public. Refusing to edit.' }
    $item
}

function publishDraft {
    $fields = @{ name = $title; body = $body; tag_name = $tag; draft = $true; prerelease = $false }
    if (!$state.draftId) {
        $created = github $releases POST $fields
        if (!$created.draft -or !$created.id) { throw 'Cannot identify new draft.' }
        $state.draftId = $created.id
        saveState
    }
    $path = "$releases/$($state.draftId)"
    $draft = ownedDraft
    if ($draft.name -cne $title -or $draft.body -cne $body -or $draft.prerelease) {
        $null = github $path PATCH $fields
    }
    foreach ($file in $assets) {
        $name = Split-Path $file -Leaf
        $draft = ownedDraft
        $existing = $draft.assets | Where-Object name -CEQ $name
        if ($existing) {
            if ($existing.digest -eq $state.artifacts[$name] -and $existing.state -eq 'uploaded') { continue }
            $null = github "$releases/assets/$($existing.id)" DELETE
        }
        if ($existing) { $null = ownedDraft }
        $url = "https://uploads.github.com/$path/assets?name=$name"
        $null = github $url POST -File $file
    }
    checkSource
    assertPushed
    if ((releaseBody $notes.Body $previous) -cne $body) { throw 'Notes changed during upload.' }
    checkRelease (ownedDraft)
    if ((remoteTag $tag) -ne $state.commit) { throw 'Release tag changed.' }
    $null = github $path PATCH @{ draft = $false }
}

function verifyPublished {
    $item = github "$releases/$($state.draftId)"
    if ($item.draft -or (remoteTag $tag) -ne $state.commit) { throw 'Check publication and tag.' }
    checkRelease $item
    Write-Host "Verified $($item.html_url) and both assets."
}
