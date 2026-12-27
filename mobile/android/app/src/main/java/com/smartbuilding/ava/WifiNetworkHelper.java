package com.smartbuilding.ava;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkRequest;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.HttpURLConnection;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Native Android network helper:
 * - Binds process AND individual sockets (HttpURLConnection / Socket / DatagramSocket)
 *   to physical Wi-Fi (TRANSPORT_WIFI + NET_CAPABILITY_NOT_VPN) so LAN bypasses Phone VPN.
 * - Keeps a persistent Wi-Fi Network reference and prevents premature unbind.
 * - Provides native Wi-Fi HTTP requests, UDP discovery, subnet scan, and NsdManager mDNS.
 */
public class WifiNetworkHelper {
    private static final String TAG = "WifiNetworkHelper";
    private static final String SERVICE_TYPE = "_ava-gateway._tcp.";

    public interface BindCallback {
        void onResult(boolean bound);
    }

    public interface MdnsCallback {
        void onResult(Map<String, Object> result);
    }

    public interface MapCallback {
        void onResult(Map<String, Object> result);
    }

    private static final int MAX_HTTP_RESPONSE_BYTES = 4 * 1024 * 1024;
    private final Context appContext;
    private final ConnectivityManager cm;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final ExecutorService ioExecutor = Executors.newFixedThreadPool(6);

    private ConnectivityManager.NetworkCallback activeWifiCallback;
    private volatile Network cachedWifiNetwork;
    private volatile boolean lockToWifi = false;

    public WifiNetworkHelper(Context context) {
        this.appContext = context.getApplicationContext();
        this.cm = (ConnectivityManager) appContext.getSystemService(Context.CONNECTIVITY_SERVICE);
        registerPersistentWifiMonitor();
    }

