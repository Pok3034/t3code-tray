# T3CodeTray

<p align="center">
  <strong>轻量、零依赖的 T3 Code 跨平台系统托盘 / 菜单栏伴侣（Windows &amp; macOS）</strong>
</p>

<p align="center">
  <a href="./README.en.md">English</a> · <strong>简体中文</strong> · <a href="./docs/ARCHITECTURE.md">架构设计</a> · <a href="./CHANGELOG.md">更新日志</a>
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/platform-Windows%20%7C%20macOS-blue">
  <img alt="Zero Dependencies" src="https://img.shields.io/badge/dependencies-zero-brightgreen">
  <img alt="License" src="https://img.shields.io/badge/license-MIT-green">
</p>

---

## 为什么做 T3CodeTray？

T3 Code 桌面端目前没有原生系统托盘 / 菜单栏图标：
- 在 **Windows** 上，点击窗口右上角 `×` 会直接退出整个应用并中断后台对话，而官方后台服务 `t3 service` 又与桌面端共用数据目录且互斥；
- 在 **macOS** 上，缺少常驻右上角菜单栏的运行状态指示、一键唤起（含红点关窗后重建窗口）以及随 T3 Code 启动自动联动的能力。

**T3CodeTray** 用各自平台的原生语言（Windows 为 C# WinForms，macOS 为 Swift AppKit）实现了**零第三方依赖、体积极小、不修改 T3 Code 官方安装包**的托盘伴侣。

## 核心特性对比

| 特性 | Windows (`windows/`) | macOS (`macos/`) |
| :--- | :--- | :--- |
| **技术栈与编译** | 原生 C#（.NET Framework 4.x `csc.exe`，零依赖） | 原生 Swift + AppKit（`swiftc`，零依赖） |
| **托盘 / 菜单栏图标** | 自动复用 T3 Code 图标 + 绿/灰运行状态圆点 | 自动复用 T3 Code 图标 + 绿/灰运行状态圆点（Retina 高清） |
| **关闭窗口收起到托盘** | 非侵入拦截点击 `×` 自动收起（按 `Shift`+`×` 或右键彻底退出） | 原生点红点本身不退出，左键点击菜单栏图标可直接 Reopen 唤起窗口 |
| **打开 T3 Code 自动启动本工具** | 一键绑定桌面/开始菜单/任务栏快捷方式（自动备份、可无损还原） | `launchd` `WatchPaths` 监听运行状态文件（覆盖 Dock/Spotlight/访达全入口） |
| **开机自动启动** | 注册表三态切换：仅托盘 / T3 Code 含托盘 / 关闭 | `LaunchAgents` 三态切换：仅菜单栏 / T3 Code 含菜单栏 / 关闭 |
| **单实例与安全防线** | 命名 Mutex + 跨实例唤醒、退出自动恢复隐藏窗口、URL 白名单 | `flock` 单实例锁 + 分布式通知、退出自动取消隐藏、URL 白名单 |

## 项目目录结构

```text
t3code-tray/
├── windows/                 # Windows 原生 C# 实现
│   ├── src/                 # T3Inspector.cs（纯逻辑）、WindowController.cs（Win32）、TrayApp.cs（界面）
│   ├── scripts/             # build.ps1 / launch-t3code.ps1 / bind-shortcut.ps1
│   ├── tests/               # T3InspectorTests.cs / verify.ps1
│   └── README.md
├── macos/                   # macOS 原生 Swift + AppKit 实现
│   ├── src/                 # T3Inspector.swift（纯逻辑）、main.swift（菜单栏应用）
│   ├── scripts/             # build.sh / launch-t3code.sh / install-macos.sh
│   ├── tests/               # T3InspectorTests.swift / verify.sh
│   └── README.md
├── docs/
│   └── ARCHITECTURE.md      # 架构图与跨平台实现原理
├── .github/workflows/ci.yml # Windows & macOS 双平台自动化 CI
├── CHANGELOG.md
├── CONTRIBUTING.md
└── LICENSE
```

## 一键部署（推荐，无需下载仓库或安装 Git）

### Windows（PowerShell）

```powershell
irm https://raw.githubusercontent.com/Pok3034/t3code-tray/main/install.ps1 | iex
```

自动完成：零依赖本地编译 → 安装至 `%LOCALAPPDATA%\T3CodeTray` → 绑定桌面/开始菜单/任务栏 T3 Code 快捷方式 → 开启开机自启 T3 Code（含托盘）→ 立即启动。

### macOS（终端 Terminal）

```bash
curl -fsSL https://raw.githubusercontent.com/Pok3034/t3code-tray/main/install.sh | bash
```

自动完成：原生 `swiftc` 编译 → 安装至 `/Applications/T3CodeTray.app` → 开启开机自启 T3 Code（含菜单栏）→ 启用 `launchd` `WatchPaths`（打开 T3 Code 自动启动菜单栏）→ 立即启动。

> 若 macOS 未安装编译工具提示缺少 `swiftc`，先运行一次 `xcode-select --install` 再执行上述命令即可。

---

## 本地源码运行（开发者）

### Windows（无需安装任何 SDK）

使用 Windows 系统自带的 `.NET Framework 4.x` 编译器即可直接构建：

```powershell
# 1. 编译并运行全套单元测试、反例校验与快捷方式绑定演练
powershell -ExecutionPolicy Bypass -File windows\tests\verify.ps1

# 2. 一键本地部署（不联网）
powershell -ExecutionPolicy Bypass -File install.ps1
```

更多说明见 [windows/README.md](./windows/README.md)。

### macOS（需 Xcode Command Line Tools）

```bash
# 1. 编译并运行全套单元测试、反例校验与单实例冒烟测试
bash macos/tests/verify.sh

# 2. 一键本地部署（不联网）
bash install.sh
```

- **左键单击**菜单栏 T3 图标：直接打开或唤起 T3 Code（含红点关窗后重新拉出窗口）。
- **右键单击**（或 `Control + 左键` / 双指轻点）：打开完整管理菜单。

更多说明见 [macos/README.md](./macos/README.md)。

## 一键卸载与还原

- **Windows**：
  ```powershell
  powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\T3CodeTray\uninstall.ps1"
  ```
- **macOS**：
  ```bash
  curl -fsSL https://raw.githubusercontent.com/Pok3034/t3code-tray/main/install.sh | bash -s -- --uninstall
  ```

## 常见问题

- **会修改 T3 Code 的官方安装程序或 `app.asar` 吗？**
  不会。本工具全程零侵入，不修改任何官方程序文件，T3 Code 自动更新后不会损坏签名或崩溃。
- **Windows 上关闭按钮收起到托盘后，怎么真正退出 T3 Code？**
  右键托盘点击 **彻底退出 T3 Code**，或按住 `Shift` 点击窗口右上角 `×`，也可在右键取消勾选 **关闭窗口时收起到托盘**。
- **Windows 上退出托盘时，如果 T3 窗口正隐藏着会找不到吗？**
  不会。退出托盘前会自动恢复所有已隐藏的 T3 Code 窗口。

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。
