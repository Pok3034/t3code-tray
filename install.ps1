param(
    [string]$Repo = "Pok3034/t3code-tray",
    [string]$Ref = "main",
    [string]$InstallDir = "",
    [string]$SourceDir = "",
    [switch]$NoAutoStart,
    [switch]$TrayOnlyAutoStart,
    [switch]$NoBindShortcut,
    [switch]$NoLaunch,
    [switch]$Uninstall
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($InstallDir)) {
    $InstallDir = Join-Path $env:LOCALAPPDATA "T3CodeTray"
}

$installedExe = Join-Path $InstallDir "T3CodeTray.exe"
$installedBindScript = Join-Path $InstallDir "bind-shortcut.ps1"
$installedUninstallScript = Join-Path $InstallDir "uninstall.ps1"
$backupPath = Join-Path $env:LOCALAPPDATA "T3CodeTray\shortcut-backup.json"
$startupRegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$startupValueName = "T3CodeTray"

function Stop-InstalledTrayProcess([string]$targetExePath) {
    $targetFull = [System.IO.Path]::GetFullPath($targetExePath)
    Get-Process -Name "T3CodeTray" -ErrorAction SilentlyContinue | ForEach-Object {
        $procPath = $null
        try { $procPath = $_.Path } catch {}
        if (-not [string]::IsNullOrWhiteSpace($procPath)) {
            try {
                if ([string]::Equals([System.IO.Path]::GetFullPath($procPath), $targetFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                    Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
                }
            }
            catch {}
        }
    }
    Start-Sleep -Milliseconds 300
}

function Find-OwnedDefaultShortcuts([string]$targetFull) {
    $ws = New-Object -ComObject WScript.Shell
    $dirs = @(
        [Environment]::GetFolderPath("Desktop"),
        (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"),
        (Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar")
    )
    $owned = New-Object System.Collections.Generic.List[string]
    foreach ($d in $dirs) {
        if (-not [string]::IsNullOrWhiteSpace($d) -and (Test-Path $d)) {
            Get-ChildItem -Path $d -Recurse -Filter "T3 Code*.lnk" -ErrorAction SilentlyContinue | ForEach-Object {
                try {
                    $sc = $ws.CreateShortcut($_.FullName)
                    if (-not [string]::IsNullOrWhiteSpace($sc.TargetPath)) {
                        if ([string]::Equals([System.IO.Path]::GetFullPath($sc.TargetPath), $targetFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                            if (-not $owned.Contains($_.FullName)) { $owned.Add($_.FullName) }
                        }
                    }
                }
                catch {}
            }
        }
    }
    return $owned.ToArray()
}

function Restore-OwnedShortcutsAtomic([string]$targetExePath, [string]$bindScriptPath, [string]$backupFilePath) {
    $installedFull = [System.IO.Path]::GetFullPath($targetExePath)
    if (-not (Test-Path $bindScriptPath)) {
        $orphans = Find-OwnedDefaultShortcuts $installedFull
        if ($orphans.Count -gt 0) {
            throw ("Cannot restore owned shortcuts because bind-shortcut.ps1 is missing: " + ($orphans -join "; "))
        }
        return
    }

    $bindText = Get-Content -Path $bindScriptPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    if ($bindText -and $bindText.Contains("ExpectedTrayExePath")) {
        # Scalar arguments only -> works reliably with -ExecutionPolicy Bypass under Restricted policy and PowerShell 5.1
        & powershell -NoProfile -ExecutionPolicy Bypass -File $bindScriptPath -Restore -ExpectedTrayExePath $installedFull -BackupPath $backupFilePath
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to restore owned shortcuts (exit code: $LASTEXITCODE)"
        }
        return
    }

    # Legacy v0.4.x bind-shortcut.ps1 fallback: restore each owned shortcut individually (1 scalar path per call)
    $owned = Find-OwnedDefaultShortcuts $installedFull
    if ($owned.Count -eq 0) {
        return
    }
    if (-not (Test-Path $backupFilePath)) {
        throw ("Cannot restore owned shortcuts because backup file is missing: " + $backupFilePath)
    }
    foreach ($lnk in $owned) {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $bindScriptPath -Restore -ShortcutPaths $lnk -BackupPath $backupFilePath
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to restore owned shortcut via legacy script: $lnk (exit code: $LASTEXITCODE)"
        }
    }
}

function Remove-OwnedAutoStart([string]$targetExePath) {
    if (-not (Test-Path $startupRegPath)) {
        return
    }
    $existingRun = (Get-ItemProperty -Path $startupRegPath -Name $startupValueName -ErrorAction SilentlyContinue).$startupValueName
    if ([string]::IsNullOrWhiteSpace($existingRun)) {
        return
    }
    $targetFull = [System.IO.Path]::GetFullPath($targetExePath)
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
    try {
        if ([string]::Equals([System.IO.Path]::GetFullPath($configuredExe), $targetFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            Remove-ItemProperty -Path $startupRegPath -Name $startupValueName -ErrorAction SilentlyContinue
            Write-Host "[T3CodeTray] Removed auto-start entry."
        }
    }
    catch {}
}

if ($Uninstall) {
    Write-Host "[T3CodeTray] Uninstalling..."
    Stop-InstalledTrayProcess $installedExe

    if (-not $NoBindShortcut) {
        Restore-OwnedShortcutsAtomic $installedExe $installedBindScript $backupPath
    }

    Remove-OwnedAutoStart $installedExe

    foreach ($item in @($installedExe, $installedBindScript, $installedUninstallScript)) {
        if (Test-Path $item) {
            Remove-Item -Path $item -Force -ErrorAction SilentlyContinue
        }
    }

    if ((Test-Path $InstallDir) -and ((Get-ChildItem -Path $InstallDir -Force -ErrorAction SilentlyContinue | Measure-Object).Count -eq 0)) {
        Remove-Item -Path $InstallDir -Force -ErrorAction SilentlyContinue
    }

    Write-Host "[T3CodeTray] Uninstall complete."
    return
}

$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) {
    throw "Windows built-in .NET compiler not found: $csc"
}

$tempWorkDir = $null
$repoRoot = $null

try {
    if (-not [string]::IsNullOrWhiteSpace($SourceDir)) {
        $repoRoot = [System.IO.Path]::GetFullPath($SourceDir)
    }
    elseif ($MyInvocation.MyCommand -and $MyInvocation.MyCommand.PSObject.Properties["Path"] -and -not [string]::IsNullOrWhiteSpace($MyInvocation.MyCommand.Path)) {
        $candidateRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
        if (Test-Path (Join-Path $candidateRoot "windows\src\TrayApp.cs")) {
            $repoRoot = $candidateRoot
        }
    }

    if ([string]::IsNullOrWhiteSpace($repoRoot)) {
        $tempWorkDir = Join-Path $env:TEMP ("t3code_tray_install_" + [Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Force -Path $tempWorkDir | Out-Null
        $zipPath = Join-Path $tempWorkDir "source.zip"
        $extractDir = Join-Path $tempWorkDir "src"
        $zipUrl = "https://github.com/$Repo/archive/refs/heads/$Ref.zip"

        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Write-Host "[T3CodeTray] Downloading source from GitHub: $zipUrl"
        Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing
        Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force

        $extractedRoot = Get-ChildItem -Path $extractDir -Directory | Select-Object -First 1
        if ($null -eq $extractedRoot) {
            throw "Failed to extract source archive: project directory not found."
        }
        $repoRoot = $extractedRoot.FullName
    }

    $winDir = Join-Path $repoRoot "windows"
    $sources = @(
        (Join-Path $winDir "src\T3Inspector.cs"),
        (Join-Path $winDir "src\WindowController.cs"),
        (Join-Path $winDir "src\TrayApp.cs")
    )
    foreach ($src in $sources) {
        if (-not (Test-Path $src)) {
            throw "Missing source file: $src"
        }
    }

    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null

    # Stage compilation to a temporary exe first so build failures never break an existing installation
    $stagedExe = Join-Path $InstallDir ("T3CodeTray.staged." + [Guid]::NewGuid().ToString("N") + ".exe")
    Write-Host "[T3CodeTray] Compiling and installing to: $installedExe"
    try {
        & $csc `
            /nologo `
            /target:winexe `
            /optimize+ `
            /utf8output `
            /codepage:65001 `
            /out:$stagedExe `
            /reference:System.Windows.Forms.dll `
            /reference:System.Drawing.dll `
            /reference:System.Web.Extensions.dll `
            $sources

        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $stagedExe)) {
            throw "Failed to compile T3CodeTray.exe (exit code: $LASTEXITCODE)"
        }

        Stop-InstalledTrayProcess $installedExe
        Move-Item -Path $stagedExe -Destination $installedExe -Force
    }
    finally {
        if (Test-Path $stagedExe) {
            Remove-Item -Path $stagedExe -Force -ErrorAction SilentlyContinue
        }
    }

    $sourceBindScript = Join-Path $winDir "scripts\bind-shortcut.ps1"
    if (Test-Path $sourceBindScript) {
        Copy-Item -Path $sourceBindScript -Destination $installedBindScript -Force
    }

    $uninstallContent = @'
param(
    [string]$BackupPath = ""
)

$ErrorActionPreference = "Stop"
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$exe = Join-Path $dir "T3CodeTray.exe"
$exeFull = [System.IO.Path]::GetFullPath($exe)
$bind = Join-Path $dir "bind-shortcut.ps1"
$backup = if (-not [string]::IsNullOrWhiteSpace($BackupPath)) { $BackupPath } else { Join-Path $env:LOCALAPPDATA "T3CodeTray\shortcut-backup.json" }
$startupRegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$startupValueName = "T3CodeTray"

Get-Process -Name "T3CodeTray" -ErrorAction SilentlyContinue | ForEach-Object {
    $procPath = $null
    try { $procPath = $_.Path } catch {}
    if (-not [string]::IsNullOrWhiteSpace($procPath)) {
        try {
            if ([string]::Equals([System.IO.Path]::GetFullPath($procPath), $exeFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
            }
        }
        catch {}
    }
}
Start-Sleep -Milliseconds 300

if (Test-Path $bind) {
    $bindText = Get-Content -Path $bind -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    if ($bindText -and $bindText.Contains("ExpectedTrayExePath")) {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $bind -Restore -ExpectedTrayExePath $exeFull -BackupPath $backup
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to restore owned shortcuts (exit code: $LASTEXITCODE)"
        }
    }
    else {
        throw "Incompatible bind-shortcut.ps1; aborting uninstall to protect shortcuts."
    }
}
else {
    $ws = New-Object -ComObject WScript.Shell
    $dirs = @(
        [Environment]::GetFolderPath("Desktop"),
        (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"),
        (Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar")
    )
    foreach ($d in $dirs) {
        if (-not [string]::IsNullOrWhiteSpace($d) -and (Test-Path $d)) {
            Get-ChildItem -Path $d -Recurse -Filter "T3 Code*.lnk" -ErrorAction SilentlyContinue | ForEach-Object {
                try {
                    $sc = $ws.CreateShortcut($_.FullName)
                    if (-not [string]::IsNullOrWhiteSpace($sc.TargetPath) -and [string]::Equals([System.IO.Path]::GetFullPath($sc.TargetPath), $exeFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                        throw "Cannot uninstall: owned shortcut exists but bind-shortcut.ps1 is missing ($($_.FullName))."
                    }
                }
                catch [System.Management.Automation.RuntimeException] { throw }
                catch {}
            }
        }
    }
}

if (Test-Path $startupRegPath) {
    $existingRun = (Get-ItemProperty -Path $startupRegPath -Name $startupValueName -ErrorAction SilentlyContinue).$startupValueName
    if (-not [string]::IsNullOrWhiteSpace($existingRun)) {
        $configuredExe = $existingRun.Trim()
        if ($configuredExe.StartsWith('"')) {
            $endQuote = $configuredExe.IndexOf('"', 1)
            if ($endQuote -gt 1) { $configuredExe = $configuredExe.Substring(1, $endQuote - 1).Trim() }
        }
        else {
            $exeIdx = $configuredExe.IndexOf(".exe", [System.StringComparison]::OrdinalIgnoreCase)
            if ($exeIdx -gt 0) { $configuredExe = $configuredExe.Substring(0, $exeIdx + 4).Trim() }
        }
        try {
            if ([string]::Equals([System.IO.Path]::GetFullPath($configuredExe), $exeFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                Remove-ItemProperty -Path $startupRegPath -Name $startupValueName -ErrorAction SilentlyContinue
            }
        }
        catch {}
    }
}

foreach ($f in @($exe, $bind, $MyInvocation.MyCommand.Path)) {
    if (Test-Path $f) { Remove-Item -Path $f -Force -ErrorAction SilentlyContinue }
}
if ((Test-Path $dir) -and ((Get-ChildItem -Path $dir -Force -ErrorAction SilentlyContinue | Measure-Object).Count -eq 0)) {
    Remove-Item -Path $dir -Force -ErrorAction SilentlyContinue
}
Write-Host "[T3CodeTray] Uninstall complete and owned shortcuts restored."
'@
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($installedUninstallScript, $uninstallContent, $utf8NoBom)

    if (-not $NoBindShortcut -and (Test-Path $installedBindScript)) {
        try {
            & powershell -NoProfile -ExecutionPolicy Bypass -File $installedBindScript -TrayExePath $installedExe -BackupPath $backupPath
            if ($LASTEXITCODE -ne 0) {
                throw "bind-shortcut.ps1 exited with code $LASTEXITCODE"
            }
        }
        catch {
            Write-Warning "Skipped binding T3 Code shortcuts (you can bind later from the tray menu): $($_.Exception.Message)"
        }
    }

    if (-not $NoAutoStart) {
        if (-not (Test-Path $startupRegPath)) {
            New-Item -Path $startupRegPath -Force | Out-Null
        }
        $cmdValue = if ($TrayOnlyAutoStart) { "`"$installedExe`"" } else { "`"$installedExe`" --launch" }
        Set-ItemProperty -Path $startupRegPath -Name $startupValueName -Value $cmdValue
        Write-Host "[T3CodeTray] Configured auto-start: $cmdValue"
    }

    if (-not $NoLaunch) {
        Start-Process -FilePath $installedExe -WorkingDirectory $InstallDir -ArgumentList @("--launch")
        Write-Host "[T3CodeTray] Started system tray icon and launched T3 Code."
    }

    Write-Host ""
    Write-Host "Installation complete! Installed at: $installedExe"
    Write-Host "To uninstall, run: powershell -ExecutionPolicy Bypass -File `"$installedUninstallScript`""
}
finally {
    if ($tempWorkDir -and (Test-Path $tempWorkDir)) {
        Remove-Item -Path $tempWorkDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
