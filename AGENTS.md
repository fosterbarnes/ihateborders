# ihateborders

Use PowerShell 7 from the repository root. Scripts live in `.scripts/`.
Use `-Help` for options. The Windows build uses the pinned MSVC Rust
toolchain, Visual Studio C++ Build Tools and Inno Setup 6 for the installer.

## Development

- `.scripts/.run.ps1` runs a debug build. It temporarily replaces a running copy.
- `.scripts/prePush.ps1 -ChecksOnly` runs formatting, Clippy and Rust tests.
  Omit `-ChecksOnly` to also build the app and installer under `publish/`.
- `.scripts/testScripts.ps1` tests the workflow with disposable Git repositories
  and simulated builds and GitHub responses.

## Push workflow

Review the changes and outgoing commits first. These scripts stage everything.
Stop if the checkout contains unrelated work. Use `origin` for this fork.
Add `-DryRun` to preview either agent workflow without building or writing.

- For an ordinary push, put the subject in `commit.md` at the repository root.
  Separate an optional body with a blank line. Run `.scripts/agentPush.ps1`.
- For a release, check for an interrupted release first. Otherwise prepare
  the version once with `.scripts/newVersion.ps1 patch` (or `minor`, `major`).
  Prefix the subject with `vX.Y.Z firstSecond`. Write separate public notes
  in `release.md` covering the changes since the latest published release on
  `fosterbarnes/ihateborders`. The script adds the comparison link.
- Run `.scripts/agentPush.ps1 -Release` to check, commit, build, push, tag and
  publish a verified draft. Do not run the manual push scripts afterward.

## Recovery

Keep the ignored drafts and `.scripts/releaseState.json` for retries.
Repeat the failed command without bumping the version or rolling a new name.
Only for a build correction to the unpublished commit created in this operation,
use `-Release -AmendCommit <full hash>` after reviewing the fix. Supply a new
`commit.md` if the message needs updating. Stop on conflicting state.

For manual use, `.scripts/push.ps1` accepts a message, reads `commit.md` or
prompts. `.scripts/pushRelease.ps1` publishes a clean, pushed commit using
`release.md`. Both release paths require independent notes.
