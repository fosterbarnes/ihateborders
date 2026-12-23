#requires -Version 7.0
# Real local commits, branches and tags. No network, builds or GitHub credentials.
$ErrorActionPreference = 'Stop'
$source = Split-Path $PSScriptRoot
$root = Join-Path ([IO.Path]::GetTempPath()) "ihb-$([guid]::NewGuid())"
$protocol = $env:GIT_ALLOW_PROTOCOL
$oldPath = $env:PATH
$mock = @{ item = $null; builds = 0; writes = 0; checks = 0; nextId = 10; published = $false }

function expect($Condition, $Message) {
    if (!$Condition) { throw "Test failed: $Message" }
}
function rejects([scriptblock]$Action, $Pattern) {
    try { & $Action } catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw }
        return
    }
    throw "Expected failure matching '$Pattern'"
}
function localGit {
    git @args
    if ($LASTEXITCODE) { throw "git $args failed" }
}

# Match the CLI's JSON output and hold the simulated server state outside the repo.
function gh {
    $path = $args[1]
    $method = $args[3]
    $entry = $mock.item
    if ($args -contains '--paginate') {
        if ($mock.latest) { $mock.latest | ConvertTo-Json -Compress }
        if ($entry) { $entry | ConvertTo-Json -Depth 5 -Compress }
        return
    }
    if ($method -eq 'GET') {
        if ($path.EndsWith('/latest')) { $mock.latest | ConvertTo-Json }
        else { $entry | ConvertTo-Json -Depth 5 }
        return
    }
    $mock.writes++
    if ($path.StartsWith('https://uploads.github.com/')) {
        $file = $args[5]
        $name = Split-Path $file -Leaf
        if ($mock.failUpload -and $name -like '*installer*') { throw 'Upload interrupted' }
        $entry.assets += @{ name = $name; digest = 'sha256:' + (Get-FileHash $file).Hash
            id = $mock.nextId++; state = 'uploaded' }
    } elseif ($method -eq 'DELETE') {
        $entry.assets = @($entry.assets | Where-Object id -NE ($path.Split('/')[-1]))
    } else {
        $data = ($input -join '') | ConvertFrom-Json -AsHashtable
        if ($method -eq 'POST') {
            expect ($data.draft -and !$entry) 'must create a new draft'
            $mock.item = $entry = @{ id = 5; assets = @() }
        }
        foreach ($key in $data.Keys) { $entry[$key] = $data[$key] }
        if (!$entry.draft) {
            expect ($entry.assets.Count -eq 2) 'published before both uploads'
            $mock.published = $true
            if ($mock.disconnect) { throw 'Disconnected after publication' }
        }
    }
    $entry | ConvertTo-Json -Depth 5
}
function cargo {
    if ($mock.failChecks) { throw 'Check failure' }
    $mock.checks++
}

