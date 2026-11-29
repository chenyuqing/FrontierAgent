import AppKit
import Foundation

/// Headless verification of the app's own wiring.
///
/// The UI cannot be driven through the accessibility API: setting `AXValue` on a
/// SwiftUI `TextField` does not write back through its binding, and synthesised
/// keystrokes pass through whatever input method is active — with a CJK IME
/// installed, "say " arrives as "撒盐". So the click-to-spawn path is exercised
/// here instead, through the same `AppModel` methods the buttons call.
///
/// Run with:
///     FrontierAgent.app/Contents/MacOS/FrontierAgentApp --smoke-test "<task>"
///
/// Exits non-zero on failure, so it works as a build gate.
@MainActor
public enum SmokeTest {
    /// Reads the smoke-test task from the arguments, if present.
    public static func requestedTask(arguments: [String] = CommandLine.arguments) -> String? {
        value(of: "--smoke-test", in: arguments)
    }

    /// Working folder for the smoke run, from `--smoke-cwd`.
    ///
    /// Required rather than defaulted: the run writes `.apodex/runs` into it, and
    /// silently picking a directory to write into would be worse than failing.
    public static func requestedWorkingDirectory(
        arguments: [String] = CommandLine.arguments
    ) -> String? {
        value(of: "--smoke-cwd", in: arguments)
    }

    private static func value(of flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag) else { return nil }
        let next = index + 1
        guard next < arguments.count else { return "" }
        return arguments[next]
    }

    /// Drives one task through the model and reports what the UI would show.
    ///
    /// Deliberately uses `submitComposer()` rather than calling `startSession`
    /// directly: the point is to verify the path a button press takes, including
    /// the guard that ignores empty input and the lazy session start.
    public static func run(
        task: String, workingDirectory: String? = nil, timeout: TimeInterval = 180
    ) -> Int32 {
        let model = AppModel()

        guard let location = model.location else {
            report("FAIL", "no runtime configured — \(model.locationError ?? "unknown")")
            return 1
        }
        report("OK", "runtime at \(location.executable.path)")

        guard !task.isEmpty else {
            report("FAIL", "--smoke-test needs a task argument")
            return 1
        }

        if let workingDirectory {
            let url = URL(fileURLWithPath: workingDirectory, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            guard model.setWorkingDirectory(url) else {
                report("FAIL", model.locationError ?? "working directory rejected")
                return 1
            }
        }
        guard let cwd = model.workingDirectory else {
            report("FAIL", "no working folder — pass --smoke-cwd <dir>")
            return 1
        }
        report("OK", "working in \(cwd.path)")

        model.composerText = task
        model.submitComposer()

        guard model.isSessionRunning else {
            report("FAIL", "submitComposer did not start a session")
            return 1
        }
        report("OK", "session started, pid \(model.sessionProcessIdentifier)")

        // Pump the run loop rather than sleeping: the model receives events on the
        // main actor, so a blocking wait would starve the very thing being tested.
        let deadline = Date().addingTimeInterval(timeout)
        var sawDelta = false
        var sawHello = false

        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))

            if !sawHello, model.hello != nil {
                sawHello = true
                let hello = model.hello!
                report("OK", "hello: session=\(hello.sessionID) sandbox=\(hello.sandbox)")
                report("OK", "outputs: \(hello.revealableOutputsPath)")
            }
            if !sawDelta, model.transcript.entries.contains(where: {
                $0.kind == .assistant || $0.kind == .thinking
            }) {
                sawDelta = true
                report("OK", "streaming started")
            }
            if case .finished(let stoppedBy) = model.run.phase {
                report("OK", "finished: stopped_by=\(stoppedBy) turns=\(model.run.turn)")
                return summarise(model, sawHello: sawHello, sawDelta: sawDelta)
            }
            if case .failed(let message) = model.run.phase {
                report("FAIL", "run failed: \(message)")
                // The child's stderr is the only place the real cause appears —
                // the runtime redirects its human-readable output there so the
                // event stream stays machine-parseable.
                dumpDiagnostics(model)
                model.shutDownForQuit()
                return 1
            }
        }

        report("FAIL", "timed out after \(Int(timeout))s in phase \(model.run.phase.label)")
        dumpDiagnostics(model)
        model.shutDownForQuit()
        return 1
    }

    /// Prints what the child wrote to stderr, plus any error entries.
    private static func dumpDiagnostics(_ model: AppModel) {
        if !model.diagnostics.isEmpty {
            report("NOTE", "child stderr:")
            for line in model.diagnostics.suffix(30) {
                print("       \(line)")
            }
        }
        let errors = model.transcript.entries.filter { $0.kind == .error }
        if !errors.isEmpty {
            report("NOTE", "error entries:")
            for entry in errors.suffix(10) {
                print("       \(entry.text)")
            }
        }
        fflush(stdout)
    }

    private static func summarise(
        _ model: AppModel, sawHello: Bool, sawDelta: Bool
    ) -> Int32 {
        var failures: [String] = []
        if !sawHello { failures.append("never received hello") }
        if !sawDelta { failures.append("never streamed any text") }

        let answer = model.transcript.entries.last { entry in
            if case .final = entry.kind { return true }
            return false
        }
        if let answer {
            let preview = answer.text
                .replacingOccurrences(of: "\n", with: " ")
                .prefix(100)
            report("OK", "final answer: \(preview)")
        } else {
            failures.append("no final answer in the transcript")
        }

        if !model.canRevealOutputs {
            report("NOTE", "outputs directory is empty — Reveal in Finder stays disabled")
        }

        model.shutDownForQuit()

        // The child must be gone: an orphan would hold the run directory.
        if model.isSessionRunning {
            failures.append("child process survived shutdown")
        }

        guard failures.isEmpty else {
            for failure in failures { report("FAIL", failure) }
            return 1
        }
        report("PASS", "the full GUI path works end to end")
        return 0
    }

    private static func report(_ status: String, _ message: String) {
        let colour: String
        switch status {
        case "PASS", "OK": colour = "\u{001B}[32m"
        case "FAIL": colour = "\u{001B}[31m"
        default: colour = "\u{001B}[33m"
        }
        print("\(colour)[\(status)]\u{001B}[0m \(message)")
        fflush(stdout)
    }
}
