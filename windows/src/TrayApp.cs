using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("T3CodeTray")]
[assembly: AssemblyDescription("Windows System Tray Companion for T3 Code")]
[assembly: AssemblyVersion("0.4.0.0")]
[assembly: AssemblyFileVersion("0.4.0.0")]

namespace T3CodeTray
{
    internal sealed class TrayAppContext : ApplicationContext
    {
        private readonly NotifyIcon notifyIcon;
        private readonly ContextMenuStrip menu;
        private readonly ToolStripMenuItem statusItem;
        private readonly ToolStripMenuItem toggleWindowItem;
        private readonly ToolStripMenuItem openBrowserItem;
        private readonly ToolStripMenuItem refreshItem;
        private readonly ToolStripMenuItem closeToTrayItem;
        private readonly ToolStripMenuItem autoStartT3Item;
        private readonly ToolStripMenuItem autoStartTrayItem;
        private readonly ToolStripMenuItem bindShortcutItem;
        private readonly ToolStripMenuItem quitT3Item;
        private readonly ToolStripMenuItem exitItem;
        private readonly System.Windows.Forms.Timer pollTimer;
        private readonly SynchronizationContext uiContext;
        private readonly T3WindowController windowController;
        private readonly CloseButtonInterceptor closeInterceptor;
        private readonly EventWaitHandle activateEvent;
        private readonly RegisteredWaitHandle activateWaitHandle;

        private RuntimeSnapshot currentSnapshot;
        private Icon runningIcon;
        private Icon stoppedIcon;
        private int refreshInFlight;
        private bool shownCloseToTrayTip;
        private bool disposed;

        public TrayAppContext(bool launchDesktopOnStart, EventWaitHandle activateEventHandle)
        {
            uiContext = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
            windowController = new T3WindowController();
            activateEvent = activateEventHandle;

            string desktopExe = T3Inspector.ResolveDesktopExePath();
            runningIcon = CreateTrayIcon(desktopExe, true);
            stoppedIcon = CreateTrayIcon(desktopExe, false);

            menu = new ContextMenuStrip();
            menu.Opening += delegate
            {
                UpdateWindowActionText();
                RefreshStartupAndShortcutStates();
            };

            statusItem = new ToolStripMenuItem("服务端状态：检测中...") { Enabled = false };
            toggleWindowItem = new ToolStripMenuItem("打开 T3 Code", null, OnToggleWindow);
            openBrowserItem = new ToolStripMenuItem("在浏览器中打开", null, OnOpenBrowser) { Enabled = false };
            refreshItem = new ToolStripMenuItem("立即刷新状态", null, OnRefreshNow);

            closeToTrayItem = new ToolStripMenuItem("关闭窗口时收起到托盘", null, OnToggleCloseToTray) { Checked = true };
            autoStartT3Item = new ToolStripMenuItem("开机自动启动 T3 Code（含托盘）", null, OnToggleAutoStartT3);
            autoStartTrayItem = new ToolStripMenuItem("开机自动启动托盘图标（仅托盘）", null, OnToggleAutoStartTrayOnly);
            bindShortcutItem = new ToolStripMenuItem("绑定到 T3 Code 快捷方式（启动 T3 自动开托盘）", null, OnToggleBindShortcuts);
            RefreshStartupAndShortcutStates();

            quitT3Item = new ToolStripMenuItem("彻底退出 T3 Code", null, OnQuitT3Code);
            exitItem = new ToolStripMenuItem("退出托盘（不关闭 T3 Code）", null, OnExit);

            menu.Items.AddRange(new ToolStripItem[]
            {
                statusItem,
                new ToolStripSeparator(),
                toggleWindowItem,
                openBrowserItem,
                refreshItem,
                new ToolStripSeparator(),
                closeToTrayItem,
                autoStartT3Item,
                autoStartTrayItem,
                bindShortcutItem,
                new ToolStripSeparator(),
                quitT3Item,
                exitItem
            });

            notifyIcon = new NotifyIcon
            {
                Icon = stoppedIcon,
                Text = "T3 Code: 正在检测状态...",
                ContextMenuStrip = menu,
                Visible = true
            };
            notifyIcon.DoubleClick += OnToggleWindow;

            closeInterceptor = new CloseButtonInterceptor(windowController, OnInterceptCloseButton);

            if (activateEvent != null)
            {
                activateWaitHandle = ThreadPool.RegisterWaitForSingleObject(
                    activateEvent,
                    delegate
                    {
                        if (disposed) return;
                        uiContext.Post(delegate
                        {
                            if (!disposed)
                            {
                                ShowOrLaunchDesktop();
                            }
                        }, null);
                    },
                    null,
                    -1,
                    false);
            }

            pollTimer = new System.Windows.Forms.Timer { Interval = 3000 };
            pollTimer.Tick += delegate { TriggerRefresh(); };
            pollTimer.Start();

            TriggerRefresh();

            if (launchDesktopOnStart)
            {
                uiContext.Post(delegate
                {
                    if (!disposed)
                    {
                        ShowOrLaunchDesktop();
                    }
                }, null);
            }
        }

