# Changelog

All notable changes to **T3CodeTray** are documented in this file.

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
