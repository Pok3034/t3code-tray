# T3CodeTray (macOS)

macOS 下的 **T3 Code 菜单栏伴侣**（原生 Swift + AppKit，零外部依赖，不在 Dock 占图标）。

> 在 macOS 上，T3 Code 桌面端本身在点击左上角红点关闭窗口时就不会退出进程，因此菜单栏伴侣专注于状态展示、左键直开/红点关窗 Reopen 唤起、右键管理菜单、`LaunchAgents` 开机自启，以及通过 `launchd` `WatchPaths` 实现打开 T3 Code 自动启动菜单栏。

## 模块结构

```text
macos/
├── src/
│   ├── T3Inspector.swift        # 状态探测、LaunchAgents 读写与 WatchPaths 配置（纯逻辑）
│   └── main.swift               # 原生 AppKit NSStatusBar 菜单栏交互与单实例锁
├── scripts/
│   ├── build.sh                 # 调用系统自带 swiftc 编译打包为 macos/dist/T3CodeTray.app
│   ├── launch-t3code.sh         # 一键编译并启动菜单栏与 T3 Code
│   └── install-macos.sh         # 安装到 /Applications、配置开机自启与打开 T3 联动启动
└── tests/
    ├── T3InspectorTests.swift   # Swift 单元测试与反例校验
    └── verify.sh                # 一键编译、Info.plist 校验、单测与单实例冒烟测试
```

## 快速开始

```bash
# 1. 编译并运行全套自动化验证
bash macos/tests/verify.sh

# 2. 安装到 /Applications/T3CodeTray.app，开启开机自启与“打开 T3 Code 自动启动菜单栏”
bash macos/scripts/install-macos.sh --autostart-t3 --bind-t3

# 仅安装到当前用户目录 ~/Applications，或关闭联动启动：
bash macos/scripts/install-macos.sh --user --autostart-t3
bash macos/scripts/install-macos.sh --no-bind-t3

# 一键启动（不安装，直接运行本地构建版）
bash macos/scripts/launch-t3code.sh

# 一键卸载（清理 .app、开机自启与 WatchPaths 配置）
bash macos/scripts/install-macos.sh --uninstall
```

> 若提示缺少 `swiftc`，运行 `xcode-select --install` 安装 Apple Command Line Tools 后重试。
