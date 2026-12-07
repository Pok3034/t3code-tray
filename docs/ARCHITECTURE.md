# 架构设计（Architecture）

## 设计目标

1. **零依赖、低占用**：不引入 Electron/Node/Python 运行时，单程序体积极小、常驻内存仅几 MB。
2. **非侵入式集成**：不修改 T3 Code 安装包内的任何文件（如 `app.asar`），避免官方自动更新或代码签名校验失败。
3. **核心逻辑与 UI 解耦**：状态解析、URL 安全检查、自启配置读写、坐标区域判定全部下沉到纯逻辑模块，可在无 GUI 的 CI 环境中独立完成单元测试与反例验证。

## 跨平台总体架构

```mermaid
flowchart LR
    Runtime["~/.t3/userdata/server-runtime.json"] --> WinCore["windows/src/T3Inspector.cs"]
    Runtime --> MacCore["macos/src/T3Inspector.swift"]

    subgraph Windows["Windows (C# / WinForms / Win32)"]
        WinCore --> WinCtrl["WindowController.cs<br/>DPI 感知 / 隐显 / HTCLOSE 拦截"]
        WinCtrl --> WinUI["TrayApp.cs<br/>NotifyIcon + 跨实例唤醒"]
        WinScripts["bind-shortcut.ps1<br/>快捷方式绑定 + HKCU Run"] --> WinUI
    end

    subgraph macOS["macOS (Swift / AppKit / launchd)"]
        MacCore --> MacUI["main.swift<br/>NSStatusBar + NSWorkspace Reopen"]
        MacWatch["LaunchAgents WatchPaths<br/>com.t3codetray.watch.plist"] --> MacUI
        MacBoot["LaunchAgents RunAtLoad<br/>com.t3codetray.agent.plist"] --> MacUI
    end
```

## 关键实现决策

### 1. 为什么 Windows 不采用 `t3 service install`？
T3 Code 桌面端（`T3 Code (Beta).exe`）与 `t3 service` 后台服务默认共用 `~/.t3/userdata` 且互相独占；当后台服务占住目录时，桌面端打开会报错退出。因此 Windows 端直接通过 Win32 `ShowWindow(SW_HIDE / SW_SHOW)` 隐藏与恢复桌面窗口，既保持后台对话不断开，又完全不与桌面端冲突。

### 2. Windows 关闭按钮收起到托盘
- `Program.Main` 启用 Per-Monitor DPI Aware V2，确保高分屏（125%/150%/多屏）下物理坐标与 `GetWindowRect` 精确对齐。
- `CloseButtonInterceptor` 安装轻量 `WH_MOUSE_LL` 低级鼠标钩子：鼠标移动和点击其他应用直接放行；仅在左键命中 T3 Code 主窗口右上角区域且 `SendMessageTimeout(WM_NCHITTEST, 50ms)` 返回 `HTCLOSE (20)` 时拦截点击并隐藏窗口。
- 保留三种退出通道：托盘右键「彻底退出 T3 Code」、按住 `Shift` 点击 `×`、或取消勾选「关闭窗口时收起到托盘」。

### 3. macOS 左键 Reopen 与打开 T3 自动联动
- **无窗口 Reopen**：macOS 上点红点关闭 Electron 窗口后进程仍存活（0 窗口），仅调 `NSRunningApplication.activate()` 不会重建窗口；改为通过 `NSWorkspace.shared.openApplication` 发送 Reopen 事件触发 Electron `activate` 重建并置顶窗口。
- **零看门狗自动联动**：通过 `~/Library/LaunchAgents/com.t3codetray.watch.plist` 的 `WatchPaths` 监听 `~/.t3/userdata/server-runtime.json`，触发 `T3CodeTray --if-t3-running`；仅在检测到 T3 服务端 PID 存活时常驻启动，退出 T3 Code 时自动静默退出不误拉起。
