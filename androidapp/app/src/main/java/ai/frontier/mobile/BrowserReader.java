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
    private int textOffset;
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
                catch (Exception e) { fail("该网页跳转不受支持"); return true; }
            }
            @Override public void onReceivedSslError(WebView v, SslErrorHandler handler, SslError error) {
                handler.cancel(); fail("网页证书验证失败，已停止访问");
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
        return read("https://www.bing.com/search?q=" + URLEncoder.encode(query, "UTF-8"));
    }

    public String read(String url) throws Exception {
        return read(url, 0);
    }

    public String read(String url, int offset) throws Exception {
        if (offset < 0 || offset > 2_000_000) throw new java.io.IOException("正文读取位置无效");
        String target = Endpoint.web(url);
        CompletableFuture<String> future = new CompletableFuture<>();
        main.post(() -> {
            generation++;
            if (pending != null && !pending.isDone()) pending.completeExceptionally(new IllegalStateException("浏览器忙碌"));
            view.stopLoading();
            navigationUrl = ""; navigationStarted = false;
            textOffset = offset;
            pending = future;
            view.loadUrl(target);
        });
        try { return future.get(45, TimeUnit.SECONDS); }
        catch (java.util.concurrent.ExecutionException e) {
            throw new java.io.IOException(e.getCause() == null ? "网页读取失败" : e.getCause().getMessage());
        }
        catch (java.util.concurrent.TimeoutException e) { throw new java.io.IOException("网页等待超时，请在浏览页查看后重试"); }
        finally {
            main.post(() -> { if (pending == future) { pending = null; view.stopLoading(); } });
        }
    }

    private static boolean sameDocument(String a, String b) {
        return a != null && b != null && a.replaceFirst("#.*$", "").equals(b.replaceFirst("#.*$", ""));
    }

    private void extract(int version, String expectedUrl) {
        String script = "(()=>{const isSearch=location.hostname.endsWith('bing.com')&&location.pathname==='/search';"
                + "const anchors=isSearch?Array.from(document.querySelectorAll('li.b_algo h2 a[href]')):[];"
                + "const chosen=anchors.length?anchors:Array.from(document.querySelectorAll('main a[href],article a[href],[role=main] a[href]'));"
                + "const links=(chosen.length?chosen:Array.from(document.querySelectorAll('a[href]'))).filter(a=>a.innerText.trim()&&a.href.startsWith('https://')).slice(0,40).map(a=>{"
                + "let url=a.href;try{const u=new URL(url);if(u.hostname.endsWith('bing.com')&&u.pathname==='/ck/a'){const v=u.searchParams.get('u');"
                + "if(v&&v.startsWith('a1')){const decoded=atob(v.slice(2).replace(/-/g,'+').replace(/_/g,'/'));if(decoded.startsWith('https://'))url=decoded;}}}catch(e){}"
                + "return {text:a.innerText.trim().slice(0,150),url};});"
                + "const main=document.querySelector('main,article,[role=main]');const body=(main?.innerText||document.body?.innerText||'');"
                + "const start=" + textOffset + ";const end=Math.min(body.length,start+16000);"
                + "return JSON.stringify({title:document.title,url:location.href,text:body.slice(start,end),text_start:start,total_chars:body.length,"
                + "next_offset:end<body.length?end:null,links});})()";
        view.evaluateJavascript(script, raw -> {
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
        main.post(() -> { generation++; view.stopLoading(); fail("用户已停止浏览"); pending = null; });
    }
}
