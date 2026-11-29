import FrontierAgentCore
import Foundation

/// The three-way permission mode.
///
/// Two properties carry real risk and are asserted directly: the raw values are a
/// wire contract shared with the Python bridge, and an older runtime that predates
/// `permission_mode` must still decode to a sane mode rather than silently
/// presenting `ask` while the child runs unattended.
func runPermissionModeTests(_ runner: TestRunner) {
    runner.suite("PermissionMode") { t in
        t.test("raw values are the runtime's own names") { t in
            // These strings cross the bridge verbatim, on the command line and over
            // stdin. Renaming a case here breaks the child with no compile error.
            t.expectEqual(PermissionMode.ask.rawValue, "ask", "ask")
            t.expectEqual(PermissionMode.auto.rawValue, "auto", "auto")
            t.expectEqual(PermissionMode.bypass.rawValue, "bypass", "bypass")
        }

        t.test("all three are offered, ask first") { t in
            // Menu order is the escalation order, so the safe mode reads as default.
            t.expectEqual(
                PermissionMode.allCases.map(\.rawValue),
                ["ask", "auto", "bypass"],
                "order"
            )
        }

        t.test("only ask pauses for confirmation") { t in
            t.expect(PermissionMode.ask.pausesForApproval, "ask pauses")
            t.expect(!PermissionMode.auto.pausesForApproval, "auto does not")
            t.expect(!PermissionMode.bypass.pausesForApproval, "bypass does not")
        }

        t.test("only bypass is flagged as elevated") { t in
            // Drives the warning tint. `auto` still assesses risk, so tinting it
            // too would spend the alarm on the mode most people work in and leave
            // nothing louder for the one that skips assessment.
            t.expect(!PermissionMode.ask.isElevated, "ask is not elevated")
            t.expect(!PermissionMode.auto.isElevated, "auto still assesses risk")
            t.expect(PermissionMode.bypass.isElevated, "bypass is")
        }

        t.test("every mode has a distinct label and explanation") { t in
            let labels = Set(PermissionMode.allCases.map(\.displayName))
            let notes = Set(PermissionMode.allCases.map(\.explanation))
            t.expectEqual(labels.count, 3, "labels are distinct")
            t.expectEqual(notes.count, 3, "explanations are distinct")
            t.expect(
                !PermissionMode.allCases.contains { $0.explanation.isEmpty },
                "no mode ships without its consequence spelled out"
            )
        }
    }

    runner.suite("PermissionMode/arguments") { t in
        func arguments(for mode: PermissionMode) -> [String] {
            AgentProcess.Configuration(
                location: .init(
                    repositoryRoot: URL(fileURLWithPath: "/tmp/repo"),
                    executable: URL(fileURLWithPath: "/tmp/repo/.venv/bin/frontier-agent")
                ),
                workingDirectory: URL(fileURLWithPath: "/tmp/work"),
                permissionMode: mode
            ).arguments
        }

        /// The value following a flag, or nil when the flag ends the list.
        func value(after flag: String, in args: [String]) -> String? {
            guard let index = args.firstIndex(of: flag),
                  args.index(after: index) < args.endIndex
            else { return nil }
            return args[args.index(after: index)]
        }

        t.test("the mode is passed explicitly for each case") { t in
            for mode in PermissionMode.allCases {
                t.expectEqual(
                    value(after: "--permission-mode", in: arguments(for: mode)),
                    mode.rawValue,
                    "\(mode.rawValue) value"
                )
            }
        }

        t.test("ask is passed too rather than left implicit") { t in
            // Relying on the child's own default would make the GUI's displayed
            // mode a guess about the runtime rather than a statement of fact.
            t.expect(
                arguments(for: .ask).contains("--permission-mode"),
                "the safe mode is still stated"
            )
        }
    }

    runner.suite("PermissionMode/wire") { t in
        let decoder = EventDecoder()

        /// A hello line with the permission fields spliced in.
        func helloLine(_ fields: String) -> String {
            """
            {"v": 1, "t": "hello", "seq": 1, "ts": 1788241122858, "pid": 1, \
            "session_id": "s", "cwd": "/tmp/x", "mode": "react", "model": "m", \
            "run_dir": "/tmp/x/.apodex/runs/s", "outputs_dir": "/tmp/x/out", \
            "host_outputs_dir": "", "trace_path": "/tmp/t.jsonl", \
            "sandbox": "native", \(fields)}
            """
        }

        func decodedMode(_ fields: String, _ t: TestRunner) throws -> PermissionMode? {
            let event = try t.require(try decoder.decode(line: helloLine(fields)), "event")
            guard case .hello(let hello) = event.payload else {
                t.expect(false, "expected hello, got \(event.payload)")
                return nil
            }
            return hello.permissionMode
        }

        t.test("hello carries the mode the child actually started in") { t in
            let mode = try decodedMode(
                #""permission_mode": "bypass", "auto_approve": true"#, t
            )
            t.expectEqual(mode, .bypass, "decoded")
        }

        t.test("a runtime predating the flag maps --yes onto auto") { t in
            // Back-compat that matters: reading this as `ask` would show a pausing
            // chip for a child that never pauses.
            let mode = try decodedMode(#""auto_approve": true"#, t)
            t.expectEqual(mode, .auto, "auto_approve implies auto")
        }

        t.test("an old runtime without --yes maps onto ask") { t in
            let mode = try decodedMode(#""auto_approve": false"#, t)
            t.expectEqual(mode, .ask, "defaults to the safe mode")
        }

        t.test("an unrecognised mode falls back rather than crashing") { t in
            // A newer runtime may ship a fourth mode; the app must degrade.
            let mode = try decodedMode(
                #""permission_mode": "invented", "auto_approve": false"#, t
            )
            t.expectEqual(mode, .ask, "unknown name")
        }

        t.test("the switch command encodes the mode as its raw name") { t in
            let data = try AgentCommand.setPermissionMode(.bypass).encodedLine()
            let text = try t.require(String(data: data, encoding: .utf8), "utf8")

            t.expect(text.contains("\"bypass\""), "carries the wire name")
            t.expect(
                !text.contains("放行"),
                "the display label must not reach the runtime"
            )
            t.expect(text.hasSuffix("\n"), "one line, newline-terminated")
        }
    }
}
