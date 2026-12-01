import FrontierAgentCore
import Foundation

/// Command encoding has to produce exactly one line of valid JSON per call: the
/// runtime reads the control channel with `readline`, so an embedded newline or a
/// broken escape desynchronises it for the rest of the session.
func runCommandTests(_ runner: TestRunner) {
    runner.suite("AgentCommand") { t in
        t.test("every command encodes to one newline-terminated JSON object") { t in
            let commands: [AgentCommand] = [
                .task(text: "do the thing"),
                .task(text: "with files", attachments: ["/tmp/a.txt", "/tmp/b.txt"]),
                .approvalResponse(id: "ap1", approved: true),
                .approvalResponse(id: "ap2", approved: false, feedback: "try again",
                                  remember: true),
                .steer(text: "also check the tests"),
                .stop,
                .shutdown,
                .ping(echo: "hello"),
            ]

            for command in commands {
                let data = try command.encodedLine()
                let text = try t.require(String(data: data, encoding: .utf8), "utf8")

                t.expect(text.hasSuffix("\n"), "must end with a newline: \(text)")
                t.expectEqual(
                    text.dropLast().filter { $0 == "\n" }.count, 0,
                    "must contain no interior newline"
                )
                let object = try JSONSerialization.jsonObject(
                    with: Data(text.utf8), options: []
                )
                t.expect(object is [String: Any], "must decode to an object")
            }
        }

        t.test("a task with newlines stays one line on the wire") { t in
            // A multi-line prompt is normal; it must not become three commands.
            let command = AgentCommand.task(text: "line one\nline two\nline three")
            let text = try t.require(
                String(data: try command.encodedLine(), encoding: .utf8), "utf8"
            )
            t.expectEqual(text.dropLast().filter { $0 == "\n" }.count, 0, "interior newlines")

            let decoded = try JSONSerialization.jsonObject(with: Data(text.utf8))
            let object = try t.require(decoded as? [String: Any], "object")
            t.expectEqual(object["text"] as? String, "line one\nline two\nline three", "text")
        }

        t.test("quotes and backslashes survive escaping") { t in
            let nasty = #"He said "hi" \ then left"#
            let command = AgentCommand.steer(text: nasty)
            let text = try t.require(
                String(data: try command.encodedLine(), encoding: .utf8), "utf8"
            )
            let decoded = try JSONSerialization.jsonObject(with: Data(text.utf8))
            let object = try t.require(decoded as? [String: Any], "object")
            t.expectEqual(object["text"] as? String, nasty, "round trip")
        }

        t.test("non-ASCII text round-trips") { t in
            let command = AgentCommand.task(text: "分析这个仓库的架构")
            let text = try t.require(
                String(data: try command.encodedLine(), encoding: .utf8), "utf8"
            )
            let decoded = try JSONSerialization.jsonObject(with: Data(text.utf8))
            let object = try t.require(decoded as? [String: Any], "object")
            t.expectEqual(object["text"] as? String, "分析这个仓库的架构", "CJK text")
        }

        t.test("the type tag leads every line") { t in
            let text = try t.require(
                String(data: try AgentCommand.stop.encodedLine(), encoding: .utf8), "utf8"
            )
            t.expect(text.hasPrefix(#"{"t":"stop""#), "t should lead: \(text)")
        }

        t.test("attachments are omitted when empty rather than sent as []") { t in
            let text = try t.require(
                String(data: try AgentCommand.task(text: "x").encodedLine(), encoding: .utf8),
                "utf8"
            )
            t.expect(!text.contains("attachments"), "no empty attachments key")
        }

        t.test("the wire limit includes UTF-8 bytes, JSON escaping and newline") { t in
            let overhead = try AgentCommand.task(text: "").encodedLine().count
            let exact = String(repeating: "a", count: AgentCommand.maximumEncodedBytes - overhead)
            t.expectEqual(try AgentCommand.task(text: exact).encodedLine().count,
                          AgentCommand.maximumEncodedBytes, "boundary frame is accepted")
            for text in [exact + "a", String(repeating: "中", count: 6_000_000),
                         String(repeating: "\n", count: 8_388_608)] {
                do {
                    _ = try AgentCommand.task(text: text).encodedLine()
                    t.expect(false, "oversized frame must be rejected before pipe write")
                } catch { t.expect(error.localizedDescription.contains("16 MiB"), "size error is actionable") }
            }
        }
    }
}
