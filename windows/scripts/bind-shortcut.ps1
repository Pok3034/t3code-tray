param(
    [switch]$Restore,
    [switch]$EnableAutoStartT3,
    [switch]$DisableAutoStart,
    [string]$TrayExePath,
    [string]$ExpectedTrayExePath,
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

$StatePath = Join-Path (Split-Path -Parent ([System.IO.Path]::GetFullPath($BackupPath))) "shortcut-state.json"

$KnownOfficialExeNames = @(
    "T3 Code.exe",
    "T3 Code (Beta).exe",
    "T3 Code (Nightly).exe",
    "T3 Code (Alpha).exe"
)

function Test-PathsEqual([string]$a, [string]$b) {
    if ([string]::IsNullOrWhiteSpace($a) -or [string]::IsNullOrWhiteSpace($b)) {
        return $false
    }
    try {
        return [string]::Equals(
            [System.IO.Path]::GetFullPath($a.Trim().Trim('"')),
            [System.IO.Path]::GetFullPath($b.Trim().Trim('"')),
            [System.StringComparison]::OrdinalIgnoreCase
        )
    }
    catch {
        return [string]::Equals($a.Trim().Trim('"'), $b.Trim().Trim('"'), [System.StringComparison]::OrdinalIgnoreCase)
    }
}

function Test-IsOfficialT3ChannelExePath([string]$path) {
    if ([string]::IsNullOrWhiteSpace($path)) { return $false }
    try {
        $fileName = [System.IO.Path]::GetFileName($path.Trim().Trim('"'))
        foreach ($known in $KnownOfficialExeNames) {
            if ([string]::Equals($fileName, $known, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        }
    }
    catch {}
    return $false
}

function Test-IsAnyTrayExePath([string]$path) {
    if ([string]::IsNullOrWhiteSpace($path)) { return $false }
    try {
        $fileName = [System.IO.Path]::GetFileName($path.Trim().Trim('"'))
        return [string]::Equals($fileName, "T3CodeTray.exe", [System.StringComparison]::OrdinalIgnoreCase)
    }
    catch {}
    return $false
}

function Test-IsManagedShortcutTarget([string]$targetPath, [string]$trayFullPath) {
    if ([string]::IsNullOrWhiteSpace($targetPath)) { return $false }
    if (Test-IsOfficialT3ChannelExePath $targetPath) { return $true }
    if (-not [string]::IsNullOrWhiteSpace($trayFullPath) -and (Test-PathsEqual $targetPath $trayFullPath)) { return $true }
    return $false
}

function Get-DefaultT3ShortcutPaths([object]$wsShell, [string]$trayFullPath) {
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
                if ($found.Contains($item.FullName)) { continue }
                try {
                    $sc = $wsShell.CreateShortcut($item.FullName)
                    if (Test-IsManagedShortcutTarget ([string]$sc.TargetPath) $trayFullPath) {
                        $found.Add($item.FullName)
                    }
                }
                catch {}
            }
        }
    }
    return $found.ToArray()
}

function Remove-OwnedStartupEntry([string]$expectedExePath) {
    if (-not (Test-Path $startupRegPath)) { return }
    $existingRun = (Get-ItemProperty -Path $startupRegPath -Name $startupValueName -ErrorAction SilentlyContinue).$startupValueName
    if ([string]::IsNullOrWhiteSpace($existingRun)) { return }

    $configuredExe = $existingRun.Trim()
    if ($configuredExe.StartsWith('"')) {
        $endQuote = $configuredExe.IndexOf('"', 1)
        if ($endQuote -gt 1) {
            $configuredExe = $configuredExe.Substring(1, $endQuote - 1).Trim()
        }
    }
    else {
        $exeIdx = $configuredExe.IndexOf(".exe", [System.StringComparison]::OrdinalIgnoreCase)
        if ($exeIdx -gt 0) {
            $configuredExe = $configuredExe.Substring(0, $exeIdx + 4).Trim()
        }
    }

    if (Test-PathsEqual $configuredExe $expectedExePath) {
        Remove-ItemProperty -Path $startupRegPath -Name $startupValueName -ErrorAction SilentlyContinue
        Write-Host "[已关闭开机自启] 已移除 $startupValueName"
    }
    else {
        Write-Host "[已跳过] 当前开机自启项指向其他安装副本（$configuredExe），未修改。"
    }
}

