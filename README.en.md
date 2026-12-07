# T3CodeTray

<p align="center">
  <strong>Lightweight, zero-dependency system tray &amp; menu bar companion for T3 Code (Windows &amp; macOS)</strong>
</p>

<p align="center">
  <strong>English</strong> · <a href="./README.md">简体中文</a> · <a href="./docs/ARCHITECTURE.md">Architecture</a> · <a href="./CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/platform-Windows%20%7C%20macOS-blue">
  <img alt="Zero Dependencies" src="https://img.shields.io/badge/dependencies-zero-brightgreen">
  <img alt="License" src="https://img.shields.io/badge/license-MIT-green">
</p>

---

## Why T3CodeTray?

The T3 Code desktop app currently ships without a native tray or menu bar icon:
- On **Windows**, closing the main window exits the entire app and interrupts running agent sessions, while `t3 service` shares the same `T3CODE_HOME` directory and conflicts with the desktop app.
- On **macOS**, there is no persistent menu bar status indicator, one-click reopen when all windows are closed, or automatic launch alongside T3 Code.

**T3CodeTray** solves both using native platform toolchains (**C# / WinForms** on Windows, **Swift / AppKit** on macOS) with **zero third-party dependencies** and **zero modifications to official T3 Code binaries**.

## Feature Matrix

| Feature | Windows (`windows/`) | macOS (`macos/`) |
| :--- | :--- | :--- |
| **Toolchain** | Native C# (.NET Framework 4.x `csc.exe`, zero deps) | Native Swift + AppKit (`swiftc`, zero deps) |
| **Status Indicator** | Reuses T3 Code icon + green/gray status dot | Reuses T3 Code icon + Retina green/gray status dot |
| **Close-to-Tray** | Non-invasive `HTCLOSE` intercept (`Shift`+click or menu to quit) | Native macOS keeps app alive; left-click icon reopens even 0-window Electron apps |
| **Launch with T3 Code** | Shortcut binding (Desktop / Start Menu / Taskbar) with lossless backup & restore | `launchd` `WatchPaths` on `server-runtime.json` (Dock, Spotlight, Finder) |
| **Start at Login** | 3-state Registry Run key (`Disabled` / `TrayOnly` / `TrayAndT3Code`) | 3-state `LaunchAgents` plist (`disabled` / `trayOnly` / `trayAndT3Code`) |
| **Safety** | Single-instance Mutex, auto-unhide on tray exit, `http/https` URL allowlist | `flock` single-instance lock, auto-unhide on exit, `http/https` URL allowlist |

## Quick Start

### Windows (No external SDK required)

```powershell
# 1. Build and run all unit, counterexample & shortcut-binding checks
powershell -ExecutionPolicy Bypass -File windows\tests\verify.ps1

# 2. Bind T3 Code shortcuts and enable auto-start at login
powershell -ExecutionPolicy Bypass -File windows\scripts\bind-shortcut.ps1 -EnableAutoStartT3

# 3. Launch tray and T3 Code
powershell -ExecutionPolicy Bypass -File windows\scripts\launch-t3code.ps1
```

### macOS (Requires Xcode Command Line Tools)

```bash
# 1. Build and run all Swift unit, counterexample & single-instance checks
bash macos/tests/verify.sh

# 2. Install to /Applications/T3CodeTray.app with login auto-start & WatchPaths binding
bash macos/scripts/install-macos.sh --autostart-t3 --bind-t3
```

- **Left-click** menu bar icon: open or reopen T3 Code immediately.
- **Right-click** (or `Control + Click`): open the management menu.

## Uninstall / Restore

- **Windows**:
  ```powershell
  powershell -ExecutionPolicy Bypass -File windows\scripts\bind-shortcut.ps1 -Restore
  powershell -ExecutionPolicy Bypass -File windows\scripts\bind-shortcut.ps1 -DisableAutoStart
  ```
- **macOS**:
  ```bash
  bash macos/scripts/install-macos.sh --uninstall
  ```

## License

Released under the [MIT License](./LICENSE).
