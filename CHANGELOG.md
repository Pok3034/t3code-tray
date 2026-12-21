# Changelog

All notable changes to **T3CodeTray** are documented in this file.

## [0.5.0] - 2026-12-21

### Added
- **T3 Code 0.1.17 adaptation (Windows & macOS)**:
  - **Automatic shortcut self-healing (Windows)**: Tracks explicit user binding intent in `shortcut-state.json` (separate from `shortcut-backup.json`) and automatically repairs managed shortcuts reset back to official `T3 Code*.exe` by T3 Code auto-updates, while strictly respecting explicit unbind/restore and custom user targets.
  - **Tighter Windows main-window filtering**: Filters out T3 Code 0.1.17 auxiliary windows (Picture-in-Picture preview, Splash, Snapshot Animation, non-minimizable error dialogs) using unified Win32 style checks (`WS_MINIMIZEBOX` + `WS_MAXIMIZEBOX`, excluding `WS_EX_TOPMOST` / `WS_EX_TOOLWINDOW` / `WS_EX_NOACTIVATE`).
  - **Independent desktop vs. local server status (WSL-only / remote mode)**: Accurately distinguishes 4 runtime states (desktop+server, desktop-only without local server, local server-only, and stopped) on both Windows and macOS, including macOS `--if-t3-running`.
  - **Multi-channel & dynamic icon refresh**: Supports Stable (`T3 Code`), Beta, Nightly, and Alpha channels (preferring the currently running desktop process path) and dynamically refreshes tray/menu bar icons on updates without GDI handle leaks.
  - **Server version & T3 Connect status**: Displays sanitized `serverVersion` (e.g. `v0.1.17`) and `connectTunnel` status (`Connect 已启用` / `Connect 不可达`) in the tray status line when the local server is running.

### Fixed
- **Backup-before-mutate & corruption protection (Windows)**: `T3Inspector.BindShortcuts` and `bind-shortcut.ps1` now validate all shortcuts and atomically persist `shortcut-backup.json` + `shortcut-state.json` under a cross-process mutex *before* modifying any `.lnk` file, and refuse to overwrite corrupted/unreadable backups.
- **Installer & uninstaller isolation (Windows & macOS)**:
  - `install.ps1` compiles to a staged temporary executable before stopping the matching `T3CodeTray.exe`, invokes `bind-shortcut.ps1` in-process (fixing Windows PowerShell 5.1 `-File` array parameter truncation), and generates a path-isolated `uninstall.ps1`.
  - `bind-shortcut.ps1 -DisableAutoStart` now removes auto-start without accidentally re-binding shortcuts.
  - `build.ps1 -StopRunning` only stops processes matching the build target path.
  - `install.sh` / `install-macos.sh` scope `--user --uninstall` strictly to the target install bundle (using exact current-user process path matching), escape XML characters safely across Bash 3.2–5.2 with `plutil -lint` validation, propagate custom `T3CODE_HOME`, and stage upgrades with rollback backup before cleanup.
- **Window handle identity & close safety (Windows)**: Tracks `(HWND, PID, StartTime)` to defend against Win32 HWND reuse, prunes externally shown windows from hidden state, preserves hidden tracking if `WM_CLOSE` is declined, and reflects `WH_MOUSE_LL` hook installation status accurately.
- **macOS menu & Helper safety**: Sets `menu.autoenablesItems = false`, validates `isRunning` in browser-open action, excludes Electron Helper processes from main-app detection/termination, checks `launchctl bootstrap` exit codes on background queue, fixes `launch-t3code.sh` secondary activation, and adds timeout/cleanup guards to `macos/tests/verify.sh`.

## [0.4.1] - 2026-12-07

### Added
- **Cross-platform one-line deployment scripts**:
  - `install.ps1` for Windows (`irm .../install.ps1 | iex`): compiles locally with zero dependencies, installs to `%LOCALAPPDATA%\T3CodeTray`, generates `uninstall.ps1`, binds shortcuts, configures login auto-start, and launches immediately.
  - `install.sh` for macOS (`curl -fsSL .../install.sh | bash`): downloads, compiles via `swiftc`, installs to `/Applications/T3CodeTray.app`, enables login auto-start and `WatchPaths` binding, and supports `--uninstall`.

## [0.4.0] - 2026-12-07

### Added
- **macOS native menu bar companion (`macos/`)**: Built with Swift + AppKit (`NSStatusBar`, `LSUIElement=true`) with zero external dependencies.
  - Left-click menu bar icon to open or reopen T3 Code (supports Electron 0-window Reopen via `NSWorkspace.openApplication`); right-click for menu.
  - Three-state `LaunchAgents` startup (`com.t3codetray.agent.plist`): disabled, menu bar only, or T3 Code + menu bar.
  - Automatic launch whenever T3 Code starts via native `launchd` `WatchPaths` (`com.t3codetray.watch.plist` + `--if-t3-running` guard).
- **Windows enhancements**:
  - Three-state startup management (`Disabled`, `TrayOnly`, `TrayAndT3Code`) via tray menu and `bind-shortcut.ps1 -EnableAutoStartT3`.
  - Built-in tray menu toggle to bind/restore Desktop, Start Menu, and Taskbar pinned shortcuts (`T3 Code*.lnk`).
- **Open-source release structure**:
  - Split Windows code into modular `T3Inspector.cs`, `WindowController.cs`, and `TrayApp.cs` under `windows/`.
  - Standardized `windows/` and `macos/` layouts (`src/`, `scripts/`, `tests/`), added GitHub Actions CI, MIT `LICENSE`, architecture doc, and bilingual READMEs.

## [0.3.0] - 2026-12-07

### Added
- Windows non-invasive close-to-tray interception (`WH_MOUSE_LL` + `WM_NCHITTEST` `HTCLOSE`) with Per-Monitor DPI Aware V2 support.
- `Shift` + close button bypass and explicit **Quit T3 Code** tray action.

## [0.2.0] - 2026-12-07

### Changed
- Replaced conflicting `t3 service install` controls with native Win32 window hide/restore (`SW_HIDE` / `SW_SHOW`).
- Added `--launch` cross-instance activation event (`Local\T3CodeTray_ActivateEvent`), one-click launch script, and lossless shortcut binding/restore script.

## [0.1.0] - 2026-12-06

### Added
- Initial Windows tray prototype with T3 Code icon extraction, status dot rendering, runtime JSON monitoring, and single-instance mutex.
