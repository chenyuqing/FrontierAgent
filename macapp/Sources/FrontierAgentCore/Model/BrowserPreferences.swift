import Foundation

public struct BrowserPreferences: Sendable {
    public var prefersEgo: Bool
    public var executablePath: String

    public init(defaults: UserDefaults = .standard) {
        prefersEgo = defaults.object(forKey: "browser.prefersEgo") as? Bool ?? true
        executablePath = defaults.string(forKey: "browser.executablePath") ?? ""
    }

    public var environmentOverlay: [String: String] {
        var env = ["FRONTIER_AGENT_BROWSER": prefersEgo ? "ego" : "builtin"]
        let path = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if prefersEgo, !path.isEmpty {
            env["FRONTIER_AGENT_EGO_BROWSER_BIN"] = (path as NSString).expandingTildeInPath
        }
        return env
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(prefersEgo, forKey: "browser.prefersEgo")
        defaults.set(executablePath, forKey: "browser.executablePath")
    }

    /// The Python probe returns a small JSON result and has a ten-second timeout.
    /// Run off the main actor; reading the installed guide creates no browser tabs.
    public func check(repositoryRoot: URL) async -> String {
        let overlay = environmentOverlay
        return await Task.detached {
            let process = Process()
            process.executableURL = repositoryRoot.appendingPathComponent(".venv/bin/python")
            process.currentDirectoryURL = repositoryRoot
            process.arguments = ["-m", "frontier_agent.infra.ego_browser_runtime", "--check"]
            var env = ProcessInfo.processInfo.environment
            env.merge(overlay) { _, new in new }
            process.environment = env
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0,
                      let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let message = result["message"] as? String else {
                    return "检测失败，请更新所选 FA 仓库与 Python 运行环境。"
                }
                return message
            } catch {
                return "无法启动检测，请先选择可用的 FA 运行环境。"
            }
        }.value
    }
}
