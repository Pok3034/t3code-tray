# T3CodeTray (Windows)

Windows 下的 **T3 Code 系统托盘伴侣与一键启动工具**（原生 C# / .NET Framework 4.x WinForms，零外部依赖，无黑框闪烁）。

## 模块结构

```text
windows/
├── src/
│   ├── T3Inspector.cs        # 运行状态解析、三态开机自启与快捷方式读写（纯逻辑）
│   ├── WindowController.cs   # Win32 窗口隐显、DPI 感知与关闭按钮拦截（WH_MOUSE_LL）
│   └── TrayApp.cs            # 系统托盘图标绘制、菜单交互与跨实例唤醒
├── scripts/
│   ├── build.ps1             # 零依赖调用系统内置 csc.exe 编译为 windows/dist/T3CodeTray.exe
│   ├── launch-t3code.ps1     # 一键编译并启动托盘与 T3 Code
│   └── bind-shortcut.ps1     # 绑定/还原桌面、开始菜单与任务栏的 T3 Code 快捷方式，支持配置开机自启
└── tests/
    ├── T3InspectorTests.cs   # 单元测试与反例校验
    └── verify.ps1            # 一键编译、单测、单实例冒烟与快捷方式绑定全流程验证
```

## 快速开始

```powershell
# 1. 编译并运行全套验证
powershell -ExecutionPolicy Bypass -File windows\tests\verify.ps1

# 2. 绑定所有 T3 Code 快捷方式，并开启“开机自动启动 T3 Code（含托盘）”
powershell -ExecutionPolicy Bypass -File windows\scripts\bind-shortcut.ps1 -EnableAutoStartT3

# 3. 一键启动托盘并唤起 T3 Code（或直接双击已绑定的 T3 Code 桌面快捷方式）
powershell -ExecutionPolicy Bypass -File windows\scripts\launch-t3code.ps1
```

## 还原与卸载

```powershell
# 还原桌面/开始菜单/任务栏快捷方式为原始 T3 Code
powershell -ExecutionPolicy Bypass -File windows\scripts\bind-shortcut.ps1 -Restore

# 关闭开机自启
powershell -ExecutionPolicy Bypass -File windows\scripts\bind-shortcut.ps1 -DisableAutoStart
```