    private boolean isPhysicalWifiNetwork(Network net) {
        if (cm == null || net == null) return false;
        NetworkCapabilities caps = cm.getNetworkCapabilities(net);
        if (caps == null) return false;
        if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return false;
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return false;
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN);
    }

    private boolean isAnyVpnActive() {
        if (cm == null) return false;
        for (Network net : cm.getAllNetworks()) {
            NetworkCapabilities caps = cm.getNetworkCapabilities(net);
            if (caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
                return true;
            }
        }
        return false;
    }

    private Network findExistingWifiNetwork() {
        if (cm == null) return null;
        if (cachedWifiNetwork != null && isPhysicalWifiNetwork(cachedWifiNetwork)) {
            return cachedWifiNetwork;
        }
        for (Network net : cm.getAllNetworks()) {
            if (isPhysicalWifiNetwork(net)) {
                cachedWifiNetwork = net;
                return net;
            }
        }
        return null;
    }

    private void registerPersistentWifiMonitor() {
        if (cm == null) return;
        try {
            NetworkRequest.Builder reqBuilder = new NetworkRequest.Builder()
                    .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                reqBuilder.removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET);
            }
            ConnectivityManager.NetworkCallback cb = new ConnectivityManager.NetworkCallback() {
                @Override
                public void onAvailable(Network network) {
                    if (isPhysicalWifiNetwork(network)) {
                        cachedWifiNetwork = network;
                        if (lockToWifi) {
                            try {
                                cm.bindProcessToNetwork(network);
                            } catch (Exception ignored) {
                            }
                        }
                    }
                }

                @Override
                public void onLost(Network network) {
                    if (network != null && network.equals(cachedWifiNetwork)) {
                        cachedWifiNetwork = null;
                    }
                }
            };
            releaseActiveCallback();
            activeWifiCallback = cb;
            cm.registerNetworkCallback(reqBuilder.build(), cb);
        } catch (Exception e) {
            Log.w(TAG, "registerPersistentWifiMonitor error: " + e.getMessage());
        }
    }

    public void bindToWifi(int timeoutMs, BindCallback callback) {
        if (cm == null) {
            mainHandler.post(() -> callback.onResult(false));
            return;
        }

        lockToWifi = true;
        Network existing = findExistingWifiNetwork();
        if (existing != null) {
            boolean ok = cm.bindProcessToNetwork(existing);
            Log.d(TAG, "Bound immediately to existing Wi-Fi network: " + ok);
            mainHandler.post(() -> callback.onResult(ok));
            return;
        }

        final AtomicBoolean done = new AtomicBoolean(false);
        NetworkRequest.Builder reqBuilder = new NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            reqBuilder.removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET);
        }

        ConnectivityManager.NetworkCallback netCb = new ConnectivityManager.NetworkCallback() {
            @Override
            public void onAvailable(Network network) {
                if (isPhysicalWifiNetwork(network) && done.compareAndSet(false, true)) {
                    cachedWifiNetwork = network;
                    boolean ok = cm.bindProcessToNetwork(network);
                    Log.d(TAG, "Bound via requestNetwork to Wi-Fi: " + ok);
                    try {
                        cm.unregisterNetworkCallback(this);
                    } catch (Exception ignored) {
                    }
                    mainHandler.post(() -> callback.onResult(ok));
                }
            }

            @Override
            public void onUnavailable() {
                if (done.compareAndSet(false, true)) {
                    try {
                        cm.unregisterNetworkCallback(this);
                    } catch (Exception ignored) {
                    }
                    mainHandler.post(() -> callback.onResult(false));
                }
            }
        };

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                cm.requestNetwork(reqBuilder.build(), netCb, Math.max(400, timeoutMs));
                mainHandler.postDelayed(() -> {
                    if (done.compareAndSet(false, true)) {
                        try {
                            cm.unregisterNetworkCallback(netCb);
                        } catch (Exception ignored) {
                        }
                        callback.onResult(false);
                    }
                }, Math.max(500, timeoutMs + 150));
            } else {
                cm.requestNetwork(reqBuilder.build(), netCb);
                mainHandler.postDelayed(() -> {
                    if (done.compareAndSet(false, true)) {
                        try {
                            cm.unregisterNetworkCallback(netCb);
                        } catch (Exception ignored) {
                        }
                        callback.onResult(false);
                    }
                }, Math.max(400, timeoutMs));
            }
        } catch (Exception e) {
            Log.w(TAG, "bindToWifi error: " + e.getMessage());
            if (done.compareAndSet(false, true)) {
                mainHandler.post(() -> callback.onResult(false));
            }
        }
    }

    public void unbindNetwork() {
        lockToWifi = false;
        if (cm != null) {
            try {
                cm.bindProcessToNetwork(null);
            } catch (Exception ignored) {
            }
        }
    }

    private void releaseActiveCallback() {
        if (cm != null && activeWifiCallback != null) {
            try {
                cm.unregisterNetworkCallback(activeWifiCallback);
            } catch (Exception ignored) {
            }
            activeWifiCallback = null;
        }
    }

    public Network getActiveWifiNetworkSync() {
        return findExistingWifiNetwork();
    }

    public void preWarmWifiCache() {
        try {
            findExistingWifiNetwork();
        } catch (Throwable ignored) {
        }
    }

    public String getWifiIpv4() {
        if (cm == null) return null;
        Network wifi = findExistingWifiNetwork();
        if (wifi == null) return null;
        LinkProperties lp = cm.getLinkProperties(wifi);
        if (lp == null) return null;
        for (LinkAddress la : lp.getLinkAddresses()) {
            InetAddress addr = la.getAddress();
            if (addr instanceof Inet4Address && !addr.isLoopbackAddress()) {
                return addr.getHostAddress();
            }
        }
        return null;
    }

    public Map<String, Object> getNetworkDiagnostics() {
        Map<String, Object> out = new HashMap<>();
        Network wifi = findExistingWifiNetwork();
        String ipv4 = null;
        String ifaceName = null;
        if (cm != null && wifi != null) {
            LinkProperties lp = cm.getLinkProperties(wifi);
            if (lp != null) {
                ifaceName = lp.getInterfaceName();
                for (LinkAddress la : lp.getLinkAddresses()) {
                    InetAddress addr = la.getAddress();
                    if (addr instanceof Inet4Address && !addr.isLoopbackAddress()) {
                        ipv4 = addr.getHostAddress();
                        break;
                    }
                }
            }
        }
        Network bound = null;
        if (cm != null) {
            bound = cm.getBoundNetworkForProcess();
        }
        boolean boundToWifi = bound != null && isPhysicalWifiNetwork(bound);
        out.put("wifiConnected", wifi != null);
        out.put("wifiIpv4", ipv4 != null ? ipv4 : "");
        out.put("wifiInterface", ifaceName != null ? ifaceName : "");
        out.put("vpnActive", isAnyVpnActive());
        out.put("boundToWifi", boundToWifi);
        out.put("lockToWifi", lockToWifi);
        return out;
    }

    /**
     * Executes an HTTP request explicitly over the Wi-Fi Network's socket factory (Network.openConnection),
     * guaranteeing LAN routing even when Phone VPN is active or Dart http.Client has stale sockets.
     */
    public void wifiHttpRequest(
            String urlStr,
            String method,
            Map<String, String> headers,
            String body,
            int timeoutMs,
            MapCallback callback) {
        if (ioExecutor.isShutdown()) {
            mainHandler.post(() -> callback.onResult(new HashMap<>()));
            return;
        }
        try {
            ioExecutor.execute(() -> {
                Map<String, Object> res = executeWifiHttpSync(urlStr, method, headers, body, timeoutMs);
                mainHandler.post(() -> callback.onResult(res));
            });
        } catch (Throwable t) {
            mainHandler.post(() -> callback.onResult(new HashMap<>()));
        }
    }

    private Map<String, Object> executeWifiHttpSync(
            String urlStr,
            String method,
            Map<String, String> headers,
            String body,
            int timeoutMs) {
        Map<String, Object> out = new HashMap<>();
        Network wifi = findExistingWifiNetwork();
        String wifiIpv4 = getWifiIpv4();
        out.put("wifiIpv4", wifiIpv4 != null ? wifiIpv4 : "");
        out.put("vpnActive", isAnyVpnActive());
        if (wifi == null) {
            out.put("ok", false);
            out.put("statusCode", 0);
            out.put("body", "");
            out.put("error", "Wi-Fi network unavailable");
            return out;
        }
        HttpURLConnection conn = null;
        try {
            URL url = new URL(urlStr);
            try {
                conn = (HttpURLConnection) wifi.openConnection(url);
                return executeHttpUrlConn(conn, method, headers, body, timeoutMs, out);
            } catch (Exception boundEx) {
                String msg = boundEx.getMessage() != null ? boundEx.getMessage() : "";
                boolean isEperm = msg.contains("EPERM") || msg.contains("Operation not permitted") || msg.contains("Binding socket");
                if (!isEperm) {
                    throw boundEx;
                }
                if (conn != null) {
                    try { conn.disconnect(); } catch (Exception ignored) {}
                }
                Log.w(TAG, "Bound wifi.openConnection hit EPERM (VPN active); retrying unbound LAN socket for " + urlStr);
                conn = (HttpURLConnection) url.openConnection();
                return executeHttpUrlConn(conn, method, headers, body, timeoutMs, out);
            }
        } catch (Exception e) {
            out.put("ok", false);
            out.put("statusCode", 0);
            out.put("body", "");
            out.put("error", e.getClass().getSimpleName() + ": " + (e.getMessage() != null ? e.getMessage() : ""));
        } finally {
            if (conn != null) {
                try {
                    conn.disconnect();
                } catch (Exception ignored) {
                }
            }
        }
        return out;
    }

    private Map<String, Object> executeHttpUrlConn(
            HttpURLConnection conn,
            String method,
            Map<String, String> headers,
            String body,
            int timeoutMs,
            Map<String, Object> out) throws Exception {
        conn.setConnectTimeout(Math.max(300, timeoutMs));
        conn.setReadTimeout(Math.max(300, timeoutMs));
        conn.setUseCaches(false);
        conn.setInstanceFollowRedirects(false);
        String cleanMethod = (method == null || method.trim().isEmpty()) ? "GET" : method.trim().toUpperCase();
        conn.setRequestMethod(cleanMethod);
        if (headers != null) {
            for (Map.Entry<String, String> e : headers.entrySet()) {
                if (e.getKey() != null && e.getValue() != null) {
                    conn.setRequestProperty(e.getKey(), e.getValue());
                }
            }
        }
        if (body != null && ("POST".equals(cleanMethod) || "PUT".equals(cleanMethod))) {
            conn.setDoOutput(true);
            byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
            try (OutputStream os = conn.getOutputStream()) {
                os.write(bytes);
            }
        }
        int code = conn.getResponseCode();
        InputStream is = (code >= 200 && code < 400) ? conn.getInputStream() : conn.getErrorStream();
        String respBody = "";
        if (is != null) {
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int total = 0;
            int n;
            while ((n = is.read(buf)) != -1) {
                total += n;
                if (total > MAX_HTTP_RESPONSE_BYTES) {
                    throw new IllegalStateException("HTTP response exceeds 4MB limit");
                }
                bos.write(buf, 0, n);
            }
            respBody = bos.toString(StandardCharsets.UTF_8.name());
        }
        out.put("ok", code >= 200 && code < 300);
        out.put("statusCode", code);
        out.put("body", respBody);
        out.put("error", "");
        return out;
    }

    /**
     * Scans 1..254 on the Wi-Fi subnet using per-socket Network.getSocketFactory() + Network.openConnection().
     */
    public void wifiSubnetScan(
            String subnetPrefix,
            String selfIp,
            int port,
            String houseId,
            int timeoutMs,
            MapCallback callback) {
        ioExecutor.execute(() -> {
            Network wifi = findExistingWifiNetwork();
            if (wifi == null || subnetPrefix == null || subnetPrefix.trim().isEmpty()) {
                mainHandler.post(() -> callback.onResult(null));
                return;
            }
            final String cleanHouse = houseId == null ? "" : houseId.trim().toLowerCase();
            String queryTmp = "";
            if (!cleanHouse.isEmpty()) {
                try {
                    queryTmp = "?house_id=" + URLEncoder.encode(cleanHouse, StandardCharsets.UTF_8.name());
                } catch (Exception ignored) {
                    queryTmp = "?house_id=" + cleanHouse;
                }
            }
            final String query = queryTmp;
            final AtomicReference<Map<String, Object>> hit = new AtomicReference<>(null);
            final ExecutorService pool = Executors.newFixedThreadPool(24);
            final List<Future<?>> futures = new ArrayList<>();

            try {
                for (int i = 1; i <= 254; i++) {
                    final String ip = subnetPrefix.trim() + "." + i;
                    if (ip.equals(selfIp)) continue;
                    futures.add(pool.submit(() -> {
                        if (hit.get() != null) return;
                        try (Socket s = wifi.getSocketFactory().createSocket()) {
                            s.connect(new InetSocketAddress(ip, port), 350);
                        } catch (Exception ignored) {
                            return;
                        }
                        if (hit.get() != null) return;
                        String url = "http://" + ip + ":" + port + "/api/discover" + query;
                        Map<String, Object> resp = executeWifiHttpSync(url, "GET", null, null, 700);
                        if (Boolean.TRUE.equals(resp.get("ok"))) {
                            String body = String.valueOf(resp.get("body"));
                            if (matchesDiscoverHouse(body, cleanHouse)) {
                                Map<String, Object> found = new HashMap<>();
                                found.put("url", "http://" + ip + ":" + port);
                                found.put("host", ip);
                                found.put("port", port);
                                found.put("houseId", cleanHouse);
                                hit.compareAndSet(null, found);
                            }
                        }
                    }));
                }

                long deadline = System.currentTimeMillis() + Math.max(800, timeoutMs);
                for (Future<?> f : futures) {
                    if (hit.get() != null) break;
                    long rem = deadline - System.currentTimeMillis();
                    if (rem <= 0) break;
                    try {
                        f.get(Math.min(rem, 250), TimeUnit.MILLISECONDS);
                    } catch (Exception ignored) {
                    }
                }
            } finally {
                pool.shutdownNow();
            }
            mainHandler.post(() -> callback.onResult(hit.get()));
        });
    }

    private boolean matchesDiscoverHouse(String body, String targetHouse) {
        try {
            JSONObject obj = new JSONObject(body);
            if (!"ava-gateway".equals(obj.optString("type"))) return false;
            if (targetHouse == null || targetHouse.isEmpty()) return true;
            String respId = obj.optString("id", obj.optString("house_id", "")).trim().toLowerCase();
            if (targetHouse.equals(respId)) return true;
            JSONArray houses = obj.optJSONArray("houses");
            if (houses != null) {
                for (int i = 0; i < houses.length(); i++) {
                    JSONObject h = houses.optJSONObject(i);
                    if (h != null && targetHouse.equals(h.optString("house_id", "").trim().toLowerCase())) {
                        return true;
                    }
                }
            }
        } catch (Exception ignored) {
        }
        return false;
    }

    /**
     * Sends UDP AVA_DISCOVER using a DatagramSocket explicitly bound to Wi-Fi via wifi.bindSocket(ds).
     */
    public void wifiUdpDiscover(List<String> broadcasts, int port, int timeoutMs, MapCallback callback) {
        ioExecutor.execute(() -> {
            Network wifi = findExistingWifiNetwork();
            if (wifi == null) {
                mainHandler.post(() -> callback.onResult(null));
                return;
            }
            DatagramSocket ds = null;
            try {
                ds = new DatagramSocket();
                ds.setBroadcast(true);
                ds.setSoTimeout(Math.max(300, timeoutMs));
                wifi.bindSocket(ds);

                byte[] msg = "AVA_DISCOVER".getBytes(StandardCharsets.UTF_8);
                List<String> targets = new ArrayList<>();
                targets.add("255.255.255.255");
                if (broadcasts != null) {
                    for (String b : broadcasts) {
                        if (b != null && !b.trim().isEmpty() && !targets.contains(b.trim())) {
                            targets.add(b.trim());
                        }
                    }
                }
                if (!targets.contains("192.168.137.1")) {
                    targets.add("192.168.137.1");
                }

                for (String t : targets) {
                    try {
                        InetAddress addr = InetAddress.getByName(t);
                        ds.send(new DatagramPacket(msg, msg.length, addr, port));
                    } catch (Exception ignored) {
                    }
                }

                byte[] buf = new byte[1024];
                DatagramPacket pkt = new DatagramPacket(buf, buf.length);
                ds.receive(pkt);
                String text = new String(pkt.getData(), 0, pkt.getLength(), StandardCharsets.UTF_8);
                JSONObject obj = new JSONObject(text);
                if ("ava-gateway".equals(obj.optString("service"))) {
                    int gwPort = obj.optInt("port", 8000);
                    String hostIp = pkt.getAddress().getHostAddress();
                    Map<String, Object> out = new HashMap<>();
                    out.put("url", "http://" + hostIp + ":" + gwPort);
                    out.put("host", hostIp);
                    out.put("port", gwPort);
                    mainHandler.post(() -> callback.onResult(out));
                    return;
                }
            } catch (Exception ignored) {
            } finally {
                if (ds != null) {
                    try {
                        ds.close();
                    } catch (Exception ignored) {
                    }
                }
            }
            mainHandler.post(() -> callback.onResult(null));
        });
    }

    public void discoverMdns(String targetHouseId, int timeoutMs, MdnsCallback callback) {
        final NsdManager nsdManager = (NsdManager) appContext.getSystemService(Context.NSD_SERVICE);
        if (nsdManager == null) {
            mainHandler.post(() -> callback.onResult(null));
            return;
        }

        final Network wifi = findExistingWifiNetwork();
        if (cm != null && wifi != null) {
            try {
                cm.bindProcessToNetwork(wifi);
            } catch (Exception ignored) {
            }
        }

        final WifiManager wifiManager = (WifiManager) appContext.getSystemService(Context.WIFI_SERVICE);
        WifiManager.MulticastLock lock = null;
        try {
            if (wifiManager != null) {
                lock = wifiManager.createMulticastLock("ava_mdns_lock");
                lock.setReferenceCounted(false);
                lock.acquire();
            }
        } catch (Exception ignored) {
        }
        final WifiManager.MulticastLock finalLock = lock;

        final String cleanTarget = targetHouseId == null ? "" : targetHouseId.trim().toLowerCase();
        final AtomicBoolean finished = new AtomicBoolean(false);
        final NsdManager.DiscoveryListener[] holder = new NsdManager.DiscoveryListener[1];
        final Runnable[] timeoutHolder = new Runnable[1];

        Runnable cleanup = () -> {
            if (timeoutHolder[0] != null) {
                mainHandler.removeCallbacks(timeoutHolder[0]);
            }
            if (holder[0] != null) {
                try {
                    nsdManager.stopServiceDiscovery(holder[0]);
                } catch (Exception ignored) {
                }
            }
            if (finalLock != null && finalLock.isHeld()) {
                try {
                    finalLock.release();
                } catch (Exception ignored) {
                }
            }
        };

        holder[0] = new NsdManager.DiscoveryListener() {
            @Override
            public void onDiscoveryStarted(String regType) {}

            @Override
            public void onServiceFound(NsdServiceInfo serviceInfo) {
                if (finished.get()) return;
                try {
                    nsdManager.resolveService(serviceInfo, new NsdManager.ResolveListener() {
                        @Override
                        public void onResolveFailed(NsdServiceInfo sInfo, int errorCode) {}

                        @Override
                        public void onServiceResolved(NsdServiceInfo resolved) {
                            if (finished.get()) return;
                            InetAddress host = resolved.getHost();
                            if (host == null) return;
                            if (!(host instanceof Inet4Address)) {
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                                    for (InetAddress candidate : resolved.getHostAddresses()) {
                                        if (candidate instanceof Inet4Address) {
                                            host = candidate;
                                            break;
                                        }
                                    }
                                }
                            }
                            String hostIp = host.getHostAddress();
                            if (hostIp == null || hostIp.isEmpty()) return;

                            String svcHouseId = "";
                            Map<String, byte[]> attrs = resolved.getAttributes();
                            if (attrs != null) {
                                byte[] idBytes = attrs.containsKey("house_id") ? attrs.get("house_id") : attrs.get("id");
                                if (idBytes != null) {
                                    svcHouseId = new String(idBytes, StandardCharsets.UTF_8).trim().toLowerCase();
                                }
                            }

                            if (!cleanTarget.isEmpty() && !svcHouseId.isEmpty() && !cleanTarget.equals(svcHouseId)) {
                                return;
                            }

                            if (finished.compareAndSet(false, true)) {
                                Map<String, Object> out = new HashMap<>();
                                out.put("host", hostIp);
                                out.put("port", resolved.getPort() > 0 ? resolved.getPort() : 8000);
                                out.put("houseId", svcHouseId.isEmpty() ? cleanTarget : svcHouseId);
                                cleanup.run();
                                mainHandler.post(() -> callback.onResult(out));
                            }
                        }
                    });
                } catch (Exception ignored) {
                }
            }

            @Override
            public void onServiceLost(NsdServiceInfo serviceInfo) {}

            @Override
            public void onDiscoveryStopped(String serviceType) {}

            @Override
            public void onStartDiscoveryFailed(String serviceType, int errorCode) {
                if (finished.compareAndSet(false, true)) {
                    cleanup.run();
                    mainHandler.post(() -> callback.onResult(null));
                }
            }

            @Override
            public void onStopDiscoveryFailed(String serviceType, int errorCode) {}
        };

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && wifi != null) {
                nsdManager.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, wifi, Runnable::run, holder[0]);
            } else {
                nsdManager.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, holder[0]);
            }
            timeoutHolder[0] = () -> {
                if (finished.compareAndSet(false, true)) {
                    cleanup.run();
                    callback.onResult(null);
                }
            };
            mainHandler.postDelayed(timeoutHolder[0], Math.max(400, timeoutMs));
        } catch (Exception e) {
            Log.w(TAG, "discoverMdns failed: " + e.getMessage());
            if (finished.compareAndSet(false, true)) {
                cleanup.run();
                mainHandler.post(() -> callback.onResult(null));
            }
        }
    }

    public void dispose() {
        unbindNetwork();
        releaseActiveCallback();
        mainHandler.removeCallbacksAndMessages(null);
        try {
            ioExecutor.shutdownNow();
        } catch (Throwable ignored) {
        }
    }
}
