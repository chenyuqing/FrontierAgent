import Foundation

/// Accumulates bytes from a pipe and yields complete lines.
///
/// A pipe read boundary has nothing to do with a line boundary: one read can
/// deliver half a line, or three lines and a fragment. Without this, a long
/// event — a large tool result, a diff — decodes as truncated JSON exactly when
/// the run is doing something interesting.
public struct LineBuffer {
    private var pending = Data()

    public init() {}

    /// Appends `data` and returns every complete line it now contains.
    ///
    /// The trailing fragment is retained for the next call.
    public mutating func append(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let lineData = pending[pending.startIndex..<newline]
            pending = pending[pending.index(after: newline)...]
            if let line = String(data: lineData, encoding: .utf8), !line.isEmpty {
                lines.append(line)
            }
        }
        // Re-base so the index arithmetic above stays cheap as the buffer is
        // consumed; slicing alone keeps the original allocation alive.
        pending = Data(pending)
        return lines
    }

    /// Returns any trailing bytes not terminated by a newline, and clears them.
    ///
    /// Called at EOF: a process killed mid-write can leave a final partial line,
    /// and surfacing it beats silently dropping it.
    public mutating func flush() -> String? {
        guard !pending.isEmpty else { return nil }
        let line = String(data: pending, encoding: .utf8)
        pending = Data()
        guard let line, !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return line
    }
}

/// Thread-safe wrapper around a `LineBuffer`.
///
/// `FileHandle.readabilityHandler` is a `@Sendable` closure, so it cannot capture
/// and mutate a local `var`. A lock-protected reference type is the honest fix:
/// the handler is invoked on a Dispatch-managed thread that is not guaranteed to
/// be the same one each time, so the buffer genuinely needs synchronisation
/// rather than an `nonisolated(unsafe)` escape hatch.
public final class LineAccumulator: @unchecked Sendable {
    private var buffer = LineBuffer()
    private let lock = NSLock()

    public init() {}

    public func append(_ data: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return buffer.append(data)
    }

    public func flush() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return buffer.flush()
    }
}
