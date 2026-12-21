using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using T3CodeTray;

namespace T3CodeTray.Tests
{
    internal static class T3InspectorTests
    {
        private static int passed;
        private static int failed;

        private static void Assert(bool condition, string name)
        {
            if (condition)
            {
                passed++;
                Console.WriteLine("PASS: " + name);
            }
            else
            {
                failed++;
                Console.Error.WriteLine("FAIL: " + name);
            }
        }

        private static int Main()
        {
            // 1. Valid 0.1.17 runtime JSON with alive PID, version & connectTunnel
            string validJson = "{\"version\":1,\"pid\":1234,\"port\":3773,\"origin\":\"http://127.0.0.1:3773\",\"serverVersion\":\"0.1.17\",\"connectTunnel\":{\"pid\":5678,\"hostname\":\"example.invalid\",\"unreachable\":false}}";
            RuntimeSnapshot aliveSnap = T3Inspector.ParseRuntimeJson(validJson, delegate(int pid) { return pid == 1234; });
            Assert(
                aliveSnap.IsRunning && aliveSnap.Pid == 1234 && aliveSnap.Port == 3773
                && aliveSnap.Origin == "http://127.0.0.1:3773" && aliveSnap.ServerVersion == "0.1.17"
                && aliveSnap.ConnectEnabled && !aliveSnap.ConnectUnreachable,
                "Valid 0.1.17 runtime JSON with alive PID, serverVersion and connectTunnel");

            string unreachableJson = "{\"pid\":1234,\"port\":3773,\"origin\":\"http://127.0.0.1:3773\",\"serverVersion\":\"vv0.1.17\\n\\r\",\"connectTunnel\":{\"unreachable\":true}}";
            RuntimeSnapshot unreachableSnap = T3Inspector.ParseRuntimeJson(unreachableJson, delegate(int pid) { return true; });
            Assert(
                unreachableSnap.ServerVersion == "0.1.17" && unreachableSnap.ConnectEnabled && unreachableSnap.ConnectUnreachable,
                "Sanitizes serverVersion and parses connectTunnel.unreachable=true");

            string badTypesJson = "{\"pid\":1234,\"port\":3773,\"serverVersion\":12345,\"connectTunnel\":\"invalid\"}";
            RuntimeSnapshot badTypesSnap = T3Inspector.ParseRuntimeJson(badTypesJson, delegate(int pid) { return true; });
            Assert(
                badTypesSnap.ServerVersion == null && !badTypesSnap.ConnectEnabled && !badTypesSnap.ConnectUnreachable,
                "Rejects non-string serverVersion and non-object connectTunnel");

            Assert(T3Inspector.SanitizeServerVersion(new string('9', 40)).Length == 24, "Caps overlong serverVersion to 24 chars");

            // 2. Counterexample: valid JSON but dead PID
            RuntimeSnapshot deadSnap = T3Inspector.ParseRuntimeJson(validJson, delegate(int pid) { return false; });
            Assert(!deadSnap.IsRunning && deadSnap.Pid == 1234, "Dead PID marks IsRunning=false");

            // 3. Counterexample: malformed / empty JSON
            RuntimeSnapshot badJsonSnap = T3Inspector.ParseRuntimeJson("{broken json", delegate(int pid) { return true; });
            Assert(!badJsonSnap.IsRunning && badJsonSnap.Port == 0 && !string.IsNullOrEmpty(badJsonSnap.ErrorMessage), "Malformed JSON handled safely");
            RuntimeSnapshot emptySnap = T3Inspector.ParseRuntimeJson("", delegate(int pid) { return true; });
            Assert(!emptySnap.IsRunning && emptySnap.Origin == null, "Empty JSON handled safely");

            // 4. Counterexample: unsafe origin & out-of-range port
            string unsafeJson = "{\"pid\":1234,\"port\":99999,\"origin\":\"file:///C:/Windows/System32/cmd.exe\"}";
            RuntimeSnapshot unsafeSnap = T3Inspector.ParseRuntimeJson(unsafeJson, delegate(int pid) { return true; });
            Assert(unsafeSnap.Port == 0 && unsafeSnap.Origin == null, "Unsafe origin and invalid port rejected");
            Assert(!T3Inspector.IsSafeHttpUrl("javascript:alert(1)"), "Rejects javascript: URL");
            Assert(T3Inspector.IsSafeHttpUrl("https://example.com:3773"), "Accepts https URL");

            // 5. Service status parsing
            Assert(T3Inspector.ParseServiceStatusOutput("T3 Code service\n  Status: not installed\n") == ServiceInstallState.NotInstalled, "Parses not installed status");
            Assert(T3Inspector.ParseServiceStatusOutput("T3 Code service\n  Status: installed (running)\n") == ServiceInstallState.Installed, "Parses installed status");
            Assert(T3Inspector.ParseServiceStatusOutput("unexpected output") == ServiceInstallState.Unknown, "Parses unknown status");

            // 6. 4-state status menu text & NotifyIcon tooltip 63-char limit
            string statusBoth = T3Inspector.BuildStatusMenuText(aliveSnap, true);
            Assert(statusBoth.Contains("运行中") && statusBoth.Contains("v0.1.17") && statusBoth.Contains("3773") && statusBoth.Contains("Connect 已启用"), "Status text shows version, port and Connect for desktop+server");
            string statusUnreach = T3Inspector.BuildStatusMenuText(unreachableSnap, true);
            Assert(statusUnreach.Contains("Connect 不可达"), "Status text shows Connect unreachable");
            string statusDesktopOnly = T3Inspector.BuildStatusMenuText(deadSnap, true);
            Assert(statusDesktopOnly.Contains("桌面端运行中") && statusDesktopOnly.Contains("无本地服务"), "Status text handles WSL-only / remote desktop mode");
            string statusServerOnly = T3Inspector.BuildStatusMenuText(aliveSnap, false);
            Assert(statusServerOnly.Contains("本地服务运行中") && statusServerOnly.Contains("3773"), "Status text handles headless server-only mode");
            Assert(T3Inspector.BuildStatusMenuText(deadSnap, false).Contains("未运行"), "Status text shows not running when both stopped");

            string longText = new string('A', 120);
            string truncated = T3Inspector.TruncateTooltip(longText);
            Assert(truncated.Length == T3Inspector.MaxNotifyIconTooltipLength, "Truncates long tooltip to 63 chars");
            string tipBoth = T3Inspector.BuildTooltipText(aliveSnap, true);
            string tipDesktopOnly = T3Inspector.BuildTooltipText(deadSnap, true);
            string tipServerOnly = T3Inspector.BuildTooltipText(aliveSnap, false);
            string tipStopped = T3Inspector.BuildTooltipText(deadSnap, false);
            Assert(tipBoth.Length <= 63 && tipBoth.Contains("3773"), "Tooltip desktop+server fits 63 chars");
            Assert(tipDesktopOnly.Length <= 63 && tipDesktopOnly.Contains("无本地服务"), "Tooltip desktop-only fits 63 chars");
            Assert(tipServerOnly.Length <= 63 && tipServerOnly.Contains("3773"), "Tooltip server-only fits 63 chars");
            Assert(tipStopped.Length <= 63 && tipStopped.Contains("未运行"), "Tooltip stopped fits 63 chars");

            // 7. Launch argument, process name & executable path validation
            Assert(T3Inspector.HasLaunchArgument(new string[] { "--launch" }), "Detects --launch argument");
            Assert(T3Inspector.HasLaunchArgument(new string[] { "--foo", "-LAUNCH" }), "Detects case-insensitive -launch argument");
            Assert(!T3Inspector.HasLaunchArgument(null), "Handles null args safely");
            Assert(!T3Inspector.HasLaunchArgument(new string[] { "launch", "--other" }), "Rejects non-flag launch argument");
            Assert(T3Inspector.IsT3DesktopProcessName("T3 Code (Beta)"), "Matches T3 Code (Beta) process name");
            Assert(T3Inspector.IsT3DesktopProcessName("T3 Code (Nightly)"), "Matches T3 Code (Nightly) process name");
            Assert(T3Inspector.IsT3DesktopProcessName("T3 Code"), "Matches T3 Code process name");
            Assert(!T3Inspector.IsT3DesktopProcessName("T3CodeTray"), "Does not confuse T3CodeTray with desktop process");
            Assert(!T3Inspector.IsT3DesktopProcessName("explorer"), "Rejects unrelated process name");
            Assert(T3Inspector.IsT3DesktopExecutablePath(@"C:\Apps\T3 Code (Beta).exe"), "Accepts official T3 Code Beta exe path");
            Assert(T3Inspector.IsT3DesktopExecutablePath(@"C:\Apps\T3 Code.exe"), "Accepts official T3 Code Stable exe path");
            Assert(T3Inspector.IsOfficialT3ChannelExecutablePath(@"C:\Apps\T3 Code (Nightly).exe", @"C:\Apps"), "Accepts official Nightly exe in trusted directory");
            Assert(!T3Inspector.IsOfficialT3ChannelExecutablePath(@"C:\Tools\T3 Code Custom.exe"), "Rejects non-official custom T3 Code launcher name");
            Assert(!T3Inspector.IsOfficialT3ChannelExecutablePath(@"C:\Untrusted\T3 Code.exe", @"C:\Apps"), "Rejects official channel name outside trusted/default directory");
            Assert(!T3Inspector.IsOfficialT3ChannelExecutablePath(@"C:\Untrusted\T3 Code.exe", null, true), "Rejects official channel name outside default dir when trustedDir is null and required");
            Assert(!T3Inspector.IsManagedShortcutTarget(@"D:\OtherInstall\T3CodeTray.exe", @"C:\Main\T3CodeTray.exe"), "Does not claim another installation's T3CodeTray.exe as managed");
            Assert(T3Inspector.IsManagedShortcutTarget(@"C:\Main\T3CodeTray.exe", @"C:\Main\T3CodeTray.exe"), "Claims own exact T3CodeTray.exe as managed");
            Assert(!T3Inspector.IsT3DesktopExecutablePath(@"C:\Apps\Uninstall T3 Code (Beta).exe"), "Rejects uninstaller exe path");
            Assert(!T3Inspector.IsT3DesktopExecutablePath(@"C:\Apps\T3CodeTray.exe"), "Rejects T3CodeTray exe path");
            Assert(!T3Inspector.IsT3DesktopExecutablePath(@"C:\Windows\notepad.exe"), "Rejects unrelated exe path");

            // 8. Window classification (0.1.17 main window vs PiP / Splash / Snapshot / Error dialog)
            int mainStyle = 0x14C70000;
            int mainExStyle = 0x00200100;
            Assert(T3Inspector.IsT3MainWindowCandidate("Chrome_WidgetWin_1", false, "t3code-tray / Thread", mainStyle, mainExStyle), "Accepts real T3 Code 0.1.17 main window");
            Assert(!T3Inspector.IsT3MainWindowCandidate("Chrome_WidgetWin_1", false, "Preview · localhost", 0x14C40000, T3Inspector.WS_EX_TOPMOST), "Rejects Picture-in-Picture preview window");
            Assert(!T3Inspector.IsT3MainWindowCandidate("Chrome_WidgetWin_1", false, "T3 Code (Beta)", 0x14000000, 0), "Rejects frameless non-minimizable Splash window");
            Assert(!T3Inspector.IsT3MainWindowCandidate("Chrome_WidgetWin_1", false, "T3 Code Snapshot Animation", 0x14000000, T3Inspector.WS_EX_TOPMOST | T3Inspector.WS_EX_NOACTIVATE), "Rejects Snapshot Animation overlay");
            Assert(!T3Inspector.IsT3MainWindowCandidate("Chrome_WidgetWin_1", false, "Tool Window", mainStyle, T3Inspector.WS_EX_TOOLWINDOW), "Rejects WS_EX_TOOLWINDOW");
            Assert(!T3Inspector.IsT3MainWindowCandidate("Chrome_WidgetWin_1", true, "Owned Window", mainStyle, mainExStyle), "Rejects owned window");
            Assert(!T3Inspector.IsT3MainWindowCandidate("Chrome_WidgetWin_1", false, "", mainStyle, mainExStyle), "Rejects empty-title window");
            Assert(!T3Inspector.IsT3MainWindowCandidate("Chrome_WidgetWin_0", false, "Hidden Helper", mainStyle, mainExStyle), "Rejects non-Chrome_WidgetWin_1 class");
            Assert(!T3Inspector.IsT3MainWindowCandidate("Chrome_WidgetWin_1", false, "Child", mainStyle | T3Inspector.WS_CHILD, mainExStyle), "Rejects WS_CHILD window");

            // 9. Close-button hit-test & top-right zone checks (DPI & negative multi-monitor coordinates)
            Assert(T3Inspector.IsPointInTopRightCloseZone(1260, 18, 100, 0, 1280, 800, 1.0), "Accepts top-right close button point at 100% DPI");
            Assert(T3Inspector.IsPointInTopRightCloseZone(1540, 24, 0, -8, 1600, 900, 1.25), "Accepts maximized window top-right point at 125% DPI");
            Assert(T3Inspector.IsPointInTopRightCloseZone(-20, 18, -1200, 0, 0, 800, 1.0), "Accepts left-monitor negative coordinate close button");
            Assert(!T3Inspector.IsPointInTopRightCloseZone(600, 400, 100, 0, 1280, 800, 1.0), "Rejects center client area point");
            Assert(!T3Inspector.IsPointInTopRightCloseZone(1260, 200, 100, 0, 1280, 800, 1.0), "Rejects right edge below titlebar");
            Assert(!T3Inspector.IsPointInTopRightCloseZone(1150, 18, 100, 0, 1280, 800, 1.0), "Rejects point left of top-right close zone");
            Assert(!T3Inspector.IsPointInTopRightCloseZone(10, 10, 100, 100, 50, 50, 1.0), "Rejects invalid window rectangle");
            Assert(T3Inspector.ShouldInterceptCloseHitTest(T3Inspector.HitTestClose, true, false), "Intercepts HTCLOSE when enabled without Shift");
            Assert(!T3Inspector.ShouldInterceptCloseHitTest(T3Inspector.HitTestClose, false, false), "Skips HTCLOSE when disabled");
            Assert(!T3Inspector.ShouldInterceptCloseHitTest(T3Inspector.HitTestClose, true, true), "Skips HTCLOSE when Shift bypass key is held");
            Assert(!T3Inspector.ShouldInterceptCloseHitTest(9, true, false), "Does not intercept HTMAXBUTTON");
            Assert(!T3Inspector.ShouldInterceptCloseHitTest(1, true, false), "Does not intercept HTCLIENT");

            // 10. AutoStartMode command building & parsing
            string fakeExe = @"D:\Tools\T3CodeTray.exe";
            Assert(T3Inspector.BuildAutoStartCommand(fakeExe, AutoStartMode.Disabled) == null, "Disabled auto-start builds null command");
            Assert(T3Inspector.BuildAutoStartCommand(fakeExe, AutoStartMode.TrayOnly) == "\"D:\\Tools\\T3CodeTray.exe\"", "TrayOnly auto-start builds quoted exe command");
            Assert(T3Inspector.BuildAutoStartCommand(fakeExe, AutoStartMode.TrayAndT3Code) == "\"D:\\Tools\\T3CodeTray.exe\" --launch", "TrayAndT3Code auto-start builds --launch command");
            Assert(T3Inspector.ParseAutoStartCommand("\"D:\\Tools\\T3CodeTray.exe\"", fakeExe) == AutoStartMode.TrayOnly, "Parses TrayOnly auto-start command");
            Assert(T3Inspector.ParseAutoStartCommand("\"D:\\Tools\\T3CodeTray.exe\" --launch", fakeExe) == AutoStartMode.TrayAndT3Code, "Parses TrayAndT3Code auto-start command");
            Assert(T3Inspector.ParseAutoStartCommand("D:\\tools\\t3codetray.exe -LAUNCH", fakeExe) == AutoStartMode.TrayAndT3Code, "Parses unquoted case-insensitive auto-start command");
            Assert(T3Inspector.ParseAutoStartCommand("\"D:\\Other\\App.exe\" --launch", fakeExe) == AutoStartMode.Disabled, "Rejects different executable path in auto-start");
            Assert(T3Inspector.ParseAutoStartCommand("\"D:\\Tools\\T3CodeTray.exe", fakeExe) == AutoStartMode.Disabled, "Rejects malformed unclosed quote in auto-start");
            Assert(T3Inspector.ParseAutoStartCommand("", fakeExe) == AutoStartMode.Disabled, "Handles empty auto-start command safely");

            // 11. Multi-channel ResolveDesktopExePath priority & running-process override
            string chanDir = Path.Combine(Path.GetTempPath(), "t3code_tray_chan_test_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(chanDir);
            try
            {
                string alphaExe = Path.Combine(chanDir, "T3 Code (Alpha).exe");
                string nightlyExe = Path.Combine(chanDir, "T3 Code (Nightly).exe");
                string betaExe = Path.Combine(chanDir, "T3 Code (Beta).exe");
                string stableExe = Path.Combine(chanDir, "T3 Code.exe");
                File.WriteAllText(alphaExe, "a");
                Assert(T3Inspector.ResolveDesktopExePath(null, chanDir) == alphaExe, "Finds Alpha channel when only Alpha exists");
                File.WriteAllText(nightlyExe, "n");
                Assert(T3Inspector.ResolveDesktopExePath(null, chanDir) == nightlyExe, "Prefers Nightly over Alpha");
                File.WriteAllText(betaExe, "b");
                Assert(T3Inspector.ResolveDesktopExePath(null, chanDir) == betaExe, "Prefers Beta over Nightly");
                File.WriteAllText(stableExe, "s");
                Assert(T3Inspector.ResolveDesktopExePath(null, chanDir) == stableExe, "Prefers Stable over Beta");
                Assert(T3Inspector.ResolveDesktopExePath(nightlyExe, chanDir) == nightlyExe, "Prefers actually running channel over disk fallback");
            }
            finally
            {
                try { Directory.Delete(chanDir, true); } catch { }
            }

            // 12. C# shortcut bind, backup-first atomicity, self-healing, explicit-unbind respect & corrupted backup refusal
            string tempDir = Path.Combine(Path.GetTempPath(), "t3code_tray_cs_test_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDir);
            try
            {
                string tempTrayExe = Path.Combine(tempDir, "T3CodeTray.exe");
                File.WriteAllText(tempTrayExe, "stub");
                string tempLnk1 = Path.Combine(tempDir, "T3 Code (Beta) Desktop.lnk");
                string tempLnk2 = Path.Combine(tempDir, "T3 Code (Beta) StartMenu.lnk");
                string tempBackup = Path.Combine(tempDir, "backup.json");
                string origTarget = @"C:\Users\Example\AppData\Local\Programs\t3code\T3 Code (Beta).exe";
                string newChannelTarget = @"C:\Users\Example\AppData\Local\Programs\t3code\T3 Code.exe";
                CreateTempShortcut(tempLnk1, origTarget, "", origTarget + ",0");
                CreateTempShortcut(tempLnk2, origTarget, "", origTarget + ",0");

                // Counterexample: failing on missing 2nd shortcut must NOT mutate 1st shortcut
                bool failedBeforeMutation = false;
                try
                {
                    T3Inspector.BindShortcuts(tempTrayExe, new string[] { tempLnk1, Path.Combine(tempDir, "missing.lnk") }, tempBackup);
                }
                catch (FileNotFoundException)
                {
                    failedBeforeMutation = true;
                }
                Assert(failedBeforeMutation && !T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk1 }), "BindShortcuts validates all shortcuts before mutating any .lnk");

                Assert(T3Inspector.GetShortcutBindingStatus(tempTrayExe, new string[] { tempLnk1, tempLnk2 }) == ShortcutBindingStatus.None, "Unbound shortcuts report None");
                int bound1 = T3Inspector.BindShortcuts(tempTrayExe, new string[] { tempLnk1, tempLnk2 }, tempBackup);
                Assert(bound1 == 2 && T3Inspector.GetShortcutBindingStatus(tempTrayExe, new string[] { tempLnk1, tempLnk2 }) == ShortcutBindingStatus.All, "C# BindShortcuts binds both shortcuts");

                // Simulate T3 Code auto-update resetting Start Menu shortcut to official T3 Code.exe
                CreateTempShortcut(tempLnk2, newChannelTarget, "", newChannelTarget + ",0");
                Assert(T3Inspector.GetShortcutBindingStatus(tempTrayExe, new string[] { tempLnk1, tempLnk2 }) == ShortcutBindingStatus.Partial, "Detects Partial binding after T3 auto-update reset");

                int repaired = T3Inspector.RepairResetShortcutsIfNeeded(tempTrayExe, tempBackup);
                Assert(repaired == 1 && T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk1, tempLnk2 }), "Self-healing repairs reset Start Menu shortcut cleanly");

