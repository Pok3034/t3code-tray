param(
    [switch]$TrayOnly
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$windowsDir = Split-Path -Parent $scriptDir
$trayExe = Join-Path $windowsDir "dist\T3CodeTray.exe"
$buildScript = Join-Path $scriptDir "build.ps1"

if (-not (Test-Path $trayExe)) {
    Write-Host "[T3CodeTray] 未找到已编译程序，正在自动编译..."
    & powershell -NoProfile -ExecutionPolicy Bypass -File $buildScript
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $trayExe)) {
        throw "自动编译失败，无法启动 T3CodeTray。"
    }
}

$startParams = @{
    FilePath         = $trayExe
    WorkingDirectory = (Split-Path -Parent $trayExe)
}

if (-not $TrayOnly) {
    $startParams.ArgumentList = @("--launch")
}

Start-Process @startParams

if ($TrayOnly) {
    Write-Host "[T3CodeTray] 已启动系统托盘图标：$trayExe"
}
else {
    Write-Host "[T3CodeTray] 已一键启动托盘图标并唤起 T3 Code：$trayExe --launch"
}
