import XCTest
import UIKit
import FrontierCore
import FrontierUI

@MainActor private final class ScreenAwakeModel: ModelServing {
    var response: Result<ModelReply, Error>?

    func complete(history: [JSONValue], system: String, tools: [JSONValue]) async throws -> ModelReply {
        while response == nil { try await Task.sleep(for: .milliseconds(10)) }
        try Task.checkCancellation()
        return try response!.get()
    }
}

final class ScreenAwakeTests: XCTestCase {
    @MainActor private func configuredApp(root: URL, model: ScreenAwakeModel) throws -> AppModel {
        let app = AppModel(root: root, isolated: true, modelOverride: model)
        var group = app.configuration.chat
        group.connection.endpoint = "https://fixture.invalid/v1"
        group.connection.model = "screen-awake-fixture"
        try app.saveGroup(group, key: "fixture-key", activate: true)
        app.session.mode = .chat
        app.sceneActivityChanged(true)
        return app
    }

    @MainActor private func awaitCompletion(_ app: AppModel) async throws {
        for _ in 0..<200 {
            if !app.session.running { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The fixture request did not finish")
    }

    @MainActor func testCompletionFailureAndRetryRestoreAutomaticLocking() async throws {
        let original = UIApplication.shared.isIdleTimerDisabled
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = ScreenAwakeModel()
        let app = try configuredApp(root: root, model: model)
        defer {
            app.stop()
            UIApplication.shared.isIdleTimerDisabled = original
            try? FileManager.default.removeItem(at: root)
        }
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        app.send("First request")
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        model.response = .success(ModelReply(text: "Completed"))
        try await awaitCompletion(app)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        XCTAssertFalse(app.canRetry)

        model.response = nil
        app.send("Fail and retry this request")
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        model.response = .failure(FAError("Fixture failure"))
        try await awaitCompletion(app)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        XCTAssertTrue(app.canRetry)

        model.response = nil
        app.retryLastRequest()
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        model.response = .success(ModelReply(text: "Recovered"))
        try await awaitCompletion(app)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        XCTAssertFalse(app.canRetry)
        XCTAssertEqual(app.session.messages.filter { $0.role == "user" }.count, 2)
    }

    @MainActor func testLeavingForegroundAndFinishingInBackground() async throws {
        let original = UIApplication.shared.isIdleTimerDisabled
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = ScreenAwakeModel()
        let app = try configuredApp(root: root, model: model)
        defer {
            app.stop()
            UIApplication.shared.isIdleTimerDisabled = original
            try? FileManager.default.removeItem(at: root)
        }
        app.send("Foreground transitions")
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        app.sceneActivityChanged(false)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        app.sceneActivityChanged(true)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        app.sceneActivityChanged(false)
        model.response = .success(ModelReply(text: "Completed while inactive"))
        try await awaitCompletion(app)
        app.sceneActivityChanged(true)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }

    @MainActor func testStopReleasesImmediatelyBeforeCancellationCompletes() async throws {
        let original = UIApplication.shared.isIdleTimerDisabled
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = ScreenAwakeModel()
        let app = try configuredApp(root: root, model: model)
        defer {
            app.stop()
            UIApplication.shared.isIdleTimerDisabled = original
            try? FileManager.default.removeItem(at: root)
        }
        app.send("Cancel this request")
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        app.stop()
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        app.sceneActivityChanged(false)
        app.sceneActivityChanged(true)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        try await awaitCompletion(app)
        XCTAssertTrue(app.canRetry)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }
}
