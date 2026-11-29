import FrontierAgentCore
import Foundation

/// Validation runs against a fixture tree rather than a real checkout, so the
/// failure cases — no venv, no bridge, not executable — are actually reachable.
func runRuntimeLocatorTests(_ runner: TestRunner) {
    runner.suite("RuntimeLocator") { t in
        t.test("a complete checkout validates") { t in
            let root = try makeFixture(venv: true, bridge: true, executable: true)
            defer { try? FileManager.default.removeItem(at: root) }

            switch RuntimeLocator.validate(repositoryRoot: root) {
            case .success(let location):
                t.expectEqual(
                    location.executable.lastPathComponent, "frontier-agent", "executable"
                )
            case .failure(let error):
                t.expect(false, "expected success, got \(error)")
            }
        }

        t.test("a missing venv is reported with the command that fixes it") { t in
            let root = try makeFixture(venv: false, bridge: true, executable: false)
            defer { try? FileManager.default.removeItem(at: root) }

            switch RuntimeLocator.validate(repositoryRoot: root) {
            case .success:
                t.expect(false, "expected failure")
            case .failure(let error):
                guard case .missingVirtualEnv = error else {
                    t.expect(false, "expected missingVirtualEnv, got \(error)")
                    return
                }
                t.expect(error.description.contains("uv sync"),
                         "the message should say how to fix it")
            }
        }

        t.test("a checkout with no bridge is rejected before spawning") { t in
            // Without this check the app would launch, get no `hello`, and appear
            // to hang — the failure has to name the real cause.
            let root = try makeFixture(venv: true, bridge: false, executable: true)
            defer { try? FileManager.default.removeItem(at: root) }

            switch RuntimeLocator.validate(repositoryRoot: root) {
            case .success:
                t.expect(false, "expected failure")
            case .failure(let error):
                guard case .missingBridge = error else {
                    t.expect(false, "expected missingBridge, got \(error)")
                    return
                }
            }
        }

        t.test("a venv without the console script is reported distinctly") { t in
            let root = try makeFixture(venv: true, bridge: true, executable: false)
            defer { try? FileManager.default.removeItem(at: root) }

            switch RuntimeLocator.validate(repositoryRoot: root) {
            case .success:
                t.expect(false, "expected failure")
            case .failure(let error):
                guard case .missingExecutable = error else {
                    t.expect(false, "expected missingExecutable, got \(error)")
                    return
                }
            }
        }

        t.test("a path that is not a directory is rejected") { t in
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("not-a-dir-\(UUID().uuidString)")
            try Data("x".utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }

            switch RuntimeLocator.validate(repositoryRoot: file) {
            case .success:
                t.expect(false, "expected failure")
            case .failure(let error):
                guard case .notADirectory = error else {
                    t.expect(false, "expected notADirectory, got \(error)")
                    return
                }
            }
        }
    }
}

/// Builds a fixture checkout with the requested pieces present.
private func makeFixture(
    venv: Bool, bridge: Bool, executable: Bool
) throws -> URL {
    let manager = FileManager.default
    let root = manager.temporaryDirectory
        .appendingPathComponent("fa-fixture-\(UUID().uuidString)")
    try manager.createDirectory(at: root, withIntermediateDirectories: true)

    if bridge {
        let bridgeDir = root.appendingPathComponent("apodex/bridge")
        try manager.createDirectory(at: bridgeDir, withIntermediateDirectories: true)
        try Data().write(to: bridgeDir.appendingPathComponent("__init__.py"))
    }
    if venv {
        let bin = root.appendingPathComponent(".venv/bin")
        try manager.createDirectory(at: bin, withIntermediateDirectories: true)
        if executable {
            let script = bin.appendingPathComponent("frontier-agent")
            try Data("#!/bin/sh\n".utf8).write(to: script)
            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        }
    }
    return root
}