                // Counterexample (B3): user manually changes shortcut to custom "T3 Code Custom.exe" -> self-heal must NOT hijack it
                CreateTempShortcut(tempLnk2, @"C:\Tools\T3 Code Custom.exe", "", @"C:\Windows\System32\notepad.exe,0");
                int repairedCustomT3 = T3Inspector.RepairResetShortcutsIfNeeded(tempTrayExe, tempBackup);
                Assert(repairedCustomT3 == 0 && !T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk2 }), "Self-healing never hijacks custom 'T3 Code Custom.exe' launcher");

                // Counterexample (B6): full restore clears ManagedShortcuts so re-binding only Lnk1 does NOT re-enable auto-repair on Lnk2
                CreateTempShortcut(tempLnk2, origTarget, "", origTarget + ",0");
                T3Inspector.BindShortcuts(tempTrayExe, new string[] { tempLnk1, tempLnk2 }, tempBackup);
                int restoredFull = T3Inspector.RestoreShortcuts(null, tempBackup);
                Assert(restoredFull == 2, "Full RestoreShortcuts(null) restores both shortcuts");
                T3Inspector.BindShortcuts(tempTrayExe, new string[] { tempLnk1 }, tempBackup);
                int repairedLnk2AfterRebindLnk1 = T3Inspector.RepairResetShortcutsIfNeeded(tempTrayExe, tempBackup, new string[] { tempLnk2 });
                Assert(repairedLnk2AfterRebindLnk1 == 0 && !T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk2 }), "Full restore clears managed list and additionalShortcutPaths cannot bypass state");

                // Counterexample (B4): binding Install B preserves Install A's auto-repair state independently
                string otherTrayExe = Path.Combine(tempDir, "OtherTray", "T3CodeTray.exe");
                Directory.CreateDirectory(Path.GetDirectoryName(otherTrayExe));
                File.WriteAllText(otherTrayExe, "stubB");
                T3Inspector.BindShortcuts(otherTrayExe, new string[] { tempLnk2 }, tempBackup);
                CreateTempShortcut(tempLnk1, origTarget, "", origTarget + ",0");
                int repairedInstallA = T3Inspector.RepairResetShortcutsIfNeeded(tempTrayExe, tempBackup);
                Assert(repairedInstallA == 1 && T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk1 }), "Per-install state preserves Install A auto-repair after Install B binds another shortcut");

                // Counterexample (B5): scoped RestoreShortcuts(expectedTrayExePath) skips shortcut owned by Install B
                int restoredOnlyA = T3Inspector.RestoreShortcuts(new string[] { tempLnk1, tempLnk2 }, tempBackup, tempTrayExe);
                Assert(restoredOnlyA == 1 && !T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk1 }) && T3Inspector.AreShortcutsBound(otherTrayExe, new string[] { tempLnk2 }), "Scoped RestoreShortcuts restores only shortcuts owned by Install A");

                // Re-bind both, then explicitly restore -> self-healing must respect explicit unbind!
                CreateTempShortcut(tempLnk2, origTarget, "", origTarget + ",0");
                T3Inspector.BindShortcuts(tempTrayExe, new string[] { tempLnk1, tempLnk2 }, tempBackup);
                int restored = T3Inspector.RestoreShortcuts(new string[] { tempLnk1, tempLnk2 }, tempBackup);
                Assert(restored == 2 && !T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk1, tempLnk2 }), "C# RestoreShortcuts restores both shortcuts cleanly");
                int repairedAfterUnbind = T3Inspector.RepairResetShortcutsIfNeeded(tempTrayExe, tempBackup);
                Assert(repairedAfterUnbind == 0 && !T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk1, tempLnk2 }), "Self-healing does NOT fight explicit user restore");

                // Legacy v0.4.x migration counterexample: no state file & zero bound -> must NOT resurrect
                string statePath = T3Inspector.ResolveShortcutStatePath(tempBackup);
                if (File.Exists(statePath)) File.Delete(statePath);
                int repairedLegacyUnbound = T3Inspector.RepairResetShortcutsIfNeeded(tempTrayExe, tempBackup);
                Assert(repairedLegacyUnbound == 0, "Legacy backup without state file and zero active bindings does NOT resurrect");

                // Legacy v0.4.x partial-reset migration: no state file, 1 bound + 1 reset to official T3 -> repairs reset one
                CreateTempShortcut(tempLnk1, tempTrayExe, "--launch", origTarget + ",0");
                int repairedLegacyPartial = T3Inspector.RepairResetShortcutsIfNeeded(tempTrayExe, tempBackup);
                Assert(repairedLegacyPartial == 1 && T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk1, tempLnk2 }), "Legacy partial-reset repairs Start Menu and persists state");

                // Counterexample (B1): corrupted/malformed schema backups must throw and NEVER overwrite backup file
                string[] badBackups = new string[]
                {
                    "{not valid json",
                    "123",
                    "{\"C:\\\\Temp\\\\A.lnk\":null}",
                    "{\"C:\\\\Temp\\\\A.lnk\":{}}",
                    "{\"C:\\\\Temp\\\\A.lnk\":{\"TargetPath\":123}}",
                    "{\"C:\\\\Temp\\\\A.lnk\":{\"TargetPath\":\"C:\\\\Apps\\\\T3 Code.exe\",\"Arguments\":null}}",
                    "{\"C:\\\\Temp\\\\A.lnk\":{\"TargetPath\":\"C:\\\\Apps\\\\T3CodeTray.exe\"}}"
                };
                for (int bi = 0; bi < badBackups.Length; bi++)
                {
                    string badPath = Path.Combine(tempDir, "bad_backup_" + bi + ".json");
                    File.WriteAllText(badPath, badBackups[bi]);
                    bool threwBad = false;
                    try
                    {
                        T3Inspector.BindShortcuts(tempTrayExe, new string[] { tempLnk1 }, badPath);
                    }
                    catch (InvalidOperationException)
                    {
                        threwBad = true;
                    }
                    Assert(threwBad && File.ReadAllText(badPath) == badBackups[bi], "Strict backup validation rejects malformed schema #" + bi + " without overwriting");
                }

                // Counterexample (B1): shortcut already pointing to tray with NO backup entry must throw
                string emptyBackupDir = Path.Combine(tempDir, "nobackup");
                Directory.CreateDirectory(emptyBackupDir);
                bool threwNoOrig = false;
                try
                {
                    T3Inspector.BindShortcuts(tempTrayExe, new string[] { tempLnk1 }, Path.Combine(emptyBackupDir, "fresh.json"));
                }
                catch (InvalidOperationException)
                {
                    threwNoOrig = true;
                }
                Assert(threwNoOrig, "Refuses binding shortcut already pointing to T3CodeTray.exe when original backup is missing");

                bool threwOnMissingBackup = false;
                try
                {
                    T3Inspector.RestoreShortcuts(new string[] { tempLnk1 }, Path.Combine(tempDir, "missing.json"));
                }
                catch (InvalidOperationException)
                {
                    threwOnMissingBackup = true;
                }
                Assert(threwOnMissingBackup, "C# RestoreShortcuts throws cleanly when backup is missing");
            }
            finally
            {
                try { Directory.Delete(tempDir, true); } catch { }
            }

            // 13. Host inspection must never throw
            RuntimeSnapshot liveSnap = T3Inspector.InspectCurrent(false);
            Assert(liveSnap != null, "InspectCurrent returns non-null snapshot safely on any host");

            Console.WriteLine(string.Format("Summary: {0} passed, {1} failed", passed, failed));
            return failed == 0 ? 0 : 1;
        }

        private static void CreateTempShortcut(string lnkPath, string target, string args, string icon)
        {
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            object shell = null;
            object sc = null;
            try
            {
                shell = Activator.CreateInstance(shellType);
                sc = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { lnkPath });
                Type scType = sc.GetType();
                scType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, sc, new object[] { target });
                scType.InvokeMember("Arguments", BindingFlags.SetProperty, null, sc, new object[] { args });
                scType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, sc, new object[] { icon });
                scType.InvokeMember("Save", BindingFlags.InvokeMethod, null, sc, null);
            }
            finally
            {
                if (sc != null && Marshal.IsComObject(sc)) Marshal.FinalReleaseComObject(sc);
                if (shell != null && Marshal.IsComObject(shell)) Marshal.FinalReleaseComObject(shell);
            }
        }
    }
}
