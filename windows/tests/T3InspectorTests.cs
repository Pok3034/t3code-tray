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
            // 1. Valid runtime JSON with alive PID
            string validJson = "{\"version\":1,\"pid\":1234,\"port\":3773,\"origin\":\"http://127.0.0.1:3773\",\"serverVersion\":\"0.1.14\"}";
            RuntimeSnapshot aliveSnap = T3Inspector.ParseRuntimeJson(validJson, delegate(int pid) { return pid == 1234; });
            Assert(aliveSnap.IsRunning && aliveSnap.Pid == 1234 && aliveSnap.Port == 3773 && aliveSnap.Origin == "http://127.0.0.1:3773", "Valid runtime JSON with alive PID");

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

            // 5. Service status parsing (installed, not installed, unknown)
            Assert(T3Inspector.ParseServiceStatusOutput("T3 Code service\n  Status: not installed\n") == ServiceInstallState.NotInstalled, "Parses not installed status");
            Assert(T3Inspector.ParseServiceStatusOutput("T3 Code service\n  Status: installed (running)\n") == ServiceInstallState.Installed, "Parses installed status");
            Assert(T3Inspector.ParseServiceStatusOutput("unexpected output") == ServiceInstallState.Unknown, "Parses unknown status");

            // 6. NotifyIcon tooltip 63-char limit
            string longText = new string('A', 120);
            string truncated = T3Inspector.TruncateTooltip(longText);
            Assert(truncated.Length == T3Inspector.MaxNotifyIconTooltipLength, "Truncates long tooltip to 63 chars");
            string builtTip = T3Inspector.BuildTooltipText(aliveSnap);
            Assert(builtTip.Length <= T3Inspector.MaxNotifyIconTooltipLength && builtTip.Contains("3773"), "Built tooltip fits within 63 chars and shows port");

            // 7. Launch argument & desktop process name matching (including counterexamples)
            Assert(T3Inspector.HasLaunchArgument(new string[] { "--launch" }), "Detects --launch argument");
            Assert(T3Inspector.HasLaunchArgument(new string[] { "--foo", "-LAUNCH" }), "Detects case-insensitive -launch argument");
            Assert(!T3Inspector.HasLaunchArgument(null), "Handles null args safely");
            Assert(!T3Inspector.HasLaunchArgument(new string[] { "launch", "--other" }), "Rejects non-flag launch argument");
            Assert(T3Inspector.IsT3DesktopProcessName("T3 Code (Beta)"), "Matches T3 Code (Beta) process name");
            Assert(T3Inspector.IsT3DesktopProcessName("T3 Code"), "Matches T3 Code process name");
            Assert(!T3Inspector.IsT3DesktopProcessName("T3CodeTray"), "Does not confuse T3CodeTray with desktop process");
            Assert(!T3Inspector.IsT3DesktopProcessName("explorer"), "Rejects unrelated process name");

            // 8. Close-button hit-test & top-right zone checks (including DPI scaling & counterexamples)
            Assert(T3Inspector.IsPointInTopRightCloseZone(1260, 18, 100, 0, 1280, 800, 1.0), "Accepts top-right close button point at 100% DPI");
            Assert(T3Inspector.IsPointInTopRightCloseZone(1540, 24, 0, -8, 1600, 900, 1.25), "Accepts maximized window top-right point at 125% DPI");
            Assert(!T3Inspector.IsPointInTopRightCloseZone(600, 400, 100, 0, 1280, 800, 1.0), "Rejects center client area point");
            Assert(!T3Inspector.IsPointInTopRightCloseZone(1260, 200, 100, 0, 1280, 800, 1.0), "Rejects right edge below titlebar");
            Assert(!T3Inspector.IsPointInTopRightCloseZone(1150, 18, 100, 0, 1280, 800, 1.0), "Rejects point left of top-right close zone");
            Assert(!T3Inspector.IsPointInTopRightCloseZone(10, 10, 100, 100, 50, 50, 1.0), "Rejects invalid window rectangle");
            Assert(T3Inspector.ShouldInterceptCloseHitTest(T3Inspector.HitTestClose, true, false), "Intercepts HTCLOSE when enabled without Shift");
            Assert(!T3Inspector.ShouldInterceptCloseHitTest(T3Inspector.HitTestClose, false, false), "Skips HTCLOSE when disabled");
            Assert(!T3Inspector.ShouldInterceptCloseHitTest(T3Inspector.HitTestClose, true, true), "Skips HTCLOSE when Shift bypass key is held");
            Assert(!T3Inspector.ShouldInterceptCloseHitTest(9, true, false), "Does not intercept HTMAXBUTTON");
            Assert(!T3Inspector.ShouldInterceptCloseHitTest(1, true, false), "Does not intercept HTCLIENT");

            // 9. AutoStartMode command building & parsing (including counterexamples)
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

            // 10. C# native shortcut bind, idempotency, restore, and counterexample in isolated temp directory
            string tempDir = Path.Combine(Path.GetTempPath(), "t3code_tray_cs_test_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDir);
            try
            {
                string tempTrayExe = Path.Combine(tempDir, "T3CodeTray.exe");
                File.WriteAllText(tempTrayExe, "stub");
                string tempLnk = Path.Combine(tempDir, "T3 Code (Beta).lnk");
                string tempBackup = Path.Combine(tempDir, "backup.json");
                string origTarget = @"C:\Users\Example\AppData\Local\Programs\t3code\T3 Code (Beta).exe";
                CreateTempShortcut(tempLnk, origTarget, "", origTarget + ",0");

                Assert(!T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk }), "Unbound shortcut reports AreShortcutsBound=false");
                int bound1 = T3Inspector.BindShortcuts(tempTrayExe, new string[] { tempLnk }, tempBackup);
                Assert(bound1 == 1 && T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk }), "C# BindShortcuts binds shortcut and reports true");

                // Counterexample: repeat bind must not corrupt backup
                int bound2 = T3Inspector.BindShortcuts(tempTrayExe, new string[] { tempLnk }, tempBackup);
                Assert(bound2 == 1 && T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk }), "C# repeat BindShortcuts stays bound");

                int restored = T3Inspector.RestoreShortcuts(new string[] { tempLnk }, tempBackup);
                Assert(restored == 1 && !T3Inspector.AreShortcutsBound(tempTrayExe, new string[] { tempLnk }), "C# RestoreShortcuts restores original shortcut cleanly");

                bool threwOnMissingBackup = false;
                try
                {
                    T3Inspector.RestoreShortcuts(new string[] { tempLnk }, Path.Combine(tempDir, "missing.json"));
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

            // 11. Host inspection must never throw (even on clean CI runners without T3 Code installed)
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
