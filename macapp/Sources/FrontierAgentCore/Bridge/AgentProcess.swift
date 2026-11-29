import Foundation

/// Owns one `frontier-agent` child process and its three pipes.
///
/// Memory discipline is deliberate here, because `Process` plus pipe handlers is
/// the classic place a macOS app leaks:
///
/// * Readability handlers capture `self` weakly. A strong capture creates
///   `AgentProcess → handler → AgentProcess`, which ARC cannot break, so the
///   object and its 6 file descriptors outlive every session.
/// * `terminationHandler` and both readability handlers are set to nil in
///   `cleanUp()`. Clearing the handler is what actually releases the closure;
///   letting the `Process` deallocate is not enough while the handler holds a
///   reference to the `FileHandle`.
/// * The event stream's continuation is finished exactly once, so consumers
///   awaiting it cannot hang after the child exits.
/// `@unchecked Sendable` is a claim this type has to earn, and it does: every
/// mutable field (`hasTerminated`, `continuation`) is read and written only
/// inside `stateQueue`, and the rest is immutable after `init`. The pipe
/// readability handlers run on Dispatch-managed threads, so this is a real
/// requirement rather than a formality.
public final class AgentProcess: @unchecked Sendable {
    public enum Termination: Sendable, Equatable {
        case exited(code: Int32)
        case uncaughtSignal(Int32)
    }

    /// Events decoded from the child's stdout, plus diagnostics.
    public enum Message: Sendable {
        case event(AgentEvent)
        /// A line that arrived but could not be decoded. Surfaced rather than
        /// dropped: silent loss here looks like the runtime going quiet.
        case undecodable(line: String, reason: String)
        /// Human-readable output from the child. The runtime redirects fd 1 to
        /// stderr, so warnings and engine notes arrive here by design.
        case diagnostic(String)
        case terminated(Termination)
    }

    public struct Configuration: Sendable {
        public let location: RuntimeLocation
        /// Directory the agent operates in. Its `.apodex/runs` holds the outputs.
        public let workingDirectory: URL
        public let mode: String
        public let model: String?
        public let maxTurns: Int?
        /// Session to resume, from `list_saved_sessions`.
        public let resumeSessionID: String?
        /// How much the agent confirms before acting. Also switchable mid-run via
        /// ``Command/setPermissionMode(_:)``; this is only the starting value.
        public let permissionMode: PermissionMode
        /// Endpoint, protocol and token limits from the selected model. A key
        /// entered in Settings is included; an empty key inherits runtime config.
        public let environmentOverlay: [String: String]

        public init(
            location: RuntimeLocation,
            workingDirectory: URL,
            mode: String = "react",
            model: String? = nil,
            maxTurns: Int? = nil,
            resumeSessionID: String? = nil,
            permissionMode: PermissionMode = .ask,
            environmentOverlay: [String: String] = [:]
        ) {
            self.location = location
            self.workingDirectory = workingDirectory
            self.mode = mode
            self.model = model
            self.maxTurns = maxTurns
            self.resumeSessionID = resumeSessionID
            self.permissionMode = permissionMode
            self.environmentOverlay = environmentOverlay
        }

        /// Arguments for the child.
        ///
        /// `--native` is always explicit. On macOS the sandbox resolver raises
        /// unless a backend is named, and if Docker is installed but not running
        /// the CLI silently downgrades to unsandboxed host execution — naming the
        /// backend removes that ambiguity.
        public var arguments: [String] {
            var arguments = [
                "--output-format", "jsonl",
                "--native",
                "--mode", mode,
                "--cwd", workingDirectory.path,
            ]
            if let model { arguments += ["--model", model] }
            if let maxTurns { arguments += ["--max-turns", String(maxTurns)] }
            if let resumeSessionID { arguments += ["--resume", resumeSessionID] }
            // Named rather than `--yes`, which cannot express bypass.
            arguments += ["--permission-mode", permissionMode.rawValue]
            return arguments
        }
    }

    private let configuration: Configuration
    private let decoder = EventDecoder()
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()

    /// Serialises writes to the child's stdin and guards `hasTerminated`.
    private let stateQueue = DispatchQueue(label: "com.frontieragent.process.state")
    private var hasTerminated = false
    private var continuation: AsyncStream<Message>.Continuation?

    public private(set) var messages: AsyncStream<Message>!

    public init(configuration: Configuration) {
        self.configuration = configuration
        var capturedContinuation: AsyncStream<Message>.Continuation?
        // .bufferingNewest bounds the queue: a runaway child emitting faster
        // than the UI consumes must drop old progress rather than grow without
        // limit. 4096 mirrors the bound the Gradio adapter chose for the same
        // reason.
        self.messages = AsyncStream(bufferingPolicy: .bufferingNewest(4096)) { continuation in
            capturedContinuation = continuation
        }
        self.continuation = capturedContinuation
    }

    deinit {
        // Nothing should be left, but a deinit that silently leaks a running
        // child is worse than a redundant call.
        cleanUp()
    }

    // MARK: - Lifecycle

    public func start() throws {
        process.executableURL = configuration.location.executable
        process.arguments = configuration.arguments
        process.currentDirectoryURL = configuration.workingDirectory
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.environment = childEnvironment()

        installStdoutHandler()
        installStderrHandler()
        installTerminationHandler()

        try process.run()
    }

