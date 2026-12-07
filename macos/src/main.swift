import AppKit
import Darwin
import Foundation

private let activateNotificationName = Notification.Name("com.t3codetray.activate")

final class SingleInstanceLock {
    private var fileDescriptor: Int32 = -1

    func acquire() -> Bool {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("T3CodeTray", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)

        let lockPath = dir.appendingPathComponent("instance.lock").path
        let fd = open(lockPath, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        if fd < 0 {
            return true
        }

        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }

        fileDescriptor = fd
        return true
    }

    func release() {
        if fileDescriptor >= 0 {
            flock(fileDescriptor, LOCK_UN)
            close(fileDescriptor)
            fileDescriptor = -1
        }
    }

    deinit {
        release()
    }
}

final class TrayAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let launchDesktopOnStart: Bool
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var statusMenuItem: NSMenuItem!
    private var openAppMenuItem: NSMenuItem!
    private var hideAppMenuItem: NSMenuItem!
    private var openBrowserMenuItem: NSMenuItem!
    private var autoStartT3MenuItem: NSMenuItem!
    private var autoStartTrayMenuItem: NSMenuItem!
    private var launchWithT3MenuItem: NSMenuItem!
    private var quitT3MenuItem: NSMenuItem!
    private var pollTimer: Timer?

    private var runningIcon: NSImage!
    private var stoppedIcon: NSImage!
    private var currentSnapshot = RuntimeSnapshot()
    private var refreshInFlight = false

    init(launchDesktopOnStart: Bool) {
        self.launchDesktopOnStart = launchDesktopOnStart
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let desktopPath = T3Inspector.resolveDesktopAppPath()
        runningIcon = createMenuBarIcon(desktopAppPath: desktopPath, isRunning: true)
        stoppedIcon = createMenuBarIcon(desktopAppPath: desktopPath, isRunning: false)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = stoppedIcon
            button.toolTip = "T3 Code: 正在检测状态...｜左键打开，右键菜单"
            button.target = self
            button.action = #selector(onStatusBarButtonClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        menu = NSMenu()
        menu.delegate = self

        statusMenuItem = NSMenuItem(title: "服务端状态：检测中...", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false

        openAppMenuItem = NSMenuItem(title: "打开 / 唤起 T3 Code", action: #selector(onOpenDesktopApp), keyEquivalent: "")
        openAppMenuItem.target = self

        hideAppMenuItem = NSMenuItem(title: "隐藏 T3 Code", action: #selector(onHideDesktopApp), keyEquivalent: "")
        hideAppMenuItem.target = self

        openBrowserMenuItem = NSMenuItem(title: "在浏览器中打开", action: #selector(onOpenBrowser), keyEquivalent: "")
        openBrowserMenuItem.target = self
        openBrowserMenuItem.isEnabled = false

        let refreshMenuItem = NSMenuItem(title: "立即刷新状态", action: #selector(onRefreshNow), keyEquivalent: "")
        refreshMenuItem.target = self

        autoStartT3MenuItem = NSMenuItem(
            title: "开机自动启动 T3 Code（含菜单栏）",
            action: #selector(onToggleAutoStartT3),
            keyEquivalent: ""
        )
        autoStartT3MenuItem.target = self

        autoStartTrayMenuItem = NSMenuItem(
            title: "开机自动启动菜单栏图标（仅图标）",
            action: #selector(onToggleAutoStartTrayOnly),
            keyEquivalent: ""
        )
        autoStartTrayMenuItem.target = self

        launchWithT3MenuItem = NSMenuItem(
            title: "打开 T3 Code 时自动启动菜单栏",
            action: #selector(onToggleLaunchWithT3),
            keyEquivalent: ""
        )
        launchWithT3MenuItem.target = self

        quitT3MenuItem = NSMenuItem(title: "彻底退出 T3 Code", action: #selector(onQuitT3Code), keyEquivalent: "")
        quitT3MenuItem.target = self

        let exitMenuItem = NSMenuItem(title: "退出菜单栏图标（不关闭 T3 Code）", action: #selector(onExitTray), keyEquivalent: "")
        exitMenuItem.target = self

        menu.addItem(statusMenuItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(openAppMenuItem)
        menu.addItem(hideAppMenuItem)
        menu.addItem(openBrowserMenuItem)
        menu.addItem(refreshMenuItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(autoStartT3MenuItem)
        menu.addItem(autoStartTrayMenuItem)
        menu.addItem(launchWithT3MenuItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(quitT3MenuItem)
        menu.addItem(exitMenuItem)

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(onExternalActivate),
            name: activateNotificationName,
            object: nil
        )

        refreshAutoStartStates()
        triggerRefresh()

        pollTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.triggerRefresh()
        }

        if launchDesktopOnStart {
            DispatchQueue.main.async { [weak self] in
                self?.showOrLaunchDesktopApp()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        pollTimer = nil
        DistributedNotificationCenter.default().removeObserver(self)
        restoreHiddenT3IfAny()
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateDesktopActionTitle()
        refreshAutoStartStates()
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
    }

    @objc private func onStatusBarButtonClick(_ sender: AnyObject?) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) == true)

        if isRightClick {
            updateDesktopActionTitle()
            refreshAutoStartStates()
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            return
        }

        showOrLaunchDesktopApp()
    }

    @objc private func onExternalActivate() {
        DispatchQueue.main.async { [weak self] in
            self?.showOrLaunchDesktopApp()
        }
    }

    private func triggerRefresh() {
        guard !refreshInFlight else { return }
        refreshInFlight = true

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snap = T3Inspector.inspectCurrent()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.refreshInFlight = false
                self.applySnapshot(snap)
            }
        }
    }

    private func applySnapshot(_ snap: RuntimeSnapshot) {
        currentSnapshot = snap

        if snap.isRunning {
            let portText = snap.port > 0 ? "（端口 \(snap.port)）" : ""
            statusMenuItem.title = "服务端状态：运行中\(portText)"
        } else {
            statusMenuItem.title = "服务端状态：未运行"
        }

        openBrowserMenuItem.isEnabled = snap.isRunning && T3Inspector.isSafeHttpUrl(snap.origin)
        if let button = statusItem.button {
            button.image = snap.isRunning ? runningIcon : stoppedIcon
            button.toolTip = T3Inspector.buildTooltipText(snap)
        }

        updateDesktopActionTitle()
    }

    private func findRunningT3App() -> NSRunningApplication? {
        for app in NSWorkspace.shared.runningApplications {
            if app.isTerminated { continue }
            if let bundleId = app.bundleIdentifier?.lowercased(), bundleId.contains("t3code") && !bundleId.contains("tray") {
                return app
            }
            if T3Inspector.isT3DesktopAppName(app.localizedName) {
                return app
            }
            if let urlName = app.bundleURL?.deletingPathExtension().lastPathComponent,
               T3Inspector.isT3DesktopAppName(urlName) {
                return app
            }
        }
        return nil
    }

    private func updateDesktopActionTitle() {
        let running = findRunningT3App() != nil
        hideAppMenuItem.isEnabled = running
        quitT3MenuItem.isEnabled = running
    }

    @objc private func onOpenDesktopApp() {
        showOrLaunchDesktopApp()
    }

    @objc private func onHideDesktopApp() {
        if let app = findRunningT3App() {
            app.hide()
            updateDesktopActionTitle()
        }
    }

    private func showOrLaunchDesktopApp() {
        let runningApp = findRunningT3App()
        if let app = runningApp, app.isHidden {
            app.unhide()
        }

        let appUrl: URL? = runningApp?.bundleURL
            ?? (currentSnapshot.desktopAppPath ?? T3Inspector.resolveDesktopAppPath()).map { URL(fileURLWithPath: $0) }

        if let targetUrl = appUrl {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            // Opening the bundle URL sends macOS Reopen even when the Electron app is running with 0 windows.
            NSWorkspace.shared.openApplication(at: targetUrl, configuration: config) { [weak self] app, error in
                DispatchQueue.main.async {
                    if let error = error {
                        if let existing = runningApp {
                            self?.activateRunningApp(existing)
                        } else {
                            self?.showErrorAlert(title: "打开 T3 Code 失败", message: error.localizedDescription)
                        }
                        return
                    }
                    if let launched = app ?? runningApp {
                        self?.activateRunningApp(launched)
                    }
                    self?.updateDesktopActionTitle()
                }
            }
            return
        }

        if let app = runningApp {
            activateRunningApp(app)
            updateDesktopActionTitle()
            return
        }

        if currentSnapshot.isRunning, T3Inspector.isSafeHttpUrl(currentSnapshot.origin) {
            onOpenBrowser()
            return
        }

        showErrorAlert(title: "未找到 T3 Code", message: "未在 /Applications 或 ~/Applications 检测到 T3 Code，请先安装。")
    }

    private func activateRunningApp(_ app: NSRunningApplication) {
        app.unhide()
        if #available(macOS 14.0, *) {
            app.activate()
        } else {
            app.activate(options: [.activateIgnoringOtherApps])
        }
    }

    private func restoreHiddenT3IfAny() {
        if let app = findRunningT3App(), app.isHidden {
            app.unhide()
        }
    }

    @objc private func onOpenBrowser() {
        guard let origin = currentSnapshot.origin,
              T3Inspector.isSafeHttpUrl(origin),
              let url = URL(string: origin) else {
            showErrorAlert(title: "无法打开网页", message: "当前未检测到运行中的 T3 Code 本地地址。")
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func onRefreshNow() {
        triggerRefresh()
    }

    private func currentExecutablePath() -> String {
        return Bundle.main.executablePath ?? CommandLine.arguments[0]
    }

    private func refreshAutoStartStates() {
        let exePath = currentExecutablePath()
        let mode = T3Inspector.getAutoStartMode(executablePath: exePath)
        autoStartT3MenuItem.state = (mode == .trayAndT3Code) ? .on : .off
        autoStartTrayMenuItem.state = (mode == .trayOnly) ? .on : .off
        launchWithT3MenuItem.state = T3Inspector.isLaunchWithT3Enabled(executablePath: exePath) ? .on : .off
    }

    @objc private func onToggleLaunchWithT3() {
        let targetEnabled = (launchWithT3MenuItem.state != .on)
        do {
            try T3Inspector.setLaunchWithT3Enabled(executablePath: currentExecutablePath(), enabled: targetEnabled)
            refreshAutoStartStates()
        } catch {
            showErrorAlert(title: "更新联动启动失败", message: error.localizedDescription)
        }
    }

    @objc private func onToggleAutoStartT3() {
        let target: AutoStartMode = (autoStartT3MenuItem.state == .on) ? .disabled : .trayAndT3Code
        applyAutoStartMode(target)
    }

    @objc private func onToggleAutoStartTrayOnly() {
        let target: AutoStartMode = (autoStartTrayMenuItem.state == .on) ? .disabled : .trayOnly
        applyAutoStartMode(target)
    }

    private func applyAutoStartMode(_ mode: AutoStartMode) {
        do {
            try T3Inspector.setAutoStartMode(executablePath: currentExecutablePath(), mode: mode)
            refreshAutoStartStates()
        } catch {
            showErrorAlert(title: "更新开机自启失败", message: error.localizedDescription)
        }
    }

    @objc private func onQuitT3Code() {
        if let app = findRunningT3App() {
            app.terminate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.triggerRefresh()
            }
        }
    }

    @objc private func onExitTray() {
        restoreHiddenT3IfAny()
        NSApplication.shared.terminate(nil)
    }

    private func showErrorAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private func createMenuBarIcon(desktopAppPath: String?, isRunning: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.clear.setFill()
            rect.fill()

            var drewAppIcon = false
            if let path = desktopAppPath, FileManager.default.fileExists(atPath: path) {
                let appIcon = NSWorkspace.shared.icon(forFile: path)
                appIcon.draw(in: NSRect(x: 0.5, y: 0.5, width: 17, height: 17), from: .zero, operation: .sourceOver, fraction: 1.0)
                drewAppIcon = true
            }

            if !drewAppIcon {
                let badgeRect = NSRect(x: 1, y: 1, width: 16, height: 16)
                let bgPath = NSBezierPath(ovalIn: badgeRect)
                NSColor(calibratedRed: 0.10, green: 0.10, blue: 0.12, alpha: 1.0).setFill()
                bgPath.fill()

                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.boldSystemFont(ofSize: 8.5),
                    .foregroundColor: NSColor.white
                ]
                let text = NSAttributedString(string: "T3", attributes: attrs)
                let textSize = text.size()
                let textOrigin = NSPoint(
                    x: (rect.width - textSize.width) / 2.0,
                    y: (rect.height - textSize.height) / 2.0
                )
                text.draw(at: textOrigin)
            }

            let borderRect = NSRect(x: 10.5, y: 0.5, width: 7.0, height: 7.0)
            NSColor(calibratedRed: 0.08, green: 0.08, blue: 0.10, alpha: 1.0).setFill()
            NSBezierPath(ovalIn: borderRect).fill()

            let dotRect = NSRect(x: 11.5, y: 1.5, width: 5.0, height: 5.0)
            let dotColor = isRunning
                ? NSColor(calibratedRed: 0.13, green: 0.77, blue: 0.37, alpha: 1.0)
                : NSColor(calibratedRed: 0.58, green: 0.64, blue: 0.72, alpha: 1.0)
            dotColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()

            return true
        }
        image.isTemplate = false
        return image
    }
}

let cliArgs = Array(CommandLine.arguments.dropFirst())
let launchRequested = T3Inspector.hasLaunchArgument(cliArgs)
let onlyIfT3Running = T3Inspector.hasIfT3RunningArgument(cliArgs)

if onlyIfT3Running && !T3Inspector.inspectCurrent().isRunning {
    exit(0)
}

let instanceLock = SingleInstanceLock()

if !instanceLock.acquire() {
    if launchRequested {
        DistributedNotificationCenter.default().postNotificationName(
            activateNotificationName,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = TrayAppDelegate(launchDesktopOnStart: launchRequested)
app.delegate = delegate
app.run()