function Read-BackupMapStrict([string]$path) {
    $map = @{}
    if (-not (Test-Path $path)) {
        return $map
    }

    try {
        $raw = Get-Content -Path $path -Raw -Encoding UTF8
    }
    catch {
        throw "无法读取快捷方式备份文件（已中止以防覆盖原始备份）：$($_.Exception.Message)"
    }

    if ([string]::IsNullOrWhiteSpace($raw)) {
        throw "快捷方式备份文件为空或已损坏（已中止以防覆盖原始备份）：$path"
    }

    try {
        $parsed = $raw | ConvertFrom-Json
    }
    catch {
        throw "快捷方式备份文件 JSON 损坏（已中止以防覆盖原始备份）：$($_.Exception.Message)"
    }

    if ($null -eq $parsed -or -not ($parsed -is [System.Management.Automation.PSCustomObject])) {
        throw "快捷方式备份文件根节点必须是 JSON 对象（已中止以防覆盖原始备份）：$path"
    }

    foreach ($prop in $parsed.PSObject.Properties) {
        if ([string]::IsNullOrWhiteSpace($prop.Name)) {
            throw "快捷方式备份文件包含空的快捷方式路径键（已中止以防覆盖原始备份）。"
        }

        $entry = $prop.Value
        if ($null -eq $entry -or -not ($entry -is [System.Management.Automation.PSCustomObject])) {
            throw "快捷方式备份记录损坏（非对象）：$($prop.Name)"
        }

        $targetProp = $entry.PSObject.Properties["TargetPath"]
        if ($null -eq $targetProp -or -not ($targetProp.Value -is [string]) -or [string]::IsNullOrWhiteSpace($targetProp.Value)) {
            throw "快捷方式备份记录缺少有效的 TargetPath：$($prop.Name)"
        }
        if (Test-IsAnyTrayExePath $targetProp.Value) {
            throw "快捷方式备份记录的原始 TargetPath 不能指向 T3CodeTray.exe（已中止以防丢失还原目标）：$($prop.Name)"
        }

        foreach ($optField in @("Arguments", "WorkingDirectory", "IconLocation", "Description")) {
            $fp = $entry.PSObject.Properties[$optField]
            if ($null -ne $fp -and -not ($fp.Value -is [string])) {
                throw "快捷方式备份记录字段 $optField 类型无效或为 null：$($prop.Name)"
            }
        }

        $map[$prop.Name] = @{
            TargetPath       = [string]$targetProp.Value
            Arguments        = if ($entry.PSObject.Properties["Arguments"] -and $null -ne $entry.Arguments) { [string]$entry.Arguments } else { "" }
            WorkingDirectory = if ($entry.PSObject.Properties["WorkingDirectory"] -and $null -ne $entry.WorkingDirectory) { [string]$entry.WorkingDirectory } else { "" }
            IconLocation     = if ($entry.PSObject.Properties["IconLocation"] -and $null -ne $entry.IconLocation) { [string]$entry.IconLocation } else { "" }
            Description      = if ($entry.PSObject.Properties["Description"] -and $null -ne $entry.Description) { [string]$entry.Description } else { "" }
        }
    }
    return $map
}

function Read-AllStatesSafe([string]$path) {
    $states = @{}
    if (-not (Test-Path $path)) { return $states }
    try {
        $raw = Get-Content -Path $path -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return $states }
        $parsed = $raw | ConvertFrom-Json
        if ($null -eq $parsed -or -not ($parsed -is [System.Management.Automation.PSCustomObject])) { return $states }

        if ($parsed.PSObject.Properties["installs"] -and $parsed.installs -is [System.Management.Automation.PSCustomObject]) {
            foreach ($prop in $parsed.installs.PSObject.Properties) {
                $val = $prop.Value
                if ($null -ne $val -and $val -is [System.Management.Automation.PSCustomObject] -and -not [string]::IsNullOrWhiteSpace($prop.Name)) {
                    $key = [System.IO.Path]::GetFullPath($prop.Name)
                    $managed = @()
                    if ($val.PSObject.Properties["managedShortcuts"] -and $null -ne $val.managedShortcuts) {
                        $managed = @($val.managedShortcuts | Where-Object { $_ -is [string] -and -not [string]::IsNullOrWhiteSpace($_) })
                    }
                    $states[$key] = @{
                        autoRepairEnabled = [bool]$val.autoRepairEnabled
                        managedShortcuts  = $managed
                    }
                }
            }
            return $states
        }

        if ($parsed.PSObject.Properties["trayExePath"] -and -not [string]::IsNullOrWhiteSpace([string]$parsed.trayExePath)) {
            $key = [System.IO.Path]::GetFullPath([string]$parsed.trayExePath)
            $managed = @()
            if ($parsed.PSObject.Properties["managedShortcuts"] -and $null -ne $parsed.managedShortcuts) {
                $managed = @($parsed.managedShortcuts | Where-Object { $_ -is [string] -and -not [string]::IsNullOrWhiteSpace($_) })
            }
            $states[$key] = @{
                autoRepairEnabled = [bool]$parsed.autoRepairEnabled
                managedShortcuts  = $managed
            }
        }
    }
    catch {}
    return $states
}

