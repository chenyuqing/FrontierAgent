import FrontierCore

@MainActor final class Checks {
    var count = 0
    func expect(_ value: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try value() else { throw FAError("FAIL: " + message) }; count += 1
    }
    func rejects(_ message: String, _ action: () throws -> Void) throws {
        do { try action() } catch { count += 1; return }; throw FAError("FAIL should reject: " + message)
    }
}
