#requires -Version 7.0
# $args instead of param(), because PowerShell doesn't pass flags like ++ through.
if ("$args" -in '-h', '-Help', '--help') {
    Write-Host @'
newVersion.ps1 [flag]: changes the version in Cargo.toml and Cargo.lock.
  (none), patch, +++   patch up     ---   patch down
  minor, ++            minor up     --    minor down
  major, +             major up     -     major down
'@
    return
}
. "$PSScriptRoot\scriptHelper.ps1"
trap { closeOut $_; break }

$flag = "$args".Trim()
$aliases = @{ patch = '+++'; minor = '++'; major = '+' }
if ($aliases.ContainsKey($flag)) { $flag = $aliases[$flag] }
if (Test-Path $stateFile) { throw 'Finish the current release before changing versions.' }
# PowerShell drops a lone --, which would turn a minor down into a patch up.
if (-not $flag -and $MyInvocation.Statement -match '\s--\s*$') { $flag = '--' }
if ($flag -notmatch '^(-?\+{1,3}|-{1,3})?$') { throw "Unknown flag: $flag" }

$old = getVersion
$parts = [int[]]($old -split '\.')
$index = ($flag ? $flag.Length - [int]$flag.StartsWith('-+') : 3) - 1
$parts[$index] += $flag -match '^-+$' ? -1 : 1
if ($parts[$index] -lt 0) { throw "$old can't go down there." }
for ($i = $index + 1; $i -lt 3; $i++) { $parts[$i] = 0 }
$new = $parts -join '.'

foreach ($file in "$repoRoot\Cargo.toml", "$repoRoot\Cargo.lock") {
    [IO.File]::WriteAllText($file, [regex]::Replace([IO.File]::ReadAllText($file), $versionPattern, $new))
}
Write-Host "Version $old -> $new"
closeOut
