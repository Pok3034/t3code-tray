param(
    [switch]$StopRunning
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$windowsDir = Split-Path -Parent $scriptDir
$distDir = Join-Path $windowsDir "dist"
$outExe = Join-Path $distDir "T3CodeTray.exe"
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"

if (-not (Test-Path $csc)) {
    throw "未找到 Windows 内置 C# 编译器: $csc"
}

$running = Get-Process -Name "T3CodeTray" -ErrorAction SilentlyContinue
if ($running) {
    if ($StopRunning) {
        $running | Stop-Process -Force
        Start-Sleep -Milliseconds 400
    }
    else {
        throw "T3CodeTray.exe 正在运行中（PID: $(($running | ForEach-Object { $_.Id }) -join ', ')），请先退出托盘或加上 -StopRunning 参数重新编译。"
    }
}

New-Item -ItemType Directory -Force -Path $distDir | Out-Null

$sources = @(
    (Join-Path $windowsDir "src\T3Inspector.cs"),
    (Join-Path $windowsDir "src\WindowController.cs"),
    (Join-Path $windowsDir "src\TrayApp.cs")
)

& $csc `
    /nologo `
    /target:winexe `
    /optimize+ `
    /utf8output `
    /codepage:65001 `
    /out:$outExe `
    /reference:System.Windows.Forms.dll `
    /reference:System.Drawing.dll `
    /reference:System.Web.Extensions.dll `
    $sources

if ($LASTEXITCODE -ne 0) {
    throw "编译失败，退出码: $LASTEXITCODE"
}

Write-Host "Build succeeded: $outExe"
