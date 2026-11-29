import Foundation
import WebKit
import SwiftUI
import FrontierCore

@MainActor @Observable public final class WebReader: NSObject, WebReading, WKNavigationDelegate {
    // AppModel is created in App.init, before UIApplication has installed its
    // gesture environment. Create UIKit/WebKit views only when a surface or an
    // actual web operation first needs them, then retain the same page.
    @ObservationIgnored private var loadedView: WKWebView?
    public var view: WKWebView {
        if let loadedView { return loadedView }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        loadedView = webView
        return webView
    }
    public private(set) var address = ""
    public private(set) var title = "资料浏览"
    public private(set) var busy = false
    private var continuation: CheckedContinuation<Void, Error>?
    private var navigation: WKNavigation?
    private var generation = UUID()
    private var timeout: Task<Void, Never>?
    public override init() { super.init() }
    public func cancel() {
        generation = UUID(); loadedView?.stopLoading(); timeout?.cancel(); timeout = nil
        let current = continuation; continuation = nil; navigation = nil; busy = false
        current?.resume(throwing: CancellationError())
    }
    private func finish(_ error: Error? = nil) {
        timeout?.cancel(); timeout = nil; busy = false
        let current = continuation; continuation = nil; navigation = nil
        if let error { current?.resume(throwing: error) } else { current?.resume() }
    }
    private func load(_ url: URL) async throws {
        try await navigate { view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 40)) }
    }
    private func navigate(_ start: () -> WKNavigation?) async throws {
        cancel(); let token = UUID(); generation = token; busy = true
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (pending: CheckedContinuation<Void, Error>) in
                continuation = pending
                navigation = start()
                guard navigation != nil else { finish(FAError("无法开始加载网页")); return }
                timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(45))
                    guard !Task.isCancelled, let self, self.generation == token else { return }
                    self.finish(FAError("网页加载超时，可换一个来源后继续")); self.view.stopLoading()
                }
            }
            try Task.checkCancellation()
        } onCancel: { Task { @MainActor [weak self] in if self?.generation == token { self?.cancel() } } }
    }
    #if DEBUG
    /// Offline WebKit regression fixture, using the same pending read and delegates.
    package func loadHTMLFixture(_ html: String) async throws {
        try await navigate { view.loadHTMLString(html, baseURL: URL(string: "https://fixture.invalid/")) }
    }
    #endif
    public func show(_ url: String) async throws { try await load(Endpoint.web(url)) }
    public func search(_ query: String) async throws -> JSONValue {
        var parts = URLComponents(string: "https://www.bing.com/search")!; parts.queryItems = [URLQueryItem(name: "q", value: query)]
        try await load(parts.url!)
        let script = #"""
        (() => JSON.stringify(Array.from(document.querySelectorAll('li.b_algo')).slice(0,12).map(el => {
          const a=el.querySelector('h2 a[href]'); if(!a) return null;
          let url=a.href;
          try { const u=new URL(url); const encoded=u.searchParams.get('u'); if(u.hostname.endsWith('bing.com') && u.pathname.startsWith('/ck/a') && encoded?.startsWith('a1')) { let s=encoded.slice(2).replace(/-/g,'+').replace(/_/g,'/'); s+='='.repeat((4-s.length%4)%4); url=new TextDecoder().decode(Uint8Array.from(atob(s),c=>c.charCodeAt(0))); } } catch {}
          return {title:(a.innerText||'').slice(0,240),url,snippet:(el.querySelector('.b_caption p')?.innerText||'').slice(0,700)};
        }).filter(Boolean)))()
        """#
        let data = try await scriptString(script)
        let results = try JSONValue(json: data).array.filter { (try? Endpoint.web($0["url"].string)) != nil }
        guard !results.isEmpty else { throw FAError("搜索页面未返回可读取结果，可能需要验证或受到访问限制。请换查询，或停止任务后在浏览页查看") }
        return ["query": .string(query), "results": .array(results), "hint": "搜索片段不是证据，请 web_open 打开原始来源"]
    }
    public func open(_ url: String, offset: Int) async throws -> JSONValue {
        try await load(Endpoint.web(url))
        let data = try await scriptString(#"""
        (() => { const node=document.querySelector('main,article,[role="main"]')||document.body;
          return JSON.stringify({url:location.href,title:document.title.slice(0,300),text:(node?.innerText||'').slice(0,500000)}); })()
        """#)
        let page = try JSONValue(json: data)
        let actual = try Endpoint.web(page["url"].string)
        guard page["text"].string.trimmed.count >= 40 else { throw FAError("网页正文为空或过短，请换来源，或停止任务后检查浏览页") }
        return try Workspace.page(page["text"].string, url: actual.absoluteString, title: page["title"].string, offset: offset)
    }
    private func scriptString(_ script: String) async throws -> String {
        try Task.checkCancellation()
        guard let result = try await view.evaluateJavaScript(script) as? String else { throw FAError("无法提取网页正文") }
        try Task.checkCancellation(); return result
    }
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        address = webView.url?.absoluteString ?? ""; title = webView.title ?? "资料浏览"
        if self.navigation === navigation { finish() }
    }
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { if self.navigation === navigation { finish(error) } }
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { if self.navigation === navigation { finish(error) } }
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(FAError("网页进程已退出，请重新打开来源")) }
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        switch WebNavigationPolicy.decide(url: navigationAction.request.url, mainFrame: navigationAction.targetFrame?.isMainFrame) {
        case .allow: decisionHandler(.allow)
        case .ignore: decisionHandler(.cancel)
        case .rejectMainPage:
            if continuation != nil { finish(FAError("网页主页面跳转到不支持的地址，请换用公开 HTTPS 来源")) }
            decisionHandler(.cancel)
        }
    }
}
#if os(iOS)
public struct BrowserSurface: UIViewRepresentable {
    let reader: WebReader
    public func makeUIView(context: Context) -> WKWebView { reader.view }
    public func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#else
public struct BrowserSurface: NSViewRepresentable {
    let reader: WebReader
    public func makeNSView(context: Context) -> WKWebView { reader.view }
    public func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#endif
