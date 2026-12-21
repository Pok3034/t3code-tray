param(
    [switch]$StopRunning
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$windowsDir = Split-Path -Parent $scriptDir
$distDir = Join-Path $windowsDir "dist"
$outExe = Join-Path $distDir "T3CodeTray.exe"
$outFull = [System.IO.Path]::GetFullPath($outExe)
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"

if (-not (Test-Path $csc)) {
    throw "未找到 Windows 内置 C# 编译器: $csc"
}

$matchingRunning = New-Object System.Collections.Generic.List[object]
Get-Process -Name "T3CodeTray" -ErrorAction SilentlyContinue | ForEach-Object {
    $procPath = $null
    try { $procPath = $_.Path } catch {}
    if (-not [string]::IsNullOrWhiteSpace($procPath)) {
        try {
            if ([string]::Equals([System.IO.Path]::GetFullPath($procPath), $outFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                $matchingRunning.Add($_)
            }
        }
        catch {}
    }
}

if ($matchingRunning.Count -gt 0) {
    if ($StopRunning) {
        foreach ($proc in $matchingRunning) {
            Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        }
        Start-Sleep -Milliseconds 400
    }
    else {
        $pids = ($matchingRunning | ForEach-Object { $_.Id }) -join ', '
        throw "目标路径的 T3CodeTray.exe 正在运行中（PID: $pids），请先退出托盘或加上 -StopRunning 参数重新编译。"
    }
}

New-Item -ItemType Directory -Force -Path $distDir | Out-Null

$sources = @(
    (Join-Path $windowsDir "src\T3Inspector.cs"),
    (Join-Path $windowsDir "src\WindowController.cs"),
    (Join-Path $windowsDir "src\TrayApp.cs")
)

$tempExe = Join-Path $distDir ("T3CodeTray.build." + [Guid]::NewGuid().ToString("N") + ".exe")
try {
    & $csc `
        /nologo `
        /target:winexe `
        /optimize+ `
        /utf8output `
        /codepage:65001 `
        /out:$tempExe `
        /reference:System.Windows.Forms.dll `
        /reference:System.Drawing.dll `
        /reference:System.Web.Extensions.dll `
        $sources

    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $tempExe)) {
        throw "编译失败，退出码: $LASTEXITCODE"
    }

    Move-Item -Path $tempExe -Destination $outExe -Force
}
finally {
    if (Test-Path $tempExe) {
        Remove-Item -Path $tempExe -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "Build succeeded: $outExe"
