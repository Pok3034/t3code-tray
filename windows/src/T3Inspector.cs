using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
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

    public enum ShortcutBindingStatus
    {
        None,
        Partial,
        All
    }

    public sealed class ShortcutBackupEntry
    {
        public string TargetPath { get; set; }
        public string Arguments { get; set; }
        public string WorkingDirectory { get; set; }
        public string IconLocation { get; set; }
        public string Description { get; set; }
    }

    public sealed class ShortcutBindingState
    {
        public bool AutoRepairEnabled { get; set; }
        public string TrayExePath { get; set; }
        public List<string> ManagedShortcuts { get; set; }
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
        public bool ConnectEnabled { get; set; }
        public bool ConnectUnreachable { get; set; }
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
        public const string ShortcutConfigMutexName = "Local\\T3CodeTray_ShortcutConfigLock";
        public const int MaxNotifyIconTooltipLength = 63;
        public const int HitTestClose = 20;

        public const int WS_CHILD = 0x40000000;
        public const int WS_MINIMIZEBOX = 0x00020000;
        public const int WS_MAXIMIZEBOX = 0x00010000;
        public const int WS_EX_TOPMOST = 0x00000008;
        public const int WS_EX_TOOLWINDOW = 0x00000080;
        public const int WS_EX_NOACTIVATE = 0x08000000;

        private static readonly string[] PreferredDesktopExeNames = new string[]
        {
            "T3 Code.exe",
            "T3 Code (Beta).exe",
            "T3 Code (Nightly).exe",
            "T3 Code (Alpha).exe"
        };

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

        public static bool IsOfficialT3ChannelExecutablePath(string path)
        {
            return IsOfficialT3ChannelExecutablePath(path, null);
        }

        public static bool IsOfficialT3ChannelExecutablePath(string path, string trustedDirectory)
        {
            return IsOfficialT3ChannelExecutablePath(path, trustedDirectory, !string.IsNullOrWhiteSpace(trustedDirectory));
        }

        public static bool IsOfficialT3ChannelExecutablePath(string path, string trustedDirectory, bool requireTrustedDirectory)
        {
            if (string.IsNullOrWhiteSpace(path))
            {
                return false;
            }

            try
            {
                string trimmed = path.Trim().Trim('"');
                string fileName = Path.GetFileName(trimmed);
                if (string.IsNullOrWhiteSpace(fileName))
                {
                    return false;
                }

                bool matchesExactChannel = false;
                foreach (string known in PreferredDesktopExeNames)
                {
                    if (string.Equals(fileName, known, StringComparison.OrdinalIgnoreCase))
                    {
                        matchesExactChannel = true;
                        break;
                    }
                }

                if (!matchesExactChannel)
                {
                    return false;
                }

                if (requireTrustedDirectory)
                {
                    string parentDir = Path.GetDirectoryName(Path.GetFullPath(trimmed));
                    string defaultInstallDir = ResolveDefaultT3InstallDir();
                    bool inTrustedDir = !string.IsNullOrWhiteSpace(trustedDirectory) && PathsEqual(parentDir, trustedDirectory);
                    bool inDefaultDir = !string.IsNullOrWhiteSpace(defaultInstallDir) && PathsEqual(parentDir, defaultInstallDir);
                    if (!inTrustedDir && !inDefaultDir)
                    {
                        return false;
                    }
                }

                return true;
            }
            catch
            {
                return false;
            }
        }

        public static bool IsT3DesktopExecutablePath(string path)
        {
            return IsOfficialT3ChannelExecutablePath(path, null);
        }

        private static string ResolveDefaultT3InstallDir()
        {
            try
            {
                string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if (string.IsNullOrWhiteSpace(localAppData))
                {
                    return null;
                }
                return Path.Combine(localAppData, "Programs", "t3code");
            }
            catch
            {
                return null;
            }
        }

        public static string ResolveDesktopExePath()
        {
            return ResolveDesktopExePath(null, null);
        }

        public static string ResolveDesktopExePath(string runningProcessExePath)
        {
            return ResolveDesktopExePath(runningProcessExePath, null);
        }

        public static string ResolveDesktopExePath(string runningProcessExePath, string installDirOverride)
        {
            if (!string.IsNullOrWhiteSpace(runningProcessExePath)
                && IsOfficialT3ChannelExecutablePath(runningProcessExePath)
                && File.Exists(runningProcessExePath))
            {
                return runningProcessExePath;
            }

            string dir = string.IsNullOrWhiteSpace(installDirOverride)
                ? ResolveDefaultT3InstallDir()
                : installDirOverride;

            if (string.IsNullOrWhiteSpace(dir) || !Directory.Exists(dir))
            {
                return null;
            }

            foreach (string preferred in PreferredDesktopExeNames)
            {
                string candidate = Path.Combine(dir, preferred);
                if (File.Exists(candidate))
                {
                    return candidate;
                }
            }

            try
            {
                string[] matches = Directory.GetFiles(dir, "T3 Code*.exe", SearchOption.TopDirectoryOnly);
                Array.Sort(matches, StringComparer.OrdinalIgnoreCase);
                foreach (string match in matches)
                {
                    string name = Path.GetFileNameWithoutExtension(match);
                    if (!string.IsNullOrWhiteSpace(name)
                        && !name.StartsWith("Uninstall", StringComparison.OrdinalIgnoreCase)
                        && IsT3DesktopProcessName(name))
                    {
                        return match;
                    }
                }
            }
            catch
            {
            }

            return null;
        }

        public static string SanitizeServerVersion(string rawVersion)
        {
            if (string.IsNullOrWhiteSpace(rawVersion))
            {
                return null;
            }

            StringBuilder sb = new StringBuilder();
            foreach (char ch in rawVersion.Trim())
            {
                if (!char.IsControl(ch))
                {
                    sb.Append(ch);
                }
            }

            string cleaned = sb.ToString().Trim();
            while (cleaned.Length > 0 && (cleaned[0] == 'v' || cleaned[0] == 'V'))
            {
                cleaned = cleaned.Substring(1).TrimStart();
            }

            if (cleaned.Length == 0)
            {
                return null;
            }

            if (cleaned.Length > 24)
            {
                cleaned = cleaned.Substring(0, 24);
            }

            return cleaned;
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
                string origin = ReadStringStrict(dict, "origin");
                string serverVersion = SanitizeServerVersion(ReadStringStrict(dict, "serverVersion"));

                snapshot.Pid = pid;
                snapshot.Port = port > 0 && port <= 65535 ? port : 0;
                snapshot.Origin = IsSafeHttpUrl(origin) ? origin : null;
                snapshot.ServerVersion = serverVersion;
                snapshot.IsRunning = pid > 0 && isPidAlive != null && isPidAlive(pid);

                object tunnelObj;
                if (dict.TryGetValue("connectTunnel", out tunnelObj))
                {
                    Dictionary<string, object> tunnelDict = tunnelObj as Dictionary<string, object>;
                    if (tunnelDict != null)
                    {
                        snapshot.ConnectEnabled = true;
                        object unreachableObj;
                        if (tunnelDict.TryGetValue("unreachable", out unreachableObj) && unreachableObj is bool)
                        {
                            snapshot.ConnectUnreachable = (bool)unreachableObj;
                        }
                    }
                }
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

        public static bool IsT3MainWindowCandidate(string className, bool hasOwner, string title, int style, int exStyle)
        {
            if (!string.Equals(className, "Chrome_WidgetWin_1", StringComparison.Ordinal))
            {
                return false;
            }

            if (hasOwner || string.IsNullOrWhiteSpace(title))
            {
                return false;
            }

            if ((style & WS_CHILD) != 0)
            {
                return false;
            }

            if ((style & WS_MINIMIZEBOX) == 0 || (style & WS_MAXIMIZEBOX) == 0)
            {
                return false;
            }

            if ((exStyle & (WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE)) != 0)
            {
                return false;
            }

            return true;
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

        public static string BuildStatusMenuText(RuntimeSnapshot snapshot, bool desktopRunning)
        {
            bool serverRunning = snapshot != null && snapshot.IsRunning;

            if (!serverRunning && !desktopRunning)
            {
                return "状态：未运行";
            }

            if (!serverRunning && desktopRunning)
            {
                return "状态：桌面端运行中（无本地服务）";
            }

            List<string> details = new List<string>();
            if (!string.IsNullOrWhiteSpace(snapshot.ServerVersion))
            {
                details.Add("v" + snapshot.ServerVersion);
            }
            if (snapshot.Port > 0)
            {
                details.Add("端口 " + snapshot.Port);
            }
            if (snapshot.ConnectEnabled)
            {
                details.Add(snapshot.ConnectUnreachable ? "Connect 不可达" : "Connect 已启用");
            }

            string prefix = desktopRunning ? "状态：运行中" : "状态：本地服务运行中";
            if (details.Count == 0)
            {
                return prefix;
            }

            return string.Format("{0}（{1}）", prefix, string.Join("，", details.ToArray()));
        }

        public static string BuildTooltipText(RuntimeSnapshot snapshot)
        {
            return BuildTooltipText(snapshot, false);
        }

        public static string BuildTooltipText(RuntimeSnapshot snapshot, bool desktopRunning)
        {
            bool serverRunning = snapshot != null && snapshot.IsRunning;
            string runPart;
            string hintPart;

            if (serverRunning && desktopRunning)
            {
                string ver = !string.IsNullOrWhiteSpace(snapshot.ServerVersion) ? " v" + snapshot.ServerVersion : "";
                string port = snapshot.Port > 0 ? string.Format(" (:{0})", snapshot.Port) : "";
                runPart = string.Format("T3 Code{0}: 运行中{1}", ver, port);
                hintPart = "双击切换显示/隐藏窗口";
            }
            else if (desktopRunning)
            {
                runPart = "T3 Code: 桌面端运行中(无本地服务)";
                hintPart = "双击切换显示/隐藏窗口";
            }
            else if (serverRunning)
            {
                string port = snapshot.Port > 0 ? string.Format(" (:{0})", snapshot.Port) : "";
                runPart = string.Format("T3 Code: 本地服务运行中{0}", port);
                hintPart = "双击打开 T3 Code";
            }
            else
            {
                runPart = "T3 Code: 未运行";
                hintPart = "双击启动 T3 Code";
            }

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
            return InspectCurrent(includeServiceStatus, null);
        }

        public static RuntimeSnapshot InspectCurrent(bool includeServiceStatus, string runningDesktopExePath)
        {
            string t3Home = ResolveT3Home();
            string runtimePath = ResolveRuntimeJsonPath(t3Home);
            string json = File.Exists(runtimePath) ? ReadFileTextSafe(runtimePath) : null;

            RuntimeSnapshot snapshot = ParseRuntimeJson(json, IsProcessAlive);
            snapshot.CliPath = ResolveCliPath(t3Home);
            snapshot.DesktopExePath = ResolveDesktopExePath(runningDesktopExePath);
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

        public static string ResolveShortcutStatePath(string backupPath)
        {
            string effectiveBackup = string.IsNullOrWhiteSpace(backupPath)
                ? ResolveDefaultShortcutBackupPath()
                : backupPath;
            string dir = Path.GetDirectoryName(Path.GetFullPath(effectiveBackup));
            return Path.Combine(dir ?? ".", "shortcut-state.json");
        }

        public static bool IsManagedShortcutTarget(string targetPath, string trayExePath)
        {
            if (string.IsNullOrWhiteSpace(targetPath))
            {
                return false;
            }

            if (IsOfficialT3ChannelExecutablePath(targetPath))
            {
                return true;
            }

            // Strictly match ONLY this installation's exact tray executable path (never hijack another install's T3CodeTray.exe)
            if (!string.IsNullOrWhiteSpace(trayExePath) && PathsEqual(targetPath, trayExePath))
            {
                return true;
            }

            return false;
        }

        public static string[] FindDefaultT3ShortcutPaths()
        {
            return FindDefaultT3ShortcutPaths(null);
        }

        public static string[] FindDefaultT3ShortcutPaths(string trayExePath)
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
                        if (!seen.Add(file))
                        {
                            continue;
                        }

                        try
                        {
                            ShortcutBackupEntry entry = ReadShortcutEntry(file);
                            if (entry != null && IsManagedShortcutTarget(entry.TargetPath, trayExePath))
                            {
                                found.Add(file);
                            }
                        }
                        catch
                        {
                        }
                    }
                }
                catch
                {
                }
            }

            return found.ToArray();
        }

        public static ShortcutBindingStatus GetShortcutBindingStatus(string trayExePath, string[] shortcutPaths)
        {
            if (string.IsNullOrWhiteSpace(trayExePath) || shortcutPaths == null || shortcutPaths.Length == 0)
            {
                return ShortcutBindingStatus.None;
            }

            int total = 0;
            int bound = 0;
            foreach (string lnkPath in shortcutPaths)
            {
                if (string.IsNullOrWhiteSpace(lnkPath) || !File.Exists(lnkPath))
                {
                    continue;
                }

                total++;
                try
                {
                    if (IsShortcutBoundToTray(lnkPath, trayExePath))
                    {
                        bound++;
                    }
                }
                catch
                {
                }
            }

            if (total == 0 || bound == 0)
            {
                return ShortcutBindingStatus.None;
            }

            return bound == total ? ShortcutBindingStatus.All : ShortcutBindingStatus.Partial;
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

                if (!IsShortcutBoundToTray(lnkPath, trayExePath))
                {
                    return false;
                }

                checkedCount++;
            }

            return checkedCount > 0;
        }

        private static bool IsShortcutBoundToTray(string lnkPath, string trayExePath)
        {
            ShortcutBackupEntry entry = ReadShortcutEntry(lnkPath);
            if (entry == null || !PathsEqual(entry.TargetPath, trayExePath))
            {
                return false;
            }

            string[] argTokens = string.IsNullOrWhiteSpace(entry.Arguments)
                ? new string[0]
                : entry.Arguments.Split(new char[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
            return HasLaunchArgument(argTokens);
        }

        private static bool IsAnyTrayExecutablePath(string targetPath)
        {
            if (string.IsNullOrWhiteSpace(targetPath))
            {
                return false;
            }

            try
            {
                string fileName = Path.GetFileName(targetPath.Trim().Trim('"'));
                return string.Equals(fileName, "T3CodeTray.exe", StringComparison.OrdinalIgnoreCase);
            }
            catch
            {
                return false;
            }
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

            return WithShortcutConfigLock(delegate
            {
                string trayFullPath = Path.GetFullPath(trayExePath);
                string trayWorkDir = Path.GetDirectoryName(trayFullPath) ?? "";
                Dictionary<string, ShortcutBackupEntry> backupMap = ReadShortcutBackupMapStrict(backupPath);
                string statePath = ResolveShortcutStatePath(backupPath);
                Dictionary<string, ShortcutBindingState> allStates = ReadAllShortcutStatesSafe(statePath);

                ShortcutBindingState priorState;
                allStates.TryGetValue(trayFullPath, out priorState);

                // Only merge prior managed shortcuts if this install's auto-repair was STILL enabled
                HashSet<string> managedSet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                if (priorState != null && priorState.AutoRepairEnabled && priorState.ManagedShortcuts != null)
                {
                    foreach (string s in priorState.ManagedShortcuts)
                    {
                        if (!string.IsNullOrWhiteSpace(s))
                        {
                            managedSet.Add(s);
                        }
                    }
                }

                // Phase 1: Read and validate ALL shortcuts before mutating anything
                List<KeyValuePair<string, ShortcutBackupEntry>> planned = new List<KeyValuePair<string, ShortcutBackupEntry>>();
                foreach (string lnkPath in shortcutPaths)
                {
                    if (string.IsNullOrWhiteSpace(lnkPath) || !File.Exists(lnkPath))
                    {
                        throw new FileNotFoundException("指定的快捷方式不存在。", lnkPath);
                    }

                    ShortcutBackupEntry current = ReadShortcutEntry(lnkPath);
                    bool alreadyAnyTray = current != null && IsAnyTrayExecutablePath(current.TargetPath);
                    bool alreadyThisTray = current != null && PathsEqual(current.TargetPath, trayFullPath);
                    bool pointsToOfficialT3 = current != null && IsOfficialT3ChannelExecutablePath(current.TargetPath);

                    if (alreadyAnyTray && !backupMap.ContainsKey(lnkPath))
                    {
                        throw new InvalidOperationException("快捷方式已指向 T3CodeTray.exe，但缺少原始目标备份，已中止以防丢失还原信息：" + lnkPath);
                    }

                    if (!alreadyAnyTray && current != null)
                    {
                        if (!backupMap.ContainsKey(lnkPath) || pointsToOfficialT3)
                        {
                            backupMap[lnkPath] = current;
                        }
                    }

                    string iconLocation = ResolveBoundIconLocation(lnkPath, current, backupMap, trayFullPath, alreadyThisTray || alreadyAnyTray);
                    planned.Add(new KeyValuePair<string, ShortcutBackupEntry>(lnkPath, new ShortcutBackupEntry
                    {
                        TargetPath = trayFullPath,
                        Arguments = "--launch",
                        WorkingDirectory = trayWorkDir,
                        IconLocation = iconLocation,
                        Description = "启动 T3 Code 与系统托盘图标"
                    }));
                    managedSet.Add(lnkPath);
                }

                // Update only THIS install's state entry; remove bound paths from any other install's managed list
                foreach (KeyValuePair<string, ShortcutBindingState> kv in allStates)
                {
                    if (!PathsEqual(kv.Key, trayFullPath) && kv.Value != null && kv.Value.ManagedShortcuts != null)
                    {
                        List<string> filtered = new List<string>();
                        foreach (string p in kv.Value.ManagedShortcuts)
                        {
                            if (!managedSet.Contains(p))
                            {
                                filtered.Add(p);
                            }
                        }
                        kv.Value.ManagedShortcuts = filtered;
                        if (filtered.Count == 0)
                        {
                            kv.Value.AutoRepairEnabled = false;
                        }
                    }
                }

                allStates[trayFullPath] = new ShortcutBindingState
                {
                    AutoRepairEnabled = true,
                    TrayExePath = trayFullPath,
                    ManagedShortcuts = new List<string>(managedSet)
                };

                // Phase 2: Atomically persist backup & per-install state BEFORE mutating any .lnk file
                SaveShortcutBackupMapAtomic(backupPath, backupMap);
                SaveAllShortcutStatesAtomic(statePath, allStates);

                // Phase 3: Write each shortcut
                int boundCount = 0;
                foreach (KeyValuePair<string, ShortcutBackupEntry> item in planned)
                {
                    WriteShortcutEntry(item.Key, item.Value);
                    boundCount++;
                }

                return boundCount;
            });
        }

        public static int RestoreShortcuts(string[] shortcutPaths, string backupPath)
        {
            return RestoreShortcuts(shortcutPaths, backupPath, null);
        }

        public static int RestoreShortcuts(string[] shortcutPaths, string backupPath, string expectedTrayExePath)
        {
            return WithShortcutConfigLock(delegate
            {
                Dictionary<string, ShortcutBackupEntry> backupMap = ReadShortcutBackupMapStrict(backupPath);
                if (backupMap.Count == 0)
                {
                    throw new InvalidOperationException("未找到可还原的快捷方式备份：" + backupPath);
                }

                string statePath = ResolveShortcutStatePath(backupPath);
                Dictionary<string, ShortcutBindingState> allStates = ReadAllShortcutStatesSafe(statePath);
                bool fullRestore = shortcutPaths == null || shortcutPaths.Length == 0;
                string expectedFull = string.IsNullOrWhiteSpace(expectedTrayExePath) ? null : Path.GetFullPath(expectedTrayExePath);

                // Disable auto-repair intent & prune/clear ManagedShortcuts BEFORE restoring shortcuts
                if (fullRestore && expectedFull == null)
                {
                    foreach (KeyValuePair<string, ShortcutBindingState> kv in allStates)
                    {
                        if (kv.Value != null)
                        {
                            kv.Value.AutoRepairEnabled = false;
                            kv.Value.ManagedShortcuts = new List<string>();
                        }
                    }
                }
                else
                {
                    HashSet<string> removing = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    if (!fullRestore)
                    {
                        foreach (string s in shortcutPaths)
                        {
                            if (!string.IsNullOrWhiteSpace(s)) removing.Add(s);
                        }
                    }

                    foreach (KeyValuePair<string, ShortcutBindingState> kv in allStates)
                    {
                        if (kv.Value == null) continue;
                        if (expectedFull != null && !PathsEqual(kv.Key, expectedFull)) continue;

                        if (fullRestore)
                        {
                            kv.Value.AutoRepairEnabled = false;
                            kv.Value.ManagedShortcuts = new List<string>();
                        }
                        else if (kv.Value.ManagedShortcuts != null)
                        {
                            List<string> remaining = new List<string>();
                            foreach (string item in kv.Value.ManagedShortcuts)
                            {
                                if (!removing.Contains(item))
                                {
                                    remaining.Add(item);
                                }
                            }
                            kv.Value.ManagedShortcuts = remaining;
                            if (remaining.Count == 0)
                            {
                                kv.Value.AutoRepairEnabled = false;
                            }
                        }
                    }
                }
                SaveAllShortcutStatesAtomic(statePath, allStates);

                IEnumerable<string> targets = fullRestore
                    ? (IEnumerable<string>)backupMap.Keys
                    : (IEnumerable<string>)shortcutPaths;

                int restoredCount = 0;
                foreach (string lnkPath in targets)
                {
                    ShortcutBackupEntry orig;
                    if (!backupMap.TryGetValue(lnkPath, out orig) || orig == null || !File.Exists(lnkPath))
                    {
                        continue;
                    }

                    // If scoped to an expected tray exe (e.g. during uninstall), re-verify ownership INSIDE the lock
                    if (expectedFull != null)
                    {
                        ShortcutBackupEntry current = ReadShortcutEntry(lnkPath);
                        if (current == null || !PathsEqual(current.TargetPath, expectedFull))
                        {
                            continue;
                        }
                    }

                    WriteShortcutEntry(lnkPath, orig);
                    restoredCount++;
                }

                if (restoredCount == 0 && expectedFull == null)
                {
                    throw new InvalidOperationException("未成功还原任何快捷方式。");
                }

                return restoredCount;
            });
        }

        public static int RepairResetShortcutsIfNeeded(string trayExePath, string backupPath)
        {
            return RepairResetShortcutsIfNeeded(trayExePath, backupPath, null);
        }

        public static int RepairResetShortcutsIfNeeded(string trayExePath, string backupPath, string[] additionalShortcutPaths)
        {
            if (string.IsNullOrWhiteSpace(trayExePath) || !File.Exists(trayExePath))
            {
                return 0;
            }

            if (string.IsNullOrWhiteSpace(backupPath) || !File.Exists(backupPath))
            {
                return 0;
            }

            return WithShortcutConfigLock(delegate
            {
                string trayFullPath = Path.GetFullPath(trayExePath);
                string trayWorkDir = Path.GetDirectoryName(trayFullPath) ?? "";
                Dictionary<string, ShortcutBackupEntry> backupMap = ReadShortcutBackupMapStrict(backupPath);
                if (backupMap.Count == 0)
                {
                    return 0;
                }

                string statePath = ResolveShortcutStatePath(backupPath);
                bool hasStateFile = File.Exists(statePath);
                Dictionary<string, ShortcutBindingState> allStates = hasStateFile
                    ? ReadAllShortcutStatesSafe(statePath)
                    : new Dictionary<string, ShortcutBindingState>(StringComparer.OrdinalIgnoreCase);

                List<string> candidates = new List<string>();
                HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

                if (hasStateFile)
                {
                    ShortcutBindingState myState;
                    if (!allStates.TryGetValue(trayFullPath, out myState) || myState == null || !myState.AutoRepairEnabled)
                    {
                        return 0;
                    }

                    if (myState.ManagedShortcuts != null)
                    {
                        foreach (string p in myState.ManagedShortcuts)
                        {
                            if (!string.IsNullOrWhiteSpace(p) && seen.Add(p))
                            {
                                candidates.Add(p);
                            }
                        }
                    }
                    // When state file exists, additionalShortcutPaths MUST NOT bypass ManagedShortcuts
                }
                else
                {
                    // Legacy v0.4.x migration: ONLY auto-repair if at least one backed-up shortcut is still bound to this trayFullPath
                    bool hasActiveBinding = false;
                    foreach (string p in backupMap.Keys)
                    {
                        if (File.Exists(p))
                        {
                            try
                            {
                                if (IsShortcutBoundToTray(p, trayFullPath))
                                {
                                    hasActiveBinding = true;
                                }
                            }
                            catch
                            {
                            }

                            if (seen.Add(p))
                            {
                                candidates.Add(p);
                            }
                        }
                    }

                    if (!hasActiveBinding)
                    {
                        return 0;
                    }

                    if (additionalShortcutPaths != null)
                    {
                        foreach (string p in additionalShortcutPaths)
                        {
                            if (!string.IsNullOrWhiteSpace(p) && backupMap.ContainsKey(p) && seen.Add(p))
                            {
                                candidates.Add(p);
                            }
                        }
                    }
                }

                List<KeyValuePair<string, ShortcutBackupEntry>> toRepair = new List<KeyValuePair<string, ShortcutBackupEntry>>();
                bool backupUpdated = false;

                foreach (string lnkPath in candidates)
                {
                    if (!File.Exists(lnkPath))
                    {
                        continue;
                    }

                    ShortcutBackupEntry current = ReadShortcutEntry(lnkPath);
                    if (current == null)
                    {
                        continue;
                    }

                    if (IsShortcutBoundToTray(lnkPath, trayFullPath))
                    {
                        continue;
                    }

                    // Determine trusted install directory from original backup (if available)
                    string trustedDir = null;
                    ShortcutBackupEntry priorBackup;
                    if (backupMap.TryGetValue(lnkPath, out priorBackup) && priorBackup != null && !string.IsNullOrWhiteSpace(priorBackup.TargetPath))
                    {
                        try { trustedDir = Path.GetDirectoryName(Path.GetFullPath(priorBackup.TargetPath)); } catch { }
                    }

                    // Only auto-repair shortcuts reset back to a verified official T3 channel exe in a trusted or default install directory
                    if (!IsOfficialT3ChannelExecutablePath(current.TargetPath, trustedDir, true))
                    {
                        continue;
                    }

                    backupMap[lnkPath] = current;
                    backupUpdated = true;

                    string iconLocation = ResolveBoundIconLocation(lnkPath, current, backupMap, trayFullPath, false);
                    toRepair.Add(new KeyValuePair<string, ShortcutBackupEntry>(lnkPath, new ShortcutBackupEntry
                    {
                        TargetPath = trayFullPath,
                        Arguments = "--launch",
                        WorkingDirectory = trayWorkDir,
                        IconLocation = iconLocation,
                        Description = "启动 T3 Code 与系统托盘图标"
                    }));
                }

                if (toRepair.Count == 0)
                {
                    return 0;
                }

                if (backupUpdated)
                {
                    SaveShortcutBackupMapAtomic(backupPath, backupMap);
                }

                if (!hasStateFile)
                {
                    allStates[trayFullPath] = new ShortcutBindingState
                    {
                        AutoRepairEnabled = true,
                        TrayExePath = trayFullPath,
                        ManagedShortcuts = candidates
                    };
                    SaveAllShortcutStatesAtomic(statePath, allStates);
                }

                int repaired = 0;
                foreach (KeyValuePair<string, ShortcutBackupEntry> item in toRepair)
                {
                    WriteShortcutEntry(item.Key, item.Value);
                    repaired++;
                }

                return repaired;
            });
        }

        private static string ResolveBoundIconLocation(
            string lnkPath,
            ShortcutBackupEntry current,
            Dictionary<string, ShortcutBackupEntry> backupMap,
            string trayFullPath,
            bool alreadyTray)
        {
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
            return iconLocation;
        }

        private static T WithShortcutConfigLock<T>(Func<T> action)
        {
            Mutex mutex = null;
            bool acquired = false;
            try
            {
                mutex = new Mutex(false, ShortcutConfigMutexName);
                try
                {
                    acquired = mutex.WaitOne(3000);
                }
                catch (AbandonedMutexException)
                {
                    acquired = true;
                }

                if (!acquired)
                {
                    throw new TimeoutException("等待快捷方式配置锁超时，请稍后重试。");
                }

                return action();
            }
            finally
            {
                if (mutex != null)
                {
                    if (acquired)
                    {
                        try { mutex.ReleaseMutex(); } catch { }
                    }
                    mutex.Dispose();
                }
            }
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
                if (!string.IsNullOrWhiteSpace(entry.IconLocation))
                {
                    scType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, shortcut, new object[] { entry.IconLocation });
                }
                scType.InvokeMember("Description", BindingFlags.SetProperty, null, shortcut, new object[] { entry.Description ?? "" });
                scType.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
            }
            finally
            {
                if (shortcut != null && Marshal.IsComObject(shortcut)) Marshal.FinalReleaseComObject(shortcut);
                if (shell != null && Marshal.IsComObject(shell)) Marshal.FinalReleaseComObject(shell);
            }
        }

        private static Dictionary<string, ShortcutBackupEntry> ReadShortcutBackupMapStrict(string backupPath)
        {
            Dictionary<string, ShortcutBackupEntry> map = new Dictionary<string, ShortcutBackupEntry>(StringComparer.OrdinalIgnoreCase);
            if (string.IsNullOrWhiteSpace(backupPath) || !File.Exists(backupPath))
            {
                return map;
            }

            string raw;
            try
            {
                raw = File.ReadAllText(backupPath, Encoding.UTF8);
            }
            catch (Exception ex)
            {
                throw new InvalidOperationException("无法读取快捷方式备份文件（已中止以防覆盖原始备份）：" + ex.Message, ex);
            }

            if (string.IsNullOrWhiteSpace(raw))
            {
                throw new InvalidOperationException("快捷方式备份文件为空或已损坏（已中止以防覆盖原始备份）：" + backupPath);
            }

            object rootObj;
            try
            {
                JavaScriptSerializer serializer = new JavaScriptSerializer();
                rootObj = serializer.DeserializeObject(raw);
            }
            catch (Exception ex)
            {
                throw new InvalidOperationException("快捷方式备份文件 JSON 损坏（已中止以防覆盖原始备份）：" + ex.Message, ex);
            }

            Dictionary<string, object> dict = rootObj as Dictionary<string, object>;
            if (dict == null)
            {
                throw new InvalidOperationException("快捷方式备份文件根节点必须是 JSON 对象（已中止以防覆盖原始备份）：" + backupPath);
            }

            foreach (KeyValuePair<string, object> kv in dict)
            {
                if (string.IsNullOrWhiteSpace(kv.Key))
                {
                    throw new InvalidOperationException("快捷方式备份文件包含空的快捷方式路径键（已中止以防覆盖原始备份）。");
                }

                Dictionary<string, object> item = kv.Value as Dictionary<string, object>;
                if (item == null)
                {
                    throw new InvalidOperationException("快捷方式备份记录损坏（非对象）：" + kv.Key);
                }

                string targetPath = ReadRequiredStringField(item, "TargetPath", kv.Key);
                if (IsAnyTrayExecutablePath(targetPath))
                {
                    throw new InvalidOperationException("快捷方式备份记录的原始 TargetPath 不能指向 T3CodeTray.exe（已中止以防丢失原始还原目标）：" + kv.Key);
                }

                map[kv.Key] = new ShortcutBackupEntry
                {
                    TargetPath = targetPath,
                    Arguments = ReadOptionalStringFieldStrict(item, "Arguments", kv.Key),
                    WorkingDirectory = ReadOptionalStringFieldStrict(item, "WorkingDirectory", kv.Key),
                    IconLocation = ReadOptionalStringFieldStrict(item, "IconLocation", kv.Key),
                    Description = ReadOptionalStringFieldStrict(item, "Description", kv.Key)
                };
            }

            return map;
        }

        private static string ReadRequiredStringField(Dictionary<string, object> dict, string key, string entryName)
        {
            object val;
            if (!dict.TryGetValue(key, out val) || !(val is string) || string.IsNullOrWhiteSpace((string)val))
            {
                throw new InvalidOperationException(string.Format("快捷方式备份记录缺少有效的 {0}：{1}", key, entryName));
            }
            return (string)val;
        }

        private static string ReadOptionalStringFieldStrict(Dictionary<string, object> dict, string key, string entryName)
        {
            object val;
            if (!dict.TryGetValue(key, out val))
            {
                return "";
            }
            if (!(val is string))
            {
                throw new InvalidOperationException(string.Format("快捷方式备份记录字段 {0} 类型无效或为 null：{1}", key, entryName));
            }
            return (string)val;
        }

        private static Dictionary<string, ShortcutBindingState> ReadAllShortcutStatesSafe(string statePath)
        {
            Dictionary<string, ShortcutBindingState> result = new Dictionary<string, ShortcutBindingState>(StringComparer.OrdinalIgnoreCase);
            if (string.IsNullOrWhiteSpace(statePath) || !File.Exists(statePath))
            {
                return result;
            }

            try
            {
                string raw = File.ReadAllText(statePath, Encoding.UTF8);
                if (string.IsNullOrWhiteSpace(raw))
                {
                    return result;
                }

                JavaScriptSerializer serializer = new JavaScriptSerializer();
                Dictionary<string, object> dict = serializer.DeserializeObject(raw) as Dictionary<string, object>;
                if (dict == null)
                {
                    return result;
                }

                object installsObj;
                if (dict.TryGetValue("installs", out installsObj))
                {
                    Dictionary<string, object> installsDict = installsObj as Dictionary<string, object>;
                    if (installsDict != null)
                    {
                        foreach (KeyValuePair<string, object> kv in installsDict)
                        {
                            Dictionary<string, object> entryDict = kv.Value as Dictionary<string, object>;
                            if (entryDict != null && !string.IsNullOrWhiteSpace(kv.Key))
                            {
                                ShortcutBindingState parsed = ParseSingleBindingState(entryDict, kv.Key);
                                result[Path.GetFullPath(kv.Key)] = parsed;
                            }
                        }
                        return result;
                    }
                }

                // Legacy single-install format compatibility
                string legacyExe = ReadStringRaw(dict, "trayExePath");
                if (!string.IsNullOrWhiteSpace(legacyExe))
                {
                    ShortcutBindingState parsed = ParseSingleBindingState(dict, legacyExe);
                    result[Path.GetFullPath(legacyExe)] = parsed;
                }
            }
            catch
            {
            }

            return result;
        }

        private static ShortcutBindingState ParseSingleBindingState(Dictionary<string, object> dict, string trayExeKey)
        {
            ShortcutBindingState state = new ShortcutBindingState
            {
                TrayExePath = trayExeKey,
                ManagedShortcuts = new List<string>()
            };

            object autoObj;
            if (dict.TryGetValue("autoRepairEnabled", out autoObj) && autoObj is bool)
            {
                state.AutoRepairEnabled = (bool)autoObj;
            }

            object listObj;
            if (dict.TryGetValue("managedShortcuts", out listObj))
            {
                object[] arr = listObj as object[];
                System.Collections.ArrayList al = listObj as System.Collections.ArrayList;
                if (arr != null)
                {
                    foreach (object o in arr)
                    {
                        string s = o as string;
                        if (!string.IsNullOrWhiteSpace(s)) state.ManagedShortcuts.Add(s);
                    }
                }
                else if (al != null)
                {
                    foreach (object o in al)
                    {
                        string s = o as string;
                        if (!string.IsNullOrWhiteSpace(s)) state.ManagedShortcuts.Add(s);
                    }
                }
            }

            return state;
        }

        private static void SaveShortcutBackupMapAtomic(string backupPath, Dictionary<string, ShortcutBackupEntry> map)
        {
            if (string.IsNullOrWhiteSpace(backupPath))
            {
                return;
            }

            JavaScriptSerializer serializer = new JavaScriptSerializer();
            string json = serializer.Serialize(map);
            WriteFileAtomicUtf8NoBom(backupPath, json);
        }

        private static void SaveAllShortcutStatesAtomic(string statePath, Dictionary<string, ShortcutBindingState> states)
        {
            if (string.IsNullOrWhiteSpace(statePath) || states == null)
            {
                return;
            }

            Dictionary<string, object> installsPayload = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase);
            foreach (KeyValuePair<string, ShortcutBindingState> kv in states)
            {
                if (kv.Value == null || string.IsNullOrWhiteSpace(kv.Key)) continue;
                Dictionary<string, object> entry = new Dictionary<string, object>();
                entry["autoRepairEnabled"] = kv.Value.AutoRepairEnabled;
                entry["managedShortcuts"] = (kv.Value.ManagedShortcuts ?? new List<string>()).ToArray();
                installsPayload[kv.Key] = entry;
            }

            Dictionary<string, object> root = new Dictionary<string, object>();
            root["version"] = 2;
            root["installs"] = installsPayload;

            JavaScriptSerializer serializer = new JavaScriptSerializer();
            string json = serializer.Serialize(root);
            WriteFileAtomicUtf8NoBom(statePath, json);
        }

        private static void WriteFileAtomicUtf8NoBom(string targetPath, string content)
        {
            string fullPath = Path.GetFullPath(targetPath);
            string parent = Path.GetDirectoryName(fullPath);
            if (!string.IsNullOrWhiteSpace(parent))
            {
                Directory.CreateDirectory(parent);
            }

            string tempPath = fullPath + ".tmp." + Guid.NewGuid().ToString("N");
            try
            {
                File.WriteAllText(tempPath, content, new UTF8Encoding(false));
                if (File.Exists(fullPath))
                {
                    // Strictly atomic replace only: never fall back to non-atomic copy-overwrite
                    File.Replace(tempPath, fullPath, null, true);
                    return;
                }
                File.Move(tempPath, fullPath);
            }
            finally
            {
                if (File.Exists(tempPath))
                {
                    try { File.Delete(tempPath); } catch { }
                }
            }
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

        private static string ReadStringStrict(Dictionary<string, object> dict, string key)
        {
            object val;
            if (!dict.TryGetValue(key, out val) || !(val is string))
            {
                return null;
            }

            string text = ((string)val).Trim();
            return text.Length > 0 ? text : null;
        }
    }
}
