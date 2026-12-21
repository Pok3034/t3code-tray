$ErrorActionPreference = "Stop"

$testsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$windowsDir = Split-Path -Parent $testsDir
$repoRoot = Split-Path -Parent $windowsDir
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$testExe = Join-Path $windowsDir "dist\T3InspectorTests.exe"
$appExe = Join-Path $windowsDir "dist\T3CodeTray.exe"
$buildScript = Join-Path $windowsDir "scripts\build.ps1"
$bindScript = Join-Path $windowsDir "scripts\bind-shortcut.ps1"
$installScript = Join-Path $repoRoot "install.ps1"

Write-Host "=== 1. Build T3CodeTray.exe (isolated: never stops other installed copies) ==="
& powershell -NoProfile -ExecutionPolicy Bypass -File $buildScript -StopRunning
if ($LASTEXITCODE -ne 0) { throw "build.ps1 failed" }

Write-Host "=== 2. Compile and run T3Inspector unit & counterexample tests ==="
& $csc `
    /nologo `
    /target:exe `
    /utf8output `
    /codepage:65001 `
    /out:$testExe `
    /reference:System.Web.Extensions.dll `
    (Join-Path $windowsDir "src\T3Inspector.cs") `
    (Join-Path $testsDir "T3InspectorTests.cs")

if ($LASTEXITCODE -ne 0) { throw "Test compilation failed" }

try {
    & $testExe
    if ($LASTEXITCODE -ne 0) { throw "Unit tests failed" }
}
finally {
    if (Test-Path $testExe) { Remove-Item $testExe -Force }
}

Write-Host "=== 3. Smoke test T3CodeTray.exe startup & single-instance mutex ==="
$existing = Get-Process -Name "T3CodeTray" -ErrorAction SilentlyContinue
if ($existing) {
    Write-Host "SKIP smoke test: another T3CodeTray instance is already running."
}
else {
    $p1 = Start-Process -FilePath $appExe -PassThru
    try {
        Start-Sleep -Milliseconds 1200
        if ($p1.HasExited) {
            throw "Primary T3CodeTray instance exited unexpectedly with code $($p1.ExitCode)"
        }
        Write-Host "PASS: Primary instance stayed alive (PID $($p1.Id))"

        $p2 = Start-Process -FilePath $appExe -PassThru
        $exitedInTime = $p2.WaitForExit(3000)
        if (-not $exitedInTime -or $p2.ExitCode -ne 0) {
            if (-not $p2.HasExited) { $p2.Kill() }
            throw "Second instance did not exit cleanly under single-instance Mutex"
        }
        Write-Host "PASS: Second instance exited cleanly via single-instance Mutex (exit code $($p2.ExitCode))"
    }
    finally {
        if (-not $p1.HasExited) {
            Stop-Process -Id $p1.Id -Force
        }
    }
}

