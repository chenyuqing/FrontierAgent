import XCTest

@MainActor
final class FrontierUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.orientation = .portrait
    }
    private func launch(demo: Bool = false, largeText: Bool = false, runtime: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        if demo { app.launchArguments.append("--ui-demo") }
        if runtime { app.launchArguments.append("--ui-runtime-testing") }
        if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); return app
    }
    func testStreamingDraftAndIndependentSource() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-stream-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "已收到第一段流式回答")).firstMatch.waitForExistence(timeout: 15))
        let input = app.descendants(matching: .any)["researchInput"].firstMatch
        input.tap(); input.typeText("next draft")
        let source = app.links["核对来源"]
        XCTAssertTrue(source.exists); source.tap()
        XCTAssertTrue(app.buttons["closeSourceReader"].waitForExistence(timeout: 10))
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(input.isHittable)
            XCTAssertTrue(app.buttons["停止研究"].isHittable)
            XCTAssertLessThanOrEqual(input.frame.maxX, app.buttons["closeSourceReader"].frame.minX)
        }
        attach(app, "independent-source-while-streaming")
        app.buttons["closeSourceReader"].tap()
        XCTAssertTrue(app.buttons["停止研究"].exists)
        XCTAssertEqual(input.value as? String, "next draft")
        app.buttons["停止研究"].tap()
        XCTAssertTrue(app.buttons["retryRequest"].waitForExistence(timeout: 10))
        XCTAssertEqual(input.value as? String, "next draft")
        attach(app, "streaming-cancel-preserves-draft")
    }

    func testSearchOlderHistory() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-history-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["研究历史"].tap()
        let search = app.searchFields.firstMatch
        if !search.isHittable {
            let reveal = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS %@", "search", "搜索")).firstMatch
            if reveal.isHittable { reveal.tap() }
        }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap(); search.typeText("History-101")
        let oldest = app.staticTexts["History-101"].firstMatch
        XCTAssertTrue(oldest.waitForExistence(timeout: 5))
        let filter = app.segmentedControls.firstMatch
        filter.buttons["完成"].tap()
        XCTAssertTrue(app.staticTexts["没有匹配的记录"].waitForExistence(timeout: 4))
        filter.buttons["草稿"].tap()
        XCTAssertTrue(oldest.waitForExistence(timeout: 4))
        oldest.press(forDuration: 1)
        app.buttons["重命名"].tap()
        let title = app.alerts.textFields.firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap(); title.typeText(" changed")
        app.alerts.buttons["保存"].tap()
        let renamed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "History-101", "changed")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))
        renamed.tap()
        XCTAssertFalse(app.buttons["closeHistory"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["researchInput"].firstMatch.exists)
    }

    func testWelcomeAndSettings() {
        let app = launch()
        let input = app.descendants(matching: .any)["researchInput"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10)); XCTAssertTrue(input.isHittable)
        let send = app.buttons["sendResearch"]
        XCTAssertTrue(send.exists); XCTAssertFalse(send.isEnabled)
        app.buttons["模型与设置"].firstMatch.tap()
        XCTAssertTrue(app.buttons["addChatGroup"].waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "editGroup-")).firstMatch.tap()
        XCTAssertTrue(app.textFields["endpointInput"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["modelInput"].exists)
        XCTAssertTrue(app.buttons["modelTransport"].exists || app.descendants(matching: .any)["modelTransport"].exists)
        XCTAssertTrue(app.buttons["fetchModels"].exists)
        let test = app.buttons["testConnection"]
        for _ in 0..<4 where !test.exists { app.swipeUp() }
        XCTAssertTrue(test.exists)
        app.buttons["取消"].tap()
        app.buttons["关闭"].tap()
        XCTAssertTrue(input.isHittable)
        attach(app, "welcome")
    }
    func testConversationNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-navigation-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let scroll = app.scrollViews["conversationScroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        let bottom = app.buttons["jumpToLatest"]
        if bottom.exists { bottom.tap() }
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: bottom)], timeout: 4) == .completed)
        XCTAssertFalse(app.buttons["messageAnchor-12"].exists)
        let middle = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.3))
        middle.press(forDuration: 0.08, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.65)))
        XCTAssertTrue(bottom.waitForExistence(timeout: 3), "After scrolling up, show a return button: \(scroll.value ?? "") \(scroll.frame)")
        let anchor = app.buttons["messageAnchor-11"]
        XCTAssertTrue(anchor.exists)
        anchor.tap()
        XCTAssertEqual(anchor.value as? String, "当前位置", "Tapped question must become the blue mark")
        let target = scroll.staticTexts["第 11 个问题：如何核对研究结论？"]
        attach(app, "conversation-message-index")
        XCTAssertTrue(target.waitForExistence(timeout: 3)); XCTAssertTrue(target.isHittable, "Target frame: \(target.frame); viewport: \(scroll.frame)")
        scroll.swipeDown(velocity: .slow)
        let previous = app.buttons["messageAnchor-10"]
        XCTAssertEqual(previous.value as? String, "当前位置", "Scrolling into the previous reply must change the blue mark")
        XCTAssertNotEqual(anchor.value as? String, "当前位置")
        scroll.swipeUp(velocity: .slow)
        // Opposite swipes do not travel exactly the same distance. Move inside
        // the next round instead of asserting on its one-pixel boundary.
        scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)))
        attach(app, "conversation-after-forward-scroll")
        XCTAssertEqual(anchor.value as? String, "当前位置", "Scrolling forward must update the mark again; position: \(String(describing: scroll.value)); question: \(target.frame); viewport: \(scroll.frame)")
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["messageAnchor-11"])], timeout: 5) == .completed)
        XCTAssertTrue(bottom.isHittable)
        bottom.tap()
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: bottom)], timeout: 4) == .completed)
        XCTAssertEqual(scroll.value as? String, "当前第 12 轮", "Returning to latest must select the last question")
        scroll.swipeDown(velocity: .slow)
        let last = app.buttons["messageAnchor-12"]
        XCTAssertTrue(last.exists); last.tap()
        attach(app, "conversation-last-reply-mark")
        XCTAssertEqual(last.value as? String, "当前位置", "Jumping to the last question must select its mark")
        XCTAssertTrue(scroll.staticTexts["第 12 个问题：如何核对研究结论？"].isHittable)
        if bottom.exists { bottom.tap() }
        attach(app, "conversation-returned-to-latest")
    }
    func testResearchExamples() {
        let app = launch()
        let scroll = app.scrollViews["conversationScroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["jumpToLatest"].exists, "Welcome is not a conversation")
        app.buttons["workMode"].tap()
        app.buttons["普通对话 · 按需联网"].tap()
        let example = app.buttons["researchExample-fed"]
        for _ in 0..<4 { if example.isHittable { break }; scroll.swipeUp(velocity: .slow) }
        XCTAssertTrue(example.isHittable)
        attach(app, "research-examples")
        example.tap()
        let input = app.descendants(matching: .any)["researchInput"].firstMatch
        let draft = input.value as? String ?? ""
        XCTAssertTrue(draft.contains("本次研究基准日：") && draft.contains("支持与反对"))
        XCTAssertTrue(app.buttons["workMode"].label.contains("普通对话"), "Selecting an example preserves the chosen mode")
        XCTAssertEqual(scroll.value as? String, "当前第 0 轮", "Selecting an example does not send it")
        attach(app, "research-example-draft")
    }
    func testBrowserTouchAndScroll() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-browser-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["浏览"].tap()
        let page = app.webViews.firstMatch
        let button = page.buttons["点击网页按钮"]
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        button.tap()
        XCTAssertTrue(page.buttons["网页点击成功"].waitForExistence(timeout: 3))
        let bottom = page.staticTexts["已到网页底部"]
        for _ in 0..<16 { if bottom.isHittable { break }; page.swipeUp(velocity: .slow) }
        XCTAssertTrue(bottom.isHittable, "A real touch gesture must scroll the document to its end")
        attach(app, "browser-scrolled-to-bottom")
        app.tabBars.buttons["研究"].tap()
        XCTAssertTrue(app.scrollViews["conversationScroll"].exists)
        app.tabBars.buttons["浏览"].tap()
        XCTAssertTrue(bottom.isHittable, "The same page and scroll position survive a tab switch")
        for _ in 0..<16 { if page.buttons["网页点击成功"].isHittable { break }; page.swipeDown(velocity: .slow) }
        XCTAssertTrue(page.buttons["网页点击成功"].isHittable)
        XCTAssertEqual(app.state, .runningForeground)
        attach(app, "browser-returned-to-top")
    }
    func testDeleteConversation() {
        let app = launch(demo: true)
        let history = app.buttons["研究历史"]
        XCTAssertTrue(history.waitForExistence(timeout: 10)); history.tap()
        let delete = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "deleteSession-")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5)); attach(app, "history-delete-button"); delete.tap()
        XCTAssertTrue(app.alerts["删除对话？"].waitForExistence(timeout: 3))
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(delete.exists)
        delete.tap()
        attach(app, "delete-confirmation")
        app.alerts.buttons["confirmDeleteSession"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["还没有研究记录"].waitForExistence(timeout: 3))
        attach(app, "conversation-deleted")
        app.buttons["closeHistory"].tap()
        XCTAssertEqual(app.scrollViews["conversationScroll"].value as? String, "当前第 0 轮")
        history.tap()
        XCTAssertFalse(app.staticTexts["如何判断一份研究是否可靠？"].exists, "Deleted session must not reappear on save")
    }
    func testAddGroupsAndSwitchModel() {
        let app = launch()
        app.buttons["模型与设置"].firstMatch.tap()
        app.buttons["addChatGroup"].tap()
        let key = app.secureTextFields["apiKeyInput"]
        XCTAssertTrue(key.waitForExistence(timeout: 5)); key.tap(); key.typeText("fixture-not-a-real-key")
        app.textFields["modelInput"].tap(); app.textFields["modelInput"].typeText("fixture-chat")
        app.buttons["saveGroup"].tap()
        XCTAssertTrue(app.buttons["使用新的对话模型组"].waitForExistence(timeout: 5))
        let addImage = app.buttons["addImageGroup"]
        for _ in 0..<3 { if addImage.isHittable { break }; app.swipeUp() }
        addImage.tap()
        let endpoint = app.textFields["endpointInput"]
        XCTAssertTrue(endpoint.waitForExistence(timeout: 5)); endpoint.tap(); endpoint.typeText("https://image.invalid/v1")
        app.secureTextFields["apiKeyInput"].tap(); app.secureTextFields["apiKeyInput"].typeText("image-fixture-key")
        let imageModel = app.textFields["modelInput"]; imageModel.tap(); imageModel.typeText("fixture-image")
        app.buttons["saveGroup"].tap()
        XCTAssertTrue(app.buttons["使用新的生图模型组"].waitForExistence(timeout: 5))
        app.buttons["关闭"].tap()
        app.buttons["switchModel"].tap()
        XCTAssertTrue(app.navigationBars["切换模型"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "switchGroup-")).count, 1)
        XCTAssertFalse(app.staticTexts["deepseek-chat"].exists)
        XCTAssertTrue(app.staticTexts["这里只显示各模型组在设置中选定的模型。要更换组内模型，请前往“模型与设置”。"].exists)
        attach(app, "selected-models-switcher")
        app.buttons["完成"].tap()
        attach(app, "groups-and-image-model")
    }
    func testExtraHighReasoning() {
        let app = launch()
        let settings = app.buttons["模型与设置"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10)); settings.tap()
        let addGroup = app.buttons["addChatGroup"]
        if !addGroup.waitForExistence(timeout: 5) { settings.tap() }
        XCTAssertTrue(addGroup.waitForExistence(timeout: 5)); addGroup.tap()
        let key = app.secureTextFields["apiKeyInput"]
        XCTAssertTrue(key.waitForExistence(timeout: 5)); key.tap(); key.typeText("fixture-not-a-real-key")
        app.textFields["modelInput"].tap(); app.textFields["modelInput"].typeText("fixture-chat")
        let effort = app.buttons["reasoningEffort"]
        for _ in 0..<3 { if effort.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(effort.exists); effort.tap()
        app.buttons["极高"].tap()
        app.buttons["saveGroup"].tap()
        let savedGroup = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "editGroup-", "新的对话模型组")).firstMatch
        XCTAssertTrue(savedGroup.waitForExistence(timeout: 5)); savedGroup.tap()
        XCTAssertTrue(effort.waitForExistence(timeout: 5))
        XCTAssertTrue((effort.label + String(describing: effort.value)).contains("极高"))
        attach(app, "extra-high-reasoning")
    }
    func testModelListRequiresManualRequest() {
        let app = launch()
        let settings = app.buttons["模型与设置"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10)); settings.tap()
        let addGroup = app.buttons["addChatGroup"]
        if !addGroup.waitForExistence(timeout: 5) { settings.tap() }
        XCTAssertTrue(addGroup.waitForExistence(timeout: 5)); addGroup.tap()
        let key = app.secureTextFields["apiKeyInput"]
        XCTAssertTrue(key.waitForExistence(timeout: 5)); key.tap(); key.typeText("fixture-not-a-real-key")
        app.textFields["modelInput"].tap(); app.textFields["modelInput"].typeText("fixture-chat")
        let result = app.staticTexts["modelsResult"]
        // Isolated mode reports every discovery attempt without contacting a provider.
        XCTAssertFalse(result.waitForExistence(timeout: 2), "Editing credentials or moving focus must not fetch models")
        app.buttons["fetchModels"].tap()
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("界面预览模式不发送网络请求"))
        app.buttons["saveGroup"].tap()
        let savedGroup = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "editGroup-", "新的对话模型组")).firstMatch
        XCTAssertTrue(savedGroup.waitForExistence(timeout: 5)); savedGroup.tap()
        XCTAssertTrue(app.buttons["fetchModels"].waitForExistence(timeout: 5))
        XCTAssertFalse(result.waitForExistence(timeout: 2), "Reopening a saved group must not fetch models")
        attach(app, "manual-model-discovery")
    }
    func testRetryAfterSwitchingModel() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-retry-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let retry = app.buttons["retryRequest"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(retry.label.contains("fixture-a"))
        app.buttons["switchModel"].tap()
        XCTAssertTrue(app.navigationBars["切换模型"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["fixture-hidden-from-home"].exists)
        let replacement = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "switchGroup-", "fixture-b")).firstMatch
        XCTAssertTrue(replacement.exists); replacement.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 5)); XCTAssertTrue(retry.label.contains("fixture-b"))
        attach(app, "retry-with-selected-model")
        retry.tap()
        XCTAssertTrue(app.staticTexts["已使用切换后的模型重试原问题。"].waitForExistence(timeout: 5))
        XCTAssertFalse(retry.exists)
        XCTAssertEqual(app.staticTexts.matching(identifier: "请整理这项计划的三个步骤").count, 1)
        attach(app, "retry-completed")
    }
    func testCopySentMessage() { checkCopy(role: "user", expected: "请保留这些内容：\n第二行与 emoji 🐶") }
    func testCopyReply() { checkCopy(role: "assistant", expected: "## 回复示例\n\n**完整内容**与代码：\n```swift\nlet count = 2\n```\n末行 🐶") }
    private func checkCopy(role: String, expected: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-copy-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let copy = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "copy-message-" + role)).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 10))
        for _ in 0..<3 { if copy.isHittable { break }; app.swipeUp() }
        copy.tap(); XCTAssertEqual(copy.label, "已复制")
        let input = app.descendants(matching: .any)["researchInput"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5)); input.tap(); input.press(forDuration: 1.2)
        let paste = app.menuItems["粘贴"].exists ? app.menuItems["粘贴"] : app.buttons["粘贴"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5)); paste.tap()
        XCTAssertEqual(input.value as? String, expected, "Clipboard must preserve full original text, newlines, Markdown and emoji")
        attach(app, "copy-" + role)
    }
    func testContinuedTaskCompletesOnHomeScreen() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Continued processing requires iOS 26") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-background-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let permission = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "已获系统后台执行许可")).firstMatch
        XCTAssertTrue(permission.waitForExistence(timeout: 15), "The system must accept continued processing before the test leaves the app")
        XCUIDevice.shared.press(.home)
        // The app records its applicationState at completion, so resuming it cannot produce a false pass.
        Thread.sleep(forTimeInterval: 45)
        Thread.sleep(forTimeInterval: 45)
        app.activate()
        let result = app.staticTexts["backgroundFixtureResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 10)); XCTAssertEqual(result.label, "background-completed")
        XCTAssertTrue(app.staticTexts["后台离线任务已完成。"].exists)
        attach(app, "completed-while-backgrounded")
    }
    func testReportEvidenceAndFiles() {
        let app = launch(demo: true)
        let evidence = app.buttons["查看证据"]
        let conversation = app.scrollViews["conversationScroll"]
        for _ in 0..<6 where !evidence.isHittable { conversation.swipeDown() }
        XCTAssertTrue(evidence.isHittable); evidence.tap()
        XCTAssertTrue(app.navigationBars["证据与来源"].exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "如何核对来源")).firstMatch.exists)
        app.buttons["完成"].firstMatch.tap()
        if app.tabBars.buttons["资料"].exists { app.tabBars.buttons["资料"].tap() } else { app.staticTexts["资料"].firstMatch.tap() }
        XCTAssertTrue(app.buttons["importFiles"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["report.md"].exists)
        attach(app, "report-files")
    }
    func testOfflineCheckIsSeparateFromProviderTest() {
        let app = launch()
        app.buttons["模型与设置"].firstMatch.tap()
        let check = app.buttons["checkCodexRuntime"]
        for _ in 0..<4 { if check.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(check.waitForExistence(timeout: 5)); check.tap()
        let message = app.staticTexts["界面预览模式不运行离线自检"]
        for _ in 0..<4 { if message.isHittable { break }; app.swipeDown() }
        XCTAssertTrue(message.exists)
        attach(app, "codex-offline-check")
    }
    func testAccessibilityTextAndRotation() {
        let app = launch(largeText: true)
        XCTAssertTrue(app.buttons["sendResearch"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["sendResearch"].isHittable)
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let send = app.buttons["sendResearch"]
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in send.isHittable }, object: send)
        let result = XCTWaiter.wait(for: [visible], timeout: 5)
        if result != .completed {
            attach(app, "large-text-landscape-diagnostic")
            print("LANDSCAPE_HIERARCHY " + app.debugDescription)
        }
        XCTAssertEqual(result, .completed)
        attach(app, "large-text-landscape")
    }
    func testActualEmbeddedCodexRunsOffline() {
        let app = launch(runtime: true)
        app.buttons["模型与设置"].firstMatch.tap()
        let check = app.buttons["checkCodexRuntime"]
        for _ in 0..<5 { if check.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(check.waitForExistence(timeout: 5)); check.tap()
        let result = app.staticTexts["connectionTestResult"]
        let passed = NSPredicate(format: "label CONTAINS %@", "离线自检通过：codex-cli 0.130.0")
        expectation(for: passed, evaluatedWith: result)
        waitForExpectations(timeout: 120)
        for _ in 0..<4 { if result.isHittable { break }; app.swipeDown() }
        attach(app, "actual-codex-offline")
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
