import FrontierAgentCore
import Foundation

/// End-to-end tests against a real `frontier-agent` child process.
///
/// Opt-in, because they spawn a real process and the task test spends real API
/// credit. Enable with:
///
///     FA_REPO=/path/to/FrontierAgent swift run FrontierAgentCoreTests
///     FA_REPO=... FA_LIVE=1 swift run FrontierAgentCoreTests   # includes the LLM task
///
/// Without `FA_REPO` the suite reports as skipped rather than failing, so the
/// default run stays fast and offline.
func runIntegrationTests(_ runner: TestRunner) {
    guard let repoPath = ProcessInfo.processInfo.environment["FA_REPO"] else {
        runner.suite("Integration (skipped — set FA_REPO to enable)") { _ in }
        return
    }
    let repoRoot = URL(fileURLWithPath: repoPath, isDirectory: true)
    // Handshake and pipe checks must work in a clean checkout without a user's
    // .env. The opt-in live model test below keeps its real configuration.
    let fixtureEnvironment = ["OPENAI_API_KEY": "fixture-key", "OPENAI_BASE_URL": "http://127.0.0.1:9/v1", "OPENAI_MODEL": "fixture", "OPENAI_PROTOCOL": "chat_completions"]

    runner.suite("Integration") { t in
        t.test("the runtime announces itself with usable paths") { t in
            let location = try requireLocation(repoRoot, t)
            let workspace = try makeWorkspace()
            defer { try? FileManager.default.removeItem(at: workspace) }

            let process = AgentProcess(
                configuration: .init(location: location, workingDirectory: workspace, environmentOverlay: fixtureEnvironment)
            )
            try process.start()
            defer { process.terminateSynchronously(gracePeriod: 2) }

            let hello = try t.require(
                waitForHello(process, timeout: 45), "hello within 45s"
            )

            t.expect(hello.pid > 0, "pid should be real, got \(hello.pid)")
            t.expectEqual(hello.mode, "react", "mode")
            // --native is passed explicitly by Configuration.arguments; on macOS
            // the sandbox resolver hard-errors without a named backend.
            t.expectEqual(hello.sandbox, "native", "sandbox backend")
            t.expect(!hello.sessionID.isEmpty, "session id should be set")

            // The path "Reveal in Finder" will open must be real and inside the
            // workspace we asked for.
            let outputs = hello.revealableOutputsPath
            t.expect(!outputs.isEmpty, "outputs path should be reported")
            t.expect(
                outputs.contains(".apodex/runs/"),
                "outputs should live under the run directory, got \(outputs)"
            )
            t.expect(
                FileManager.default.fileExists(atPath: outputs),
                "the outputs directory should already exist: \(outputs)"
            )
        }

        t.test("ping round-trips over the control channel") { t in
            let location = try requireLocation(repoRoot, t)
            let workspace = try makeWorkspace()
            defer { try? FileManager.default.removeItem(at: workspace) }

            let process = AgentProcess(
                configuration: .init(location: location, workingDirectory: workspace, environmentOverlay: fixtureEnvironment)
            )
            try process.start()
            defer { process.terminateSynchronously(gracePeriod: 2) }

            _ = waitForHello(process, timeout: 45)
            t.expect(process.send(.ping(echo: "marco")), "send should succeed")

            let echo = collect(process, timeout: 15) { payload in
                if case .pong(let echo) = payload { return echo }
                return nil
            }
            t.expectEqual(echo, "marco", "pong echo")
        }

        t.test("shutdown ends the process without a signal") { t in
            let location = try requireLocation(repoRoot, t)
            let workspace = try makeWorkspace()
            defer { try? FileManager.default.removeItem(at: workspace) }

            let process = AgentProcess(
                configuration: .init(location: location, workingDirectory: workspace, environmentOverlay: fixtureEnvironment)
            )
            try process.start()
            _ = waitForHello(process, timeout: 45)
            process.send(.shutdown)

            // Only the termination interests us here, so every event maps to nil.
            let termination = collect(
                process,
                timeout: 20,
                { (_: AgentEvent.Payload) -> AgentProcess.Termination? in nil },
                terminationHandler: { $0 }
            )
            t.expectEqual(termination, .exited(code: 0), "clean exit")
        }

        guard ProcessInfo.processInfo.environment["FA_LIVE"] == "1" else {
            t.test("live LLM task (skipped — set FA_LIVE=1 to enable)") { _ in }
            return
        }

        t.test("a task streams deltas and lands a final answer") { t in
            let location = try requireLocation(repoRoot, t)
            let workspace = try makeWorkspace()
            defer { try? FileManager.default.removeItem(at: workspace) }

            let process = AgentProcess(
                configuration: .init(
                    location: location, workingDirectory: workspace,
                    maxTurns: 3, permissionMode: .auto
                )
            )
            try process.start()
            defer { process.terminateSynchronously(gracePeriod: 3) }

            _ = waitForHello(process, timeout: 45)
            process.send(.task(text: "Reply with exactly the word PONG. Use no tools."))

            var deltaCount = 0
            var finalText = ""
            var attemptIDs = Set<String>()
            let deadline = Date().addingTimeInterval(180)

            outer: while Date() < deadline {
                guard let message = next(process, timeout: 180) else { break }
                switch message {
                case .event(let event):
                    switch event.payload {
                    case .delta(let delta):
                        deltaCount += 1
                        attemptIDs.insert(delta.attemptID)
                    case .final(let completion):
                        finalText = completion.text
                        break outer
                    default:
                        break
                    }
                case .terminated:
                    break outer
                default:
                    break
                }
            }

            t.expect(deltaCount > 0, "should have streamed at least one delta")
            t.expect(
                attemptIDs.allSatisfy { !$0.isEmpty },
                "every delta should carry an attempt id for de-duplication"
            )
            t.expect(
                finalText.uppercased().contains("PONG"),
                "final answer should contain PONG, got \(finalText.prefix(80))"
            )
        }
    }
}

