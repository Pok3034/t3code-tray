import Darwin
import Foundation

@main
struct T3InspectorTests {
    static var passed = 0
    static var failed = 0

    static func assertCheck(_ condition: Bool, _ name: String) {
        if condition {
            passed += 1
            print("PASS: \(name)")
        } else {
            failed += 1
            fputs("FAIL: \(name)\n", stderr)
        }
    }

    static func main() {
        // 1. Valid 0.1.17 runtime JSON with alive PID, serverVersion & connectTunnel
        let validJson = #"{"version":1,"pid":1234,"port":3773,"origin":"http://127.0.0.1:3773","serverVersion":"0.1.17","connectTunnel":{"pid":5678,"hostname":"example.invalid","unreachable":false}}"#
        let aliveSnap = T3Inspector.parseRuntimeJson(validJson) { $0 == 1234 }
        assertCheck(
            aliveSnap.isRunning && aliveSnap.pid == 1234 && aliveSnap.port == 3773
                && aliveSnap.origin == "http://127.0.0.1:3773" && aliveSnap.serverVersion == "0.1.17"
                && aliveSnap.connectEnabled && !aliveSnap.connectUnreachable,
            "Valid 0.1.17 runtime JSON with alive PID, version and connectTunnel"
        )

        let unreachJson = #"{"pid":1234,"port":3773,"origin":"http://127.0.0.1:3773","serverVersion":"vv0.1.17\n","connectTunnel":{"unreachable":true}}"#
        let unreachSnap = T3Inspector.parseRuntimeJson(unreachJson) { _ in true }
        assertCheck(
            unreachSnap.serverVersion == "0.1.17" && unreachSnap.connectEnabled && unreachSnap.connectUnreachable,
            "Sanitizes serverVersion and parses connectTunnel.unreachable=true"
        )

        let badTypesJson = #"{"pid":1234,"port":3773,"serverVersion":999,"connectTunnel":"bad"}"#
        let badTypesSnap = T3Inspector.parseRuntimeJson(badTypesJson) { _ in true }
        assertCheck(
            badTypesSnap.serverVersion == nil && !badTypesSnap.connectEnabled && !badTypesSnap.connectUnreachable,
            "Rejects non-string serverVersion and non-object connectTunnel"
        )

        // 2. Counterexample: dead PID
        let deadSnap = T3Inspector.parseRuntimeJson(validJson) { _ in false }
        assertCheck(!deadSnap.isRunning && deadSnap.pid == 1234, "Dead PID marks isRunning=false")

        // 3. Counterexample: malformed & empty JSON
        let badSnap = T3Inspector.parseRuntimeJson("{broken json") { _ in true }
        assertCheck(!badSnap.isRunning && badSnap.port == 0 && badSnap.errorMessage != nil, "Malformed JSON handled safely")
        let emptySnap = T3Inspector.parseRuntimeJson("") { _ in true }
        assertCheck(!emptySnap.isRunning && emptySnap.origin == nil, "Empty JSON handled safely")

        // 4. Counterexample: unsafe origin & out-of-range port
        let unsafeJson = #"{"pid":1234,"port":99999,"origin":"file:///Applications/Calculator.app"}"#
        let unsafeSnap = T3Inspector.parseRuntimeJson(unsafeJson) { _ in true }
        assertCheck(unsafeSnap.port == 0 && unsafeSnap.origin == nil, "Unsafe origin and out-of-range port rejected")
        assertCheck(!T3Inspector.isSafeHttpUrl("javascript:alert(1)"), "Rejects javascript: URL")
        assertCheck(T3Inspector.isSafeHttpUrl("https://example.com:3773"), "Accepts https URL")

        // 5. Launch argument, app name & main desktop app matching (excluding Electron Helpers)
        assertCheck(T3Inspector.hasLaunchArgument(["--launch"]), "Detects --launch argument")
        assertCheck(T3Inspector.hasLaunchArgument(["--foo", "-LAUNCH"]), "Detects case-insensitive -launch argument")
        assertCheck(!T3Inspector.hasLaunchArgument(["launch", "--other"]), "Rejects non-flag launch argument")
        assertCheck(T3Inspector.hasIfT3RunningArgument(["--if-t3-running"]), "Detects --if-t3-running argument")
        assertCheck(T3Inspector.hasIfT3RunningArgument(["-IF-T3-RUNNING"]), "Detects case-insensitive -if-t3-running argument")
        assertCheck(!T3Inspector.hasIfT3RunningArgument(["--launch"]), "Does not confuse --launch with --if-t3-running")
        assertCheck(T3Inspector.isT3DesktopAppName("T3 Code (Beta)"), "Matches T3 Code (Beta) app name")
        assertCheck(T3Inspector.isT3DesktopAppName("T3 Code (Nightly)"), "Matches T3 Code (Nightly) app name")
        assertCheck(T3Inspector.isT3DesktopAppName("T3 Code"), "Matches T3 Code app name")
        assertCheck(!T3Inspector.isT3DesktopAppName("T3 Code (Beta) Helper (Renderer)"), "Rejects Electron Helper app name")
        assertCheck(!T3Inspector.isT3DesktopAppName("T3CodeTray"), "Does not confuse T3CodeTray with desktop app")
        assertCheck(!T3Inspector.isT3DesktopAppName("Safari"), "Rejects unrelated app name")

        assertCheck(
            T3Inspector.isT3MainDesktopApp(bundleId: "com.t3tools.t3code", localizedName: "T3 Code (Beta)", bundlePath: "/Applications/T3 Code (Beta).app"),
            "Matches main T3 Code app bundle"
        )
        assertCheck(
            !T3Inspector.isT3MainDesktopApp(bundleId: "com.t3tools.t3code.helper.Renderer", localizedName: "T3 Code (Beta) Helper (Renderer)", bundlePath: "/Applications/T3 Code (Beta).app/Contents/Frameworks/T3 Code (Beta) Helper (Renderer).app"),
            "Rejects Electron Helper bundle ID and Frameworks path"
        )
        assertCheck(
            !T3Inspector.isT3MainDesktopApp(bundleId: "com.t3codetray.app", localizedName: "T3CodeTray", bundlePath: "/Applications/T3CodeTray.app"),
            "Rejects T3CodeTray bundle"
        )

        // 6. 4-state status menu title & tooltip text
        let statusBoth = T3Inspector.buildStatusMenuTitle(aliveSnap, desktopRunning: true)
        assertCheck(
            statusBoth.contains("运行中") && statusBoth.contains("v0.1.17") && statusBoth.contains("3773") && statusBoth.contains("Connect 已启用"),
            "Status title shows version, port and Connect for desktop+server"
        )
        assertCheck(
            T3Inspector.buildStatusMenuTitle(unreachSnap, desktopRunning: true).contains("Connect 不可达"),
            "Status title shows Connect unreachable"
        )
        assertCheck(
            T3Inspector.buildStatusMenuTitle(deadSnap, desktopRunning: true).contains("桌面端运行中"),
            "Status title handles remote/no-local-server desktop mode"
        )
        assertCheck(
            T3Inspector.buildStatusMenuTitle(aliveSnap, desktopRunning: false).contains("本地服务运行中"),
            "Status title handles headless server-only mode"
        )
        assertCheck(
            T3Inspector.buildStatusMenuTitle(deadSnap, desktopRunning: false).contains("未运行"),
            "Status title shows stopped state when both stopped"
        )

        assertCheck(T3Inspector.buildTooltipText(aliveSnap, desktopRunning: true).contains("3773"), "Tooltip shows port when running")
        assertCheck(T3Inspector.buildTooltipText(deadSnap, desktopRunning: true).contains("无本地服务"), "Tooltip shows desktop-only remote mode")
        assertCheck(T3Inspector.buildTooltipText(deadSnap, desktopRunning: false).contains("未运行"), "Tooltip shows stopped state")

        // 7. Multi-channel resolveDesktopAppPath priority
        let tempDir = (NSTemporaryDirectory() as NSString).appendingPathComponent("t3code_tray_macos_test_\(UUID().uuidString)")
        let appsDir = (tempDir as NSString).appendingPathComponent("Applications")
        let tempPlist = (tempDir as NSString).appendingPathComponent("com.t3codetray.agent.plist")
        defer {
            try? FileManager.default.removeItem(atPath: tempDir)
        }

        do {
            try FileManager.default.createDirectory(atPath: appsDir, withIntermediateDirectories: true, attributes: nil)
            let alphaApp = (appsDir as NSString).appendingPathComponent("T3 Code (Alpha).app")
            let nightlyApp = (appsDir as NSString).appendingPathComponent("T3 Code (Nightly).app")
            let betaApp = (appsDir as NSString).appendingPathComponent("T3 Code (Beta).app")
            let stableApp = (appsDir as NSString).appendingPathComponent("T3 Code.app")
            try FileManager.default.createDirectory(atPath: alphaApp, withIntermediateDirectories: true, attributes: nil)
            assertCheck(T3Inspector.resolveDesktopAppPath(searchDirs: [appsDir]) == alphaApp, "Finds Alpha channel when only Alpha exists")
            try FileManager.default.createDirectory(atPath: nightlyApp, withIntermediateDirectories: true, attributes: nil)
            assertCheck(T3Inspector.resolveDesktopAppPath(searchDirs: [appsDir]) == nightlyApp, "Prefers Nightly over Alpha")
            try FileManager.default.createDirectory(atPath: betaApp, withIntermediateDirectories: true, attributes: nil)
            assertCheck(T3Inspector.resolveDesktopAppPath(searchDirs: [appsDir]) == betaApp, "Prefers Beta over Nightly")
            try FileManager.default.createDirectory(atPath: stableApp, withIntermediateDirectories: true, attributes: nil)
            assertCheck(T3Inspector.resolveDesktopAppPath(searchDirs: [appsDir]) == stableApp, "Prefers Stable over Beta")
            assertCheck(
                T3Inspector.resolveDesktopAppPath(runningAppPath: nightlyApp, searchDirs: [appsDir]) == nightlyApp,
                "Prefers running app channel over disk fallback"
            )
        } catch {
            assertCheck(false, "Multi-channel directory setup failed: \(error)")
        }

        // 8. LaunchAgent plist generation, XML escaping, custom T3CODE_HOME, parsing & counterexamples
        let exePath = "/Applications/T3CodeTray.app/Contents/MacOS/T3CodeTray"
        assertCheck(T3Inspector.buildLaunchAgentPlist(executablePath: exePath, mode: .disabled) == nil, "Disabled mode returns nil plist")

        let trayOnlyPlist = T3Inspector.buildLaunchAgentPlist(executablePath: exePath, mode: .trayOnly)
        assertCheck(
            T3Inspector.parseLaunchAgentPlist(trayOnlyPlist, expectedExecutablePath: exePath) == .trayOnly,
            "Parses trayOnly LaunchAgent plist"
        )

        let trayAndT3Plist = T3Inspector.buildLaunchAgentPlist(executablePath: exePath, mode: .trayAndT3Code)
        assertCheck(
            T3Inspector.parseLaunchAgentPlist(trayAndT3Plist, expectedExecutablePath: exePath) == .trayAndT3Code,
            "Parses trayAndT3Code LaunchAgent plist"
        )

        let specialExePath = "/Users/dev/A & B/T3CodeTray"
        let escapedPlist = T3Inspector.buildLaunchAgentPlist(executablePath: specialExePath, mode: .trayAndT3Code, customT3Home: "/Users/dev/T3 & Home")
        assertCheck(
            T3Inspector.parseLaunchAgentPlist(escapedPlist, expectedExecutablePath: specialExePath) == .trayAndT3Code
                && (escapedPlist?.contains("T3 &amp; Home") == true),
            "XML-escapes special characters in LaunchAgent plist path and T3CODE_HOME"
        )

        assertCheck(
            T3Inspector.parseLaunchAgentPlist(trayAndT3Plist, expectedExecutablePath: "/Applications/Other.app/Contents/MacOS/Other") == .disabled,
            "Rejects plist pointing to different executable"
        )
        assertCheck(
            T3Inspector.parseLaunchAgentPlist("<not valid plist>", expectedExecutablePath: exePath) == .disabled,
            "Handles malformed plist safely"
        )

        // 9. Isolated file system roundtrip for setAutoStartMode / getAutoStartMode
        do {
            try T3Inspector.setAutoStartMode(executablePath: exePath, mode: .trayAndT3Code, plistPath: tempPlist)
            assertCheck(
                T3Inspector.getAutoStartMode(executablePath: exePath, plistPath: tempPlist) == .trayAndT3Code,
                "Writes and reads trayAndT3Code plist file"
            )
            try T3Inspector.setAutoStartMode(executablePath: exePath, mode: .trayOnly, plistPath: tempPlist)
            assertCheck(
                T3Inspector.getAutoStartMode(executablePath: exePath, plistPath: tempPlist) == .trayOnly,
                "Switches plist file to trayOnly"
            )
            try T3Inspector.setAutoStartMode(executablePath: exePath, mode: .disabled, plistPath: tempPlist)
            assertCheck(
                T3Inspector.getAutoStartMode(executablePath: exePath, plistPath: tempPlist) == .disabled && !FileManager.default.fileExists(atPath: tempPlist),
                "Removes plist file when disabled"
            )
        } catch {
            assertCheck(false, "Auto-start plist roundtrip threw unexpected error: \(error)")
        }

        // 10. WatchAgent plist generation, parsing, file roundtrip & counterexamples
        let runtimeJson = "/Users/example/.t3/userdata/server-runtime.json"
        let watchPlistText = T3Inspector.buildWatchAgentPlist(executablePath: exePath, runtimeJsonPath: runtimeJson, customT3Home: "/Users/example/T3 & Custom")
        assertCheck(
            T3Inspector.isWatchAgentPlistConfigured(watchPlistText, expectedExecutablePath: exePath, expectedRuntimeJsonPath: runtimeJson)
                && (watchPlistText?.contains("T3 &amp; Custom") == true),
            "Builds and parses WatchAgent plist with escaped custom T3CODE_HOME"
        )
        assertCheck(
            T3Inspector.buildWatchAgentPlist(executablePath: "", runtimeJsonPath: runtimeJson) == nil,
            "Rejects empty executable path in WatchAgent plist"
        )
        assertCheck(
            !T3Inspector.isWatchAgentPlistConfigured(watchPlistText, expectedExecutablePath: "/Applications/Other.app/Contents/MacOS/Other", expectedRuntimeJsonPath: runtimeJson),
            "Rejects WatchAgent plist with mismatched executable"
        )
        assertCheck(
            !T3Inspector.isWatchAgentPlistConfigured(watchPlistText, expectedExecutablePath: exePath, expectedRuntimeJsonPath: "/tmp/other.json"),
            "Rejects WatchAgent plist with mismatched watch path"
        )
        assertCheck(
            !T3Inspector.isWatchAgentPlistConfigured("<broken>", expectedExecutablePath: exePath, expectedRuntimeJsonPath: runtimeJson),
            "Handles malformed WatchAgent plist safely"
        )

        let tempWatchPlist = (tempDir as NSString).appendingPathComponent("com.t3codetray.watch.plist")
        do {
            try T3Inspector.setLaunchWithT3Enabled(
                executablePath: exePath,
                enabled: true,
                runtimeJsonPath: runtimeJson,
                plistPath: tempWatchPlist,
                runLaunchctl: false
            )
            assertCheck(
                T3Inspector.isLaunchWithT3Enabled(executablePath: exePath, runtimeJsonPath: runtimeJson, plistPath: tempWatchPlist),
                "Writes and verifies WatchAgent plist file"
            )
            try T3Inspector.setLaunchWithT3Enabled(
                executablePath: exePath,
                enabled: false,
                runtimeJsonPath: runtimeJson,
                plistPath: tempWatchPlist,
                runLaunchctl: false
            )
            assertCheck(
                !T3Inspector.isLaunchWithT3Enabled(executablePath: exePath, runtimeJsonPath: runtimeJson, plistPath: tempWatchPlist)
                    && !FileManager.default.fileExists(atPath: tempWatchPlist),
                "Removes WatchAgent plist file when disabled"
            )
        } catch {
            assertCheck(false, "WatchAgent plist roundtrip threw unexpected error: \(error)")
        }

        print("Summary: \(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
