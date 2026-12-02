// Offline analysis probe. Compile alongside FrontierCore sources; see the iOS optimization plan.
// Uses synthetic sessions under a fresh temporary directory and removes them on completion.
import Foundation
import Darwin

@MainActor private final class ProbeModel: ModelServing {
    var requests: [[JSONValue]] = []
    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        requests.append(history)
        if requests.count > 1 || history.contains(where: { $0["role"].string == "tool" }) { return ModelReply(text: "合成请求结束") }
        return try ModelReply(calls: [
            ToolCall(id: "probe-write", name: "write_file", arguments: JSONValue.object([
                "path": "outputs/probe.txt", "content": "synthetic checkpoint result"
            ]).json()),
            ToolCall(id: "probe-plan", name: "set_plan", arguments: JSONValue.object([
                "content": "合成计划"
            ]).json())
        ])
    }
}

@MainActor private final class NoProbeWeb: WebReading {
    func search(_ query: String) async throws -> JSONValue { throw FAError("Probe must stay offline") }
    func open(_ url: String, offset: Int) async throws -> JSONValue { throw FAError("Probe must stay offline") }
    func cancel() {}
}

private struct Timing: Encodable {
    let medianMS: Double
    let maximumMS: Double
}
private struct StoreResult: Encodable {
    let sessions: Int
    let roundsPerSession: Int
    let sessionBytes: Int
    let totalBytes: Int
    let saveCurrent: Timing
    let listFullSessions: Timing
    let listSummaries: Timing
    let freshStoreSummaries: Timing
    let loadOne: Timing
}
private struct RecoveryResult: Encodable {
    let childExit: Int32
    let savedSuccessfulTools: Int
    let modelVisibleCompletedTools: Int
    let outputSurvived: Bool
    let replaySuccess: Bool?
    let replayDetail: String?
}

@main struct OptimizationProbe {
    private static func timing(_ work: () throws -> Void) rethrows -> Timing {
        try work() // Warm caches; the report must not label these cold-launch timings.
        var samples: [Double] = []
        for _ in 0..<7 {
            let start = DispatchTime.now().uptimeNanoseconds
            try work()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        samples.sort()
        return Timing(medianMS: samples[samples.count / 2], maximumMS: samples.last!)
    }

    static func synthetic(rounds: Int) throws -> ResearchSession {
        var session = ResearchSession()
        session.title = "合成性能会话"
        session.mode = .chat
        let detail = String(repeating: "合成研究资料用于性能测量。", count: 160)
        let answer = String(repeating: "合成结论仅用于性能测量。", count: 80)
        for round in 0..<rounds {
            let question = "合成问题 \(round)"
            let call = ToolCall(id: "probe-\(round)", name: "read_file", arguments: "{\"path\":\"inputs/synthetic.txt\"}")
            session.messages += [TranscriptItem(role: "user", text: question),
                                 TranscriptItem(role: "tool", text: "阅读资料", detail: detail, success: true),
                                 TranscriptItem(role: "assistant", text: answer)]
            session.history += [["role": "user", "content": .string(question)],
                                ModelReply(calls: [call]).message,
                                ["role": "tool", "tool_call_id": .string(call.id), "content": .string(detail)],
                                ModelReply(text: answer).message]
        }
        return session
    }

    private static func benchmark(root: URL, count: Int, rounds: Int) throws -> StoreResult {
        let directory = root.appendingPathComponent("store-\(count)")
        let store = try SessionStore(root: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        var current = try synthetic(rounds: rounds)
        for _ in 0..<count { current.id = UUID(); try store.save(current) }
        let encodedBytes = try JSONEncoder().encode(current).count
        let save = try timing { try store.save(current) }
        let list = try timing {
            let sessions = try store.sessions()
            precondition(sessions.count == count)
            withExtendedLifetime(sessions) {}
        }
        let summaries = try timing { let values = try store.summaries(); precondition(values.count == count) }
        let fresh = try timing {
            let values = try SessionStore(root: directory).summaries()
            precondition(values.count == count)
        }
        let load = try timing {
            let loaded = try store.load(current.id)
            precondition(loaded.messages.count == rounds * 3)
        }
        return StoreResult(sessions: count, roundsPerSession: rounds,
                           sessionBytes: encodedBytes, totalBytes: encodedBytes * count,
                           saveCurrent: save, listFullSessions: list, listSummaries: summaries, freshStoreSummaries: fresh, loadOne: load)
    }

    @MainActor static func interruptedWriter(root: URL) async throws {
        let store = try SessionStore(root: root)
        var session = ResearchSession(); session.mode = .chat
        let engine = try AgentEngine(session: session, store: store, model: ProbeModel(), web: NoProbeWeb()) { current in
            // Stop the child immediately after the production checkpoint writes the first tool.
            if current.messages.contains(where: { $0.toolName == "write_file" && $0.success == true }) { Darwin._exit(91) }
        }
        await engine.run("合成恢复请求")
        throw FAError("Did not reach the expected checkpoint")
    }

    @MainActor private static func recovery(root: URL) async throws -> RecoveryResult {
        let directory = root.appendingPathComponent("recovery")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        child.arguments = ["--interrupt-writer", directory.path]
        try child.run(); child.waitUntilExit()
        guard child.terminationStatus == 91 else { throw FAError("Unexpected child exit") }
        let store = try SessionStore(root: directory)
        guard let saved = try store.sessions().first else { throw FAError("Checkpoint missing") }
        let restored = try store.load(saved.id)
        let fileSurvived = try store.workspace(saved.id).read("outputs/probe.txt") == "synthetic checkpoint result"
        let model = ProbeModel()
        let resumed = try AgentEngine(session: restored, store: store, model: model, web: NoProbeWeb())
        await resumed.run(restored.retryRequest!, resuming: true)
        let replay = resumed.session.messages.last(where: { $0.toolName == "write_file" })
        return RecoveryResult(childExit: child.terminationStatus,
                              savedSuccessfulTools: saved.messages.filter { $0.role == "tool" && $0.success == true }.count,
                              modelVisibleCompletedTools: model.requests.first!.filter { $0["role"].string == "tool" }.count,
                              outputSurvived: fileSurvived, replaySuccess: replay?.success, replayDetail: replay?.detail)
    }

    @MainActor static func main() async throws {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--interrupt-writer" {
            try await interruptedWriter(root: URL(fileURLWithPath: CommandLine.arguments[2])); return
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FA-optimization-probe-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let results = try [(10, 4), (100, 20), (500, 20)].map { try benchmark(root: root, count: $0.0, rounds: $0.1) }
        print("STORE_BENCHMARK")
        print(String(decoding: try encoder.encode(results), as: UTF8.self))
        print("RECOVERY_PROBE")
        print(String(decoding: try encoder.encode(await recovery(root: root)), as: UTF8.self))
    }
}
