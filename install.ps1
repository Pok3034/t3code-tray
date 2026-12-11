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
        if ([string]::IsNullOrWhiteSpace($procPath) -or [string]::Equals([System.IO.Path]::GetFullPath($procPath), $targetFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
        }
    }
    Start-Sleep -Milliseconds 300
}

if ($Uninstall) {
    Write-Host "[T3CodeTray] Uninstalling..."
    Stop-InstalledTrayProcess $installedExe

    if (-not $NoBindShortcut -and (Test-Path $installedBindScript) -and (Test-Path $backupPath)) {
        try {
            $ws = New-Object -ComObject WScript.Shell
            $installedFull = [System.IO.Path]::GetFullPath($installedExe)
            $backupRaw = Get-Content -Path $backupPath -Raw -Encoding UTF8
            $backupObj = if (-not [string]::IsNullOrWhiteSpace($backupRaw)) { $backupRaw | ConvertFrom-Json } else { $null }
            $matchingShortcuts = New-Object System.Collections.Generic.List[string]
            if ($null -ne $backupObj) {
                foreach ($prop in $backupObj.PSObject.Properties) {
                    $lnk = $prop.Name
                    if (Test-Path $lnk) {
                        $sc = $ws.CreateShortcut($lnk)
                        if (-not [string]::IsNullOrWhiteSpace($sc.TargetPath)) {
                            try {
                                if ([string]::Equals([System.IO.Path]::GetFullPath($sc.TargetPath), $installedFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                                    $matchingShortcuts.Add($lnk)
                                }
                            }
                            catch {}
                        }
                    }
                }
            }
            if ($matchingShortcuts.Count -gt 0) {
                & powershell -NoProfile -ExecutionPolicy Bypass -File $installedBindScript -Restore -ShortcutPaths $matchingShortcuts.ToArray() -BackupPath $backupPath
            }
        }
        catch {
            Write-Warning "Shortcut restore notice: $($_.Exception.Message)"
        }
    }

    if (Test-Path $startupRegPath) {
        $existingRun = (Get-ItemProperty -Path $startupRegPath -Name $startupValueName -ErrorAction SilentlyContinue).$startupValueName
        if ($existingRun -and $existingRun -like "*$installedExe*") {
            Remove-ItemProperty -Path $startupRegPath -Name $startupValueName -ErrorAction SilentlyContinue
            Write-Host "[T3CodeTray] Removed auto-start entry."
        }
    }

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
    Stop-InstalledTrayProcess $installedExe

    Write-Host "[T3CodeTray] Compiling and installing to: $installedExe"
    & $csc `
        /nologo `
        /target:winexe `
        /optimize+ `
        /utf8output `
        /codepage:65001 `
        /out:$installedExe `
        /reference:System.Windows.Forms.dll `
        /reference:System.Drawing.dll `
        /reference:System.Web.Extensions.dll `
        $sources

    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $installedExe)) {
        throw "Failed to compile T3CodeTray.exe (exit code: $LASTEXITCODE)"
    }

    $sourceBindScript = Join-Path $winDir "scripts\bind-shortcut.ps1"
    if (Test-Path $sourceBindScript) {
        Copy-Item -Path $sourceBindScript -Destination $installedBindScript -Force
    }

    $uninstallContent = @"
`$ErrorActionPreference = "Stop"
`$dir = Split-Path -Parent `$MyInvocation.MyCommand.Path
`$exe = Join-Path `$dir "T3CodeTray.exe"
`$bind = Join-Path `$dir "bind-shortcut.ps1"
`$backup = Join-Path `$env:LOCALAPPDATA "T3CodeTray\shortcut-backup.json"
Get-Process -Name "T3CodeTray" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 300
if ((Test-Path `$bind) -and (Test-Path `$backup)) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File `$bind -Restore -BackupPath `$backup
}
Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "T3CodeTray" -ErrorAction SilentlyContinue
foreach (`$f in @(`$exe, `$bind, `$MyInvocation.MyCommand.Path)) {
    if (Test-Path `$f) { Remove-Item -Path `$f -Force -ErrorAction SilentlyContinue }
}
Write-Host "[T3CodeTray] Uninstall complete and shortcuts restored."
"@
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($installedUninstallScript, $uninstallContent, $utf8NoBom)

    if (-not $NoBindShortcut -and (Test-Path $installedBindScript)) {
        try {
            & powershell -NoProfile -ExecutionPolicy Bypass -File $installedBindScript -TrayExePath $installedExe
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