    /// Environment for the child.
    ///
    /// Inherits the parent's, minus anything that would make the runtime think
    /// it is inside a sandbox it is not. A GUI launched from Finder gets a
    /// minimal PATH, so a usable one is ensured for tools the agent shells out to.
    private func childEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["APODEX_IN_CONTAINER"] = nil
        environment["APODEX_IN_NATIVE"] = nil
        environment["PYTHONUNBUFFERED"] = "1"

        let path = environment["PATH"] ?? ""
        let required = ["/usr/local/bin", "/opt/homebrew/bin", "/usr/bin", "/bin",
                        "/usr/sbin", "/sbin"]
        let existing = Set(path.split(separator: ":").map(String.init))
        let additions = required.filter { !existing.contains($0) }
        if !additions.isEmpty {
            environment["PATH"] = ([path] + additions)
                .filter { !$0.isEmpty }
                .joined(separator: ":")
        }

        // Applied last so the selected model profile wins over an inherited
        // value. These values must never be written to diagnostics.
        for (key, value) in configuration.environmentOverlay {
            environment[key] = value
        }
        return environment
    }

    private func installStdoutHandler() {
        let accumulator = LineAccumulator()
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            guard !data.isEmpty else {
                // EOF. Surface any unterminated tail, then stop reading.
                if let tail = accumulator.flush() {
                    self.emitLine(tail)
                }
                handle.readabilityHandler = nil
                return
            }
            for line in accumulator.append(data) {
                self.emitLine(line)
            }
        }
    }

    private func installStderrHandler() {
        let accumulator = LineAccumulator()
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            guard !data.isEmpty else {
                if let tail = accumulator.flush() {
                    self.yieldDiagnostic(tail)
                }
                handle.readabilityHandler = nil
                return
            }
            for line in accumulator.append(data) {
                self.yieldDiagnostic(line)
            }
        }
    }

    private func yieldDiagnostic(_ line: String) {
        stateQueue.sync { continuation }?.yield(.diagnostic(line))
    }

    private func installTerminationHandler() {
        process.terminationHandler = { [weak self] process in
            guard let self else { return }
            let termination: Termination = process.terminationReason == .uncaughtSignal
                ? .uncaughtSignal(process.terminationStatus)
                : .exited(code: process.terminationStatus)
            self.finish(with: termination)
        }
    }

    private func emitLine(_ line: String) {
        let sink = stateQueue.sync { continuation }
        do {
            if let event = try decoder.decode(line: line) {
                sink?.yield(.event(event))
            }
        } catch {
            sink?.yield(.undecodable(line: line, reason: String(describing: error)))
        }
    }

    /// Delivers the terminal message and closes the stream, exactly once.
    ///
    /// The "exactly once" matters: `finish()` on an already-finished continuation
    /// is ignored, but yielding after it silently drops the message, and a
    /// consumer awaiting a stream that never finishes hangs forever.
    private func finish(with termination: Termination) {
        let sink: AsyncStream<Message>.Continuation? = stateQueue.sync {
            guard !hasTerminated else { return nil }
            hasTerminated = true
            let existing = continuation
            continuation = nil
            return existing
        }
        guard let sink else { return }

        sink.yield(.terminated(termination))
        sink.finish()
        cleanUp()
    }

    /// Releases handlers and descriptors. Idempotent.
    private func cleanUp() {
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        process.terminationHandler = nil

        // Closing is best-effort: the handle may already be closed by the
        // child's exit, and throwing from cleanup would strand the rest of it.
        try? stdinPipe.fileHandleForWriting.close()
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()
    }

    // MARK: - Sending

    /// Writes one command to the child's stdin.
    ///
    /// Serialised on `stateQueue`: the UI can send an approval while a steer is
    /// in flight, and two concurrent writes would interleave into invalid JSON.
    @discardableResult
    public func send(_ command: AgentCommand) -> Bool {
        guard let data = try? command.encodedLine() else { return false }
        return stateQueue.sync {
            guard !hasTerminated, process.isRunning else { return false }
            do {
                try stdinPipe.fileHandleForWriting.write(contentsOf: data)
                return true
            } catch {
                // EPIPE: the child exited between the check and the write.
                return false
            }
        }
    }

    public var isRunning: Bool {
        stateQueue.sync { !hasTerminated && process.isRunning }
    }

    public var processIdentifier: Int32 {
        process.processIdentifier
    }

    /// Asks the runtime to land the current run, then exit.
    ///
    /// Cooperative: the engine honours the pause at its next turn boundary,
    /// after the checkpoint is written, so the session stays resumable. Prefer
    /// this to `terminate()` in every path where the user is not force-quitting.
    public func requestShutdown() {
        send(.stop)
        send(.shutdown)
    }

    /// Escalating teardown for app exit.
    ///
    /// Gives the child `gracePeriod` to leave on its own after a shutdown
    /// request, then SIGTERM, then SIGKILL. Returns when the child is gone.
    /// Called from `applicationWillTerminate`, where an orphaned Python process
    /// holding the run directory is the failure to avoid.
    public func terminateSynchronously(gracePeriod: TimeInterval = 3.0) {
        guard process.isRunning else {
            cleanUp()
            return
        }
        requestShutdown()

        let deadline = Date().addingTimeInterval(gracePeriod)
        while process.isRunning, Date() < deadline {
            usleep(50_000)
        }
        if process.isRunning {
            process.terminate()  // SIGTERM
            let hardDeadline = Date().addingTimeInterval(1.0)
            while process.isRunning, Date() < hardDeadline {
                usleep(50_000)
            }
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        cleanUp()
    }
}
