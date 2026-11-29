import FrontierAgentCore
import Foundation

/// A pipe read boundary has nothing to do with a line boundary. These pin the
/// reassembly, because getting it wrong shows up only on large events — a long
/// tool result or a diff — which is exactly when the run matters.
func runLineBufferTests(_ runner: TestRunner) {
    runner.suite("LineBuffer") { t in
        t.test("splits complete lines and keeps the fragment") { t in
            var buffer = LineBuffer()
            t.expectEqual(buffer.append(Data("one\ntwo\nthr".utf8)), ["one", "two"], "first read")
            t.expectEqual(buffer.append(Data("ee\n".utf8)), ["three"], "second read")
        }

        t.test("a line split across three reads reassembles") { t in
            var buffer = LineBuffer()
            t.expect(buffer.append(Data(#"{"t":"del"#.utf8)).isEmpty, "no line yet")
            t.expect(buffer.append(Data(#"ta","text":"#.utf8)).isEmpty, "still no line")
            t.expectEqual(
                buffer.append(Data("\"hi\"}\n".utf8)),
                [#"{"t":"delta","text":"hi"}"#],
                "reassembled"
            )
        }

        t.test("several lines in one read all come out") { t in
            var buffer = LineBuffer()
            t.expectEqual(
                buffer.append(Data("a\nb\nc\nd\n".utf8)), ["a", "b", "c", "d"], "batch"
            )
        }

        t.test("empty lines are dropped") { t in
            var buffer = LineBuffer()
            t.expectEqual(buffer.append(Data("a\n\n\nb\n".utf8)), ["a", "b"], "blank lines")
        }

        t.test("multi-byte characters survive a split mid-codepoint") { t in
            var buffer = LineBuffer()
            let data = Data("思考中\n".utf8)
            // Split inside the first character's 3-byte sequence.
            t.expect(buffer.append(data.prefix(2)).isEmpty, "partial codepoint yields nothing")
            t.expectEqual(buffer.append(data.dropFirst(2)), ["思考中"], "reassembled UTF-8")
        }

        t.test("flush surfaces an unterminated tail") { t in
            var buffer = LineBuffer()
            _ = buffer.append(Data("done\npartial".utf8))
            t.expectEqual(buffer.flush(), "partial", "tail")
            t.expectNil(buffer.flush(), "second flush")
        }

        t.test("flush ignores whitespace-only remains") { t in
            var buffer = LineBuffer()
            _ = buffer.append(Data("x\n   ".utf8))
            t.expectNil(buffer.flush(), "whitespace tail")
        }

        t.test("the accumulator serialises concurrent appends") { t in
            let accumulator = LineAccumulator()
            let group = DispatchGroup()
            let counter = Counter()

            for index in 0..<50 {
                group.enter()
                DispatchQueue.global().async {
                    let lines = accumulator.append(Data("line-\(index)\n".utf8))
                    counter.add(lines.count)
                    group.leave()
                }
            }
            group.wait()
            // Every write is newline-terminated, so each must yield exactly one
            // line — no interleaving, no loss.
            t.expectEqual(counter.value, 50, "lines emitted")
        }
    }
}

/// Thread-safe counter for the concurrency test.
private final class Counter: @unchecked Sendable {
    private var total = 0
    private let lock = NSLock()

    func add(_ amount: Int) {
        lock.lock()
        total += amount
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return total
    }
}
