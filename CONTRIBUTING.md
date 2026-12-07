# Contributing to T3CodeTray

感谢你对 **T3CodeTray** 的关注与贡献！为了保持项目轻量、零依赖、易维护，提交改动前请遵循以下约定。

## 工程原则

1. **零外部依赖**：Windows 端只使用系统内置 `.NET Framework 4.x` 与 Win32 API；macOS 端只使用系统自带 `Swift`、`Foundation` 与 `AppKit`。
2. **零侵入官方程序**：不修改 T3 Code 安装目录下的二进制或 `app.asar`，避免破坏代码签名或被官方更新覆盖。
3. **逻辑与界面分离**：新增可测逻辑优先放入 `windows/src/T3Inspector.cs` 或 `macos/src/T3Inspector.swift`，并配套编写单元测试与反例校验。
4. **编码与换行符规范**：
   - `macos/` 下的 `.sh` 与 `.swift` 必须为 **无 BOM UTF-8 + LF（`\n`）**；
   - `windows/` 下含中文的 `.ps1` 脚本须保存为 **UTF-8 with BOM** 以兼容 Windows PowerShell 5.1。
5. **不提交构建产物与个人环境信息**：禁止提交 `dist/`、`*.exe`、`*.app` 及包含本机绝对路径/用户名的测试数据。

## 本地验证

- **Windows**：
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File windows\tests\verify.ps1
  ```
- **macOS**：
  ```bash
  bash macos/tests/verify.sh
  ```

## 提交 Pull Request

1. Fork 仓库并从 `main` 创建特性分支（如 `feat/your-feature` 或 `fix/your-bug`）。
2. 确保对应平台的验证脚本全部通过，GitHub Actions CI 变绿。
3. 在 PR 描述中简明说明修改原因、改动范围及实际验证方式。
