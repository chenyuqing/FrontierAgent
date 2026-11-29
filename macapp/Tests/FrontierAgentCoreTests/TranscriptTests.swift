import FrontierAgentCore
import Foundation

/// The transcript is where unbounded growth would happen: a streaming turn
/// arrives as hundreds of fragments, and a long session runs dozens of turns.
func runTranscriptTests(_ runner: TestRunner) {
    runner.suite("Transcript") { t in
        t.test("deltas coalesce into one entry instead of one per token") { t in
            let transcript = Transcript()
            for fragment in ["He", "llo", " wor", "ld"] {
                transcript.appendDelta(fragment, channel: .content, attemptID: "a1")
            }
            t.expectEqual(transcript.entries.count, 1, "entry count")
            t.expectEqual(transcript.entries[0].text, "Hello world", "coalesced text")
        }

        t.test("thinking and content stay separate") { t in
            let transcript = Transcript()
            transcript.appendDelta("reasoning", channel: .thinking, attemptID: "a1")
            transcript.appendDelta("answer", channel: .content, attemptID: "a1")
            t.expectEqual(transcript.entries.count, 2, "entry count")
            t.expect(transcript.entries[0].kind == .thinking, "first is thinking")
            t.expect(transcript.entries[1].kind == .assistant, "second is assistant")
        }

        t.test("a new attempt starts a new entry") { t in
            let transcript = Transcript()
            transcript.appendDelta("first", channel: .content, attemptID: "a1")
            transcript.appendDelta("second", channel: .content, attemptID: "a2")
            t.expectEqual(transcript.entries.count, 2, "entry count")
        }

        t.test("discarding an attempt removes only its text") { t in
            let transcript = Transcript()
            transcript.append(kind: .user, text: "question")
            transcript.appendDelta("thrown away", channel: .content, attemptID: "a1")
            transcript.appendDelta("kept", channel: .content, attemptID: "a2")

            transcript.discardAttempt("a1")

            t.expectEqual(transcript.entries.count, 2, "entry count")
            t.expectEqual(transcript.entries.map(\.text), ["question", "kept"], "survivors")
        }

        t.test("endStreaming closes the open entry") { t in
            let transcript = Transcript()
            transcript.appendDelta("one", channel: .content, attemptID: "a1")
            transcript.endStreaming()
            transcript.appendDelta("two", channel: .content, attemptID: "a1")
            t.expectEqual(transcript.entries.count, 2, "entry count")
        }

        t.test("an oversized tool result is truncated with a pointer to the trace") { t in
            let transcript = Transcript()
            let huge = String(
                repeating: "x", count: Transcript.maximumToolResultCharacters + 5_000
            )
            transcript.appendToolResult(
                name: "bash", callID: "c1", result: huge, isError: false, milliseconds: 10
            )
            let text = transcript.entries[0].text
            t.expect(text.count < huge.count, "must be truncated")
            t.expect(text.contains("trace.jsonl"), "must say where the full output is")
        }

        t.test("a runaway stream stops accumulating at the cap") { t in
            let transcript = Transcript()
            let chunk = String(repeating: "y", count: 10_000)
            for _ in 0..<40 {
                transcript.appendDelta(chunk, channel: .content, attemptID: "a1")
            }
            t.expect(
                transcript.entries[0].text.count <= Transcript.maximumStreamedCharacters,
                "streamed entry must be bounded"
            )
        }

        t.test("entries are capped and elided rather than growing without limit") { t in
            let transcript = Transcript(maximumEntries: 10)
            for index in 0..<50 {
                transcript.append(kind: .note, text: "entry \(index)")
            }
            t.expect(transcript.entries.count <= 11, "cap plus one elision marker")

            guard case .elision(let dropped) = transcript.entries[0].kind else {
                t.expect(false, "expected an elision marker first")
                return
            }
            t.expect(dropped > 0, "must report how many were dropped")
            // The newest entry must survive: dropping the tail would hide the answer.
            t.expectEqual(transcript.entries.last?.text, "entry 49", "newest retained")
        }

        t.test("elisions merge instead of accumulating") { t in
            let transcript = Transcript(maximumEntries: 5)
            for index in 0..<100 {
                transcript.append(kind: .note, text: "entry \(index)")
            }
            let elisions = transcript.entries.filter {
                if case .elision = $0.kind { return true }
                return false
            }
            t.expectEqual(elisions.count, 1, "elision markers")
        }

        t.test("clear releases everything") { t in
            let transcript = Transcript()
            transcript.append(kind: .user, text: "x")
            transcript.appendDelta("y", channel: .content, attemptID: "a1")
            transcript.clear()
            t.expect(transcript.entries.isEmpty, "must be empty")
        }
    }
}
