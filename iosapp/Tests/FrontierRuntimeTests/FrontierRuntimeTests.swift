import XCTest

final class FrontierRuntimeTests: XCTestCase {
    @MainActor func testRealCodexResearchAndRecovery() async throws {
        // Actual Linux CLI, interpreter, loopback sockets and FA engine inside iOS.
        // Only provider and webpage data are fixtures; no account or paid request.
        try await integration()
    }
}