Push-Location
try {
    if ($env:GIT_DIR -or $env:GIT_WORK_TREE -or $env:GIT_INDEX_FILE) { throw 'Run outside a Git hook.' }
    $env:GIT_ALLOW_PROTOCOL = 'file'
    $repo = Join-Path $root 'test checkout'
    New-Item -ItemType Directory -Path "$repo/.scripts" -Force | Out-Null
    Set-Location $repo
    Copy-Item "$source/.gitignore", "$source/Cargo.toml", "$source/Cargo.lock" .
    Copy-Item "$PSScriptRoot/*.ps1" .scripts
    Set-Content .scripts/buildInstaller.ps1 @'
$mock.builds++
if ($mock.failBuild) { throw 'Build failed' }
New-Item -ItemType Directory -Path $publishFolder -Force | Out-Null
Set-Content $portable "exe $($mock.builds)"
Set-Content $installer "installer $($mock.builds)"
'@
    New-Item -ItemType File -Path "$root/ISCC.exe" | Out-Null
    $env:PATH = "$root$([IO.Path]::PathSeparator)$oldPath"
    localGit init -q -b main
    localGit config core.hooksPath "$root/no-hooks"
    localGit config commit.gpgSign false
    localGit config core.autocrlf false
    localGit init -q --bare "$root/origin.git"
    $url = 'https://github.com/fosterbarnes/ihateborders'
    localGit remote add origin $url
    localGit config "url.$root/origin.git.insteadOf" $url
    localGit add --all
    localGit commit -qm initial
    localGit push -q -u origin main
    $first = localGit rev-parse HEAD
    $oldVersion = (Select-String '^version =' Cargo.toml | Select-Object -First 1).Line.Split('"')[1]
    localGit push -q origin "HEAD:refs/tags/v$oldVersion"
    $mock.latest = @{ tag_name = "v$oldVersion"; draft = $false }
    $agent = './.scripts/agentPush.ps1'

    Set-Content change.txt ordinary
    rejects { & $agent } 'Missing commit.md'
    foreach ($bad in 'bad', '[a > x; b > y; c > z]', '[a > café]', ('[a > ' + 'x'*95 + ']')) {
        Set-Content commit.md $bad
        rejects { & $agent } 'Invalid subject'
    }
    Set-Content commit.md '[tests > cover uploads]'
    localGit add -f commit.md
    rejects { & $agent } 'staged or tracked'
    localGit restore --staged commit.md
    & $agent -DryRun
    expect ((localGit rev-parse HEAD) -eq $first -and (Test-Path commit.md)) 'ordinary preview'
    & $agent
    expect (!(Test-Path commit.md) -and !$mock.checks -and !$mock.builds) 'ordinary push'
    Set-Content change.txt manual
    & ./.scripts/push.ps1 'manual message'
    expect ((localGit log -1 --format=%s) -eq 'manual message') 'manual push'

    foreach ($alias in 'major','minor','patch') {
        & ./.scripts/newVersion.ps1 $alias
        $expected = (Get-Content Cargo.toml) -join ' '
        localGit restore Cargo.toml Cargo.lock
        $flag = @{ major = '+'; minor = '++'; patch = '+++' }[$alias]
        & ./.scripts/newVersion.ps1 $flag
        expect (((Get-Content Cargo.toml) -join ' ') -eq $expected) $alias
        localGit restore Cargo.toml Cargo.lock
    }
    & ./.scripts/newVersion.ps1 patch
    $v = (Select-String '^version =' Cargo.toml | Select-Object -First 1).Line.Split('"')[1]
    $subject = "v$v ggGg [fix > preserve size; feat. > add options]"
    Set-Content commit.md "$subject`n`nPrivate explanation"
    localGit restore Cargo.lock
    rejects { & $agent -Release } 'Cargo versions'
    localGit restore Cargo.toml
    & ./.scripts/newVersion.ps1 patch
    rejects { & $agent -Release } 'Missing release.md'
    foreach ($bad in '', 'Private explanation') {
        Set-Content release.md $bad
        rejects { & $agent -Release } 'independent'
    }
    Set-Content release.md '- Preserve size.'
    $before = localGit rev-parse HEAD
    $state = '.scripts/releaseState.json'
    localGit push -q origin "HEAD:refs/tags/v$v"
    rejects { & $agent -Release } 'Conflicting tag'
    localGit push -q origin ":refs/tags/v$v"
    $mock.item = @{ tag_name = "v$v"; draft = $true; id = 99 }
    rejects { & $agent -Release } 'Existing release'
    $mock.item = $null
    & $agent -Release -DryRun
    expect (!$mock.writes -and !$mock.checks -and !(Test-Path $state) -and
        (localGit rev-parse HEAD) -eq $before) 'release preview'
    $mock.failChecks = $true
    rejects { & $agent -Release } 'Check failure'
    expect ((localGit rev-parse HEAD) -eq $before -and !(Test-Path $state)) 'check before commit'
    $mock.failChecks = $false
    $mock.failBuild = $true
    rejects { & $agent -Release } 'Build failed'
    $failed = localGit rev-parse HEAD
    expect ($failed -ne $before -and (localGit rev-parse origin/main) -eq $before -and
        !(Test-Path commit.md) -and (Test-Path release.md)) 'failed build recovery'
    $mock.failBuild = $false
    Set-Content change.txt corrected
    rejects { & $agent -Release -AmendCommit $before } 'unpublished'
    $mock.failUpload = $true
    rejects { & $agent -Release -AmendCommit $failed } 'Upload interrupted'
    expect ((localGit rev-parse HEAD^) -eq $before -and $mock.item.draft -and
        $mock.item.assets.Count -eq 1 -and $mock.checks -eq 6) 'amend and partial upload'
    expect ($mock.item.body.Contains("/compare/v$oldVersion...v$v") -and
        !$mock.item.body.Contains('Private explanation')) 'independent notes and comparison'
    rejects { & $agent -Release } 'Upload interrupted'
    expect ($mock.builds -eq 2) 'reuse verified artifacts'
    Set-Content publish/ihateborders.exe tampered
    rejects { & $agent -Release } 'Upload interrupted'
    expect ($mock.builds -eq 3) 'rebuild modified artifacts'
    Remove-Item -LiteralPath publish/ihateborders_installer.exe
    $mock.failUpload = $false
    $mock.item.body = 'draft needs repair'
    $mock.disconnect = $true
    rejects { & $agent -Release } 'Disconnected'
    expect ($mock.builds -eq 4 -and $mock.published -and (Test-Path $state)) 'rebuild missing artifacts'
    $writes = $mock.writes
    $mock.item.name = 'changed publicly'
    rejects { & $agent -Release } 'details differ'
    $mock.item.name = "ihateborders v$v ggGg"
    & $agent -Release
    expect ($mock.writes -eq $writes -and !(Test-Path $state) -and !(Test-Path release.md)) 'verify only'
    expect (!(localGit status --porcelain)) 'clean checkout'
    # A normal release builds exactly once and removes both drafts.
    $mock.latest = $mock.item
    $mock.item = $null
    $mock.disconnect = $false
    & ./.scripts/newVersion.ps1 minor
    $v = (Select-String '^version =' Cargo.toml | Select-Object -First 1).Line.Split('"')[1]
    Set-Content commit.md "v$v nextBuild [feat. > show previews]"
    Set-Content release.md '- Added previews.'
    & $agent -Release
    expect ($mock.builds -eq 5 -and !$mock.item.draft -and !(Test-Path commit.md) -and
        !(Test-Path release.md) -and !(Test-Path $state)) 'single build and cleanup'

    # Standalone publishing on a fork with no previous public release.
    $mock.latest = $mock.item = $null
    & ./.scripts/newVersion.ps1 major
    Set-Content commit.md 'manual release'
    & ./.scripts/push.ps1
    rejects { & ./.scripts/pushRelease.ps1 } 'Missing release.md'
    Set-Content release.md '- Initial features.'
    & ./.scripts/pushRelease.ps1
    expect ($mock.item.body -eq '- Initial features.' -and $mock.builds -eq 6) 'first release'
    Write-Host 'All script tests passed.'
} finally {
    Pop-Location
    $env:GIT_ALLOW_PROTOCOL = $protocol
    $env:PATH = $oldPath
    if ((Test-Path $root) -and (Split-Path $root -Leaf) -match '^ihb-[0-9a-f-]{36}$' -and
        (Resolve-Path $root).Path -eq $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
