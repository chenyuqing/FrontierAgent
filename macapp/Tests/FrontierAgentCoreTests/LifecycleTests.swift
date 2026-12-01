@testable import FrontierAgentCore
import Foundation

func runLifecycleTests(_ runner: TestRunner) {
    runner.suite("AppModel lifecycle") { t in
        func state(_ lines: [String]) -> (RunState.Phase, String?, String) {
            MainActor.assumeIsolated {
                let defaults = UserDefaults(suiteName: "fa-lifecycle-\(UUID().uuidString)")!
                let app = AppModel(defaults: defaults)
                for line in lines {
                    if let event = try? EventDecoder().decode(line: line) { app.handle(.event(event)) }
                }
                return (app.run.phase, app.pendingApproval?.id, app.mode)
            }
        }
        t.test("cancelled task ends without a final event") { t in
            let result = state([#"{"t":"task_begin"}"#, #"{"t":"task_end","cancelled":true}"#])
            t.expectEqual(result.0, .finished(stoppedBy: "paused"), "cancel is terminal")
        }
        t.test("failed task leaves a retryable idle process") { t in
            let result = state([#"{"t":"task_begin"}"#, #"{"t":"error","msg":"task failed: fixture"}"#, #"{"t":"task_end"}"#])
            t.expectEqual(result.0, .failed("task failed: fixture"), "failure stays visible and inactive")
        }
        t.test("approval cancellation matches the request id") { t in
            let request = #"{"t":"approval_request","id":"a","name":"bash"}"#
            t.expectEqual(state([request, #"{"t":"approval_cancel","id":"old"}"#]).1, "a", "unrelated cancel preserves prompt")
            t.expectNil(state([request, #"{"t":"approval_cancel","id":"a"}"#]).1, "matching cancel closes prompt")
            t.expectNil(state([request, #"{"t":"task_end","stopped":true}"#]).1, "task end closes prompt")
        }
        t.test("hello reports the actual restored workflow") { t in
            t.expectEqual(state([#"{"t":"hello","mode":"agent_team"}"#]).2, "agent_team", "mode follows runtime")
        }
        t.test("a failed send preserves the user's draft") { t in
            let draft = MainActor.assumeIsolated {
                let app = AppModel(defaults: UserDefaults(suiteName: "fa-draft-\(UUID().uuidString)")!)
                app.composerText = "keep this unsent question"
                app.submitComposer()
                return app.composerText
            }
            t.expectEqual(draft, "keep this unsent question", "onboarding cannot discard input")
        }
        t.test("active tasks reject conflicting mode and session changes") { t in
            let result = MainActor.assumeIsolated {
                let app = AppModel(defaults: UserDefaults(suiteName: "fa-active-\(UUID().uuidString)")!)
                app.transcript.append(kind: .user, text: "active question")
                app.run.begin()
                app.selectMode("agent_team"); app.startFreshSession()
                return (app.mode, app.run.phase.isActive, app.transcript.entries.map(\.text))
            }
            t.expectEqual(result.0, "react", "mode unchanged during task")
            t.expect(result.1, "task remains active")
            t.expectEqual(result.2, ["active question"], "navigation cannot erase active task")
        }
        t.test("oversized input stays editable without starting a task") { t in
            let result = MainActor.assumeIsolated {
                let app = AppModel(defaults: UserDefaults(suiteName: "fa-large-\(UUID().uuidString)")!)
                app.composerText = String(repeating: "中", count: 6_000_000)
                app.submitComposer()
                return (app.composerText.count, app.run.phase.isActive, app.transcript.entries.last?.text)
            }
            t.expectEqual(result.0, 6_000_000, "draft survives rejection")
            t.expect(!result.1, "no stuck running state")
            t.expect(result.2?.contains("16 MiB") == true, "message explains the bound")
        }
    }
}