function Save-AllStatesAtomic([string]$path, [hashtable]$states) {
    $payload = @{
        version  = 2
        installs = $states
    }
    Save-JsonAtomic $path $payload
}

function Save-JsonAtomic([string]$path, [object]$data) {
    $fullPath = [System.IO.Path]::GetFullPath($path)
    $parent = Split-Path -Parent $fullPath
    if (-not [string]::IsNullOrWhiteSpace($parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    $json = $data | ConvertTo-Json -Depth 6
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $tempPath = "$fullPath.tmp." + [Guid]::NewGuid().ToString("N")
    try {
        [System.IO.File]::WriteAllText($tempPath, $json, $utf8NoBom)
        if (Test-Path $fullPath) {
            # Strictly atomic replace using real null reference (never fall back to non-atomic Copy-Item)
            [System.IO.File]::Replace($tempPath, $fullPath, [System.Management.Automation.Language.NullString]::Value, $true)
            return
        }
        Move-Item -Path $tempPath -Destination $fullPath -Force
    }
    finally {
        if (Test-Path $tempPath) {
            Remove-Item -Path $tempPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-WithShortcutConfigLock([scriptblock]$action) {
    $mutex = $null
    $acquired = $false
    try {
        $mutex = New-Object System.Threading.Mutex($false, "Local\T3CodeTray_ShortcutConfigLock")
        try {
            $acquired = $mutex.WaitOne(3000)
        }
        catch [System.Threading.AbandonedMutexException] {
            $acquired = $true
        }

        if (-not $acquired) {
            throw "等待快捷方式配置锁超时，请稍后重试。"
        }

        return & $action
    }
    finally {
        if ($null -ne $mutex) {
            if ($acquired) {
                try { $mutex.ReleaseMutex() } catch {}
            }
            $mutex.Dispose()
        }
    }
}

# Standalone -DisableAutoStart: only remove startup key if owned by this install; never re-bind shortcuts!
if ($DisableAutoStart -and -not $Restore -and -not $EnableAutoStartT3 -and (-not $ShortcutPaths -or $ShortcutPaths.Count -eq 0)) {
    $expectedExe = [System.IO.Path]::GetFullPath($trayExe)
    Remove-OwnedStartupEntry $expectedExe
    return
}

$ws = New-Object -ComObject WScript.Shell

if ($Restore) {
    Invoke-WithShortcutConfigLock {
        $expectedFull = if (-not [string]::IsNullOrWhiteSpace($ExpectedTrayExePath)) { [System.IO.Path]::GetFullPath($ExpectedTrayExePath) } else { $null }
        $backupMap = Read-BackupMapStrict $BackupPath
        $allStates = Read-AllStatesSafe $StatePath

        # When scoped to an install (uninstall), check ALL owned shortcuts across default dirs, managed state, and backup keys.
        # Abort if ANY shortcut pointing to $expectedFull lacks a valid backup entry (even when backupMap has other installs' entries!).
        if ($null -ne $expectedFull) {
            $candidateSet = New-Object System.Collections.Generic.List[string]
            foreach ($p in (Get-DefaultT3ShortcutPaths $ws $expectedFull)) {
                if (-not [string]::IsNullOrWhiteSpace($p) -and -not $candidateSet.Contains($p)) { $candidateSet.Add($p) }
            }
            if ($allStates.ContainsKey($expectedFull)) {
                foreach ($p in @($allStates[$expectedFull].managedShortcuts)) {
                    if (-not [string]::IsNullOrWhiteSpace([string]$p) -and -not $candidateSet.Contains([string]$p)) { $candidateSet.Add([string]$p) }
                }
            }
            foreach ($p in @($backupMap.Keys)) {
                if (-not [string]::IsNullOrWhiteSpace([string]$p) -and -not $candidateSet.Contains([string]$p)) { $candidateSet.Add([string]$p) }
            }
            if ($ShortcutPaths -and $ShortcutPaths.Count -gt 0) {
                foreach ($p in $ShortcutPaths) {
                    if (-not [string]::IsNullOrWhiteSpace([string]$p) -and -not $candidateSet.Contains([string]$p)) { $candidateSet.Add([string]$p) }
                }
            }

            $missingBackupOrphans = New-Object System.Collections.Generic.List[string]
            foreach ($lnk in $candidateSet) {
                if (-not (Test-Path $lnk)) { continue }
                $scCheck = $ws.CreateShortcut($lnk)
                if (Test-PathsEqual ([string]$scCheck.TargetPath) $expectedFull) {
                    if (-not $backupMap.ContainsKey($lnk)) {
                        $missingBackupOrphans.Add($lnk)
                    }
                }
            }
            if ($missingBackupOrphans.Count -gt 0) {
                throw ("检测到属于当前安装的快捷方式缺少有效原始备份，已中止以防留下失效快捷方式：" + ($missingBackupOrphans -join "; "))
            }
            if ($backupMap.Count -eq 0) {
                return
            }
        }
        elseif ($backupMap.Count -eq 0) {
            throw "未找到可还原的快捷方式备份：$BackupPath"
        }

        $isFullRestore = (-not $ShortcutPaths -or $ShortcutPaths.Count -eq 0)
        $targets = if ($isFullRestore) { @($backupMap.Keys) } else { @($ShortcutPaths) }

        # Disable auto-repair intent & clear/prune managed list BEFORE restoring shortcuts
        if ($isFullRestore -and $null -eq $expectedFull) {
            foreach ($k in @($allStates.Keys)) {
                $allStates[$k] = @{
                    autoRepairEnabled = $false
                    managedShortcuts  = @()
                }
            }
        }
        else {
            foreach ($k in @($allStates.Keys)) {
                if ($null -ne $expectedFull -and -not (Test-PathsEqual $k $expectedFull)) { continue }
                if ($isFullRestore) {
                    $allStates[$k] = @{
                        autoRepairEnabled = $false
                        managedShortcuts  = @()
                    }
                }
                else {
                    $remaining = New-Object System.Collections.Generic.List[string]
                    foreach ($m in @($allStates[$k].managedShortcuts)) {
                        $matched = $false
                        foreach ($t in $targets) {
                            if (Test-PathsEqual ([string]$m) ([string]$t)) {
                                $matched = $true
                                break
                            }
                        }
                        if (-not $matched) { $remaining.Add([string]$m) }
                    }
                    $allStates[$k] = @{
                        autoRepairEnabled = ($remaining.Count -gt 0) -and ([bool]$allStates[$k].autoRepairEnabled)
                        managedShortcuts  = $remaining.ToArray()
                    }
                }
            }
        }
        Save-AllStatesAtomic $StatePath $allStates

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

            # Re-verify ownership INSIDE the mutex lock when scoped to a specific installation
            if ($null -ne $expectedFull) {
                $scCur = $ws.CreateShortcut($lnkPath)
                if (-not (Test-PathsEqual ([string]$scCur.TargetPath) $expectedFull)) {
                    continue
                }
            }

            $orig = $backupMap[$lnkPath]
            $sc = $ws.CreateShortcut($lnkPath)
            $sc.TargetPath = [string]$orig.TargetPath
            $sc.Arguments = [string]$orig.Arguments
            $sc.WorkingDirectory = [string]$orig.WorkingDirectory
            if (-not [string]::IsNullOrWhiteSpace([string]$orig.IconLocation)) {
                $sc.IconLocation = [string]$orig.IconLocation
            }
            $sc.Description = [string]$orig.Description
            $sc.Save()

            $restoredCount++
            Write-Host "[已还原] $lnkPath -> $($sc.TargetPath)"
        }

        if ($restoredCount -eq 0 -and $null -eq $expectedFull) {
            throw "未成功还原任何快捷方式。"
        }
    }

    if ($DisableAutoStart) {
        $expectedExe = if (-not [string]::IsNullOrWhiteSpace($ExpectedTrayExePath)) { [System.IO.Path]::GetFullPath($ExpectedTrayExePath) } else { [System.IO.Path]::GetFullPath($trayExe) }
        Remove-OwnedStartupEntry $expectedExe
    }
    return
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

$trayFullPath = [System.IO.Path]::GetFullPath($trayExe)

$targetShortcuts = if ($ShortcutPaths -and $ShortcutPaths.Count -gt 0) {
    $ShortcutPaths
}
else {
    Get-DefaultT3ShortcutPaths $ws $trayFullPath
}

if (-not $targetShortcuts -or $targetShortcuts.Count -eq 0) {
    throw "未在桌面、开始菜单或任务栏找到任何 T3 Code 快捷方式（T3 Code*.lnk）。"
}

$boundCount = Invoke-WithShortcutConfigLock {
    $backupMap = Read-BackupMapStrict $BackupPath
    $allStates = Read-AllStatesSafe $StatePath

    $managedList = New-Object System.Collections.Generic.List[string]
    if ($allStates.ContainsKey($trayFullPath) -and [bool]$allStates[$trayFullPath].autoRepairEnabled) {
        foreach ($m in @($allStates[$trayFullPath].managedShortcuts)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$m) -and -not $managedList.Contains([string]$m)) {
                $managedList.Add([string]$m)
            }
        }
    }

    # Phase 1: Read and validate ALL shortcuts before mutating any file
    $planned = New-Object System.Collections.Generic.List[object]
    foreach ($lnkPath in $targetShortcuts) {
        if (-not (Test-Path $lnkPath)) {
            throw "指定的快捷方式不存在：$lnkPath"
        }

        $sc = $ws.CreateShortcut($lnkPath)
        $currentTarget = [string]$sc.TargetPath
        $isAnyTray = Test-IsAnyTrayExePath $currentTarget
        $isOfficialT3 = Test-IsOfficialT3ChannelExePath $currentTarget

        if ($isAnyTray -and -not $backupMap.ContainsKey($lnkPath)) {
            throw "快捷方式已指向 T3CodeTray.exe，但缺少原始目标备份，已中止以防丢失还原信息：$lnkPath"
        }

        if (-not $isAnyTray) {
            if (-not $backupMap.ContainsKey($lnkPath) -or $isOfficialT3) {
                $backupMap[$lnkPath] = @{
                    TargetPath       = $currentTarget
                    Arguments        = [string]$sc.Arguments
                    WorkingDirectory = [string]$sc.WorkingDirectory
                    IconLocation     = [string]$sc.IconLocation
                    Description      = [string]$sc.Description
                }
            }
        }

        $iconLocation = [string]$sc.IconLocation
        if ([string]::IsNullOrWhiteSpace($iconLocation) -or $iconLocation.Trim().StartsWith(",")) {
            if ($backupMap.ContainsKey($lnkPath) -and -not [string]::IsNullOrWhiteSpace([string]$backupMap[$lnkPath].TargetPath)) {
                $iconLocation = "$($backupMap[$lnkPath].TargetPath),0"
            }
            elseif (-not [string]::IsNullOrWhiteSpace($currentTarget) -and -not $isAnyTray) {
                $iconLocation = "$currentTarget,0"
            }
            else {
                $iconLocation = "$trayFullPath,0"
            }
        }

        $planned.Add(@{
            Path         = $lnkPath
            IconLocation = $iconLocation
        })

        if (-not $managedList.Contains($lnkPath)) {
            $managedList.Add($lnkPath)
        }
    }

    # Remove newly bound shortcuts from any other install's managed list without clobbering their other shortcuts
    foreach ($k in @($allStates.Keys)) {
        if (Test-PathsEqual $k $trayFullPath) { continue }
        $filtered = New-Object System.Collections.Generic.List[string]
        foreach ($m in @($allStates[$k].managedShortcuts)) {
            $taken = $false
            foreach ($b in $managedList) {
                if (Test-PathsEqual ([string]$m) ([string]$b)) { $taken = $true; break }
            }
            if (-not $taken) { $filtered.Add([string]$m) }
        }
        $allStates[$k] = @{
            autoRepairEnabled = ($filtered.Count -gt 0) -and ([bool]$allStates[$k].autoRepairEnabled)
            managedShortcuts  = $filtered.ToArray()
        }
    }

    $allStates[$trayFullPath] = @{
        autoRepairEnabled = $true
        managedShortcuts  = $managedList.ToArray()
    }

    # Phase 2: Atomically persist backup & per-install state BEFORE mutating any .lnk
    Save-JsonAtomic $BackupPath $backupMap
    Save-AllStatesAtomic $StatePath $allStates

    # Phase 3: Write shortcuts
    $count = 0
    foreach ($item in $planned) {
        $sc = $ws.CreateShortcut($item.Path)
        $sc.TargetPath = $trayFullPath
        $sc.Arguments = "--launch"
        $sc.WorkingDirectory = Split-Path -Parent $trayFullPath
        if (-not [string]::IsNullOrWhiteSpace($item.IconLocation)) {
            $sc.IconLocation = $item.IconLocation
        }
        $sc.Description = "启动 T3 Code 与系统托盘图标"
        $sc.Save()

        $count++
        Write-Host "[已绑定] $($item.Path) -> $trayFullPath --launch"
    }
    return $count
}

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
    Remove-OwnedStartupEntry $trayFullPath
}
