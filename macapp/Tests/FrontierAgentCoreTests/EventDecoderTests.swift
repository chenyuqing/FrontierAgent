import FrontierAgentCore
import Foundation

/// Decoder tests use lines captured from a real run, not invented ones — the
/// point is to pin the wire format the Python side actually emits.
func runEventDecoderTests(_ runner: TestRunner) {
    let decoder = EventDecoder()

    runner.suite("EventDecoder") { t in
        t.test("hello carries the paths the UI needs") { t in
            let line = """
            {"v": 1, "t": "hello", "seq": 1, "ts": 1788241122858, "pid": 23699, \
            "session_id": "20260901-133842+0800-react-1069", "cwd": "/private/tmp/x", \
            "mode": "react", "model": "glm-5.2", \
            "run_dir": "/private/tmp/x/.apodex/runs/20260901-133842+0800-react-1069", \
            "outputs_dir": "/private/tmp/x/.apodex/runs/1069/outputs", \
            "host_outputs_dir": "", "trace_path": "/tmp/trace.jsonl", \
            "sandbox": "native", "auto_approve": false}
            """
            let event = try t.require(try decoder.decode(line: line), "event")
            t.expectEqual(event.version, 1, "version")
            t.expectEqual(event.sequence, 1, "sequence")

            guard case .hello(let hello) = event.payload else {
                t.expect(false, "expected hello, got \(event.payload)")
                return
            }
            t.expectEqual(hello.pid, 23699, "pid")
            t.expectEqual(hello.mode, "react", "mode")
            t.expectEqual(hello.sandbox, "native", "sandbox")
            t.expectEqual(hello.autoApprove, false, "autoApprove")
            // Native runs leave host_outputs_dir empty; agent path == host path.
            t.expect(hello.revealableOutputsPath.hasSuffix("/outputs"),
                     "revealable path should fall back to outputs_dir")
        }

        t.test("a container run reveals the host path, not the agent path") { t in
            let line = """
            {"v":1,"t":"hello","seq":1,"ts":0,"outputs_dir":"/outputs",\
            "host_outputs_dir":"/Users/x/project/.apodex/runs/abc/outputs"}
            """
            let event = try t.require(try decoder.decode(line: line), "event")
            guard case .hello(let hello) = event.payload else {
                t.expect(false, "expected hello")
                return
            }
            t.expectEqual(
                hello.revealableOutputsPath,
                "/Users/x/project/.apodex/runs/abc/outputs",
                "must prefer the host path"
            )
        }

        t.test("deltas keep their attempt identity") { t in
            let line = """
            {"v":1,"t":"delta","seq":9,"ts":0,"channel":"content","text":"OK","turn":1,\
            "attempt_id":"llm_4b54_attempt_01","attempt_index":1}
            """
            let event = try t.require(try decoder.decode(line: line), "event")
            guard case .delta(let delta) = event.payload else {
                t.expect(false, "expected delta")
                return
            }
            t.expectEqual(delta.channel, .content, "channel")
            t.expectEqual(delta.text, "OK", "text")
            t.expectEqual(delta.attemptID, "llm_4b54_attempt_01", "attemptID")
            t.expectEqual(delta.turn, 1, "turn")
        }

        t.test("an unknown channel falls back to content rather than dropping text") { t in
            let line = #"{"v":1,"t":"delta","seq":1,"ts":0,"channel":"sideband","text":"x"}"#
            let event = try t.require(try decoder.decode(line: line), "event")
            guard case .delta(let delta) = event.payload else {
                t.expect(false, "expected delta")
                return
            }
            t.expectEqual(delta.channel, .content, "channel")
        }

        t.test("a discarded attempt is flagged so its text can be removed") { t in
            let line = """
            {"v":1,"t":"attempt","seq":4,"ts":0,"turn":1,"attempt_id":"a1",\
            "attempt_index":1,"phase":"finished","outcome":"discarded","discard":true,\
            "reason":"runaway","recovery_action":"resample","duration_ms":120,\
            "ttft_ms":null,"finish_reason":"length"}
            """
            let event = try t.require(try decoder.decode(line: line), "event")
            guard case .attempt(let attempt) = event.payload else {
                t.expect(false, "expected attempt")
                return
            }
            t.expect(attempt.discard, "discard must be true")
            t.expectEqual(attempt.outcome, "discarded", "outcome")
            t.expectNil(attempt.timeToFirstTokenMilliseconds, "null ttft")
        }

        t.test("tool_call keeps arguments as opaque JSON") { t in
            let line = """
            {"v":1,"t":"tool_call","seq":5,"ts":0,"name":"bash",\
            "args":{"command":"ls -la","timeout":30},"risk_reason":"runs a command",\
            "danger":false,"call_id":"c1"}
            """
            let event = try t.require(try decoder.decode(line: line), "event")
            guard case .toolCall(let call) = event.payload else {
                t.expect(false, "expected tool_call")
                return
            }
            t.expectEqual(call.name, "bash", "name")
            t.expectEqual(call.arguments["command"]?.stringValue, "ls -la", "command")
            // Integers must not round-trip via Double, or 30 renders as "30.0".
            t.expectEqual(call.arguments["timeout"], .integer(30), "timeout")
        }

        t.test("a dangerous approval request demands explicit confirmation") { t in
            let line = """
            {"v":1,"t":"approval_request","seq":7,"ts":0,"id":"ap1","name":"bash",\
            "target":"rm -rf build","reason":"destructive shell command",\
            "dangerous":"deletes files","preview":"","preview_kind":""}
            """
            let event = try t.require(try decoder.decode(line: line), "event")
            guard case .approvalRequest(let request) = event.payload else {
                t.expect(false, "expected approval_request")
                return
            }
            t.expectEqual(request.id, "ap1", "id")
            t.expect(request.requiresExplicitConfirmation,
                     "a dangerous call must require typed confirmation")
        }

        t.test("a stopped run is distinguishable from a finished one") { t in
            let line = """
            {"v":1,"t":"final","seq":25,"ts":0,"text":"partial","turns":1,\
            "tool_calls":0,"stopped_by":"paused"}
            """
            let event = try t.require(try decoder.decode(line: line), "event")
            guard case .final(let completion) = event.payload else {
                t.expect(false, "expected final")
                return
            }
            t.expect(completion.wasStopped, "stopped_by=paused means stopped")
        }

        t.test("todos without an id still get a stable one") { t in
            let line = """
            {"v":1,"t":"todos","seq":3,"ts":0,"items":[\
            {"content":"first","status":"completed","glyph":"x","id":"","owner":""},\
            {"content":"second","status":"pending","glyph":"","id":"","owner":""}]}
            """
            let event = try t.require(try decoder.decode(line: line), "event")
            guard case .todos(let items) = event.payload else {
                t.expect(false, "expected todos")
                return
            }
            t.expectEqual(items.count, 2, "count")
            t.expect(items[0].isDone, "first is completed")
            t.expect(!items[1].isDone, "second is pending")
            t.expect(items[0].id != items[1].id, "ids must be distinct")
        }

        t.test("an event type from a newer runtime does not break the stream") { t in
            let event = try t.require(
                try decoder.decode(line: #"{"v":2,"t":"quantum_flux","seq":1,"ts":0}"#),
                "event"
            )
            guard case .unknown(let type) = event.payload else {
                t.expect(false, "expected unknown")
                return
            }
            t.expectEqual(type, "quantum_flux", "type")
        }

        t.test("blank lines are skipped, not errors") { t in
            t.expectNil(try decoder.decode(line: ""), "empty")
            t.expectNil(try decoder.decode(line: "   \n"), "whitespace")
        }

        t.test("malformed input throws rather than yielding a bogus event") { t in
            t.expectThrows("not json") { _ = try decoder.decode(line: "not json at all") }
            t.expectThrows("no type") { _ = try decoder.decode(line: #"{"seq":1,"ts":0}"#) }
        }
    }
}
