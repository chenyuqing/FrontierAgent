package ai.frontier.mobile;

import android.annotation.SuppressLint;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceError;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.net.http.SslError;
import android.webkit.SslErrorHandler;
import org.json.JSONTokener;
import java.net.URLEncoder;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;

/** Read-only tool surface over the phone's WebView. No native JS bridge. */
public final class BrowserReader {
    public final WebView view;
    private final Handler main = new Handler(Looper.getMainLooper());
    private CompletableFuture<String> pending;
    private int generation;
    private String navigationUrl = "";
    private boolean navigationStarted;
    private final WebPages cache = new WebPages();
    private volatile FathomSearch fathom, activeFathom;
    private volatile boolean fathomEnabled, browserFallback = true, extractFallback = true;
    private volatile int cancellation;
    static final String EXTRACTION_SCRIPT = """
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
        """;
    public String lastUrl = "";

    @SuppressLint("SetJavaScriptEnabled")
    public BrowserReader(Context context) {
        view = new WebView(context);
        view.getSettings().setJavaScriptEnabled(true);
        view.getSettings().setDomStorageEnabled(true);
        view.getSettings().setAllowFileAccess(false);
        view.getSettings().setAllowContentAccess(false);
        view.getSettings().setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        view.getSettings().setSupportMultipleWindows(false);
        view.getSettings().setJavaScriptCanOpenWindowsAutomatically(false);
        view.getSettings().setSafeBrowsingEnabled(true);
        view.setWebViewClient(new WebViewClient() {
            @Override public void onPageStarted(WebView v, String url, android.graphics.Bitmap favicon) {
                // Redirects may reach onPageStarted only at their final URL.
                navigationStarted = !"about:blank".equals(url);
                navigationUrl = url;
            }
            @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest request) {
                try { Endpoint.web(request.getUrl().toString()); return false; }
                catch (Exception e) {
                    if (!request.isForMainFrame() && (request.getUrl().toString().equals("about:blank") || request.getUrl().toString().equals("about:srcdoc"))) return false;
                    if (request.isForMainFrame()) fail("网页主页面跳转到不支持的地址，请换用公开 HTTPS 来源");
                    return true;
                }
            }
            @Override public void onReceivedSslError(WebView v, SslErrorHandler handler, SslError error) {
                handler.cancel();
                if (sameDocument(error.getUrl(), navigationUrl)) fail("网页证书验证失败，已停止访问");
            }
            @Override public void onReceivedError(WebView v, WebResourceRequest req, WebResourceError error) {
                if (req.isForMainFrame()) {
                    String reason = switch (error.getErrorCode()) {
                        case ERROR_HOST_LOOKUP -> "域名解析失败，请检查模拟器或手机网络";
                        case ERROR_CONNECT -> "无法连接网站，请检查网络或代理设置";
                        case ERROR_TIMEOUT -> "网站连接超时，请稍后重试";
                        default -> "网页加载失败，请检查网络后重试";
                    };
                    fail(reason + "（WebView " + error.getErrorCode() + "）");
                }
            }
            @Override public void onReceivedHttpError(WebView v, WebResourceRequest req, WebResourceResponse response) {
                if (req.isForMainFrame()) fail("网站返回 HTTP " + response.getStatusCode() + "，请在浏览页查看后重试");
            }
            @Override public void onPageFinished(WebView v, String url) {
                lastUrl = url;
                if (pending != null && !pending.isDone() && navigationStarted
                        && sameDocument(url, navigationUrl) && sameDocument(url, v.getUrl())) extract(generation, url);
            }
        });
    }

    public String search(String query) throws Exception {
        if (query.trim().isEmpty() || query.length() > 500) throw new java.io.IOException("搜索词需为 1–500 字符");
        int token = cancellation;
        FathomSearch client = fathom;
        if (fathomEnabled && client != null) {
            activeFathom = client;
            try { checkCancellation(token); String result = client.search(query).toString(); checkCancellation(token); return result; }
            catch (Exception e) { checkCancellation(token); if (!browserFallback) throw e; }
            finally { if (activeFathom == client) activeFathom = null; }
        }
        StringBuilder failures = new StringBuilder();
        String[] endpoints = {"https://www.bing.com/search?q=", "https://html.duckduckgo.com/html/?q="};
        String[] providers = {"Bing", "DuckDuckGo"};
        for (int i = 0; i < endpoints.length; i++) {
            checkCancellation(token);
            try {
                org.json.JSONObject page = new org.json.JSONObject(load(endpoints[i] + URLEncoder.encode(query, "UTF-8"), token));
                return WebPages.search(page, query, providers[i], i > 0).toString();
            } catch (InterruptedException e) { throw e; }
            catch (Exception e) { failures.append(providers[i]).append("：").append(AgentEngine.safeError(e)).append("\n"); }
        }
        if (token != cancellation) throw new InterruptedException("已停止搜索");
        throw new java.io.IOException("搜索入口均未成功。\n" + failures + "请换查询或直接提供公开 HTTPS 来源。");
    }
    public String read(String url) throws Exception { return read(url, 0); }
    public void invalidate(String url) { cache.invalidate(url); }
    public String read(String url, int offset) throws Exception {
        int token = cancellation;
        checkCancellation(token);
        String target = Endpoint.web(url);
        org.json.JSONObject page = cache.get(target);
        if (page == null) {
            FathomSearch client = fathom;
            if (fathomEnabled && client != null) {
                activeFathom = client;
                try { checkCancellation(token); page = client.extract(target); checkCancellation(token); }
                catch (Exception e) { checkCancellation(token); if (!extractFallback) throw e; }
                finally { if (activeFathom == client) activeFathom = null; }
            }
            if (page == null) page = new org.json.JSONObject(load(target, token));
            Endpoint.web(page.getString("url"));
            if (page.optBoolean("challenge")) throw new java.io.IOException("此来源需要网站验证，请换用公开可读来源");
            if (page.optString("text").trim().length() < 40) throw new java.io.IOException("网页正文为空或过短，请换来源");
            cache.put(target, page);
        }
        checkCancellation(token);
        return WebPages.page(page, offset).toString();
    }
    public void configureSearch(FathomSearch client, boolean enabled, boolean browserFallback, boolean extractFallback) {
        this.fathom = client; this.fathomEnabled = enabled; this.browserFallback = browserFallback; this.extractFallback = extractFallback;
    }
    private void checkCancellation(int token) throws InterruptedException {
        if (token != cancellation || Thread.currentThread().isInterrupted()) throw new InterruptedException("已停止浏览");
    }
    private String load(String url, int token) throws Exception {
        checkCancellation(token);
        String target = Endpoint.web(url);
        CompletableFuture<String> future = new CompletableFuture<>();
        main.post(() -> {
            if (token != cancellation) { future.completeExceptionally(new InterruptedException("已停止浏览")); return; }
            generation++;
            if (pending != null && !pending.isDone()) pending.completeExceptionally(new IllegalStateException("浏览器忙碌"));
            view.stopLoading(); navigationUrl = ""; navigationStarted = false; pending = future;
            view.loadUrl(target);
        });
        try { return future.get(45, TimeUnit.SECONDS); }
        catch (java.util.concurrent.ExecutionException e) {
            if (token != cancellation || e.getCause() instanceof InterruptedException) throw new InterruptedException("已停止浏览");
            throw new java.io.IOException(e.getCause() == null ? "网页读取失败" : e.getCause().getMessage());
        }
        catch (java.util.concurrent.TimeoutException e) { throw new java.io.IOException("网页等待超时，请换一个来源"); }
        finally { main.post(() -> { if (pending == future) { pending = null; view.stopLoading(); } }); }
    }

    private static boolean sameDocument(String a, String b) {
        return a != null && b != null && a.replaceFirst("#.*$", "").equals(b.replaceFirst("#.*$", ""));
    }

    private void extract(int version, String expectedUrl) {
        view.evaluateJavascript(EXTRACTION_SCRIPT, raw -> {
            if (generation != version || pending == null || pending.isDone()) return;
            try {
                Object parsed = new JSONTokener(raw).nextValue();
                if (!(parsed instanceof String)) throw new IllegalStateException("empty page");
                org.json.JSONObject page = new org.json.JSONObject((String) parsed);
                if (!sameDocument(page.optString("url"), expectedUrl)) return;
                Object text = page.opt("text");
                if (!(text instanceof String) || ((String) text).trim().isEmpty()) throw new IllegalStateException("empty body");
                pending.complete((String) parsed);
            } catch (Exception e) { fail("暂时无法读取网页正文，请在浏览页检查"); }
        });
    }

    private void fail(String reason) {
        if (pending != null && !pending.isDone()) pending.completeExceptionally(new java.io.IOException(reason));
    }

    public void cancel() {
        cancellation++;
        FathomSearch request = activeFathom; if (request != null) request.cancel();
        main.post(() -> { generation++; view.stopLoading(); fail("用户已停止浏览"); pending = null; });
    }
}
