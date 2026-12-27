package com.smartbuilding.ava;

import android.net.Network;
import android.util.Base64;
import android.util.Log;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Locale;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;

/**
 * Lightweight RFC 6455 WebSocket client for AvaVoiceForegroundService.
 * Uses WifiNetworkHelper's active Wi-Fi Network.getSocketFactory() for ws:// URLs
 * so background wake-word sessions bypass Phone VPN and work even when the Flutter UI is closed.
 */
public class AvaLiveWsClient {
    private static final String TAG = "AvaLiveWsClient";

    public interface Listener {
        void onOpen();
        void onTextMessage(String text);
        void onBinaryMessage(byte[] data);
        void onError(String message);
        void onClosed(int code, String reason);
    }

    private static final int MAX_PENDING_BINARY = 96;
    private static final int MAX_INCOMING_FRAME_BYTES = 8 * 1024 * 1024;

    private volatile Listener listener;
    private final WifiNetworkHelper wifiHelper;
    private final SecureRandom random = new SecureRandom();
    private final Object writeLock = new Object();
    private final AtomicBoolean open = new AtomicBoolean(false);
    private final AtomicBoolean connecting = new AtomicBoolean(false);
    private final AtomicBoolean closed = new AtomicBoolean(false);
    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final ConcurrentLinkedQueue<byte[]> pendingBinary = new ConcurrentLinkedQueue<>();
    private final AtomicInteger pendingBinaryCount = new AtomicInteger(0);

    private Socket socket;
    private OutputStream outStream;
    private byte[] txBuf = new byte[2048];
    private final byte[] txMask = new byte[4];

    public AvaLiveWsClient(WifiNetworkHelper wifiHelper, Listener listener) {
        this.wifiHelper = wifiHelper;
        this.listener = listener;
    }

    public void setListener(Listener listener) {
        this.listener = listener;
    }

    public boolean isOpen() {
        return open.get() && !closed.get();
    }

    public boolean isConnectingOrOpen() {
        return (open.get() || connecting.get()) && !closed.get();
    }

