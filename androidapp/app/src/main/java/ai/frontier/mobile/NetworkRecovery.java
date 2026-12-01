package ai.frontier.mobile;

import org.json.JSONArray;
import org.json.JSONObject;

/** Retry only a model round whose response was never delivered to the tool loop. */
final class NetworkRecovery {
    static boolean recoverable(Exception error) {
        if (error instanceof javax.net.ssl.SSLException) return false;
        return error instanceof java.net.SocketTimeoutException
                || error instanceof java.net.UnknownHostException
                || error instanceof java.net.ConnectException
                || error instanceof java.net.SocketException;
    }
    static JSONObject complete(AgentEngine.Model model, JSONArray messages, JSONArray tools, AgentEngine.Observer observer) throws Exception {
        return complete(model, messages, tools, observer, Thread::sleep);
    }
    interface Delay { void waitMs(long millis) throws InterruptedException; }
    static JSONObject complete(AgentEngine.Model model, JSONArray messages, JSONArray tools, AgentEngine.Observer observer, Delay delay) throws Exception {
        for (int attempt = 0; ; attempt++) {
            check(observer);
            try { return model.chat(messages, tools); }
            catch (Exception error) {
                check(observer);
                if (attempt >= 2 || !recoverable(error)) throw error;
                observer.status("连接中断 · 正在重连 " + (attempt + 1) + "/2，已完成步骤会保留");
                // Check stop throughout backoff, including models that don't interrupt their worker.
                for (int i = 0; i < (attempt + 1) * 20; i++) { check(observer); delay.waitMs(100); }
            }
        }
    }
    private static void check(AgentEngine.Observer observer) throws InterruptedException {
        if (observer.cancelled() || Thread.currentThread().isInterrupted()) throw new InterruptedException("用户已停止任务");
    }
}
