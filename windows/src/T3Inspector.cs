using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Web.Script.Serialization;
using Microsoft.Win32;

namespace T3CodeTray
{
    public enum AutoStartMode
    {
        Disabled,
        TrayOnly,
        TrayAndT3Code
    }

    public sealed class ShortcutBackupEntry
    {
        public string TargetPath { get; set; }
        public string Arguments { get; set; }
        public string WorkingDirectory { get; set; }
        public string IconLocation { get; set; }
        public string Description { get; set; }
    }

    public enum ServiceInstallState
    {
        Unknown,
        Installed,
        NotInstalled
    }

    public sealed class RuntimeSnapshot
    {
        public bool IsRunning { get; set; }
        public int Pid { get; set; }
        public int Port { get; set; }
        public string Origin { get; set; }
        public string ServerVersion { get; set; }
        public ServiceInstallState ServiceState { get; set; }
        public string CliPath { get; set; }
        public string DesktopExePath { get; set; }
        public string ErrorMessage { get; set; }
    }

    public sealed class CommandResult
    {
        public int ExitCode { get; set; }
        public string StdOut { get; set; }
        public string StdErr { get; set; }
        public bool TimedOut { get; set; }
    }

    public static class T3Inspector
    {
        public const string StartupRegistryPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
        public const string StartupValueName = "T3CodeTray";
        public const int MaxNotifyIconTooltipLength = 63;
        public const int HitTestClose = 20;

        public static string ResolveT3Home()
        {
            string envHome = Environment.GetEnvironmentVariable("T3CODE_HOME");
            if (!string.IsNullOrWhiteSpace(envHome))
            {
                return envHome.Trim();
            }

            string userProfile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            return Path.Combine(userProfile, ".t3");
        }

        public static string ResolveRuntimeJsonPath(string t3Home)
        {
            return Path.Combine(t3Home, "userdata", "server-runtime.json");
        }

        public static string ResolveCliPath(string t3Home)
        {
            string candidate = Path.Combine(t3Home, "bin", "t3.cmd");
            if (File.Exists(candidate))
            {
                return candidate;
            }
            return null;
        }

        public static string ResolveDesktopExePath()
        {
            string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string dir = Path.Combine(localAppData, "Programs", "t3code");
            if (!Directory.Exists(dir))
            {
                return null;
            }

            string betaPath = Path.Combine(dir, "T3 Code (Beta).exe");
            if (File.Exists(betaPath))
            {
                return betaPath;
            }

            string stablePath = Path.Combine(dir, "T3 Code.exe");
            if (File.Exists(stablePath))
            {
                return stablePath;
            }

            string[] matches = Directory.GetFiles(dir, "T3 Code*.exe", SearchOption.TopDirectoryOnly);
            foreach (string match in matches)
            {
                string fileName = Path.GetFileName(match);
                if (fileName != null && !fileName.StartsWith("Uninstall", StringComparison.OrdinalIgnoreCase))
                {
                    return match;
                }
            }

            return null;
        }

        public static RuntimeSnapshot ParseRuntimeJson(string json, Func<int, bool> isPidAlive)
        {
            RuntimeSnapshot snapshot = new RuntimeSnapshot();
            if (string.IsNullOrWhiteSpace(json))
            {
                return snapshot;
            }

            try
            {
                JavaScriptSerializer serializer = new JavaScriptSerializer();
                Dictionary<string, object> dict = serializer.Deserialize<Dictionary<string, object>>(json);
                if (dict == null)
                {
                    return snapshot;
                }

                int pid = ReadInt(dict, "pid");
                int port = ReadInt(dict, "port");
                string origin = ReadString(dict, "origin");
                string serverVersion = ReadString(dict, "serverVersion");

                snapshot.Pid = pid;
                snapshot.Port = port > 0 && port <= 65535 ? port : 0;
                snapshot.Origin = IsSafeHttpUrl(origin) ? origin : null;
                snapshot.ServerVersion = serverVersion;
                snapshot.IsRunning = pid > 0 && isPidAlive != null && isPidAlive(pid);
            }
            catch (Exception ex)
            {
                snapshot.ErrorMessage = ex.Message;
            }

            return snapshot;
        }

