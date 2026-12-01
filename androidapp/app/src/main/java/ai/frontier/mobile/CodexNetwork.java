package ai.frontier.mobile;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;

/** Authenticated loopback CONNECT tunnel: Android resolves DNS and opens TCP.
 * TLS remains end-to-end between the unmodified CLI and the configured provider;
 * this class never terminates TLS, reads API keys, or rewrites HTTP requests. */
final class CodexNetwork implements AutoCloseable {
    private final ServerSocket server;
    private volatile IOException connectionFailure;
    IOException connectionFailure() { return connectionFailure; }
    private final URI endpoint;
    private final String password = UUID.randomUUID().toString();
    private final String authorization = "Basic " + Base64.getEncoder().encodeToString(("fa:" + password).getBytes(StandardCharsets.US_ASCII));
    private final Set<Socket> sockets = ConcurrentHashMap.newKeySet();
    private final Semaphore permits = new Semaphore(8);
    private final ExecutorService workers = Executors.newCachedThreadPool(r -> { Thread t = new Thread(r, "fa-cli-network"); t.setDaemon(true); return t; });

    CodexNetwork(String baseUrl) throws Exception {
        endpoint = new URI(baseUrl);
        if (!"https".equals(endpoint.getScheme()) || endpoint.getHost() == null) throw new IOException("CLI 接口必须使用 HTTPS");
        server = new ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"));
        workers.execute(() -> {
            while (!server.isClosed()) try {
                Socket client = server.accept();
                if (!permits.tryAcquire()) { client.close(); continue; }
                sockets.add(client);
                try { workers.execute(() -> connect(client)); }
                catch (RejectedExecutionException closed) { client.close(); sockets.remove(client); permits.release(); }
            } catch (IOException ignored) { if (server.isClosed()) return; }
        });
    }

    String proxyUrl() { return "http://fa:" + password + "@127.0.0.1:" + server.getLocalPort(); }

    private void connect(Socket client) {
        Socket upstream = new Socket();
        sockets.add(upstream);
        try (client; upstream) {
            client.setSoTimeout(10000);
            ByteArrayOutputStream header = new ByteArrayOutputStream();
            int state = 0;
            while (header.size() < 8192 && state < 4) {
                int next = client.getInputStream().read(); if (next < 0) return;
                header.write(next);
                state = (state == 0 || state == 2) && next == '\r' ? state + 1
                        : (state == 1 || state == 3) && next == '\n' ? state + 1 : next == '\r' ? 1 : 0;
            }
            if (state != 4) return;
            String[] lines = header.toString("US-ASCII").split("\r\n");
            String[] request = lines[0].split(" ");
            int port = endpoint.getPort() == -1 ? 443 : endpoint.getPort();
            String authority = endpoint.getHost() + ":" + port;
            boolean authenticated = false;
            for (String line : lines) {
                int split = line.indexOf(':');
                if (split > 0 && line.substring(0, split).equalsIgnoreCase("Proxy-Authorization")
                        && line.substring(split + 1).trim().equals(authorization)) authenticated = true;
            }
            if (!authenticated || request.length != 3 || !request[0].equals("CONNECT") || !request[1].equalsIgnoreCase(authority)) {
                client.getOutputStream().write("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n".getBytes(StandardCharsets.US_ASCII)); return;
            }
            try { upstream.connect(new InetSocketAddress(endpoint.getHost(), port), 15000); connectionFailure = null; }
            catch (IOException error) { connectionFailure = error; throw error; }
            upstream.setSoTimeout(150000); client.setSoTimeout(150000);
            client.getOutputStream().write("HTTP/1.1 200 Connection Established\r\n\r\n".getBytes(StandardCharsets.US_ASCII));
            Future<?> upload = workers.submit(() -> copy(client, upstream));
            copy(upstream, client);
            upstream.close(); client.close(); upload.cancel(true);
        } catch (IOException | RejectedExecutionException ignored) {
            // The CLI reports the network failure; payloads and credentials are never logged.
        } finally { sockets.remove(client); sockets.remove(upstream); permits.release(); }
    }

    private static void copy(Socket source, Socket destination) {
        try {
            byte[] buffer = new byte[16384]; int length;
            while ((length = source.getInputStream().read(buffer)) != -1) destination.getOutputStream().write(buffer, 0, length);
            destination.shutdownOutput();
        } catch (IOException ignored) { try { destination.close(); } catch (IOException ignoredAgain) {} }
    }

    @Override public void close() {
        try { server.close(); } catch (IOException ignored) {}
        for (Socket socket : sockets) try { socket.close(); } catch (IOException ignored) {}
        workers.shutdownNow();
    }
}