        private void OnInterceptCloseButton(IntPtr rootHwnd)
        {
            uiContext.Post(delegate
            {
                if (disposed) return;
                if (windowController.HideWindow(rootHwnd))
                {
                    UpdateWindowActionText();
                    if (!shownCloseToTrayTip)
                    {
                        shownCloseToTrayTip = true;
                        ShowTip(
                            "T3 Code 已收起到托盘",
                            "双击托盘图标可恢复窗口；如需彻底关闭，请右键托盘选择「彻底退出 T3 Code」或按住 Shift 点击关闭。",
                            ToolTipIcon.Info);
                    }
                }
            }, null);
        }

        private void TriggerRefresh()
        {
            if (disposed || Interlocked.CompareExchange(ref refreshInFlight, 1, 0) != 0)
            {
                return;
            }

            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    RuntimeSnapshot snap = T3Inspector.InspectCurrent(false);
                    uiContext.Post(delegate
                    {
                        if (disposed) return;
                        ApplySnapshot(snap);
                    }, null);
                }
                finally
                {
                    Interlocked.Exchange(ref refreshInFlight, 0);
                }
            });
        }

        private void ApplySnapshot(RuntimeSnapshot snap)
        {
            currentSnapshot = snap;

            if (snap.IsRunning)
            {
                string portText = snap.Port > 0 ? string.Format("（端口 {0}）", snap.Port) : "";
                statusItem.Text = "服务端状态：运行中" + portText;
            }
            else
            {
                statusItem.Text = "服务端状态：未运行";
            }

            openBrowserItem.Enabled = snap.IsRunning && T3Inspector.IsSafeHttpUrl(snap.Origin);
            notifyIcon.Icon = snap.IsRunning ? runningIcon : stoppedIcon;
            notifyIcon.Text = T3Inspector.BuildTooltipText(snap);

            UpdateWindowActionText();
        }

        private void UpdateWindowActionText()
        {
            DesktopWindowState state = windowController.GetWindowState();
            if (state == DesktopWindowState.Visible)
            {
                toggleWindowItem.Text = "隐藏 T3 Code 到托盘";
                quitT3Item.Enabled = true;
            }
            else if (state == DesktopWindowState.HiddenToTray)
            {
                toggleWindowItem.Text = "显示 T3 Code 窗口";
                quitT3Item.Enabled = true;
            }
            else
            {
                toggleWindowItem.Text = "打开 T3 Code";
                quitT3Item.Enabled = false;
            }
        }

        private void OnToggleWindow(object sender, EventArgs e)
        {
            DesktopWindowState state = windowController.GetWindowState();
            if (state == DesktopWindowState.Visible)
            {
                windowController.HideWindows();
                UpdateWindowActionText();
                return;
            }

            ShowOrLaunchDesktop();
        }

        private void OnToggleCloseToTray(object sender, EventArgs e)
        {
            closeToTrayItem.Checked = !closeToTrayItem.Checked;
            closeInterceptor.Enabled = closeToTrayItem.Checked;
        }

        private void OnQuitT3Code(object sender, EventArgs e)
        {
            bool closed = windowController.CloseAllT3Windows();
            if (!closed)
            {
                ShowTip("T3 Code 未运行", "当前未检测到运行中的 T3 Code 桌面窗口。", ToolTipIcon.Info);
            }
            TriggerRefresh();
        }

        private void ShowOrLaunchDesktop()
        {
            if (windowController.ShowAndActivateWindows())
            {
                UpdateWindowActionText();
                return;
            }

            string exePath = currentSnapshot != null ? currentSnapshot.DesktopExePath : T3Inspector.ResolveDesktopExePath();
            if (!string.IsNullOrWhiteSpace(exePath))
            {
                try
                {
                    Process.Start(new ProcessStartInfo(exePath) { UseShellExecute = true });
                    UpdateWindowActionText();
                    return;
                }
                catch (Exception ex)
                {
                    ShowTip("打开 T3 Code 失败", ex.Message, ToolTipIcon.Error);
                    return;
                }
            }

            if (currentSnapshot != null && currentSnapshot.IsRunning && T3Inspector.IsSafeHttpUrl(currentSnapshot.Origin))
            {
                OnOpenBrowser(this, EventArgs.Empty);
                return;
            }

            ShowTip("未找到 T3 Code", "未检测到 T3 Code 桌面端，请先安装 T3 Code。", ToolTipIcon.Warning);
        }

        private void OnOpenBrowser(object sender, EventArgs e)
        {
            if (currentSnapshot == null || !T3Inspector.IsSafeHttpUrl(currentSnapshot.Origin))
            {
                ShowTip("无法打开网页", "当前未检测到运行中的 T3 Code 本地地址。", ToolTipIcon.Warning);
                return;
            }

            try
            {
                Process.Start(new ProcessStartInfo(currentSnapshot.Origin) { UseShellExecute = true });
            }
            catch (Exception ex)
            {
                ShowTip("打开浏览器失败", ex.Message, ToolTipIcon.Error);
            }
        }

        private void OnRefreshNow(object sender, EventArgs e)
        {
            TriggerRefresh();
        }

        private void RefreshStartupAndShortcutStates()
        {
            AutoStartMode mode = T3Inspector.GetAutoStartMode(Application.ExecutablePath);
            autoStartT3Item.Checked = mode == AutoStartMode.TrayAndT3Code;
            autoStartTrayItem.Checked = mode == AutoStartMode.TrayOnly;

            string[] shortcuts = T3Inspector.FindDefaultT3ShortcutPaths();
            bindShortcutItem.Checked = T3Inspector.AreShortcutsBound(Application.ExecutablePath, shortcuts);
        }

        private void OnToggleAutoStartT3(object sender, EventArgs e)
        {
            AutoStartMode target = autoStartT3Item.Checked ? AutoStartMode.Disabled : AutoStartMode.TrayAndT3Code;
            try
            {
                T3Inspector.SetAutoStartMode(Application.ExecutablePath, target);
                RefreshStartupAndShortcutStates();
                ShowTip(
                    "开机自启设置已更新",
                    target == AutoStartMode.TrayAndT3Code
                        ? "已开启：下次登录 Windows 将自动启动 T3 Code 与托盘图标。"
                        : "已关闭开机自动启动。",
                    ToolTipIcon.Info);
            }
            catch (Exception ex)
            {
                ShowTip("设置开机自启失败", ex.Message, ToolTipIcon.Error);
            }
        }

        private void OnToggleAutoStartTrayOnly(object sender, EventArgs e)
        {
            AutoStartMode target = autoStartTrayItem.Checked ? AutoStartMode.Disabled : AutoStartMode.TrayOnly;
            try
            {
                T3Inspector.SetAutoStartMode(Application.ExecutablePath, target);
                RefreshStartupAndShortcutStates();
                ShowTip(
                    "开机自启设置已更新",
                    target == AutoStartMode.TrayOnly
                        ? "已开启：下次登录 Windows 将仅自动启动 T3 托盘图标。"
                        : "已关闭开机自动启动。",
                    ToolTipIcon.Info);
            }
            catch (Exception ex)
            {
                ShowTip("设置开机自启失败", ex.Message, ToolTipIcon.Error);
            }
        }

        private void OnToggleBindShortcuts(object sender, EventArgs e)
        {
            string[] shortcuts = T3Inspector.FindDefaultT3ShortcutPaths();
            string backupPath = T3Inspector.ResolveDefaultShortcutBackupPath();

            try
            {
                if (bindShortcutItem.Checked)
                {
                    int restored = T3Inspector.RestoreShortcuts(shortcuts, backupPath);
                    RefreshStartupAndShortcutStates();
                    ShowTip(
                        "已解除快捷方式绑定",
                        string.Format("已还原 {0} 个 T3 Code 快捷方式为原始启动方式。", restored),
                        ToolTipIcon.Info);
                }
                else
                {
                    int bound = T3Inspector.BindShortcuts(Application.ExecutablePath, shortcuts, backupPath);
                    RefreshStartupAndShortcutStates();
                    ShowTip(
                        "已绑定 T3 Code 快捷方式",
                        string.Format("已绑定 {0} 个快捷方式，今后从快捷方式启动 T3 Code 时会自动开启托盘。", bound),
                        ToolTipIcon.Info);
                }
            }
            catch (Exception ex)
            {
                RefreshStartupAndShortcutStates();
                ShowTip("更新快捷方式绑定失败", ex.Message, ToolTipIcon.Error);
            }
        }

        private void ShowTip(string title, string message, ToolTipIcon icon)
        {
            if (disposed || notifyIcon == null) return;
            notifyIcon.ShowBalloonTip(3000, title, message, icon);
        }

        private void OnExit(object sender, EventArgs e)
        {
            windowController.RestoreHiddenWindowsIfAny();
            ExitThread();
        }

        protected override void Dispose(bool disposing)
        {
            if (!disposed && disposing)
            {
                disposed = true;
                if (closeInterceptor != null) closeInterceptor.Dispose();
                windowController.RestoreHiddenWindowsIfAny();
                if (activateWaitHandle != null) activateWaitHandle.Unregister(null);
                if (activateEvent != null) activateEvent.Dispose();
                pollTimer.Stop();
                pollTimer.Dispose();
                notifyIcon.Visible = false;
                notifyIcon.Dispose();
                menu.Dispose();
                if (runningIcon != null) runningIcon.Dispose();
                if (stoppedIcon != null) stoppedIcon.Dispose();
            }
            base.Dispose(disposing);
        }

        private static Icon CreateTrayIcon(string desktopExePath, bool isRunning)
        {
            using (Bitmap canvas = new Bitmap(32, 32))
            using (Graphics g = Graphics.FromImage(canvas))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.Clear(Color.Transparent);

                bool drewAssociated = false;
                if (!string.IsNullOrWhiteSpace(desktopExePath))
                {
                    try
                    {
                        using (Icon assoc = Icon.ExtractAssociatedIcon(desktopExePath))
                        {
                            if (assoc != null)
                            {
                                g.DrawIcon(assoc, new Rectangle(0, 0, 32, 32));
                                drewAssociated = true;
                            }
                        }
                    }
                    catch
                    {
                        drewAssociated = false;
                    }
                }

                if (!drewAssociated)
                {
                    using (SolidBrush bg = new SolidBrush(Color.FromArgb(24, 24, 27)))
                    using (SolidBrush fg = new SolidBrush(Color.White))
                    using (Font font = new Font("Segoe UI", 12f, FontStyle.Bold, GraphicsUnit.Pixel))
                    {
                        g.FillEllipse(bg, 1, 1, 30, 30);
                        StringFormat sf = new StringFormat
                        {
                            Alignment = StringAlignment.Center,
                            LineAlignment = StringAlignment.Center
                        };
                        g.DrawString("T3", font, fg, new RectangleF(0, 0, 32, 32), sf);
                    }
                }

                Color dotColor = isRunning ? Color.FromArgb(34, 197, 94) : Color.FromArgb(148, 163, 184);
                using (SolidBrush border = new SolidBrush(Color.FromArgb(18, 18, 22)))
                using (SolidBrush dot = new SolidBrush(dotColor))
                {
                    g.FillEllipse(border, 19, 19, 13, 13);
                    g.FillEllipse(dot, 21, 21, 9, 9);
                }

                IntPtr hIcon = canvas.GetHicon();
                try
                {
                    using (Icon temp = Icon.FromHandle(hIcon))
                    {
                        return (Icon)temp.Clone();
                    }
                }
                finally
                {
                    NativeMethods.DestroyIcon(hIcon);
                }
            }
        }
    }

    internal static class Program
    {
        private const string MutexName = "Local\\T3CodeTray_SingleInstance";
        private const string ActivateEventName = "Local\\T3CodeTray_ActivateEvent";

        [STAThread]
        private static void Main(string[] args)
        {
            NativeMethods.EnableDpiAwareness();

            bool launchRequested = T3Inspector.HasLaunchArgument(args);
            bool createdNew;
            using (Mutex mutex = new Mutex(true, MutexName, out createdNew))
            {
                if (!createdNew)
                {
                    if (launchRequested)
                    {
                        SignalExistingInstance();
                    }
                    return;
                }

                EventWaitHandle activateEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ActivateEventName);
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new TrayAppContext(launchRequested, activateEvent));
            }
        }

        private static void SignalExistingInstance()
        {
            for (int attempt = 0; attempt < 5; attempt++)
            {
                try
                {
                    using (EventWaitHandle ev = EventWaitHandle.OpenExisting(ActivateEventName))
                    {
                        ev.Set();
                        return;
                    }
                }
                catch
                {
                    Thread.Sleep(50);
                }
            }
        }
    }
}