        public static ServiceInstallState ParseServiceStatusOutput(string output)
        {
            if (string.IsNullOrWhiteSpace(output))
            {
                return ServiceInstallState.Unknown;
            }

            string normalized = output.ToLowerInvariant();
            if (normalized.Contains("not installed"))
            {
                return ServiceInstallState.NotInstalled;
            }

            if (normalized.Contains("status:") && (normalized.Contains("installed") || normalized.Contains("running") || normalized.Contains("stopped")))
            {
                return ServiceInstallState.Installed;
            }

            return ServiceInstallState.Unknown;
        }

        public static bool IsSafeHttpUrl(string value)
        {
            if (string.IsNullOrWhiteSpace(value))
            {
                return false;
            }

            Uri uri;
            if (!Uri.TryCreate(value.Trim(), UriKind.Absolute, out uri))
            {
                return false;
            }

            return string.Equals(uri.Scheme, Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase)
                || string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase);
        }

        public static bool HasLaunchArgument(string[] args)
        {
            if (args == null)
            {
                return false;
            }

            foreach (string arg in args)
            {
                if (string.IsNullOrWhiteSpace(arg))
                {
                    continue;
                }

                string normalized = arg.Trim();
                if (string.Equals(normalized, "--launch", StringComparison.OrdinalIgnoreCase)
                    || string.Equals(normalized, "-launch", StringComparison.OrdinalIgnoreCase)
                    || string.Equals(normalized, "/launch", StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }

            return false;
        }

        public static bool IsPointInTopRightCloseZone(int x, int y, int left, int top, int right, int bottom, double dpiScale)
        {
            if (right <= left || bottom <= top)
            {
                return false;
            }

            double scale = dpiScale > 0.5 && dpiScale <= 4.0 ? dpiScale : 1.0;
            int zoneWidth = (int)Math.Ceiling(90.0 * scale);
            int zoneHeight = (int)Math.Ceiling(72.0 * scale);
            int edgeMargin = (int)Math.Ceiling(16.0 * scale);

            return x >= right - zoneWidth
                && x <= right + edgeMargin
                && y >= top - edgeMargin
                && y <= top + zoneHeight;
        }

        public static bool ShouldInterceptCloseHitTest(int hitTestResult, bool interceptEnabled, bool shiftPressed)
        {
            return interceptEnabled && !shiftPressed && hitTestResult == HitTestClose;
        }

        public static bool IsT3DesktopProcessName(string processName)
        {
            if (string.IsNullOrWhiteSpace(processName))
            {
                return false;
            }

            string trimmed = processName.Trim();
            if (string.Equals(trimmed, "T3CodeTray", StringComparison.OrdinalIgnoreCase))
            {
                return false;
            }

            return trimmed.StartsWith("T3 Code", StringComparison.OrdinalIgnoreCase);
        }

        public static string BuildTooltipText(RuntimeSnapshot snapshot)
        {
            bool running = snapshot != null && snapshot.IsRunning;
            string runPart = running
                ? (snapshot.Port > 0 ? string.Format("T3 Code: 运行中 (:{0})", snapshot.Port) : "T3 Code: 运行中")
                : "T3 Code: 未运行";
            string hintPart = running ? "双击切换显示/隐藏窗口" : "双击启动 T3 Code";

            string full = string.Format("{0}\n{1}", runPart, hintPart);
            return TruncateTooltip(full);
        }

        public static string TruncateTooltip(string text)
        {
            if (string.IsNullOrEmpty(text))
            {
                return "T3 Code";
            }

            if (text.Length <= MaxNotifyIconTooltipLength)
            {
                return text;
            }

            return text.Substring(0, MaxNotifyIconTooltipLength - 1) + "…";
        }

        public static bool IsProcessAlive(int pid)
        {
            if (pid <= 0)
            {
                return false;
            }

            try
            {
                using (Process process = Process.GetProcessById(pid))
                {
                    return !process.HasExited;
                }
            }
            catch
            {
                return false;
            }
        }

        public static RuntimeSnapshot InspectCurrent(bool includeServiceStatus)
        {
            string t3Home = ResolveT3Home();
            string runtimePath = ResolveRuntimeJsonPath(t3Home);
            string json = File.Exists(runtimePath) ? ReadFileTextSafe(runtimePath) : null;

            RuntimeSnapshot snapshot = ParseRuntimeJson(json, IsProcessAlive);
            snapshot.CliPath = ResolveCliPath(t3Home);
            snapshot.DesktopExePath = ResolveDesktopExePath();
            snapshot.ServiceState = ServiceInstallState.Unknown;

            if (includeServiceStatus)
            {
                CommandResult res = RunT3Command(snapshot.CliPath, "service status", 10000);
                if (!res.TimedOut)
                {
                    string combined = (res.StdOut ?? "") + "\n" + (res.StdErr ?? "");
                    snapshot.ServiceState = ParseServiceStatusOutput(combined);
                }
            }

            return snapshot;
        }

        public static CommandResult RunT3Command(string cliPath, string arguments, int timeoutMs)
        {
            CommandResult result = new CommandResult { ExitCode = -1, StdOut = "", StdErr = "" };
            string target = string.IsNullOrWhiteSpace(cliPath) ? "t3" : cliPath;

            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = "cmd.exe";
                psi.Arguments = string.Format("/d /c \"\"{0}\" {1}\"", target, arguments);
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                psi.StandardOutputEncoding = Encoding.UTF8;
                psi.StandardErrorEncoding = Encoding.UTF8;

                using (Process proc = Process.Start(psi))
                {
                    if (proc == null)
                    {
                        result.StdErr = "Failed to start t3 command.";
                        return result;
                    }

                    StringBuilder stdout = new StringBuilder();
                    StringBuilder stderr = new StringBuilder();
                    proc.OutputDataReceived += delegate(object s, DataReceivedEventArgs e)
                    {
                        if (e.Data != null) stdout.AppendLine(e.Data);
                    };
                    proc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e)
                    {
                        if (e.Data != null) stderr.AppendLine(e.Data);
                    };

                    proc.BeginOutputReadLine();
                    proc.BeginErrorReadLine();

                    if (!proc.WaitForExit(timeoutMs))
                    {
                        result.TimedOut = true;
                        result.StdErr = "Command timed out.";
                        try { proc.Kill(); } catch { }
                        return result;
                    }

                    proc.WaitForExit();
                    result.ExitCode = proc.ExitCode;
                    result.StdOut = stdout.ToString().Trim();
                    result.StdErr = stderr.ToString().Trim();
                }
            }
            catch (Exception ex)
            {
                result.StdErr = ex.Message;
            }

            return result;
        }

