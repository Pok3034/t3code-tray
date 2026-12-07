param(
    [switch]$Restore,
    [switch]$EnableAutoStartT3,
    [switch]$DisableAutoStart,
    [string]$TrayExePath,
    [string[]]$ShortcutPaths,
    [string]$BackupPath
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$windowsDir = Split-Path -Parent $scriptDir
$trayExe = if (-not [string]::IsNullOrWhiteSpace($TrayExePath)) { $TrayExePath } else { Join-Path $windowsDir "dist\T3CodeTray.exe" }
$buildScript = Join-Path $scriptDir "build.ps1"
$startupRegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$startupValueName = "T3CodeTray"

if ([string]::IsNullOrWhiteSpace($BackupPath)) {
    $BackupPath = Join-Path $env:LOCALAPPDATA "T3CodeTray\shortcut-backup.json"
}

function Get-DefaultT3ShortcutPaths {
    $searchDirs = @(
        [Environment]::GetFolderPath("Desktop"),
        (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"),
        (Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar")
    )

    $found = New-Object System.Collections.Generic.List[string]
    foreach ($dir in $searchDirs) {
        if (-not [string]::IsNullOrWhiteSpace($dir) -and (Test-Path $dir)) {
            $items = Get-ChildItem -Path $dir -Recurse -Filter "T3 Code*.lnk" -ErrorAction SilentlyContinue
            foreach ($item in $items) {
                if (-not $found.Contains($item.FullName)) {
                    $found.Add($item.FullName)
                }
            }
        }
    }
    return $found.ToArray()
}

function Read-BackupMap([string]$path) {
    $map = @{}
    if (-not (Test-Path $path)) {
        return $map
    }

    $raw = Get-Content -Path $path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return $map
    }

    $parsed = $raw | ConvertFrom-Json
    if ($null -eq $parsed) {
        return $map
    }

    foreach ($prop in $parsed.PSObject.Properties) {
        $map[$prop.Name] = $prop.Value
    }
    return $map
}

function Save-BackupMap([string]$path, [hashtable]$map) {
    $parent = Split-Path -Parent $path
    if (-not [string]::IsNullOrWhiteSpace($parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    $json = $map | ConvertTo-Json -Depth 5
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($path, $json, $utf8NoBom)
}

$ws = New-Object -ComObject WScript.Shell

if ($Restore) {
    $backupMap = Read-BackupMap $BackupPath
    if ($backupMap.Count -eq 0) {
        throw "未找到可还原的快捷方式备份：$BackupPath"
    }

    $targets = if ($ShortcutPaths -and $ShortcutPaths.Count -gt 0) { $ShortcutPaths } else { @($backupMap.Keys) }
    $restoredCount = 0

    foreach ($lnkPath in $targets) {
        if (-not $backupMap.ContainsKey($lnkPath)) {
            Write-Warning "备份中不包含该快捷方式，已跳过：$lnkPath"
            continue
        }
        if (-not (Test-Path $lnkPath)) {
            Write-Warning "快捷方式文件不存在，已跳过：$lnkPath"
            continue
        }

        $orig = $backupMap[$lnkPath]
        $sc = $ws.CreateShortcut($lnkPath)
        $sc.TargetPath = [string]$orig.TargetPath
        $sc.Arguments = [string]$orig.Arguments
        $sc.WorkingDirectory = [string]$orig.WorkingDirectory
        $sc.IconLocation = [string]$orig.IconLocation
        $sc.Description = [string]$orig.Description
        $sc.Save()

        $restoredCount++
        Write-Host "[已还原] $lnkPath -> $($sc.TargetPath)"
    }

    if ($restoredCount -eq 0) {
        throw "未成功还原任何快捷方式。"
    }
    exit 0
}

if (-not (Test-Path $trayExe)) {
    if (-not [string]::IsNullOrWhiteSpace($TrayExePath)) {
        throw "指定的 T3CodeTray.exe 不存在：$trayExe"
    }
    Write-Host "[T3CodeTray] 未找到已编译程序，正在自动编译..."
    & powershell -NoProfile -ExecutionPolicy Bypass -File $buildScript
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $trayExe)) {
        throw "自动编译失败，无法绑定快捷方式。"
    }
}

$targetShortcuts = if ($ShortcutPaths -and $ShortcutPaths.Count -gt 0) {
    $ShortcutPaths
}
else {
    Get-DefaultT3ShortcutPaths
}

if (-not $targetShortcuts -or $targetShortcuts.Count -eq 0) {
    throw "未在桌面、开始菜单或任务栏找到任何 T3 Code 快捷方式（T3 Code*.lnk）。"
}

$backupMap = Read-BackupMap $BackupPath
$trayFullPath = [System.IO.Path]::GetFullPath($trayExe)
$boundCount = 0

foreach ($lnkPath in $targetShortcuts) {
    if (-not (Test-Path $lnkPath)) {
        throw "指定的快捷方式不存在：$lnkPath"
    }

    $sc = $ws.CreateShortcut($lnkPath)
    $currentTarget = [string]$sc.TargetPath
    $isAlreadyTray = $false
    if (-not [string]::IsNullOrWhiteSpace($currentTarget)) {
        try {
            $isAlreadyTray = [string]::Equals(
                [System.IO.Path]::GetFullPath($currentTarget),
                $trayFullPath,
                [System.StringComparison]::OrdinalIgnoreCase
            )
        }
        catch {
            $isAlreadyTray = $false
        }
    }

    if (-not $backupMap.ContainsKey($lnkPath) -and -not $isAlreadyTray) {
        $backupMap[$lnkPath] = @{
            TargetPath       = $currentTarget
            Arguments        = [string]$sc.Arguments
            WorkingDirectory = [string]$sc.WorkingDirectory
            IconLocation     = [string]$sc.IconLocation
            Description      = [string]$sc.Description
        }
    }

    $iconLocation = [string]$sc.IconLocation
    if ([string]::IsNullOrWhiteSpace($iconLocation) -or $iconLocation.Trim().StartsWith(",")) {
        if ($backupMap.ContainsKey($lnkPath) -and -not [string]::IsNullOrWhiteSpace($backupMap[$lnkPath].TargetPath)) {
            $iconLocation = "$($backupMap[$lnkPath].TargetPath),0"
        }
        elseif (-not [string]::IsNullOrWhiteSpace($currentTarget) -and -not $isAlreadyTray) {
            $iconLocation = "$currentTarget,0"
        }
        else {
            $iconLocation = "$trayFullPath,0"
        }
    }

    $sc.TargetPath = $trayFullPath
    $sc.Arguments = "--launch"
    $sc.WorkingDirectory = Split-Path -Parent $trayFullPath
    $sc.IconLocation = $iconLocation
    $sc.Description = "启动 T3 Code 与系统托盘图标"
    $sc.Save()

    $boundCount++
    Write-Host "[已绑定] $lnkPath -> $trayFullPath --launch"
}

Save-BackupMap $BackupPath $backupMap
Write-Host "完成：共绑定 $boundCount 个快捷方式。原始配置已备份至：$BackupPath"
Write-Host "如需还原，请运行：powershell -ExecutionPolicy Bypass -File `"$($MyInvocation.MyCommand.Path)`" -Restore"

if ($EnableAutoStartT3) {
    if (-not (Test-Path $startupRegPath)) {
        New-Item -Path $startupRegPath -Force | Out-Null
    }
    $cmdValue = "`"$trayFullPath`" --launch"
    Set-ItemProperty -Path $startupRegPath -Name $startupValueName -Value $cmdValue
    Write-Host "[已开启开机自启] $startupValueName = $cmdValue"
}
elseif ($DisableAutoStart) {
    if (Test-Path $startupRegPath) {
        Remove-ItemProperty -Path $startupRegPath -Name $startupValueName -ErrorAction SilentlyContinue
    }
    Write-Host "[已关闭开机自启] 已移除 $startupValueName"
}