Write-Host "=== 4. Test bind-shortcut.ps1 multi-shortcut bind, idempotency, restore, corrupt-backup & uninstall isolation ==="
$tempDir = Join-Path $env:TEMP ("t3code_tray_test_" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
try {
    $fakeLnk1 = Join-Path $tempDir "T3 Code (Beta) Desktop.lnk"
    $fakeLnk2 = Join-Path $tempDir "T3 Code (Beta) StartMenu.lnk"
    $otherLnk = Join-Path $tempDir "T3 Code (Beta) OtherInstall.lnk"
    $fakeBackup = Join-Path $tempDir "backup.json"
    $fakeState = Join-Path $tempDir "shortcut-state.json"
    $origTarget = "C:\Users\Example\AppData\Local\Programs\t3code\T3 Code (Beta).exe"
    $otherTrayExe = Join-Path $tempDir "OtherTray\T3CodeTray.exe"
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $otherTrayExe) | Out-Null
    Set-Content -Path $otherTrayExe -Value "stub"

    $ws = New-Object -ComObject WScript.Shell
    foreach ($lnk in @($fakeLnk1, $fakeLnk2, $otherLnk)) {
        $sc = $ws.CreateShortcut($lnk)
        $sc.TargetPath = $origTarget
        $sc.Arguments = ""
        $sc.WorkingDirectory = Split-Path -Parent $origTarget
        $sc.IconLocation = "$origTarget,0"
        $sc.Save()
    }

    # Invoke in-process so string[] passes cleanly on PowerShell 5.1
    & $bindScript -ShortcutPaths @($fakeLnk1, $fakeLnk2) -BackupPath $fakeBackup

    foreach ($lnk in @($fakeLnk1, $fakeLnk2)) {
        $scBound = $ws.CreateShortcut($lnk)
        if ($scBound.TargetPath -ne $appExe -or $scBound.Arguments -ne "--launch") {
            throw "Bound shortcut mismatch for ${lnk}: Target=$($scBound.TargetPath) Args=$($scBound.Arguments)"
        }
        if ($scBound.IconLocation -notlike "*T3 Code (Beta).exe*") {
            throw "Bound shortcut lost original T3 icon: $($scBound.IconLocation)"
        }
    }
    $stateObj = Get-Content -Path $fakeState -Raw -Encoding UTF8 | ConvertFrom-Json
    $appFull = [System.IO.Path]::GetFullPath($appExe)
    if (-not $stateObj.installs.$appFull.autoRepairEnabled) {
        throw "Expected per-install autoRepairEnabled=true after bind"
    }
    Write-Host "PASS: Multi-shortcut bind succeeded with backup, per-install state, and original icon preserved"

    # Counterexample 1: repeat bind must NOT overwrite original backup target
    & $bindScript -ShortcutPaths @($fakeLnk1, $fakeLnk2) -BackupPath $fakeBackup
    & $bindScript -Restore -ShortcutPaths @($fakeLnk1, $fakeLnk2) -BackupPath $fakeBackup

    foreach ($lnk in @($fakeLnk1, $fakeLnk2)) {
        $scRestored = $ws.CreateShortcut($lnk)
        if ($scRestored.TargetPath -ne $origTarget -or $scRestored.Arguments -ne "") {
            throw "Restored shortcut mismatch for ${lnk}: Target=$($scRestored.TargetPath) Args=$($scRestored.Arguments)"
        }
    }
    $stateAfterRestore = Get-Content -Path $fakeState -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($stateAfterRestore.installs.$appFull.autoRepairEnabled) {
        throw "Expected per-install autoRepairEnabled=false after restore"
    }
    Write-Host "PASS: Multi-shortcut restore succeeded and disabled per-install autoRepairEnabled"

    # Counterexample 2: malformed/schema-corrupted backups must fail cleanly and NOT overwrite original file
    foreach ($badJson in @("{broken json", "123", '{"C:\\Temp\\A.lnk":null}', '{"C:\\Temp\\A.lnk":{}}', '{"C:\\Temp\\A.lnk":{"TargetPath":"C:\\Apps\\T3 Code.exe","Arguments":null}}', '{"C:\\Temp\\A.lnk":{"TargetPath":"C:\\Apps\\T3CodeTray.exe"}}')) {
        $corruptBackup = Join-Path $tempDir ("corrupt_" + [Guid]::NewGuid().ToString("N") + ".json")
        [System.IO.File]::WriteAllText($corruptBackup, $badJson, (New-Object System.Text.UTF8Encoding($false)))
        $corruptThrew = $false
        try {
            & $bindScript -ShortcutPaths @($fakeLnk1) -BackupPath $corruptBackup
        }
        catch {
            $corruptThrew = $true
        }
        if (-not $corruptThrew -or (Get-Content -Path $corruptBackup -Raw) -ne $badJson) {
            throw "Malformed backup ($badJson) was not rejected cleanly during bind"
        }
    }
    Write-Host "PASS: All malformed/corrupted backup schemas rejected cleanly without overwriting file"

    # Counterexample 3: restore with missing backup file must fail cleanly
    $missingBackup = Join-Path $tempDir "does-not-exist.json"
    $missingThrew = $false
    try {
        & $bindScript -Restore -ShortcutPaths @($fakeLnk1) -BackupPath $missingBackup
    }
    catch {
        $missingThrew = $true
    }
    if (-not $missingThrew) {
        throw "Restore with missing backup should have failed"
    }
    Write-Host "PASS: Restore with missing backup rejected cleanly"

    # Counterexample 4: generated uninstall.ps1 restores ALL shortcuts owned by Install A, leaves Install B untouched
    $isoInstallDir = Join-Path $tempDir "IsoInstall"
    & $installScript -SourceDir $repoRoot -InstallDir $isoInstallDir -NoAutoStart -NoBindShortcut -NoLaunch
    $isoExe = Join-Path $isoInstallDir "T3CodeTray.exe"
    $isoUninstall = Join-Path $isoInstallDir "uninstall.ps1"
    if (-not (Test-Path $isoExe) -or -not (Test-Path $isoUninstall)) {
        throw "Isolated install did not generate T3CodeTray.exe and uninstall.ps1"
    }

    $sharedBackup = Join-Path $tempDir "shared-backup.json"
    & $bindScript -TrayExePath $isoExe -ShortcutPaths @($fakeLnk1, $fakeLnk2) -BackupPath $sharedBackup
    & $bindScript -TrayExePath $otherTrayExe -ShortcutPaths @($otherLnk) -BackupPath $sharedBackup

    & powershell -NoProfile -ExecutionPolicy Bypass -File $isoUninstall -BackupPath $sharedBackup
    if ($LASTEXITCODE -ne 0) { throw "Generated uninstall.ps1 failed (exit code $LASTEXITCODE)" }

    if (Test-Path $isoExe) { throw "Generated uninstall.ps1 did not remove its own T3CodeTray.exe" }
    foreach ($lnk in @($fakeLnk1, $fakeLnk2)) {
        $scCheck = $ws.CreateShortcut($lnk)
        if ($scCheck.TargetPath -ne $origTarget) {
            throw "Generated uninstall.ps1 failed to restore owned shortcut ${lnk}: $($scCheck.TargetPath)"
        }
    }
    $scOther = $ws.CreateShortcut($otherLnk)
    if ($scOther.TargetPath -ne $otherTrayExe) {
        throw "Generated uninstall.ps1 illegally touched another install's shortcut: $($scOther.TargetPath)"
    }
    Write-Host "PASS: Generated uninstall.ps1 restored multiple owned shortcuts while isolating other installs"

    # Counterexample 5: partial missing backup (Install A shortcut missing from shared backup that still has Install B) must abort uninstall
    $scResetOther = $ws.CreateShortcut($otherLnk)
    $scResetOther.TargetPath = $origTarget
    $scResetOther.Arguments = ""
    $scResetOther.Save()
    $isoInstallDir2 = Join-Path $tempDir "IsoInstallPartial"
    & $installScript -SourceDir $repoRoot -InstallDir $isoInstallDir2 -NoAutoStart -NoBindShortcut -NoLaunch
    $isoExe2 = Join-Path $isoInstallDir2 "T3CodeTray.exe"
    $isoUninstall2 = Join-Path $isoInstallDir2 "uninstall.ps1"
    $partialBackup = Join-Path $tempDir "partial-backup.json"
    & $bindScript -TrayExePath $isoExe2 -ShortcutPaths @($fakeLnk1) -BackupPath $partialBackup
    & $bindScript -TrayExePath $otherTrayExe -ShortcutPaths @($otherLnk) -BackupPath $partialBackup
    # Simulate Install A's entry being lost from shared backup while Install B's entry remains
    $pObj = Get-Content -Path $partialBackup -Raw -Encoding UTF8 | ConvertFrom-Json
    $onlyB = @{}
    $onlyB[$otherLnk] = $pObj.$otherLnk
    [System.IO.File]::WriteAllText($partialBackup, ($onlyB | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))

    $prevEap2 = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $isoUninstall2 -BackupPath $partialBackup 2>&1
    $partialExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap2
    if ($partialExit -eq 0 -or -not (Test-Path $isoExe2)) {
        throw "Uninstall should have aborted and preserved T3CodeTray.exe when owned shortcut backup entry was missing"
    }
    Write-Host "PASS: Partial missing backup cleanly aborted uninstall without leaving broken shortcut"
}
finally {
    if (Test-Path $tempDir) { Remove-Item $tempDir -Recurse -Force }
}

Write-Host "ALL WINDOWS VERIFICATIONS PASSED."
