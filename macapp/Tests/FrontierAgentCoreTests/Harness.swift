import Foundation

/// A minimal test harness.
///
/// XCTest and swift-testing both ship with Xcode, which is not installed on the
/// target machine, so `swift test` is unavailable. This provides what the tests
/// actually need — grouping, assertions, a failure summary, and a non-zero exit
/// code — without pulling in a dependency.
final class TestRunner {
    private var currentSuite = ""
    private var currentTest = ""
    private var failures: [String] = []
    private var passed = 0
    private var executed = 0

    func suite(_ name: String, _ body: (TestRunner) throws -> Void) {
        currentSuite = name
        print("\n\u{001B}[1m\(name)\u{001B}[0m")
        do {
            try body(self)
        } catch {
            record("suite threw: \(error)")
        }
    }

    func test(_ name: String, _ body: (TestRunner) throws -> Void) {
        currentTest = name
        executed += 1
        let failuresBefore = failures.count
        do {
            try body(self)
        } catch {
            record("threw: \(error)")
        }
        if failures.count == failuresBefore {
            passed += 1
            print("  \u{001B}[32m✓\u{001B}[0m \(name)")
        } else {
            print("  \u{001B}[31m✗\u{001B}[0m \(name)")
        }
    }

    // MARK: - Assertions

    func expect(
        _ condition: Bool,
        _ message: String,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        guard !condition else { return }
        record("\(message) (\(shortFile(file)):\(line))")
    }

    func expectEqual<T: Equatable>(
        _ actual: T,
        _ expected: T,
        _ label: String = "",
        file: StaticString = #file,
        line: UInt = #line
    ) {
        guard actual != expected else { return }
        let prefix = label.isEmpty ? "" : "\(label): "
        record("\(prefix)expected \(expected), got \(actual) (\(shortFile(file)):\(line))")
    }

    func expectNil<T>(
        _ value: T?,
        _ label: String = "",
        file: StaticString = #file,
        line: UInt = #line
    ) {
        guard let value else { return }
        let prefix = label.isEmpty ? "" : "\(label): "
        record("\(prefix)expected nil, got \(value) (\(shortFile(file)):\(line))")
    }

    /// Unwraps or records a failure and throws, so the test stops rather than
    /// crashing the whole run on a force-unwrap.
    func require<T>(
        _ value: T?,
        _ label: String = "value",
        file: StaticString = #file,
        line: UInt = #line
    ) throws -> T {
        guard let value else {
            record("\(label) was nil (\(shortFile(file)):\(line))")
            throw HarnessError.requirementFailed(label)
        }
        return value
    }

    func expectThrows(
        _ label: String,
        file: StaticString = #file,
        line: UInt = #line,
        _ body: () throws -> Void
    ) {
        do {
            try body()
            record("\(label): expected a throw (\(shortFile(file)):\(line))")
        } catch {
            // Expected.
        }
    }

    private func record(_ message: String) {
        failures.append("\(currentSuite) › \(currentTest): \(message)")
    }

    private func shortFile(_ file: StaticString) -> String {
        URL(fileURLWithPath: String(describing: file)).lastPathComponent
    }

    // MARK: - Result

    /// Prints the summary and returns the process exit code.
    func finish() -> Int32 {
        print("\n" + String(repeating: "─", count: 60))
        if failures.isEmpty {
            print("\u{001B}[32m\(passed)/\(executed) tests passed\u{001B}[0m")
            return 0
        }
        print("\u{001B}[31m\(failures.count) failure(s), \(passed)/\(executed) passed\u{001B}[0m")
        for failure in failures {
            print("  • \(failure)")
        }
        return 1
    }
}

enum HarnessError: Error {
    case requirementFailed(String)
}
