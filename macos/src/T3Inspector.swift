import Foundation
import Darwin

public enum AutoStartMode: Equatable {
    case disabled
    case trayOnly
    case trayAndT3Code
}

public struct RuntimeSnapshot: Equatable {
    public var isRunning: Bool = false
    public var pid: Int = 0
    public var port: Int = 0
    public var origin: String? = nil
    public var serverVersion: String? = nil
    public var desktopAppPath: String? = nil
    public var errorMessage: String? = nil

    public init() {}
}

public enum T3Inspector {
    public static let launchAgentLabel = "com.t3codetray.agent"
    public static let launchAgentFileName = "com.t3codetray.agent.plist"
    public static let watchAgentLabel = "com.t3codetray.watch"
    public static let watchAgentFileName = "com.t3codetray.watch.plist"

    public static func resolveT3Home(
        env: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: String = NSHomeDirectory()
    ) -> String {
        if let envHome = env["T3CODE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envHome.isEmpty {
            return (envHome as NSString).expandingTildeInPath
        }
        return (homeDirectory as NSString).appendingPathComponent(".t3")
    }

    public static func resolveRuntimeJsonPath(t3Home: String) -> String {
        return ((t3Home as NSString).appendingPathComponent("userdata") as NSString)
            .appendingPathComponent("server-runtime.json")
    }

    public static func resolveLaunchAgentPlistPath(homeDirectory: String = NSHomeDirectory()) -> String {
        let libraryDir = (homeDirectory as NSString).appendingPathComponent("Library")
        let agentsDir = (libraryDir as NSString).appendingPathComponent("LaunchAgents")
        return (agentsDir as NSString).appendingPathComponent(launchAgentFileName)
    }

    public static func resolveWatchAgentPlistPath(homeDirectory: String = NSHomeDirectory()) -> String {
        let libraryDir = (homeDirectory as NSString).appendingPathComponent("Library")
        let agentsDir = (libraryDir as NSString).appendingPathComponent("LaunchAgents")
        return (agentsDir as NSString).appendingPathComponent(watchAgentFileName)
    }

    public static func resolveDesktopAppPath(
        searchDirs: [String]? = nil,
        fileManager: FileManager = .default
    ) -> String? {
        let dirs = searchDirs ?? [
            "/Applications",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
        ]

        let preferredNames = ["T3 Code (Beta).app", "T3 Code.app"]
        for dir in dirs {
            for name in preferredNames {
                let candidate = (dir as NSString).appendingPathComponent(name)
                if fileManager.fileExists(atPath: candidate) {
                    return candidate
                }
            }
        }

        for dir in dirs {
            guard let items = try? fileManager.contentsOfDirectory(atPath: dir) else {
                continue
            }
            for item in items.sorted() {
                let lower = item.lowercased()
                if lower.hasPrefix("t3 code") && lower.hasSuffix(".app") {
                    return (dir as NSString).appendingPathComponent(item)
                }
            }
        }

        return nil
    }

    public static func isSafeHttpUrl(_ value: String?) -> Bool {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return scheme == "http" || scheme == "https"
    }

    public static func hasLaunchArgument(_ args: [String]) -> Bool {
        for arg in args {
            let normalized = arg.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalized == "--launch" || normalized == "-launch" {
                return true
            }
        }
        return false
    }

    public static func hasIfT3RunningArgument(_ args: [String]) -> Bool {
        for arg in args {
            let normalized = arg.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalized == "--if-t3-running" || normalized == "-if-t3-running" {
                return true
            }
        }
        return false
    }