// MARK: - Helpers

private func requireLocation(_ root: URL, _ t: TestRunner) throws -> RuntimeLocation {
    switch RuntimeLocator.validate(repositoryRoot: root) {
    case .success(let location):
        return location
    case .failure(let error):
        t.expect(false, "FA_REPO is not a usable checkout: \(error)")
        throw HarnessError.requirementFailed("runtime location")
    }
}

/// A throwaway workspace, so a test run never writes into the real repo.
private func makeWorkspace() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("fa-integration-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Pulls the next message off the stream, blocking up to `timeout`.
///
/// The stream is an `AsyncStream`, and this harness is synchronous, so each read
/// is bridged with a semaphore rather than restructuring the tests around async.
private func next(
    _ process: AgentProcess, timeout: TimeInterval
) -> AgentProcess.Message? {
    let box = MessageBox()
    let semaphore = DispatchSemaphore(value: 0)

    Task {
        var iterator = process.messages.makeAsyncIterator()
        if let message = await iterator.next() {
            box.set(message)
        }
        semaphore.signal()
    }
    _ = semaphore.wait(timeout: .now() + timeout)
    return box.value
}

private func waitForHello(
    _ process: AgentProcess, timeout: TimeInterval
) -> AgentEvent.Hello? {
    collect(process, timeout: timeout) { payload in
        if case .hello(let hello) = payload { return hello }
        return nil
    }
}

/// Consumes the stream until `transform` returns a value, the process exits, or
/// the timeout expires.
private func collect<T: Sendable>(
    _ process: AgentProcess,
    timeout: TimeInterval,
    _ transform: @escaping @Sendable (AgentEvent.Payload) -> T?,
    terminationHandler: (@Sendable (AgentProcess.Termination) -> T?)? = nil
) -> T? {
    let box = ResultBox<T>()
    let semaphore = DispatchSemaphore(value: 0)

    Task {
        for await message in process.messages {
            switch message {
            case .event(let event):
                if let value = transform(event.payload) {
                    box.set(value)
                    semaphore.signal()
                    return
                }
            case .terminated(let termination):
                if let handler = terminationHandler, let value = handler(termination) {
                    box.set(value)
                }
                semaphore.signal()
                return
            default:
                break
            }
        }
        semaphore.signal()
    }
    _ = semaphore.wait(timeout: .now() + timeout)
    return box.value
}

private final class ResultBox<T>: @unchecked Sendable {
    private var stored: T?
    private let lock = NSLock()

    func set(_ value: T) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    var value: T? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

private final class MessageBox: @unchecked Sendable {
    private var stored: AgentProcess.Message?
    private let lock = NSLock()

    func set(_ value: AgentProcess.Message) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    var value: AgentProcess.Message? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
