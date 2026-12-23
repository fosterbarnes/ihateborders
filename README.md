# ihateborders <img src="assets/icon.ico" alt="ihateborders icon" width="48" height="48" align="left">
<img src="https://github.com/Z1xus/ihateborders/blob/assets/screenshot.png?raw=true" alt="ihateborders" width="380" align="right">

A lightweight Windows utility for toggling borderless mode on application windows.

### Why does this exist?

ihateborders was originally created as a free and open-source alternative to [Borderless Gaming](https://github.com/Codeusa/Borderless-Gaming). This fork  was created to make some improvements and extend CLI utility.

### Requirements

- Windows 10 or 11
- [Microsoft Visual C++](https://aka.ms/vc14/vc_redist.x64.exe). Most PCs already have it, and the installer adds it if yours doesn't
- Administrator privileges may be required for some applications

### Installation

<table border="0">
<tbody>
<tr>
<td valign="top"><a href="https://github.com/fosterbarnes/ihateborders/releases/latest/download/ihateborders_installer.exe"><img src="https://raw.githubusercontent.com/fosterbarnes/res/main/btn/x64Installer.svg" width="180" height="auto" alt="Windows x64 installer"/></a></td>
<td valign="top"><a href="https://github.com/fosterbarnes/ihateborders/releases/latest/download/ihateborders.exe"><img src="https://raw.githubusercontent.com/fosterbarnes/res/main/btn/x64Portable.svg" width="180" height="auto" alt="Windows x64 portable"/></a></td>
</tr>
</tbody>
</table>

Use the installer, or save the portable version wherever you'd like and run it.

## Usage

Open ihateborders, select a window and click **Make Borderless**.

By default, the window is resized to fill the display.

Enable **Always borderless** to automatically make an application borderless whenever it opens.

Applications are matched by executable name by default. You can switch to matching by full executable path or window title in Settings, which is useful when multiple applications share the same executable (e.g. `javaw.exe`).

## Settings

- **Start with Windows:** Launch ihateborders in the system tray when you sign in.
- **Keep running in the tray:** Closing the main window hides it in the tray instead of exiting. Enabled by default.
- **Start to tray:** Launch directly into the system tray without opening the main window.
- **Shortcut:** Set a global hotkey to toggle borderless mode for the active window. Unassigned by default.
- **Always borderless:** Manage saved applications, change how they're matched or remove them from the list.

Click the tray icon or run ihateborders again to reopen the main window.

Settings are saved in `%APPDATA%\ihateborders\config.toml`.

## Command-line usage

Supports CLI control through AutoHotkey, scripts or directly from a terminal.

```powershell
# Launch
ihateborders                     # Open the main window
ihateborders --hidden            # Start in the tray

# Active window
ihateborders toggle              # Toggle borderless mode
ihateborders borderless          # Enable borderless mode
ihateborders restore             # Restore window borders

# All windows of a specific application, or with a text in the title
ihateborders toggle hl2.exe
ihateborders borderless javaw.exe --title "Minecraft"
ihateborders restore --title "Minecraft"

# For toggle and borderless, only this time
ihateborders borderless hl2.exe --display 2    # Fill this display
ihateborders borderless hl2.exe --no-resize    # Keep the size of the window

# Information
ihateborders list                # Open windows and their state (--json for scripts)
ihateborders status              # Settings, and whether ihateborders is running
ihateborders --help
```

Use the exact executable name, including the `.exe` extension. Applications and titles are case-insensitive.

The `toggle` and `restore` commands won't restore borders on applications set to **Always borderless**.

| Exit code | Meaning |
|---|---|
| 0 | Done |
| 1 | Failed. The error says why |
| 2 | Unknown command or option |
| 3 | No matching window |

The installer can add ihateborders to your `PATH`. It also adds `ihateborders.com`, a small helper that makes a terminal wait for the output and exit code. In a script or AutoHotkey, run `ihateborders.exe` instead, so no console window flashes.

Keep ihateborders running (the tray is fine) if you want `restore` to also restore the original window size. Otherwise, only the borders will be restored.

## Building from source

Requires [Rust](https://rustup.rs), the [Visual Studio Build Tools](https://visualstudio.microsoft.com/visual-cpp-build-tools/) with **Desktop development with C++**, and PowerShell 7. The first build downloads Skia, so it needs an internet connection.

1. Clone the repository:

   ```powershell
   git clone https://github.com/fosterbarnes/ihateborders
   cd ihateborders
   ```

2. Run the build script:

   ```powershell
   .\.scripts\build.ps1
   ```

3. The executable and its terminal helper will be in the `publish` directory.

To build the installer too, get [Inno Setup 6](https://jrsoftware.org/isdl.php) and run `.\.scripts\buildInstaller.ps1`.

The interface is made with [Slint](https://slint.dev), in the `ui` directory.

## License

Licensed under GPL-3.0. See [LICENSE](LICENSE) for details.

Icons are from [Lucide](https://lucide.dev) (ISC License).