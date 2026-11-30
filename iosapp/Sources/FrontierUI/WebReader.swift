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
    private var pages: [String: (page: JSONValue, date: Date)] = [:]
    private var searchClient: FathomSearchClient?
    public func configureSearch(settings: SearchSettings, key: String) {
        searchClient = settings.enabled && !key.trimmed.isEmpty ? FathomSearchClient(settings: settings, key: key) : nil
    }
    package static let extractionScript = #"""
(() => {
 const host=location.hostname, bing=host==='bing.com'||host.endsWith('.bing.com');
 const duck=host==='duckduckgo.com'||host.endsWith('.duckduckgo.com');
 const search=(bing&&location.pathname==='/search')||(duck&&location.pathname.startsWith('/html'));
 const nodes=search?Array.from(document.querySelectorAll(bing?'li.b_algo':'.result')):[];
 const results=nodes.map(el=>{
   const a=el.querySelector(bing?'h2 a[href]':'.result__a[href]'); if(!a)return null;
   let url=a.href;
   try {const u=new URL(url); const h=u.hostname;
     if((h==='bing.com'||h.endsWith('.bing.com'))&&u.pathname.startsWith('/ck/a')) {
       const v=u.searchParams.get('u'); if(v?.startsWith('a1')) {let s=v.slice(2).replace(/-/g,'+').replace(/_/g,'/');s+='='.repeat((4-s.length%4)%4);url=new TextDecoder().decode(Uint8Array.from(atob(s),c=>c.charCodeAt(0)));}
     }
     if(h==='duckduckgo.com'||h.endsWith('.duckduckgo.com'))url=u.searchParams.get('uddg')||url;
   } catch {}
   return {title:(a.innerText||'').trim().slice(0,240),url,snippet:(el.querySelector(bing?'.b_caption p':'.result__snippet')?.innerText||'').slice(0,700)};
 }).filter(Boolean).slice(0,12);
 const node=document.querySelector('main,article,[role="main"]')||document.body;
 const text=(node?.innerText||'').slice(0,500000);
 const challenge=!!document.querySelector('#challenge-form,#anomaly-form,.anomaly-modal,#b_captcha,iframe[src*="captcha"]')||/^(just a moment|access denied|verify you are human|验证您的身份)/i.test(document.title.trim());
 return JSON.stringify({url:location.href,title:document.title.slice(0,300),text,results,challenge,search});
})()
"""#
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
        guard !query.trimmed.isEmpty, query.count <= 500 else { throw FAError("搜索词需为 1–500 字符") }
        if let searchClient {
            do { return try await searchClient.search(query) }
            catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled { throw CancellationError() }
                guard searchClient.settings.browserFallback else { throw error }
                return try await browserSearch(query, initialFailure: safeError(error))
            }
        }
        return try await browserSearch(query, initialFailure: nil)
    }
    private func browserSearch(_ query: String, initialFailure: String?) async throws -> JSONValue {
        var failures: [String] = []
        if let initialFailure { failures.append(initialFailure) }
        for (provider, endpoint) in [("Bing", "https://www.bing.com/search"), ("DuckDuckGo", "https://html.duckduckgo.com/html/")] {
            try Task.checkCancellation()
            do {
                var parts = URLComponents(string: endpoint)!; parts.queryItems = [URLQueryItem(name: "q", value: query)]
                try await load(parts.url!)
                let page = try JSONValue(json: await scriptString(Self.extractionScript))
                guard page["challenge"] != .bool(true) else { throw FAError("搜索入口需要验证") }
                let results = page["results"].array.filter { (try? Endpoint.web($0["url"].string)) != nil }
                guard !results.isEmpty else { throw FAError("没有可读取的搜索结果") }
                return ["query": .string(query), "provider": .string(provider), "results": .array(results), "fallback": .bool(!failures.isEmpty), "hint": "搜索片段不是证据，请 web_open 打开原始来源"]
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                failures.append(provider + "：" + safeError(error))
            }
        }
        throw FAError("搜索入口均未成功。\n" + failures.joined(separator: "\n") + "\n请换查询或直接提供公开 HTTPS 来源。")
    }
    private func cacheKey(_ url: String) -> String {
        var parts = URLComponents(string: url); parts?.fragment = nil; return parts?.string ?? url
    }
    public func invalidate(_ url: String) { pages.removeValue(forKey: cacheKey(url)) }
    public func open(_ url: String, offset: Int) async throws -> JSONValue {
        try Task.checkCancellation()
        let requested = try Endpoint.web(url), key = cacheKey(requested.absoluteString)
        if let cached = pages[key], Date().timeIntervalSince(cached.date) < 600 {
            return try pageResult(cached.page, offset: offset)
        }
        let page: JSONValue
        if let searchClient {
            do { page = try await searchClient.extract(requested.absoluteString) }
            catch {
                // Search extraction is optional; preserve the regular browser as a usable fallback.
                if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled { throw CancellationError() }
                guard searchClient.settings.extractFallback else { throw error }
                try await load(requested)
                page = try JSONValue(json: await scriptString(Self.extractionScript))
            }
        } else {
            try await load(requested)
            page = try JSONValue(json: await scriptString(Self.extractionScript))
        }
        _ = try Endpoint.web(page["url"].string)
        guard page["challenge"] != .bool(true) else { throw FAError("此来源需要网站验证，请换用公开可读来源") }
        guard page["text"].string.trimmed.count >= 40 else { throw FAError("网页正文为空或过短，请换来源") }
        pages = pages.filter { Date().timeIntervalSince($0.value.date) < 600 }
        if pages.count >= 8, let oldest = pages.min(by: { $0.value.date < $1.value.date })?.key { pages.removeValue(forKey: oldest) }
        pages[key] = (page, Date())
        return try pageResult(page, offset: offset)
    }
    private func pageResult(_ page: JSONValue, offset: Int) throws -> JSONValue {
        try Workspace.page(page["text"].string, url: page["url"].string, title: page["title"].string, offset: offset)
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
