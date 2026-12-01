import FrontierAgentCore
import Foundation

/// Session rename, delete, and discovery.
func runSessionTests(_ runner: TestRunner) {
    runner.suite("ResumableSession") { t in
        t.test("restoring a session replaces unrelated messages and prefers full display history") { t in
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("fa-replay-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let state: [String: Any] = ["session_id": "saved", "mode": "agent_team",
                "history": [["role": "user", "content": "compacted context"]],
                "display_history": [["role": "system", "content": "private instructions"],
                    ["role": "user", "content": "original question"],
                    ["role": "assistant", "content": "saved answer"],
                    ["role": "tool", "content": "tool evidence", "name": "read_file", "tool_call_id": "c1"]]]
            try JSONSerialization.data(withJSONObject: state).write(to: root.appendingPathComponent("session.json"))
            let session = try t.require(ResumableSession.read(from: root), "saved session")
            let transcript = Transcript(); transcript.append(kind: .user, text: "unrelated thread")
            try session.restoreTranscript(transcript)
            t.expectEqual(transcript.entries.map(\.text), ["original question", "saved answer", "tool evidence"], "selected conversation only")
        }
        // A minimal fixture to test the operations against.
        func makeSessionFixture(in directory: URL, name: String = "Test session") throws -> ResumableSession {
            let checkpoint = [
                "session_id": "20260901-123456+0800-react-abcd",
                "mode": "react",
                "name": name,
                "history": [["role": "user", "content": "Hello"]]
            ] as [String: Any]
            let data = try JSONSerialization.data(withJSONObject: checkpoint)
            let runDir = directory.appendingPathComponent("20260901-123456+0800-react-abcd")
            try FileManager.default.createDirectory(at: runDir, withIntermediateDirectories: true)
            try data.write(to: runDir.appendingPathComponent("session.json"))
            return try ResumableSession.read(from: runDir)!
        }

        t.test("discover finds sessions in .apodex/runs") { t in
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("fa-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

            let runsDir = tmp.appendingPathComponent(".apodex/runs")
            _ = try! makeSessionFixture(in: runsDir, name: "First")

            let sessions = ResumableSession.discover(in: tmp)
            t.expectEqual(sessions.count, 1, "found one")
            t.expectEqual(sessions[0].name, "First", "name")
        }

        t.test("discover returns nothing for a working folder with no runs") { t in
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("fa-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            t.expectEqual(ResumableSession.discover(in: tmp).count, 0, "empty")
        }

        t.test("rename writes the name field without corrupting the rest") { t in
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("fa-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            let session = try! makeSessionFixture(in: tmp, name: "Before")

            try! session.rename(to: "After")

            let reread = try! ResumableSession.read(from: session.runDirectory)!
            t.expectEqual(reread.name, "After", "name updated")
            t.expectEqual(reread.messageCount, 1, "message count unchanged")
            t.expectEqual(reread.id, session.id, "id unchanged")
        }

        t.test("delete removes the run directory") { t in
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("fa-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            let session = try! makeSessionFixture(in: tmp)

            try! session.delete()

            t.expect(
                !FileManager.default.fileExists(atPath: session.runDirectory.path),
                "run directory should be gone"
            )
        }

        t.test("outputsDirectory is nil when outputs/ is absent") { t in
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("fa-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            let session = try! makeSessionFixture(in: tmp)
            t.expectNil(session.outputsDirectory, "no outputs folder")
        }

        t.test("outputsDirectory is nil when outputs/ exists but is empty") { t in
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("fa-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            let session = try! makeSessionFixture(in: tmp)
            let outputs = session.runDirectory.appendingPathComponent("outputs")
            try! FileManager.default.createDirectory(at: outputs, withIntermediateDirectories: true)
            t.expectNil(session.outputsDirectory, "empty outputs")
        }

        t.test("outputsDirectory returns the URL when something is in there") { t in
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("fa-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            let session = try! makeSessionFixture(in: tmp)
            let outputs = session.runDirectory.appendingPathComponent("outputs")
            try! FileManager.default.createDirectory(at: outputs, withIntermediateDirectories: true)
            try! "content".write(to: outputs.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)

            t.expect(session.outputsDirectory != nil, "should be non-nil")
            t.expectEqual(session.outputsDirectory?.lastPathComponent, "outputs", "path")
        }

        t.test("diskSize is nonzero for a session with content") { t in
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("fa-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmp) }
            let session = try! makeSessionFixture(in: tmp)
            t.expect(session.diskSize > 0, "checkpoint alone should take space")
        }
    }
}
