using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace T3CodeTray
{
    internal static class NativeMethods
    {
        internal const uint GW_OWNER = 4;
        internal const uint GA_ROOT = 2;
        internal const int SW_HIDE = 0;
        internal const int SW_SHOW = 5;
        internal const int SW_RESTORE = 9;

        internal const int WH_MOUSE_LL = 14;
        internal const int WM_LBUTTONDOWN = 0x0201;
        internal const int WM_LBUTTONUP = 0x0202;
        internal const uint WM_CLOSE = 0x0010;
        internal const uint WM_NCHITTEST = 0x0084;
        internal const uint SMTO_ABORTIFHUNG = 0x0002;
        internal const int VK_SHIFT = 0x10;

        internal static readonly IntPtr DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = new IntPtr(-4);

        [StructLayout(LayoutKind.Sequential)]
        internal struct POINT
        {
            public int X;
            public int Y;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct RECT
        {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct MSLLHOOKSTRUCT
        {
            public POINT pt;
            public uint mouseData;
            public uint flags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        internal delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
        internal delegate IntPtr LowLevelMouseProc(int nCode, IntPtr wParam, IntPtr lParam);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool DestroyIcon(IntPtr hIcon);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        internal static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        internal static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        internal static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        internal static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);

        [DllImport("user32.dll")]
        internal static extern IntPtr GetAncestor(IntPtr hWnd, uint gaFlags);

        [DllImport("user32.dll")]
        internal static extern IntPtr WindowFromPoint(POINT point);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        internal static extern IntPtr SendMessageTimeout(
            IntPtr hWnd,
            uint msg,
            IntPtr wParam,
            IntPtr lParam,
            uint fuFlags,
            uint uTimeout,
            out IntPtr lpdwResult);

        [DllImport("user32.dll")]
        internal static extern short GetAsyncKeyState(int vKey);

        [DllImport("user32.dll", SetLastError = true)]
        internal static extern IntPtr SetWindowsHookEx(int idHook, LowLevelMouseProc lpfn, IntPtr hMod, uint dwThreadId);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool UnhookWindowsHookEx(IntPtr hhk);

        [DllImport("user32.dll")]
        internal static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        internal static extern IntPtr GetModuleHandle(string lpModuleName);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool SetProcessDpiAwarenessContext(IntPtr value);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        internal static extern bool SetProcessDPIAware();

        [DllImport("user32.dll")]
        internal static extern uint GetDpiForWindow(IntPtr hWnd);

        internal static void EnableDpiAwareness()
        {
            try
            {
                if (SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2))
                {
                    return;
                }
            }
            catch
            {
            }

            try
            {
                SetProcessDPIAware();
            }
            catch
            {
            }
        }

        internal static double GetWindowDpiScale(IntPtr hWnd)
        {
            try
            {
                uint dpi = GetDpiForWindow(hWnd);
                if (dpi >= 48 && dpi <= 480)
                {
                    return dpi / 96.0;
                }
            }
            catch
            {
            }
            return 1.0;
        }
    }

    internal enum DesktopWindowState
    {
        NotRunning,
        Visible,
        HiddenToTray
    }

    internal sealed class T3WindowController
    {
        private readonly List<IntPtr> hiddenHandles = new List<IntPtr>();
        private readonly Dictionary<uint, bool> pidCache = new Dictionary<uint, bool>();
        private DateTime pidCacheUpdatedUtc = DateTime.MinValue;

        public DesktopWindowState GetWindowState()
        {
            PruneDeadHandles();
            if (hiddenHandles.Count > 0)
            {
                return DesktopWindowState.HiddenToTray;
            }

            if (FindT3MainWindows(true).Count > 0)
            {
                return DesktopWindowState.Visible;
            }

            if (FindT3MainWindows(false).Count > 0)
            {
                return DesktopWindowState.HiddenToTray;
            }

            return DesktopWindowState.NotRunning;
        }

        public bool IsT3MainWindowFast(IntPtr rootHwnd)
        {
            if (rootHwnd == IntPtr.Zero || !NativeMethods.IsWindow(rootHwnd))
            {
                return false;
            }

            if (NativeMethods.GetWindow(rootHwnd, NativeMethods.GW_OWNER) != IntPtr.Zero)
            {
                return false;
            }

            StringBuilder cls = new StringBuilder(64);
            NativeMethods.GetClassName(rootHwnd, cls, cls.Capacity);
            if (!string.Equals(cls.ToString(), "Chrome_WidgetWin_1", StringComparison.Ordinal))
            {
                return false;
            }

            uint pid;
            NativeMethods.GetWindowThreadProcessId(rootHwnd, out pid);
            if (pid == 0)
            {
                return false;
            }

            DateTime now = DateTime.UtcNow;
            if ((now - pidCacheUpdatedUtc).TotalSeconds > 15)
            {
                pidCache.Clear();
                pidCacheUpdatedUtc = now;
            }

            bool isT3;
            if (pidCache.TryGetValue(pid, out isT3))
            {
                return isT3;
            }

            isT3 = CheckPidIsT3Desktop(pid);
            pidCache[pid] = isT3;
            return isT3;
        }

        public bool HideWindow(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !NativeMethods.IsWindow(hWnd))
            {
                return false;
            }

            if (!hiddenHandles.Contains(hWnd))
            {
                hiddenHandles.Add(hWnd);
            }
            NativeMethods.ShowWindow(hWnd, NativeMethods.SW_HIDE);
            return true;
        }

        public bool HideWindows()
        {
            List<IntPtr> visible = FindT3MainWindows(true);
            if (visible.Count == 0)
            {
                return false;
            }

            foreach (IntPtr hWnd in visible)
            {
                HideWindow(hWnd);
            }

            return true;
        }

        public bool ShowAndActivateWindows()
        {
            PruneDeadHandles();

            List<IntPtr> targets = new List<IntPtr>();
            if (hiddenHandles.Count > 0)
            {
                targets.AddRange(hiddenHandles);
                hiddenHandles.Clear();
            }
            else
            {
                targets = FindT3MainWindows(true);
                if (targets.Count == 0)
                {
                    targets = FindT3MainWindows(false);
                }
            }

            if (targets.Count == 0)
            {
                return false;
            }

            IntPtr lastShown = IntPtr.Zero;
            foreach (IntPtr hWnd in targets)
            {
                if (!NativeMethods.IsWindow(hWnd))
                {
                    continue;
                }

                NativeMethods.ShowWindow(hWnd, NativeMethods.SW_SHOW);
                if (NativeMethods.IsIconic(hWnd))
                {
                    NativeMethods.ShowWindow(hWnd, NativeMethods.SW_RESTORE);
                }
                lastShown = hWnd;
            }

            if (lastShown != IntPtr.Zero)
            {
                NativeMethods.SetForegroundWindow(lastShown);
                return true;
            }

            return false;
        }

        public bool CloseAllT3Windows()
        {
            PruneDeadHandles();
            List<IntPtr> all = new List<IntPtr>();
            foreach (IntPtr hWnd in hiddenHandles)
            {
                if (!all.Contains(hWnd))
                {
                    all.Add(hWnd);
                }
            }
            hiddenHandles.Clear();

            foreach (IntPtr hWnd in FindT3MainWindows(false))
            {
                if (!all.Contains(hWnd))
                {
                    all.Add(hWnd);
                }
            }

            if (all.Count == 0)
            {
                return false;
            }

            foreach (IntPtr hWnd in all)
            {
                if (NativeMethods.IsWindow(hWnd))
                {
                    NativeMethods.PostMessage(hWnd, NativeMethods.WM_CLOSE, IntPtr.Zero, IntPtr.Zero);
                }
            }

            return true;
        }

        public void RestoreHiddenWindowsIfAny()
        {
            PruneDeadHandles();
            foreach (IntPtr hWnd in hiddenHandles)
            {
                if (NativeMethods.IsWindow(hWnd))
                {
                    NativeMethods.ShowWindow(hWnd, NativeMethods.SW_SHOW);
                }
            }
            hiddenHandles.Clear();
        }

        private void PruneDeadHandles()
        {
            for (int i = hiddenHandles.Count - 1; i >= 0; i--)
            {
                if (!NativeMethods.IsWindow(hiddenHandles[i]))
                {
                    hiddenHandles.RemoveAt(i);
                }
            }
        }

        private static bool CheckPidIsT3Desktop(uint pid)
        {
            int selfPid = Process.GetCurrentProcess().Id;
            if ((int)pid == selfPid)
            {
                return false;
            }

            try
            {
                using (Process proc = Process.GetProcessById((int)pid))
                {
                    return T3Inspector.IsT3DesktopProcessName(proc.ProcessName);
                }
            }
            catch
            {
                return false;
            }
        }

        private static List<IntPtr> FindT3MainWindows(bool visibleOnly)
        {
            HashSet<uint> t3Pids = CollectT3DesktopPids();
            List<IntPtr> results = new List<IntPtr>();
            if (t3Pids.Count == 0)
            {
                return results;
            }

            NativeMethods.EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
            {
                uint pid;
                NativeMethods.GetWindowThreadProcessId(hWnd, out pid);
                if (!t3Pids.Contains(pid))
                {
                    return true;
                }

                if (visibleOnly && !NativeMethods.IsWindowVisible(hWnd))
                {
                    return true;
                }

                if (NativeMethods.GetWindow(hWnd, NativeMethods.GW_OWNER) != IntPtr.Zero)
                {
                    return true;
                }

                if (NativeMethods.GetWindowTextLength(hWnd) <= 0)
                {
                    return true;
                }

                StringBuilder cls = new StringBuilder(64);
                NativeMethods.GetClassName(hWnd, cls, cls.Capacity);
                if (!string.Equals(cls.ToString(), "Chrome_WidgetWin_1", StringComparison.Ordinal))
                {
                    return true;
                }

                results.Add(hWnd);
                return true;
            }, IntPtr.Zero);

            return results;
        }

        private static HashSet<uint> CollectT3DesktopPids()
        {
            HashSet<uint> pids = new HashSet<uint>();
            int selfPid = Process.GetCurrentProcess().Id;

            try
            {
                foreach (Process proc in Process.GetProcesses())
                {
                    try
                    {
                        if (proc.Id != selfPid && T3Inspector.IsT3DesktopProcessName(proc.ProcessName))
                        {
                            pids.Add((uint)proc.Id);
                        }
                    }
                    catch
                    {
                    }
                    finally
                    {
                        proc.Dispose();
                    }
                }
            }
            catch
            {
            }

            return pids;
        }
    }

    internal sealed class CloseButtonInterceptor : IDisposable
    {
        private readonly T3WindowController windowController;
        private readonly Action<IntPtr> onInterceptClose;
        private readonly NativeMethods.LowLevelMouseProc hookProc;
        private IntPtr hookHandle;
        private bool swallowingCloseClick;
        private bool disposed;

        public bool Enabled { get; set; }

        public CloseButtonInterceptor(T3WindowController controller, Action<IntPtr> onInterceptCloseCallback)
        {
            windowController = controller;
            onInterceptClose = onInterceptCloseCallback;
            hookProc = HookCallback;
            Enabled = true;

            IntPtr moduleHandle = NativeMethods.GetModuleHandle(null);
            hookHandle = NativeMethods.SetWindowsHookEx(NativeMethods.WH_MOUSE_LL, hookProc, moduleHandle, 0);
        }

        private IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode < 0 || disposed)
            {
                return NativeMethods.CallNextHookEx(hookHandle, nCode, wParam, lParam);
            }

            int msg = wParam.ToInt32();
            if (msg == NativeMethods.WM_LBUTTONUP)
            {
                if (swallowingCloseClick)
                {
                    swallowingCloseClick = false;
                    return new IntPtr(1);
                }
                return NativeMethods.CallNextHookEx(hookHandle, nCode, wParam, lParam);
            }

            if (msg != NativeMethods.WM_LBUTTONDOWN || !Enabled)
            {
                return NativeMethods.CallNextHookEx(hookHandle, nCode, wParam, lParam);
            }

            try
            {
                bool shiftPressed = (NativeMethods.GetAsyncKeyState(NativeMethods.VK_SHIFT) & 0x8000) != 0;
                if (shiftPressed)
                {
                    return NativeMethods.CallNextHookEx(hookHandle, nCode, wParam, lParam);
                }

                NativeMethods.MSLLHOOKSTRUCT info = (NativeMethods.MSLLHOOKSTRUCT)Marshal.PtrToStructure(
                    lParam,
                    typeof(NativeMethods.MSLLHOOKSTRUCT));

                IntPtr hitHwnd = NativeMethods.WindowFromPoint(info.pt);
                if (hitHwnd == IntPtr.Zero)
                {
                    return NativeMethods.CallNextHookEx(hookHandle, nCode, wParam, lParam);
                }

                IntPtr rootHwnd = NativeMethods.GetAncestor(hitHwnd, NativeMethods.GA_ROOT);
                if (rootHwnd == IntPtr.Zero)
                {
                    rootHwnd = hitHwnd;
                }

                if (!windowController.IsT3MainWindowFast(rootHwnd))
                {
                    return NativeMethods.CallNextHookEx(hookHandle, nCode, wParam, lParam);
                }

                NativeMethods.RECT rect;
                if (!NativeMethods.GetWindowRect(rootHwnd, out rect))
                {
                    return NativeMethods.CallNextHookEx(hookHandle, nCode, wParam, lParam);
                }

                double dpiScale = NativeMethods.GetWindowDpiScale(rootHwnd);
                if (!T3Inspector.IsPointInTopRightCloseZone(
                    info.pt.X,
                    info.pt.Y,
                    rect.Left,
                    rect.Top,
                    rect.Right,
                    rect.Bottom,
                    dpiScale))
                {
                    return NativeMethods.CallNextHookEx(hookHandle, nCode, wParam, lParam);
                }

                IntPtr packedPoint = unchecked((IntPtr)(long)(uint)(((info.pt.Y & 0xFFFF) << 16) | (info.pt.X & 0xFFFF)));
                IntPtr hitResult;
                IntPtr sendOk = NativeMethods.SendMessageTimeout(
                    rootHwnd,
                    NativeMethods.WM_NCHITTEST,
                    IntPtr.Zero,
                    packedPoint,
                    NativeMethods.SMTO_ABORTIFHUNG,
                    50,
                    out hitResult);

                int hitCode = sendOk != IntPtr.Zero ? hitResult.ToInt32() : 0;
                if (hitCode != T3Inspector.HitTestClose && hitHwnd != rootHwnd)
                {
                    IntPtr childResult;
                    IntPtr childOk = NativeMethods.SendMessageTimeout(
                        hitHwnd,
                        NativeMethods.WM_NCHITTEST,
                        IntPtr.Zero,
                        packedPoint,
                        NativeMethods.SMTO_ABORTIFHUNG,
                        50,
                        out childResult);
                    if (childOk != IntPtr.Zero)
                    {
                        hitCode = childResult.ToInt32();
                    }
                }

                if (T3Inspector.ShouldInterceptCloseHitTest(hitCode, Enabled, shiftPressed))
                {
                    swallowingCloseClick = true;
                    onInterceptClose(rootHwnd);
                    return new IntPtr(1);
                }
            }
            catch
            {
            }

            return NativeMethods.CallNextHookEx(hookHandle, nCode, wParam, lParam);
        }

        public void Dispose()
        {
            if (!disposed)
            {
                disposed = true;
                if (hookHandle != IntPtr.Zero)
                {
                    NativeMethods.UnhookWindowsHookEx(hookHandle);
                    hookHandle = IntPtr.Zero;
                }
            }
        }
    }
}
