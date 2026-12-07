$ErrorActionPreference = "Stop"

$testsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$windowsDir = Split-Path -Parent $testsDir
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$testExe = Join-Path $windowsDir "dist\T3InspectorTests.exe"
$appExe = Join-Path $windowsDir "dist\T3CodeTray.exe"
$buildScript = Join-Path $windowsDir "scripts\build.ps1"
$bindScript = Join-Path $windowsDir "scripts\bind-shortcut.ps1"

Write-Host "=== 1. Build T3CodeTray.exe ==="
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
    Write-Host "SKIP smoke test: T3CodeTray is already running."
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

Write-Host "=== 4. Test bind-shortcut.ps1 bind, idempotency, restore, and error counterexample ==="
$tempDir = Join-Path $env:TEMP ("t3code_tray_test_" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
try {
    $fakeLnk = Join-Path $tempDir "T3 Code (Beta).lnk"
    $fakeBackup = Join-Path $tempDir "backup.json"
    $origTarget = "C:\Users\Example\AppData\Local\Programs\t3code\T3 Code (Beta).exe"
    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut($fakeLnk)
    $sc.TargetPath = $origTarget
    $sc.Arguments = ""
    $sc.WorkingDirectory = Split-Path -Parent $origTarget
    $sc.IconLocation = "$origTarget,0"
    $sc.Save()

    & powershell -NoProfile -ExecutionPolicy Bypass -File $bindScript -ShortcutPaths @($fakeLnk) -BackupPath $fakeBackup
    if ($LASTEXITCODE -ne 0) { throw "First bind failed" }

    $scBound = $ws.CreateShortcut($fakeLnk)
    if ($scBound.TargetPath -ne $appExe -or $scBound.Arguments -ne "--launch") {
        throw "Bound shortcut mismatch: Target=$($scBound.TargetPath) Args=$($scBound.Arguments)"
    }
    if ($scBound.IconLocation -notlike "*T3 Code (Beta).exe*") {
        throw "Bound shortcut lost original T3 icon: $($scBound.IconLocation)"
    }
    Write-Host "PASS: First shortcut bind succeeded with original T3 icon preserved"

    # Counterexample 1: repeat bind must NOT overwrite original backup target
    & powershell -NoProfile -ExecutionPolicy Bypass -File $bindScript -ShortcutPaths @($fakeLnk) -BackupPath $fakeBackup
    if ($LASTEXITCODE -ne 0) { throw "Repeat bind failed" }

    & powershell -NoProfile -ExecutionPolicy Bypass -File $bindScript -Restore -ShortcutPaths @($fakeLnk) -BackupPath $fakeBackup
    if ($LASTEXITCODE -ne 0) { throw "Restore failed" }

    $scRestored = $ws.CreateShortcut($fakeLnk)
    if ($scRestored.TargetPath -ne $origTarget -or $scRestored.Arguments -ne "") {
        throw "Restored shortcut mismatch: Target=$($scRestored.TargetPath) Args=$($scRestored.Arguments)"
    }
    Write-Host "PASS: Repeat bind preserved original backup and restore succeeded"

    # Counterexample 2: restore with missing backup file must fail cleanly
    $missingBackup = Join-Path $tempDir "does-not-exist.json"
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $bindScript -Restore -BackupPath $missingBackup 2>&1
    $restoreExitCode = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    if ($restoreExitCode -eq 0) {
        throw "Restore with missing backup should have failed"
    }
    Write-Host "PASS: Restore with missing backup rejected cleanly (exit code $restoreExitCode)"
}
finally {
    if (Test-Path $tempDir) { Remove-Item $tempDir -Recurse -Force }
}

Write-Host "ALL WINDOWS VERIFICATIONS PASSED."
