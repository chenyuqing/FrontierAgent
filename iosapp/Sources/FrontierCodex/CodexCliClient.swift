import Foundation
import FrontierCore
import FAIsh
import Observation
import Darwin

public struct RuntimeMeasurement: Sendable {
    public let operation: String
    public let seconds: Double
    public let residentMiB: Double
    public let peakResidentMiB: Double
    public let thermal: String
    public let lowPower: Bool
    public var summary: String {
        String(format: "%@ · %.2f 秒 · 进程内存 %.1f MiB · 峰值 %.1f MiB", operation, seconds, residentMiB, peakResidentMiB) + " · 温度状态 " + thermal + (lowPower ? " · 低电量模式" : "")
    }
}
public struct GuestResult: Sendable { public let status: Int32; public let output: String }
private final class GuestCancellation: @unchecked Sendable {
    let ticket: UInt64 = fa_ish_ticket()
    func cancel() { fa_ish_cancel(ticket) }
}
@MainActor @Observable public final class EmbeddedCodex {
    public static let shared = EmbeddedCodex()
    public static var available: Bool {
        fa_ish_available() == 1 && resourceRoot != nil
    }
    public static var status: String { available ? "内置 Codex CLI 0.130.0 · 设备内运行" : "此构建尚未包含 Codex 运行组件" }
    private static var resourceRoot: URL? {
        #if FA_CODEX_RESOURCES
        return Bundle.module.url(forResource: "Runtime", withExtension: nil)
        #else
        return nil
        #endif
    }
    package var diagnostic: ((String, String) -> Void)?
    private var booted = false
    // The guest kernel is process-wide, even when clients use different instances.
    private static var busy = false
    public private(set) var activity = ""
    public private(set) var measurements: [RuntimeMeasurement] = []
    private func record(_ operation: String, since start: Date) {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
        let thermal: String
        switch ProcessInfo.processInfo.thermalState { case .nominal: thermal = "正常"; case .fair: thermal = "轻度"; case .serious: thermal = "较高"; case .critical: thermal = "过高"; @unknown default: thermal = "未知" }
        measurements.append(RuntimeMeasurement(operation: operation, seconds: Date().timeIntervalSince(start), residentMiB: result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0, peakResidentMiB: Double(usage.ru_maxrss) / 1_048_576, thermal: thermal, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled))
        measurements = Array(measurements.suffix(8))
    }
    private let base: URL
    private let relayConfiguration: URLSessionConfiguration
    public convenience init(base: URL? = nil) { self.init(base: base, relayConfiguration: .ephemeral) }
    package init(base: URL?, relayConfiguration: URLSessionConfiguration) {
        self.relayConfiguration = relayConfiguration
        self.base = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FrontierCodex-0130-c5c264d")
    }
    private func initialize() async throws {
        try Task.checkCancellation()
        guard !booted else { return }
        let began = Date()
        let firstInstall = !FileManager.default.fileExists(atPath: base.appendingPathComponent("rootfs").path)
        defer { record(firstInstall ? "首次准备运行组件" : "启动运行组件", since: began) }
        guard Self.available, let bundled = Self.resourceRoot else { throw FAError("当前构建没有内置 CLI 组件，请使用完成 Codex 运行组件编译的安装包") }
        let base = self.base
        activity = "正在准备设备内 Codex，首次启动需要复制运行组件…"
        let status = try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            try fm.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var excluded = URLResourceValues(); excluded.isExcludedFromBackup = true
            var baseURL = base; try baseURL.setResourceValues(excluded)
            let root = base.appendingPathComponent("rootfs")
            if !fm.fileExists(atPath: root.path) {
                let temporary = base.appendingPathComponent("rootfs-installing")
                try? fm.removeItem(at: temporary)
                try fm.copyItem(at: bundled.appendingPathComponent("rootfs"), to: temporary)
                try fm.moveItem(at: temporary, to: root)
            }
            let exchange = base.appendingPathComponent("exchange")
            try fm.createDirectory(at: exchange, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            return fa_ish_boot(root.appendingPathComponent("data").path, exchange.path)
        }.value
        guard status == 0 else { throw FAError(status == -1006 ? "Codex 已绑定另一个运行目录，请重新启动应用后重试" : "无法初始化设备内 Codex 运行环境，请重新启动应用（\(status)）") }
        booted = true
        try Task.checkCancellation()
    }
    public func version() async throws -> String {
        guard !Self.busy else { throw FAError("Codex CLI 正在执行另一项任务") }; Self.busy = true; defer { Self.busy = false; activity = "" }
        try await initialize()
        try Task.checkCancellation(); activity = "正在设备内运行 Codex 离线自检…"
        let work = try cleanExchange(); defer { try? cleanContents(work) }
        let result = try await run(arguments: ["/usr/local/bin/codex", "--version"], environment: defaults, input: Data(), exchange: work, timeout: 60)
        guard result.status == 0, result.output.contains("codex-cli 0.130.0") else { throw FAError("内置 Codex CLI 自检失败（\(result.status)）") }
        return result.output.trimmed
    }
    public func complete(settings: ConnectionSettings, key: String, history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        guard !Self.busy else { throw FAError("Codex CLI 正在执行另一项任务") }; Self.busy = true; defer { Self.busy = false; activity = "" }
        try await initialize(); try Task.checkCancellation()
        let work = try cleanExchange(); defer { try? cleanContents(work) }
        let relay = try LoopbackRelay(settings: settings, key: key, configuration: relayConfiguration)
        relay.diagnostic = { [weak self] message in self?.diagnostic?("", message) }
        defer { relay.stop() }
        activity = "正在建立 Codex 模型连接…"
        let url = try await relay.start()
        try Task.checkCancellation()
        try write(CodexCodec.configuration(settings: settings, relay: url), to: work.appendingPathComponent("home/config.toml"))
        try write(CodexCodec.instructions, to: work.appendingPathComponent("instructions.txt"))
        try CodexCodec.schema.data().write(to: work.appendingPathComponent("schema.json"), options: .atomic)
        let prompt = try CodexCodec.prompt(history: history, system: system, tools: tools)
        activity = "Codex 正在推理，等待本轮研究指令…"
        let result = try await run(arguments: CodexCodec.arguments, environment: defaults + ["FA_RELAY_TOKEN=" + relay.token], input: prompt, exchange: work, timeout: 660)
        if let diagnostic {
            let raw = (try? String(contentsOf: work.appendingPathComponent("stderr.log"), encoding: .utf8)) ?? ""
            diagnostic(result.output.replacingOccurrences(of: key, with: "[REDACTED]"), String(raw.prefix(32_768)).replacingOccurrences(of: key, with: "[REDACTED]"))
        }
        if let code = relay.lastNetworkError, NetworkRecovery.isTransient(ModelNetworkError(code)) { throw ModelNetworkError(code) }
        if let failure = relay.lastFailure { throw FAError(failure) }
        guard result.status == 0 else {
            if let status = relay.lastStatus, status != 200 { throw FAError("Codex CLI 服务商返回 HTTP \(status)，请核对 Key、模型和 Responses 支持") }
            throw failure(result.status)
        }
        return try CodexCodec.reply(CodexCodec.finalMessage(events: result.output), tools: tools)
    }
    private var defaults: [String] { ["HOME=/fa/home", "CODEX_HOME=/fa/home", "TMPDIR=/fa/tmp", "PATH=/usr/local/bin:/usr/bin:/bin", "SHELL=/bin/sh", "LANG=C.UTF-8", "NO_COLOR=1", "RUST_LOG=off", "HTTP_PROXY=", "HTTPS_PROXY=", "ALL_PROXY=", "NO_PROXY=127.0.0.1,localhost"] }
    private func cleanContents(_ url: URL) throws {
        for entry in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: entry) }
    }
    private func cleanExchange() throws -> URL {
        let work = base.appendingPathComponent("exchange")
        try cleanContents(work)
        for name in ["home", "work", "tmp"] { try FileManager.default.createDirectory(at: work.appendingPathComponent(name), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        return work
    }
    private func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private func failure(_ status: Int32) -> FAError {
        switch status {
        case -1001: return FAError("Codex CLI 已停止，研究进度已保存")
        case -1002: return FAError("Codex CLI 本轮等待超时，请检查网络和服务商后继续")
        case -1003: return FAError("Codex CLI 输出超过限制，本轮没有执行工具")
        case 134, 139: return FAError("Codex 运行环境发生内存或执行异常，研究进度已保存；请重新启动应用后继续")
        case -1005: return FAError("Codex 运行环境需要重新启动应用，研究进度已保存")
        default: return FAError("Codex CLI 调用未完成（退出码 \(status)），请确认服务商支持 0.130.0 版本及结构化输出")
        }
    }
    private func run(arguments: [String], environment: [String], input: Data, exchange: URL, timeout: UInt32) async throws -> GuestResult {
        let began = Date()
        defer { record(arguments.contains("--version") ? "离线自检" : "模型调用", since: began) }
        let inputURL = exchange.appendingPathComponent("stdin.json"), outputURL = exchange.appendingPathComponent("stdout.jsonl"), errorURL = exchange.appendingPathComponent("stderr.log")
        try input.write(to: inputURL, options: .atomic)
        let cancellation = GuestCancellation()
        let result = await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                let args = arguments.map { strdup($0) }, env = environment.map { strdup($0) }
                defer { for p in args + env { free(p) } }
                let a = args.map { UnsafePointer<CChar>($0) }, e = env.map { UnsafePointer<CChar>($0) }
                let status = a.withUnsafeBufferPointer { argv in e.withUnsafeBufferPointer { envp in
                    fa_ish_run(cancellation.ticket, Int32(a.count), argv.baseAddress, Int32(e.count), envp.baseAddress, inputURL.path, outputURL.path, errorURL.path, timeout)
                } }
                // Never expose stderr (could contain provider details, prompt or credentials).
                let size = (try? outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let output = size <= 2_097_152 ? ((try? String(contentsOf: outputURL, encoding: .utf8)) ?? "") : ""
                return GuestResult(status: status, output: output)
            }.value
        } onCancel: { cancellation.cancel() }
        try Task.checkCancellation()
        return result
    }
}
@MainActor public final class CodexCliClient: ModelServing {
    private let settings: ConnectionSettings
    private let key: String
    private let runtime: EmbeddedCodex
    public init(settings: ConnectionSettings, key: String, runtime: EmbeddedCodex = .shared) { self.settings = settings; self.key = key; self.runtime = runtime }
    public func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        try await runtime.complete(settings: settings, key: key, history: history, system: system, tools: tools)
    }
}