    public static func isT3DesktopAppName(_ name: String?) -> Bool {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return false
        }
        if trimmed.caseInsensitiveCompare("T3CodeTray") == .orderedSame {
            return false
        }
        return trimmed.lowercased().hasPrefix("t3 code")
    }

    public static func isProcessAlive(_ pid: Int) -> Bool {
        guard pid > 0 && pid <= Int(Int32.max) else {
            return false
        }
        if kill(pid_t(pid), 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    public static func parseRuntimeJson(
        _ json: String?,
        isPidAlive: (Int) -> Bool = isProcessAlive
    ) -> RuntimeSnapshot {
        var snapshot = RuntimeSnapshot()
        guard let raw = json?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let data = raw.data(using: .utf8) else {
            return snapshot
        }

        do {
            guard let dict = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
                snapshot.errorMessage = "JSON root is not an object."
                return snapshot
            }

            let pid = readInt(dict, key: "pid")
            let port = readInt(dict, key: "port")
            let origin = readString(dict, key: "origin")
            let serverVersion = readString(dict, key: "serverVersion")

            snapshot.pid = pid
            snapshot.port = (port > 0 && port <= 65535) ? port : 0
            snapshot.origin = isSafeHttpUrl(origin) ? origin : nil
            snapshot.serverVersion = serverVersion
            snapshot.isRunning = pid > 0 && isPidAlive(pid)
        } catch {
            snapshot.errorMessage = error.localizedDescription
        }

        return snapshot
    }

    public static func inspectCurrent() -> RuntimeSnapshot {
        let t3Home = resolveT3Home()
        let runtimePath = resolveRuntimeJsonPath(t3Home: t3Home)
        let json = try? String(contentsOfFile: runtimePath, encoding: .utf8)
        var snapshot = parseRuntimeJson(json)
        snapshot.desktopAppPath = resolveDesktopAppPath()
        return snapshot
    }

    public static func buildTooltipText(_ snapshot: RuntimeSnapshot) -> String {
        if snapshot.isRunning {
            let portText = snapshot.port > 0 ? " (:\(snapshot.port))" : ""
            return "T3 Code: 运行中\(portText)｜左键打开，右键菜单"
        }
        return "T3 Code: 未运行｜左键打开，右键菜单"
    }

    public static func buildLaunchAgentPlist(executablePath: String, mode: AutoStartMode) -> String? {
        guard mode != .disabled else {
            return nil
        }

        let trimmed = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        var programArgs = [trimmed]
        if mode == .trayAndT3Code {
            programArgs.append("--launch")
        }

        let argLines = programArgs
            .map { "        <string>\(xmlEscape($0))</string>" }
            .joined(separator: "\n")

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(xmlEscape(launchAgentLabel))</string>
            <key>ProgramArguments</key>
            <array>
        \(argLines)
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <false/>
        </dict>
        </plist>
        """
    }

    public static func parseLaunchAgentPlist(
        _ plistContent: String?,
        expectedExecutablePath: String
    ) -> AutoStartMode {
        guard let raw = plistContent?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let args = parsed["ProgramArguments"] as? [String],
              let configuredExe = args.first else {
            return .disabled
        }

        if let runAtLoad = parsed["RunAtLoad"] as? Bool, !runAtLoad {
            return .disabled
        }

        guard normalizePath(configuredExe) == normalizePath(expectedExecutablePath) else {
            return .disabled
        }

        let extraArgs = Array(args.dropFirst())
        return hasLaunchArgument(extraArgs) ? .trayAndT3Code : .trayOnly
    }

    public static func getAutoStartMode(
        executablePath: String,
        plistPath: String = resolveLaunchAgentPlistPath()
    ) -> AutoStartMode {
        guard let content = try? String(contentsOfFile: plistPath, encoding: .utf8) else {
            return .disabled
        }
        return parseLaunchAgentPlist(content, expectedExecutablePath: executablePath)
    }

    public static func setAutoStartMode(
        executablePath: String,
        mode: AutoStartMode,
        plistPath: String = resolveLaunchAgentPlistPath(),
        fileManager: FileManager = .default
    ) throws {
        if mode == .disabled {
            if fileManager.fileExists(atPath: plistPath) {
                try fileManager.removeItem(atPath: plistPath)
            }
            return
        }

        guard let content = buildLaunchAgentPlist(executablePath: executablePath, mode: mode) else {
            throw NSError(
                domain: "T3CodeTray",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "无法生成 LaunchAgent 配置文件。"]
            )
        }

        let dir = (plistPath as NSString).deletingLastPathComponent
        try fileManager.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: nil)
        try content.write(toFile: plistPath, atomically: true, encoding: .utf8)
    }

    public static func buildWatchAgentPlist(executablePath: String, runtimeJsonPath: String) -> String? {
        let exeTrimmed = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let watchTrimmed = runtimeJsonPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !exeTrimmed.isEmpty && !watchTrimmed.isEmpty else {
            return nil
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(xmlEscape(watchAgentLabel))</string>
            <key>LimitLoadToSessionType</key>
            <string>Aqua</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(xmlEscape(exeTrimmed))</string>
                <string>--if-t3-running</string>
            </array>
            <key>WatchPaths</key>
            <array>
                <string>\(xmlEscape(watchTrimmed))</string>
            </array>
            <key>RunAtLoad</key>
            <false/>
            <key>KeepAlive</key>
            <false/>
            <key>ThrottleInterval</key>
            <integer>2</integer>
        </dict>
        </plist>
        """
    }

    public static func isWatchAgentPlistConfigured(
        _ plistContent: String?,
        expectedExecutablePath: String,
        expectedRuntimeJsonPath: String
    ) -> Bool {
        guard let raw = plistContent?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let parsed = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let args = parsed["ProgramArguments"] as? [String],
              let configuredExe = args.first,
              let watchPaths = parsed["WatchPaths"] as? [String] else {
            return false
        }

        guard normalizePath(configuredExe) == normalizePath(expectedExecutablePath) else {
            return false
        }

        guard hasIfT3RunningArgument(Array(args.dropFirst())) else {
            return false
        }

        let targetWatch = normalizePath(expectedRuntimeJsonPath)
        return watchPaths.contains { normalizePath($0) == targetWatch }
    }

    public static func isLaunchWithT3Enabled(
        executablePath: String,
        runtimeJsonPath: String = resolveRuntimeJsonPath(t3Home: resolveT3Home()),
        plistPath: String = resolveWatchAgentPlistPath()
    ) -> Bool {
        guard let content = try? String(contentsOfFile: plistPath, encoding: .utf8) else {
            return false
        }
        return isWatchAgentPlistConfigured(
            content,
            expectedExecutablePath: executablePath,
            expectedRuntimeJsonPath: runtimeJsonPath
        )
    }

    public static func setLaunchWithT3Enabled(
        executablePath: String,
        enabled: Bool,
        runtimeJsonPath: String = resolveRuntimeJsonPath(t3Home: resolveT3Home()),
        plistPath: String = resolveWatchAgentPlistPath(),
        runLaunchctl: Bool = true,
        fileManager: FileManager = .default
    ) throws {
        if !enabled {
            if runLaunchctl {
                runLaunchctlCommand(["bootout", "gui/\(getuid())", plistPath])
            }
            if fileManager.fileExists(atPath: plistPath) {
                try fileManager.removeItem(atPath: plistPath)
            }
            return
        }

        guard let content = buildWatchAgentPlist(executablePath: executablePath, runtimeJsonPath: runtimeJsonPath) else {
            throw NSError(
                domain: "T3CodeTray",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "无法生成随 T3 Code 启动的 LaunchAgent 配置。"]
            )
        }

        let dir = (plistPath as NSString).deletingLastPathComponent
        try fileManager.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: nil)
        try content.write(toFile: plistPath, atomically: true, encoding: .utf8)

        if runLaunchctl {
            runLaunchctlCommand(["bootout", "gui/\(getuid())", plistPath])
            runLaunchctlCommand(["bootstrap", "gui/\(getuid())", plistPath])
        }
    }

    private static func runLaunchctlCommand(_ arguments: [String]) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = arguments
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
    }

    private static func normalizePath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return URL(fileURLWithPath: trimmed).standardizedFileURL.path
    }

    private static func xmlEscape(_ text: String) -> String {
        return text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func readInt(_ dict: [String: Any], key: String) -> Int {
        guard let val = dict[key] else { return 0 }
        if let n = val as? Int { return n }
        if let n = val as? NSNumber { return n.intValue }
        if let s = val as? String, let n = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return n
        }
        return 0
    }

    private static func readString(_ dict: [String: Any], key: String) -> String? {
        guard let val = dict[key] as? String else { return nil }
        let trimmed = val.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
