#requires -Version 7.0
param([Alias('h')][switch]$Help)
if ($Help) { Write-Host '.run.ps1: debug build, then runs it. Replaces the copy that is running and starts that one again when you quit.'; return }
. "$PSScriptRoot\scriptHelper.ps1"
trap { closeOut $_; break }

$app = "$repoRoot\target\debug\$projectName.exe"
# A running debug build locks the file that cargo has to replace.
stopApp $app | Out-Null
runNativeCommand cargo @('build', '--locked', '--target-dir', 'target')

$previous = stopApp
try {
    do {
        $action = $null
        $process = Start-Process -FilePath $app -PassThru
        Write-Host "=== running $projectName $(getVersion) debug ===`nq = quit`nr, up arrow = restart"
        while (-not $action -and -not $process.HasExited) {
            Start-Sleep -Milliseconds 50
            # There are no keys to read without a console.
            try { if (-not [Console]::KeyAvailable) { continue } } catch { continue }
            switch ([Console]::ReadKey($true).Key) {
                { $_ -in 'R', 'UpArrow' } { $action = 'restart' }
                'Q' { $action = 'quit' }
            }
        }
        if (-not $action -and $process.ExitCode) { throw "$projectName stopped with code $($process.ExitCode)." }
        stopApp $app | Out-Null
    } while ($action -eq 'restart')
} finally {
    stopApp $app | Out-Null
    if ($previous) { Start-Process -FilePath $previous -ArgumentList '--hidden' }
}
