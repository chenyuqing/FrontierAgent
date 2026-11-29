import XCTest
import WebKit
import FrontierUI
import FrontierCore
import UIKit

final class WebReaderTests: XCTestCase {
    @MainActor private func attach(_ reader: WebReader) throws {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
        let host = try XCTUnwrap(window)
        reader.view.frame = host.bounds
        host.addSubview(reader.view)
    }
    @MainActor func testLiveFederalReservePage() async throws {
        guard ProcessInfo.processInfo.environment["FA_LIVE_WEB_CHECK"] == "1" else { throw XCTSkip("Opt-in public website smoke check") }
        let reader = WebReader()
        try attach(reader); defer { reader.cancel(); reader.view.removeFromSuperview() }
        let page = try await reader.open("https://www.federalreserve.gov/monetarypolicy/fomccalendars.htm", offset: 0)
        XCTAssertTrue(page["url"].string.contains("federalreserve.gov"))
        XCTAssertTrue(page["text"].string.contains("FOMC"))
        XCTAssertGreaterThan(page["text"].string.count, 1000)
    }
    @MainActor func testEmbeddedFramesDoNotFailPageRead() async throws {
        let reader = WebReader()
        try attach(reader); defer { reader.cancel(); reader.view.removeFromSuperview() }
        try await reader.loadHTMLFixture("""
        <html><head><title>Source fixture</title></head><body><main>
        Verified source with enough readable original text to support a research step.
        <iframe></iframe><iframe src="about:blank"></iframe>
        <iframe srcdoc="<p>Embedded document</p>"></iframe>
        <iframe src="exampleapp://open"></iframe>
        <iframe src="data:text/html,embedded"></iframe>
        </main></body></html>
        """)
        let text = try await reader.view.evaluateJavaScript("document.querySelector('main').innerText") as? String
        XCTAssertTrue(text?.contains("Verified source") == true)
        XCTAssertFalse(reader.busy)
        let firstTitle = try await reader.view.evaluateJavaScript("document.title") as? String
        XCTAssertEqual(firstTitle, "Source fixture")
        // A second source must still be readable after blocked embedded links.
        try await reader.loadHTMLFixture("<html><head><title>Next source</title></head><body>Next original source.</body></html>")
        let nextTitle = try await reader.view.evaluateJavaScript("document.title") as? String
        XCTAssertEqual(nextTitle, "Next source")
    }

    @MainActor func testMainFrameRestrictionsAndNewWindows() {
        for url in ["file:///tmp/private", "http://example.com", "https://127.0.0.1", "exampleapp://open", "data:text/html,page", "about:blank"] {
            XCTAssertEqual(WebNavigationPolicy.decide(url: URL(string: url), mainFrame: true), .rejectMainPage)
        }
        XCTAssertEqual(WebNavigationPolicy.decide(url: URL(string: "about:blank"), mainFrame: false), .allow)
        XCTAssertEqual(WebNavigationPolicy.decide(url: URL(string: "about:srcdoc"), mainFrame: false), .allow)
        XCTAssertEqual(WebNavigationPolicy.decide(url: URL(string: "exampleapp://open"), mainFrame: false), .ignore)
        XCTAssertEqual(WebNavigationPolicy.decide(url: URL(string: "exampleapp://open"), mainFrame: nil), .ignore)
        XCTAssertEqual(WebNavigationPolicy.decide(url: URL(string: "https://www.federalreserve.gov/monetarypolicy/fomccalendars.htm"), mainFrame: true), .allow)
    }
}
