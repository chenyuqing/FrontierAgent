package ai.frontier.mobile;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.concurrent.FutureTask;

final class NetworkChecks {
    static int run() throws Exception {
        try (ServerSocket origin = new ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"));
             CodexNetwork tunnel = new CodexNetwork("https://127.0.0.1:" + origin.getLocalPort())) {
            URI proxy = new URI(tunnel.proxyUrl());
            String authority = "127.0.0.1:" + origin.getLocalPort();
            String auth = Base64.getEncoder().encodeToString(proxy.getUserInfo().getBytes(StandardCharsets.US_ASCII));
            try (Socket socket = open(proxy, authority, "invalid")) {
                if (!header(socket).contains("403")) throw new AssertionError("unauthenticated tunnel access");
            }
            try (Socket socket = open(proxy, "example.org:443", auth)) {
                if (!header(socket).contains("403")) throw new AssertionError("tunnel allowed an unconfigured host");
            }
            FutureTask<Void> echo = new FutureTask<>(() -> {
                try (Socket socket = origin.accept()) {
                    socket.setSoTimeout(3000);
                    byte[] data = new byte[5]; new DataInputStream(socket.getInputStream()).readFully(data);
                    socket.getOutputStream().write(data);
                } return null;
            });
            Thread worker = new Thread(echo); worker.setDaemon(true); worker.start();
            try (Socket socket = open(proxy, authority, auth)) {
                if (!header(socket).contains("200")) throw new AssertionError("configured tunnel denied");
                socket.getOutputStream().write(new byte[]{0, 1, 2, 3, 4});
                byte[] data = new byte[5]; new DataInputStream(socket.getInputStream()).readFully(data);
                if (!java.util.Arrays.equals(data, new byte[]{0, 1, 2, 3, 4})) throw new AssertionError("tunnel modified payload");
            }
            echo.get(5, java.util.concurrent.TimeUnit.SECONDS);
            tunnel.close();
            // Linux may defer releasing the listening descriptor until the blocked accept wakes.
            // Assert bounded shutdown instead of racing that wake-up immediately after close().
            long deadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(2);
            boolean refused = false;
            while (System.nanoTime() < deadline) {
                try (Socket probe = new Socket()) { probe.connect(new InetSocketAddress(proxy.getHost(), proxy.getPort()), 200); }
                catch (ConnectException expected) { refused = true; break; }
                Thread.sleep(10);
            }
            if (!refused) throw new AssertionError("closed tunnel still listening after shutdown deadline");
            return 4;
        }
    }
    private static Socket open(URI proxy, String authority, String auth) throws Exception {
        Socket socket = new Socket(proxy.getHost(), proxy.getPort()); socket.setSoTimeout(3000);
        socket.getOutputStream().write(("CONNECT " + authority + " HTTP/1.1\r\nProxy-Authorization: Basic " + auth + "\r\n\r\n").getBytes(StandardCharsets.US_ASCII));
        return socket;
    }
    private static String header(Socket socket) throws Exception {
        ByteArrayOutputStream data = new ByteArrayOutputStream();
        while (data.size() < 8192) {
            int next = socket.getInputStream().read(); if (next == -1) break;
            data.write(next); if (data.toString("US-ASCII").endsWith("\r\n\r\n")) break;
        }
        return data.toString("US-ASCII");
    }
}