    public void connect(String httpBaseUrl, String token) {
        if (closed.get() || executor.isShutdown()) {
            return;
        }
        if (httpBaseUrl == null || httpBaseUrl.trim().isEmpty()) {
            Listener l = this.listener;
            if (l != null) l.onError("Empty base URL");
            closeInternal(1006, "invalid_url");
            return;
        }
        connecting.set(true);
        try {
            executor.execute(() -> {
                try {
                    URI base = URI.create(httpBaseUrl.trim());
                    boolean isTls = "https".equalsIgnoreCase(base.getScheme()) || "wss".equalsIgnoreCase(base.getScheme());
                    String host = base.getHost();
                    if (host == null || host.trim().isEmpty() || host.contains("\r") || host.contains("\n")) {
                        throw new IOException("Invalid WebSocket host in URL: " + httpBaseUrl);
                    }
                    String cleanToken = token == null ? "" : token.trim();
                    if (cleanToken.contains("\r") || cleanToken.contains("\n")) {
                        throw new IOException("Invalid WebSocket auth token");
                    }
                    int port = base.getPort() > 0 ? base.getPort() : (isTls ? 443 : 80);
                    String basePath = base.getPath() == null ? "" : base.getPath().replaceAll("/+$", "");
                    String path = basePath + "/ws/live";

                    if (!isTls && wifiHelper != null) {
                        Network wifi = wifiHelper.getActiveWifiNetworkSync();
                        if (wifi != null) {
                            socket = wifi.getSocketFactory().createSocket();
                            socket.connect(new InetSocketAddress(host, port), 5000);
                        }
                    }
                    if (socket == null) {
                        if (isTls) {
                            SSLSocket ssl = (SSLSocket) SSLSocketFactory.getDefault().createSocket();
                            SSLParameters sslParams = ssl.getSSLParameters();
                            sslParams.setEndpointIdentificationAlgorithm("HTTPS");
                            ssl.setSSLParameters(sslParams);
                            ssl.connect(new InetSocketAddress(host, port), 8000);
                            ssl.setSoTimeout(8000);
                            ssl.startHandshake();
                            if (!HttpsURLConnection.getDefaultHostnameVerifier().verify(host, ssl.getSession())) {
                                try { ssl.close(); } catch (Throwable ignored) {}
                                throw new IOException("TLS hostname verification failed for " + host);
                            }
                            socket = ssl;
                        } else {
                            socket = new Socket();
                            socket.connect(new InetSocketAddress(host, port), 5000);
                        }
                    }

                    socket.setSoTimeout(8000);
                    socket.setTcpNoDelay(true);
                    outStream = socket.getOutputStream();
                    BufferedInputStream in = new BufferedInputStream(socket.getInputStream());

                    byte[] keyBytes = new byte[16];
                    random.nextBytes(keyBytes);
                    String wsKey = Base64.encodeToString(keyBytes, Base64.NO_WRAP);

                    StringBuilder req = new StringBuilder();
                    req.append("GET ").append(path).append(" HTTP/1.1\r\n");
                    req.append("Host: ").append(host).append(":").append(port).append("\r\n");
                    req.append("Upgrade: websocket\r\n");
                    req.append("Connection: Upgrade\r\n");
                    req.append("Sec-WebSocket-Key: ").append(wsKey).append("\r\n");
                    req.append("Sec-WebSocket-Version: 13\r\n");
                    if (!cleanToken.isEmpty()) {
                        req.append("Authorization: Bearer ").append(cleanToken).append("\r\n");
                    }
                    req.append("\r\n");
                    outStream.write(req.toString().getBytes(StandardCharsets.US_ASCII));
                    outStream.flush();

                    String statusLine = readHttpLine(in);
                    if (statusLine == null || !statusLine.contains("101")) {
                        throw new IOException("WebSocket upgrade failed: " + statusLine);
                    }
                    String acceptHeader = null;
                    while (true) {
                        String hdr = readHttpLine(in);
                        if (hdr == null || hdr.isEmpty()) break;
                        int colon = hdr.indexOf(':');
                        if (colon > 0 && "sec-websocket-accept".equalsIgnoreCase(hdr.substring(0, colon).trim())) {
                            acceptHeader = hdr.substring(colon + 1).trim();
                        }
                    }
                    MessageDigest sha1 = MessageDigest.getInstance("SHA-1");
                    String expectedAccept = Base64.encodeToString(
                            sha1.digest((wsKey + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").getBytes(StandardCharsets.US_ASCII)),
                            Base64.NO_WRAP);
                    if (!expectedAccept.equals(acceptHeader)) {
                        throw new IOException("Invalid Sec-WebSocket-Accept header");
                    }

                    socket.setSoTimeout(0);
                    connecting.set(false);
                    open.set(true);
                    flushPendingBinary();
                    Listener l = this.listener;
                    if (l != null) l.onOpen();
                    readLoop(in);
                } catch (Throwable e) {
                    connecting.set(false);
                    Log.w(TAG, "WebSocket connect/read error: " + e.getMessage());
                    if (!closed.get()) {
                        Listener l = this.listener;
                        if (l != null) {
                            l.onError(e.getMessage() != null ? e.getMessage() : e.getClass().getSimpleName());
                        }
                    }
                    closeInternal(1006, "error");
                }
            });
        } catch (Throwable rejected) {
            connecting.set(false);
            Log.w(TAG, "Executor rejected WS connect: " + rejected.getMessage());
            closeInternal(1006, "executor_rejected");
        }
    }

    private String readHttpLine(InputStream in) throws IOException {
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        int prev = -1;
        int b;
        while ((b = in.read()) != -1) {
            if (b == '\n' && prev == '\r') {
                byte[] arr = bos.toByteArray();
                int len = arr.length > 0 && arr[arr.length - 1] == '\r' ? arr.length - 1 : arr.length;
                return new String(arr, 0, len, StandardCharsets.UTF_8);
            }
            bos.write(b);
            prev = b;
        }
        return bos.size() == 0 ? null : bos.toString("UTF-8");
    }

    private void readLoop(InputStream in) throws IOException {
        ByteArrayOutputStream fragBuf = new ByteArrayOutputStream();
        int fragOpcode = -1;

        while (!closed.get()) {
            int b1 = in.read();
            if (b1 < 0) break;
            int b2 = in.read();
            if (b2 < 0) break;

            boolean fin = (b1 & 0x80) != 0;
            int opcode = b1 & 0x0F;
            boolean masked = (b2 & 0x80) != 0;
            long payloadLen = b2 & 0x7F;
            if (payloadLen == 126) {
                payloadLen = (readUnsignedByte(in) << 8) | readUnsignedByte(in);
            } else if (payloadLen == 127) {
                payloadLen = 0;
                for (int i = 0; i < 8; i++) {
                    payloadLen = (payloadLen << 8) | readUnsignedByte(in);
                }
            }
            byte[] maskKey = null;
            if (masked) {
                maskKey = readExact(in, 4);
            }
            if (payloadLen < 0 || payloadLen > MAX_INCOMING_FRAME_BYTES) {
                throw new IOException("WebSocket frame exceeds limit: " + payloadLen);
            }
            byte[] payload = payloadLen > 0 ? readExact(in, (int) payloadLen) : new byte[0];
            if (masked && maskKey != null) {
                for (int i = 0; i < payload.length; i++) {
                    payload[i] ^= maskKey[i % 4];
                }
            }

            if (opcode == 0x8) { // Close
                int code = 1000;
                String reason = "";
                if (payload.length >= 2) {
                    code = ((payload[0] & 0xFF) << 8) | (payload[1] & 0xFF);
                    if (payload.length > 2) {
                        reason = new String(payload, 2, payload.length - 2, StandardCharsets.UTF_8);
                    }
                }
                closeInternal(code, reason);
                return;
            } else if (opcode == 0x9) { // Ping -> Pong
                sendFrame(0xA, payload);
            } else if (opcode == 0xA) { // Pong
                // ignore
            } else if (opcode == 0x0) { // Continuation
                if (fragBuf.size() + payload.length > MAX_INCOMING_FRAME_BYTES) {
                    throw new IOException("Fragmented WebSocket frame exceeds limit");
                }
                fragBuf.write(payload);
                if (fin) {
                    byte[] complete = fragBuf.toByteArray();
                    fragBuf.reset();
                    dispatchFrame(fragOpcode, complete);
                    fragOpcode = -1;
                }
            } else {
                if (fin) {
                    dispatchFrame(opcode, payload);
                } else {
                    fragOpcode = opcode;
                    fragBuf.reset();
                    fragBuf.write(payload);
                }
            }
        }
        closeInternal(1000, "eof");
    }

    private void dispatchFrame(int opcode, byte[] payload) {
        Listener l = this.listener;
        if (l == null) return;
        if (opcode == 0x1) {
            l.onTextMessage(new String(payload, StandardCharsets.UTF_8));
        } else if (opcode == 0x2) {
            l.onBinaryMessage(payload);
        }
    }

    private static int readUnsignedByte(InputStream in) throws IOException {
        int b = in.read();
        if (b < 0) throw new EOFException("Unexpected WebSocket EOF");
        return b;
    }

    private byte[] readExact(InputStream in, int len) throws IOException {
        byte[] buf = new byte[len];
        int off = 0;
        while (off < len) {
            int n = in.read(buf, off, len - off);
            if (n < 0) throw new EOFException("Unexpected EOF");
            off += n;
        }
        return buf;
    }

    private void flushPendingBinary() {
        byte[] chunk;
        while (isOpen() && (chunk = pendingBinary.poll()) != null) {
            pendingBinaryCount.decrementAndGet();
            sendFrame(0x2, chunk);
        }
    }

    public void sendText(String text) {
        if (!isOpen() || text == null) return;
        sendFrame(0x1, text.getBytes(StandardCharsets.UTF_8));
    }

    public void sendPing() {
        if (!isOpen()) return;
        sendText("{\"type\":\"ping\"}");
    }

    public void sendBinary(byte[] data) {
        if (closed.get() || data == null || data.length == 0) return;
        if (isOpen()) {
            flushPendingBinary();
            sendFrame(0x2, data);
        } else if (connecting.get()) {
            while (pendingBinaryCount.get() >= MAX_PENDING_BINARY) {
                if (pendingBinary.poll() != null) {
                    pendingBinaryCount.decrementAndGet();
                } else {
                    break;
                }
            }
            pendingBinary.offer(data);
            pendingBinaryCount.incrementAndGet();
        }
    }

    private void sendFrame(int opcode, byte[] payload) {
        synchronized (writeLock) {
            if (outStream == null || closed.get()) return;
            try {
                int len = payload.length;
                int headerLen = 2 + (len <= 125 ? 0 : (len <= 65535 ? 2 : 8)) + 4;
                int totalLen = headerLen + len;
                if (txBuf.length < totalLen) {
                    txBuf = new byte[Math.max(totalLen, txBuf.length * 2)];
                }
                int pos = 0;
                txBuf[pos++] = (byte) (0x80 | (opcode & 0x0F));
                if (len <= 125) {
                    txBuf[pos++] = (byte) (0x80 | len);
                } else if (len <= 65535) {
                    txBuf[pos++] = (byte) (0x80 | 126);
                    txBuf[pos++] = (byte) ((len >> 8) & 0xFF);
                    txBuf[pos++] = (byte) (len & 0xFF);
                } else {
                    txBuf[pos++] = (byte) (0x80 | 127);
                    for (int i = 7; i >= 0; i--) {
                        txBuf[pos++] = (byte) ((len >> (8 * i)) & 0xFF);
                    }
                }
                random.nextBytes(txMask);
                System.arraycopy(txMask, 0, txBuf, pos, 4);
                pos += 4;
                for (int i = 0; i < len; i++) {
                    txBuf[pos++] = (byte) (payload[i] ^ txMask[i & 3]);
                }
                outStream.write(txBuf, 0, totalLen);
                outStream.flush();
            } catch (Throwable e) {
                Log.w(TAG, "sendFrame error: " + e.getMessage());
            }
        }
    }

    public void close() {
        closeInternal(1000, "client_close");
        try {
            executor.shutdownNow();
        } catch (Throwable ignored) {
        }
    }

    private void closeInternal(int code, String reason) {
        if (!closed.compareAndSet(false, true)) return;
        connecting.set(false);
        open.set(false);
        pendingBinary.clear();
        pendingBinaryCount.set(0);
        try {
            if (socket != null) socket.close();
        } catch (Throwable ignored) {
        }
        Listener l = this.listener;
        if (l != null) {
            try {
                l.onClosed(code, reason);
            } catch (Throwable ignored) {
            }
        }
    }
}