        public static string BuildAutoStartCommand(string exePath, AutoStartMode mode)
        {
            if (mode == AutoStartMode.Disabled || string.IsNullOrWhiteSpace(exePath))
            {
                return null;
            }

            string normalized = exePath.Trim().Trim('"');
            if (mode == AutoStartMode.TrayAndT3Code)
            {
                return string.Format("\"{0}\" --launch", normalized);
            }

            return string.Format("\"{0}\"", normalized);
        }

        public static AutoStartMode ParseAutoStartCommand(string commandValue, string expectedExePath)
        {
            if (string.IsNullOrWhiteSpace(commandValue) || string.IsNullOrWhiteSpace(expectedExePath))
            {
                return AutoStartMode.Disabled;
            }

            string trimmed = commandValue.Trim();
            string configuredExe;
            string restArgs = "";

            if (trimmed.StartsWith("\"", StringComparison.Ordinal))
            {
                int closingQuote = trimmed.IndexOf('"', 1);
                if (closingQuote <= 1)
                {
                    return AutoStartMode.Disabled;
                }
                configuredExe = trimmed.Substring(1, closingQuote - 1).Trim();
                restArgs = trimmed.Substring(closingQuote + 1).Trim();
            }
            else
            {
                int exeIdx = trimmed.IndexOf(".exe", StringComparison.OrdinalIgnoreCase);
                if (exeIdx > 0)
                {
                    configuredExe = trimmed.Substring(0, exeIdx + 4).Trim();
                    restArgs = trimmed.Substring(exeIdx + 4).Trim();
                }
                else
                {
                    configuredExe = trimmed;
                }
            }

            string expectedNorm = expectedExePath.Trim().Trim('"');
            if (!PathsEqual(configuredExe, expectedNorm))
            {
                return AutoStartMode.Disabled;
            }

            string[] tokens = restArgs.Length > 0
                ? restArgs.Split(new char[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries)
                : new string[0];

            return HasLaunchArgument(tokens) ? AutoStartMode.TrayAndT3Code : AutoStartMode.TrayOnly;
        }

        public static AutoStartMode GetAutoStartMode(string exePath)
        {
            if (string.IsNullOrWhiteSpace(exePath))
            {
                return AutoStartMode.Disabled;
            }

            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(StartupRegistryPath, false))
                {
                    if (key == null) return AutoStartMode.Disabled;
                    object val = key.GetValue(StartupValueName);
                    if (val == null) return AutoStartMode.Disabled;
                    return ParseAutoStartCommand(val.ToString(), exePath);
                }
            }
            catch
            {
                return AutoStartMode.Disabled;
            }
        }

        public static void SetAutoStartMode(string exePath, AutoStartMode mode)
        {
            using (RegistryKey key = Registry.CurrentUser.CreateSubKey(StartupRegistryPath))
            {
                if (key == null)
                {
                    throw new InvalidOperationException("Cannot open Windows startup registry key.");
                }

                string command = BuildAutoStartCommand(exePath, mode);
                if (!string.IsNullOrEmpty(command))
                {
                    key.SetValue(StartupValueName, command);
                }
                else
                {
                    key.DeleteValue(StartupValueName, false);
                }
            }
        }

        public static bool IsAutoStartEnabled(string exePath)
        {
            return GetAutoStartMode(exePath) != AutoStartMode.Disabled;
        }

        public static void SetAutoStart(string exePath, bool enabled)
        {
            SetAutoStartMode(exePath, enabled ? AutoStartMode.TrayOnly : AutoStartMode.Disabled);
        }

        public static string ResolveDefaultShortcutBackupPath()
        {
            string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            return Path.Combine(localAppData, "T3CodeTray", "shortcut-backup.json");
        }

        public static string[] FindDefaultT3ShortcutPaths()
        {
            string appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            string[] dirs = new string[]
            {
                Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
                Environment.GetFolderPath(Environment.SpecialFolder.Programs),
                Path.Combine(appData, "Microsoft", "Internet Explorer", "Quick Launch", "User Pinned", "TaskBar")
            };

            List<string> found = new List<string>();
            HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (string dir in dirs)
            {
                if (string.IsNullOrWhiteSpace(dir) || !Directory.Exists(dir))
                {
                    continue;
                }

                try
                {
                    string[] files = Directory.GetFiles(dir, "T3 Code*.lnk", SearchOption.AllDirectories);
                    foreach (string file in files)
                    {
                        if (seen.Add(file))
                        {
                            found.Add(file);
                        }
                    }
                }
                catch
                {
                }
            }

            return found.ToArray();
        }

        public static bool AreShortcutsBound(string trayExePath, string[] shortcutPaths)
        {
            if (string.IsNullOrWhiteSpace(trayExePath) || shortcutPaths == null || shortcutPaths.Length == 0)
            {
                return false;
            }

            int checkedCount = 0;
            foreach (string lnkPath in shortcutPaths)
            {
                if (string.IsNullOrWhiteSpace(lnkPath) || !File.Exists(lnkPath))
                {
                    return false;
                }

                ShortcutBackupEntry entry = ReadShortcutEntry(lnkPath);
                if (entry == null || !PathsEqual(entry.TargetPath, trayExePath))
                {
                    return false;
                }

                string[] argTokens = string.IsNullOrWhiteSpace(entry.Arguments)
                    ? new string[0]
                    : entry.Arguments.Split(new char[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
                if (!HasLaunchArgument(argTokens))
                {
                    return false;
                }

                checkedCount++;
            }

            return checkedCount > 0;
        }

        public static int BindShortcuts(string trayExePath, string[] shortcutPaths, string backupPath)
        {
            if (string.IsNullOrWhiteSpace(trayExePath) || !File.Exists(trayExePath))
            {
                throw new FileNotFoundException("未找到 T3CodeTray.exe。", trayExePath);
            }

            if (shortcutPaths == null || shortcutPaths.Length == 0)
            {
                throw new InvalidOperationException("未在桌面、开始菜单或任务栏找到 T3 Code 快捷方式。");
            }

            string trayFullPath = Path.GetFullPath(trayExePath);
            string trayWorkDir = Path.GetDirectoryName(trayFullPath) ?? "";
            Dictionary<string, ShortcutBackupEntry> backupMap = ReadShortcutBackupMap(backupPath);
            int boundCount = 0;

            foreach (string lnkPath in shortcutPaths)
            {
                if (string.IsNullOrWhiteSpace(lnkPath) || !File.Exists(lnkPath))
                {
                    throw new FileNotFoundException("指定的快捷方式不存在。", lnkPath);
                }

                ShortcutBackupEntry current = ReadShortcutEntry(lnkPath);
                bool alreadyTray = current != null && PathsEqual(current.TargetPath, trayFullPath);

                if (!backupMap.ContainsKey(lnkPath) && !alreadyTray && current != null)
                {
                    backupMap[lnkPath] = current;
                }

                string iconLocation = current != null ? (current.IconLocation ?? "") : "";
                if (string.IsNullOrWhiteSpace(iconLocation) || iconLocation.Trim().StartsWith(",", StringComparison.Ordinal))
                {
                    ShortcutBackupEntry orig;
                    if (backupMap.TryGetValue(lnkPath, out orig) && orig != null && !string.IsNullOrWhiteSpace(orig.TargetPath))
                    {
                        iconLocation = orig.TargetPath + ",0";
                    }
                    else if (current != null && !string.IsNullOrWhiteSpace(current.TargetPath) && !alreadyTray)
                    {
                        iconLocation = current.TargetPath + ",0";
                    }
                    else
                    {
                        iconLocation = trayFullPath + ",0";
                    }
                }

                WriteShortcutEntry(lnkPath, new ShortcutBackupEntry
                {
                    TargetPath = trayFullPath,
                    Arguments = "--launch",
                    WorkingDirectory = trayWorkDir,
                    IconLocation = iconLocation,
                    Description = "启动 T3 Code 与系统托盘图标"
                });

                boundCount++;
            }

            SaveShortcutBackupMap(backupPath, backupMap);
            return boundCount;
        }

        public static int RestoreShortcuts(string[] shortcutPaths, string backupPath)
        {
            Dictionary<string, ShortcutBackupEntry> backupMap = ReadShortcutBackupMap(backupPath);
            if (backupMap.Count == 0)
            {
                throw new InvalidOperationException("未找到可还原的快捷方式备份：" + backupPath);
            }

            IEnumerable<string> targets = (shortcutPaths != null && shortcutPaths.Length > 0)
                ? (IEnumerable<string>)shortcutPaths
                : backupMap.Keys;

            int restoredCount = 0;
            foreach (string lnkPath in targets)
            {
                ShortcutBackupEntry orig;
                if (!backupMap.TryGetValue(lnkPath, out orig) || orig == null || !File.Exists(lnkPath))
                {
                    continue;
                }

                WriteShortcutEntry(lnkPath, orig);
                restoredCount++;
            }

            if (restoredCount == 0)
            {
                throw new InvalidOperationException("未成功还原任何快捷方式。");
            }

            return restoredCount;
        }

        private static bool PathsEqual(string left, string right)
        {
            if (string.IsNullOrWhiteSpace(left) || string.IsNullOrWhiteSpace(right))
            {
                return false;
            }

            try
            {
                return string.Equals(
                    Path.GetFullPath(left.Trim().Trim('"')),
                    Path.GetFullPath(right.Trim().Trim('"')),
                    StringComparison.OrdinalIgnoreCase);
            }
            catch
            {
                return string.Equals(left.Trim().Trim('"'), right.Trim().Trim('"'), StringComparison.OrdinalIgnoreCase);
            }
        }

        private static ShortcutBackupEntry ReadShortcutEntry(string lnkPath)
        {
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null)
            {
                throw new InvalidOperationException("WScript.Shell COM 组件不可用。");
            }

            object shell = null;
            object shortcut = null;
            try
            {
                shell = Activator.CreateInstance(shellType);
                shortcut = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { lnkPath });
                Type scType = shortcut.GetType();

                return new ShortcutBackupEntry
                {
                    TargetPath = Convert.ToString(scType.InvokeMember("TargetPath", BindingFlags.GetProperty, null, shortcut, null)) ?? "",
                    Arguments = Convert.ToString(scType.InvokeMember("Arguments", BindingFlags.GetProperty, null, shortcut, null)) ?? "",
                    WorkingDirectory = Convert.ToString(scType.InvokeMember("WorkingDirectory", BindingFlags.GetProperty, null, shortcut, null)) ?? "",
                    IconLocation = Convert.ToString(scType.InvokeMember("IconLocation", BindingFlags.GetProperty, null, shortcut, null)) ?? "",
                    Description = Convert.ToString(scType.InvokeMember("Description", BindingFlags.GetProperty, null, shortcut, null)) ?? ""
                };
            }
            finally
            {
                if (shortcut != null && Marshal.IsComObject(shortcut)) Marshal.FinalReleaseComObject(shortcut);
                if (shell != null && Marshal.IsComObject(shell)) Marshal.FinalReleaseComObject(shell);
            }
        }

        private static void WriteShortcutEntry(string lnkPath, ShortcutBackupEntry entry)
        {
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null)
            {
                throw new InvalidOperationException("WScript.Shell COM 组件不可用。");
            }

            object shell = null;
            object shortcut = null;
            try
            {
                shell = Activator.CreateInstance(shellType);
                shortcut = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { lnkPath });
                Type scType = shortcut.GetType();

                scType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, shortcut, new object[] { entry.TargetPath ?? "" });
                scType.InvokeMember("Arguments", BindingFlags.SetProperty, null, shortcut, new object[] { entry.Arguments ?? "" });
                scType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, shortcut, new object[] { entry.WorkingDirectory ?? "" });
                scType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, shortcut, new object[] { entry.IconLocation ?? "" });
                scType.InvokeMember("Description", BindingFlags.SetProperty, null, shortcut, new object[] { entry.Description ?? "" });
                scType.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
            }
            finally
            {
                if (shortcut != null && Marshal.IsComObject(shortcut)) Marshal.FinalReleaseComObject(shortcut);
                if (shell != null && Marshal.IsComObject(shell)) Marshal.FinalReleaseComObject(shell);
            }
        }

        private static Dictionary<string, ShortcutBackupEntry> ReadShortcutBackupMap(string backupPath)
        {
            Dictionary<string, ShortcutBackupEntry> map = new Dictionary<string, ShortcutBackupEntry>(StringComparer.OrdinalIgnoreCase);
            if (string.IsNullOrWhiteSpace(backupPath) || !File.Exists(backupPath))
            {
                return map;
            }

            string raw = ReadFileTextSafe(backupPath);
            if (string.IsNullOrWhiteSpace(raw))
            {
                return map;
            }

            try
            {
                JavaScriptSerializer serializer = new JavaScriptSerializer();
                Dictionary<string, object> dict = serializer.Deserialize<Dictionary<string, object>>(raw);
                if (dict == null)
                {
                    return map;
                }

                foreach (KeyValuePair<string, object> kv in dict)
                {
                    Dictionary<string, object> item = kv.Value as Dictionary<string, object>;
                    if (item == null)
                    {
                        continue;
                    }

                    map[kv.Key] = new ShortcutBackupEntry
                    {
                        TargetPath = ReadStringRaw(item, "TargetPath"),
                        Arguments = ReadStringRaw(item, "Arguments"),
                        WorkingDirectory = ReadStringRaw(item, "WorkingDirectory"),
                        IconLocation = ReadStringRaw(item, "IconLocation"),
                        Description = ReadStringRaw(item, "Description")
                    };
                }
            }
            catch
            {
            }

            return map;
        }

        private static void SaveShortcutBackupMap(string backupPath, Dictionary<string, ShortcutBackupEntry> map)
        {
            if (string.IsNullOrWhiteSpace(backupPath))
            {
                return;
            }

            string parent = Path.GetDirectoryName(backupPath);
            if (!string.IsNullOrWhiteSpace(parent))
            {
                Directory.CreateDirectory(parent);
            }

            JavaScriptSerializer serializer = new JavaScriptSerializer();
            string json = serializer.Serialize(map);
            File.WriteAllText(backupPath, json, new UTF8Encoding(false));
        }

        private static string ReadStringRaw(Dictionary<string, object> dict, string key)
        {
            object val;
            if (!dict.TryGetValue(key, out val) || val == null)
            {
                return "";
            }
            return val.ToString();
        }

        private static string ReadFileTextSafe(string path)
        {
            try
            {
                return File.ReadAllText(path, Encoding.UTF8);
            }
            catch
            {
                return null;
            }
        }

        private static int ReadInt(Dictionary<string, object> dict, string key)
        {
            object val;
            if (!dict.TryGetValue(key, out val) || val == null)
            {
                return 0;
            }

            try
            {
                return Convert.ToInt32(val);
            }
            catch
            {
                return 0;
            }
        }

        private static string ReadString(Dictionary<string, object> dict, string key)
        {
            object val;
            if (!dict.TryGetValue(key, out val) || val == null)
            {
                return null;
            }

            string text = val.ToString().Trim();
            return text.Length > 0 ? text : null;
        }
    }
}
