import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import '../models/connection_mode.dart';
import 'native_network_bridge.dart';
import 'storage_service.dart';

class PingResult {
  final bool success;
  final int latencyMs;
  final String message;
  final int? statusCode;
  final String? testedUrl;
  final String? details;

  const PingResult({
    required this.success,
    required this.latencyMs,
    required this.message,
    this.statusCode,
    this.testedUrl,
    this.details,
  });
}

class RemoteTestResult {
  final bool success;
  final String message;
  final int? statusCode;

  const RemoteTestResult({
    required this.success,
    required this.message,
    this.statusCode,
  });
}

class _LocalDiscoveryHit {
  final String url;
  final String route; // 'cache' | 'mdns' | 'scan'
  final String? houseId;

  const _LocalDiscoveryHit({
    required this.url,
    required this.route,
    this.houseId,
  });
}

/// سرویس مدیریت اتصال چندلایه کاملاً خودکار:
/// لایه ۱ (موازی 1.5s): کش + mDNS (با بایند نیتیو هر سوکت به Wi-Fi برای عبور از VPN گوشی)
/// لایه ۲ (فقط Wi-Fi و فقط در شکست لایه ۱): اسکن موازی /24 + UDP با سوکت‌های بایندشده به Wi-Fi
/// لایه ۳: Fallback به ریموت (با محافظت از WebSocket لوکال باز در برابر unbind)، پرس‌وجوی آخرین آدرس لوکال و تلاش مجدد
/// لایه ۴: چک دوره‌ای پس‌زمینه برای برگشت خودکار از ریموت به لوکال
/// لایه ۵: ثبت کامل مسیر شبکه، اینترفیس، آدرس و خطاها در لاگ و تله‌متری سرور
class ConnectionService {
  static final ConnectionService _instance = ConnectionService._internal();
  factory ConnectionService() => _instance;
  ConnectionService._internal();

  static http.Client _httpClient = _createFreshIoClient();
  static bool _hasTestClient = false;
  final NativeNetworkBridge _nativeNet = NativeNetworkBridge();

  static http.Client _createFreshIoClient() {
    final io = HttpClient()
      ..idleTimeout = Duration.zero
      ..connectionTimeout = const Duration(seconds: 6);
    return IOClient(io);
  }

  static void _resetHttpClientPool() {
    if (_hasTestClient) return;
    try {
      _httpClient.close();
    } catch (_) {}
    _httpClient = _createFreshIoClient();
  }

  @visibleForTesting
  static void setHttpClientForTesting(http.Client client) {
    _httpClient = client;
    _hasTestClient = client is! IOClient;
  }

  Future<List<ConnectivityResult>> _safeCheckConnectivity() async {
    try {
      return await Connectivity().checkConnectivity();
    } catch (_) {
      return const [];
    }
  }

  static const String defaultLocalUrl = StorageService.defaultLocalUrl;
  static const String usbLocalUrl = 'http://127.0.0.1:8000';
  static const String defaultRemoteUrl = StorageService.defaultRemoteUrl;
  static const String defaultDiscoveryUrl = StorageService.defaultDiscoveryUrl;

  static const Duration receiveTimeout = Duration(seconds: 30);
  Duration get commandReceiveTimeout => receiveTimeout;

  final ValueNotifier<ConnectionMode> modeNotifier =
      ValueNotifier<ConnectionMode>(ConnectionMode.disconnected);
  final ValueNotifier<DateTime?> lastSuccessfulPingNotifier =
      ValueNotifier<DateTime?>(null);
  final ValueNotifier<String?> lastRouteNotifier = ValueNotifier<String?>(null);
  final ValueNotifier<int?> lastConnectMsNotifier = ValueNotifier<int?>(null);
  final ValueNotifier<String?> lastNetworkLogNotifier = ValueNotifier<String?>(null);

  final List<String> _networkLogs = [];
  List<String> get recentNetworkLogs => List.unmodifiable(_networkLogs);

  String _activeBaseUrl = StorageService.defaultLocalUrl;
  String get activeBaseUrl => _activeBaseUrl;

  void _setActiveBaseUrl(String url) {
    final clean = _cleanUrl(url);
    _activeBaseUrl = clean;
    unawaited(StorageService.setActiveBaseUrl(clean));
  }

  bool _localWsActive = false;
  bool get isLocalWebSocketActive => _localWsActive;

  Map<String, dynamic>? _pendingFailureTelemetry;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  Timer? _backgroundLocalRecheckTimer;
  DateTime? _lastLocalVerifyAt;
  bool _isChecking = false;

  void _logNetworkEvent(String message) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    final line = '[$ts] $message';
    _networkLogs.add(line);
    if (_networkLogs.length > 50) {
      _networkLogs.removeAt(0);
    }
    lastNetworkLogNotifier.value = line;
    debugPrint('[ConnectionService] $message');
  }

  /// محافظت از بایند Wi-Fi مادامی که WebSocket لوکال (/ws/live) متصل یا در حال اتصال است
  void setLocalWebSocketActive(bool active) {
    if (_localWsActive == active) return;
    _localWsActive = active;
    _logNetworkEvent('Local WebSocket lock=${active ? "LOCKED" : "RELEASED"}');
  }

  static bool isLocalHttpUrl(String url) {
    final clean = url.trim().toLowerCase();
    return clean.startsWith('http://');
  }

  static bool _isPrivateLanHost(String host) {
    final h = host.trim().toLowerCase();
    if (h == '127.0.0.1' || h == 'localhost' || h.endsWith('.local')) return true;
    return isPrivateLanIpv4(h);
  }

  Future<bool> ensureWifiBoundForLocal({int timeoutMs = 1000}) async {
    final bound = await _nativeNet.bindToWifi(timeoutMs: timeoutMs);
    _resetHttpClientPool();
    return bound;
  }

  Future<void> _safeUnbindNetwork({bool force = false, String reason = ''}) async {
    if (_localWsActive && !force) {
      _logNetworkEvent('Skipped unbindNetwork ($reason): local WebSocket is active');
      return;
    }
    await _nativeNet.unbindNetwork();
    _resetHttpClientPool();
  }

  /// ساخت HttpClient تازه پس از بایند قطعی به Wi-Fi (مخصوص WebSocket.connect در dart:io)
  Future<HttpClient> createBoundLocalHttpClient({
    Duration connectionTimeout = const Duration(seconds: 7),
  }) async {
    await ensureWifiBoundForLocal(timeoutMs: 1100);
    return HttpClient()
      ..connectionTimeout = connectionTimeout
      ..idleTimeout = Duration.zero;
  }

  /// ارسال HTTP یکپارچه: برای آدرس‌های لوکال اندروید مستقیماً از Network.openConnection روی سوکت Wi-Fi می‌رود
  Future<http.Response> sendHttpRequest({
    required String baseUrl,
    required String path,
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final cleanBase = _cleanUrl(baseUrl);
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$cleanBase$normalizedPath');
    return _executeUriRequest(
      uri,
      method: method,
      headers: headers,
      body: body,
      timeout: timeout,
    );
  }

  Future<http.Response> _executeUriRequest(
    Uri uri, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final isLocalTarget = uri.scheme == 'http' && _isPrivateLanHost(uri.host);
    if (!_hasTestClient && isLocalTarget && Platform.isAndroid && uri.host != '127.0.0.1') {
      final nativeResp = await _nativeNet.wifiHttpRequest(
        url: uri.toString(),
        method: method,
        headers: headers,
        body: body,
        timeoutMs: timeout.inMilliseconds,
      );
      if (nativeResp != null) {
        if (nativeResp.statusCode > 0) {
          return http.Response.bytes(
            utf8.encode(nativeResp.body),
            nativeResp.statusCode,
          );
        }
        final errText = nativeResp.error.isNotEmpty
            ? nativeResp.error
            : 'Native Wi-Fi socket failed for ${uri.host}:${uri.port}';
        throw SocketException(
          errText,
          osError: OSError(errText, 113),
          address: InternetAddress.tryParse(uri.host),
          port: uri.port,
        );
      }
    }

    if (isLocalTarget && !_hasTestClient) {
      await _nativeNet.bindToWifi(timeoutMs: 800);
      final localClient = _createFreshIoClient();
      try {
        return await _runClientMethod(
          localClient,
          uri,
          method: method,
          headers: headers,
          body: body,
        ).timeout(timeout);
      } on SocketException catch (e) {
        final msg = e.message + (e.osError?.message ?? '');
        if (msg.contains('EPERM') || msg.contains('Operation not permitted') || msg.contains('Binding socket')) {
          _logNetworkEvent('EPERM on bound socket for ${uri.host}; retrying unbound LAN socket');
          await _safeUnbindNetwork(force: true, reason: 'eperm_fallback');
          final fallbackClient = _createFreshIoClient();
          try {
            return await _runClientMethod(
              fallbackClient,
              uri,
              method: method,
              headers: headers,
              body: body,
            ).timeout(timeout);
          } finally {
            fallbackClient.close();
          }
        }
        rethrow;
      } finally {
        localClient.close();
      }
    }

    return await _runClientMethod(
      _httpClient,
      uri,
      method: method,
      headers: headers,
      body: body,
    ).timeout(timeout);
  }

  Future<http.Response> _runClientMethod(
    http.Client client,
    Uri uri, {
    required String method,
    Map<String, String>? headers,
    String? body,
  }) {
    final m = method.toUpperCase();
    if (m == 'POST') {
      return client.post(uri, headers: headers, body: body);
    }
    if (m == 'PUT') {
      return client.put(uri, headers: headers, body: body);
    }
    return client.get(uri, headers: headers);
  }

  void startMonitoring() {
    if (_connectivitySub != null) return;
    _checkInitialNetwork();

    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
      _logNetworkEvent('NetworkCallback تغییر شبکه: $results');
      unawaited(_handleNetworkChange(results));
    });
  }

  void stopMonitoring() {
    _connectivitySub?.cancel();
    _connectivitySub = null;
    _stopBackgroundLocalRecheck();
  }

  void _ensureBackgroundLocalRecheck() {
    if (_backgroundLocalRecheckTimer != null) return;
    _backgroundLocalRecheckTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_backgroundLocalCheckTick()),
    );
  }

  void _stopBackgroundLocalRecheck() {
    _backgroundLocalRecheckTimer?.cancel();
    _backgroundLocalRecheckTimer = null;
  }

  Future<void> _backgroundLocalCheckTick() async {
    if (_isChecking || _localWsActive) return;
    final mode = await StorageService.getConnectionMode();
    if (mode == StorageService.modeOnline) {
      _stopBackgroundLocalRecheck();
      return;
    }
    if (modeNotifier.value == ConnectionMode.local) {
      _stopBackgroundLocalRecheck();
      return;
    }

    final results = await _safeCheckConnectivity();
    final hasWifi = await _hasWifiAvailable(results);
    if (!hasWifi) return;

    final sw = Stopwatch()..start();
    await ensureWifiBoundForLocal(timeoutMs: 900);
    final houseId = await StorageService.getHouseId();
    final hit = await _probeLayer1Local(houseId: houseId);
    if (hit != null) {
      sw.stop();
      _applyLocalSuccess(hit.url, hit.route, sw.elapsedMilliseconds, houseId: hit.houseId ?? houseId);
      _stopBackgroundLocalRecheck();
      _logNetworkEvent('برگشت خودکار از ریموت به لوکال (${hit.route}, ${sw.elapsedMilliseconds}ms): ${hit.url}');
    } else {
      await _safeUnbindNetwork(reason: 'background_recheck_miss');
    }
  }

  Future<bool> _hasWifiAvailable(List<ConnectivityResult> results) async {
    if (results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.ethernet)) {
      return true;
    }
    final nativeWifiIp = await _nativeNet.getWifiIpv4();
    if (nativeWifiIp != null && nativeWifiIp.isNotEmpty) {
      return true;
    }
    final ifaces = await _getLocalPrivateInterfaces();
    return ifaces.isNotEmpty;
  }

  Future<void> _checkInitialNetwork() async {
    try {
      final results = await _safeCheckConnectivity();
      await _handleNetworkChange(results);
    } catch (_) {
      await checkConnection();
    }
  }

  Future<void> _handleNetworkChange(List<ConnectivityResult> results) async {
    final mode = await StorageService.getConnectionMode();
    if (mode == StorageService.modeOnline) {
      _stopBackgroundLocalRecheck();
      await _safeUnbindNetwork(force: true, reason: 'mode_online');
      await _lockToRemote();
      return;
    }

    // اگر WebSocket لوکال باز است، تغییر حالت VPN/شبکه نباید بایند Wi-Fi را آزاد کند
    if (_localWsActive && modeNotifier.value == ConnectionMode.local) {
      await ensureWifiBoundForLocal(timeoutMs: 900);
      return;
    }

    final hasWifi = await _hasWifiAvailable(results);
    if (mode == StorageService.modeOffline) {
      _stopBackgroundLocalRecheck();
      if (!hasWifi) {
        modeNotifier.value = ConnectionMode.disconnected;
        return;
      }
      await _connectLocalOnly();
      return;
    }

    if (hasWifi) {
      await _checkAndLockLocalOrRemote();
    } else {
      await _safeUnbindNetwork(reason: 'no_wifi_in_change');
      await _lockToRemote();
    }
  }

  Future<bool> _connectLocalOnly() async {
    if (_isChecking) return modeNotifier.value == ConnectionMode.local;
    _isChecking = true;
    final sw = Stopwatch()..start();
    try {
      await ensureWifiBoundForLocal(timeoutMs: 1100);
      final houseId = await StorageService.getHouseId();
      final layer1 = await _probeLayer1Local(houseId: houseId);
      if (layer1 != null) {
        sw.stop();
        _applyLocalSuccess(layer1.url, layer1.route, sw.elapsedMilliseconds, houseId: layer1.houseId ?? houseId);
        return true;
      }
      final layer2 = await _probeLayer2WifiScan(houseId: houseId);
      if (layer2 != null) {
        sw.stop();
        _applyLocalSuccess(layer2.url, layer2.route, sw.elapsedMilliseconds, houseId: layer2.houseId ?? houseId);
        return true;
      }
      sw.stop();
      modeNotifier.value = ConnectionMode.disconnected;
      unawaited(recordNetworkFailure(
        stage: 'discover_local_only',
        targetUrl: await StorageService.getLocalUrl(),
        errorDetail: 'Local layer1+layer2 discovery failed in offline mode',
        durationMs: sw.elapsedMilliseconds,
      ));
      return false;
    } finally {
      _isChecking = false;
    }
  }

  void _applyLocalSuccess(String url, String route, int elapsedMs, {String? houseId}) {
    final clean = _cleanUrl(url);
    _setActiveBaseUrl(clean);
    modeNotifier.value = ConnectionMode.local;
    lastSuccessfulPingNotifier.value = DateTime.now();
    lastRouteNotifier.value = route;
    lastConnectMsNotifier.value = elapsedMs;
    _stopBackgroundLocalRecheck();
    unawaited(StorageService.setLocalUrl(clean));
    unawaited(syncGatewayInfo(clean));
    unawaited(_reportConnectionTelemetry(
      baseUrl: clean,
      route: route,
      durationMs: elapsedMs,
      houseId: houseId,
      stage: 'connect',
      success: true,
    ));
    final sec = (elapsedMs / 1000.0).toStringAsFixed(2);
    _logNetworkEvent('Connected via $route in ${sec}s (${elapsedMs}ms) -> $clean');
  }

  static bool _matchesHouseId(Map decoded, String? houseId) {
    if (houseId == null || houseId.isEmpty) return true;
    final targetId = houseId.toLowerCase();
    final respId = (decoded['id'] ?? decoded['house_id'] ?? '').toString().trim().toLowerCase();
    if (respId == targetId) return true;
    final houses = decoded['houses'];
    if (houses is List) {
      for (final h in houses) {
        if (h is Map && (h['house_id'] ?? '').toString().toLowerCase() == targetId) {
          return true;
        }
      }
    }
    return false;
  }

  /// بررسی /api/discover روی یک آدرس و تطبیق اجباری house_id در صورت مشخص بودن
  Future<bool> _verifyDiscoverEndpoint(
    String baseUrl, {
    String? houseId,
    Duration timeout = const Duration(milliseconds: 1400),
  }) async {
    final clean = _cleanUrl(baseUrl);
    if (clean.isEmpty) return false;
    final query = (houseId != null && houseId.isNotEmpty) ? '?house_id=${Uri.encodeQueryComponent(houseId)}' : '';
    try {
      final uri = Uri.parse('$clean/api/discover$query');
      final resp = await _executeUriRequest(uri, timeout: timeout);
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
        if (decoded is Map<String, dynamic> && decoded['type'] == 'ava-gateway') {
          final matched = _matchesHouseId(decoded, houseId);
          if (matched) _lastLocalVerifyAt = DateTime.now();
          return matched;
        }
      }
      if (houseId == null || houseId.isEmpty) {
        return await _pingHealth(clean, timeout);
      }
      return false;
    } catch (e) {
      _logNetworkEvent('Discover miss ($clean): $e');
      return false;
    }
  }

  /// لایه ۱ لوکال (موازی با Timeout ~1.6 ثانیه):
  /// آزمایش هم‌زمان کش (آخرین آدرس موفق) + mDNS + کاندیداهای سریع USB/Hotspot
  Future<_LocalDiscoveryHit?> _probeLayer1Local({String? houseId}) async {
    final savedLocal = await StorageService.getLocalUrl();
    final completer = Completer<_LocalDiscoveryHit?>();

    final tasks = <Future<_LocalDiscoveryHit?> Function()>[
      // 1) Cached local URL (bound to Wi-Fi socket)
      () async {
        final cleanSaved = _cleanUrl(savedLocal);
        if (cleanSaved.isEmpty || !cleanSaved.startsWith('http://')) return null;
        final ok = await _verifyDiscoverEndpoint(
          cleanSaved,
          houseId: houseId,
          timeout: const Duration(milliseconds: 1450),
        );
        return ok ? _LocalDiscoveryHit(url: cleanSaved, route: 'cache', houseId: houseId) : null;
      },
      // 2) Native Android NsdManager mDNS + .local lookup
      () async {
        final mdnsUrl = await _resolveViaMdns(houseId: houseId, timeoutMs: 1400);
        if (mdnsUrl == null) return null;
        final ok = await _verifyDiscoverEndpoint(
          mdnsUrl,
          houseId: houseId,
          timeout: const Duration(milliseconds: 800),
        );
        return ok ? _LocalDiscoveryHit(url: mdnsUrl, route: 'mdns', houseId: houseId) : null;
      },
      // 3) USB ADB reverse fast check
      () async {
        final ok = await _verifyDiscoverEndpoint(
          usbLocalUrl,
          houseId: houseId,
          timeout: const Duration(milliseconds: 350),
        );
        return ok ? _LocalDiscoveryHit(url: usbLocalUrl, route: 'cache', houseId: houseId) : null;
      },
      // 4) Windows Mobile Hotspot fallback
      () async {
        final hotspot = _cleanUrl(defaultLocalUrl);
        if (hotspot == _cleanUrl(savedLocal)) return null;
        final ok = await _verifyDiscoverEndpoint(
          hotspot,
          houseId: houseId,
          timeout: const Duration(milliseconds: 900),
        );
        return ok ? _LocalDiscoveryHit(url: hotspot, route: 'cache', houseId: houseId) : null;
      },
    ];

    int pending = tasks.length;
    void finishOne(_LocalDiscoveryHit? hit) {
      if (hit != null && !completer.isCompleted) {
        completer.complete(hit);
        return;
      }
      pending--;
      if (pending <= 0 && !completer.isCompleted) {
        completer.complete(null);
      }
    }

    for (final fn in tasks) {
      fn().then(finishOne).catchError((_) => finishOne(null));
    }

    return completer.future.timeout(
      const Duration(milliseconds: 1650),
      onTimeout: () => null,
    );
  }

  Future<String?> _resolveViaMdns({String? houseId, int timeoutMs = 1400}) async {
    try {
      final nativeHit = await _nativeNet.discoverMdns(
        targetHouseId: houseId,
        timeoutMs: timeoutMs,
      );
      if (nativeHit != null) {
        return 'http://${nativeHit.host}:${nativeHit.port}';
      }
    } catch (_) {}

    final hostCandidates = <String>[
      if (houseId != null && houseId.isNotEmpty) 'ha-$houseId.local',
      'ava-gateway.local',
    ];
    for (final host in hostCandidates) {
      try {
        final addrs = await InternetAddress.lookup(host, type: InternetAddressType.IPv4)
            .timeout(const Duration(milliseconds: 700));
        if (addrs.isNotEmpty) {
          return 'http://${addrs.first.address}:8000';
        }
      } catch (_) {}
    }
    return null;
  }

  /// لایه ۲ لوکال (فقط وقتی لایه ۱ شکست بخورد و فقط روی Wi-Fi):
  /// اسکن موازی ۱..۲۵۴ با سوکت نیتیو بایندشده به Wi-Fi + UDP broadcast بایندشده
  Future<_LocalDiscoveryHit?> _probeLayer2WifiScan({String? houseId}) async {
    final results = await _safeCheckConnectivity();
    final isWifi = results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.ethernet) ||
        (await _nativeNet.getWifiIpv4()) != null;
    if (!isWifi) return null;

    final localIfaces = await _getAllWifiSubnets();
    for (final iface in localIfaces) {
      if (!_hasTestClient && Platform.isAndroid) {
        final nativeFound = await _nativeNet.wifiSubnetScan(
          subnetPrefix: iface.$2,
          selfIp: iface.$1,
          port: 8000,
          houseId: houseId,
          timeoutMs: 2400,
        );
        if (nativeFound != null && nativeFound.isNotEmpty) {
          return _LocalDiscoveryHit(url: nativeFound, route: 'scan', houseId: houseId);
        }
      }

      final found = await _fastParallelSubnetProbe(
        iface.$2,
        selfIp: iface.$1,
        houseId: houseId,
      );
      if (found != null && found.isNotEmpty) {
        return _LocalDiscoveryHit(url: found, route: 'scan', houseId: houseId);
      }
    }

    // UDP broadcast backup inside Wi-Fi (native Wi-Fi-bound DatagramSocket first)
    final broadcasts = [for (final i in localIfaces) '${i.$2}.255'];
    if (!_hasTestClient && Platform.isAndroid) {
      final nativeUdp = await _nativeNet.wifiUdpDiscover(
        broadcasts: broadcasts,
        port: 8001,
        timeoutMs: 850,
      );
      if (nativeUdp != null &&
          await _verifyDiscoverEndpoint(nativeUdp, houseId: houseId, timeout: const Duration(milliseconds: 650))) {
        return _LocalDiscoveryHit(url: nativeUdp, route: 'scan', houseId: houseId);
      }
    }

    final udpUrl = await _udpBroadcastDiscover(
      subnetBroadcasts: broadcasts,
      selfBindIp: localIfaces.isNotEmpty ? localIfaces.first.$1 : null,
      timeout: const Duration(milliseconds: 700),
    );
    if (udpUrl != null &&
        await _verifyDiscoverEndpoint(udpUrl, houseId: houseId, timeout: const Duration(milliseconds: 600))) {
      return _LocalDiscoveryHit(url: udpUrl, route: 'scan', houseId: houseId);
    }

    return null;
  }

  Future<List<(String, String)>> _getAllWifiSubnets() async {
    final list = <(String, String)>[];
    final seenPrefixes = <String>{};
    final nativeIp = await _nativeNet.getWifiIpv4();
    if (nativeIp != null && isPrivateLanIpv4(nativeIp)) {
      final parts = nativeIp.split('.');
      final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
      seenPrefixes.add(prefix);
      list.add((nativeIp, prefix));
    }
    final fallback = await _getLocalPrivateInterfaces();
    for (final item in fallback) {
      if (seenPrefixes.add(item.$2)) {
        list.add(item);
      }
    }
    return list;
  }

  Future<String> resolveOfflineBaseUrl() async {
    await ensureWifiBoundForLocal(timeoutMs: 1000);
    final houseId = await StorageService.getHouseId();
    final layer1 = await _probeLayer1Local(houseId: houseId);
    if (layer1 != null) {
      await StorageService.setLocalUrl(layer1.url);
      _setActiveBaseUrl(layer1.url);
      return layer1.url;
    }

    final layer2 = await _probeLayer2WifiScan(houseId: houseId);
    if (layer2 != null) {
      await StorageService.setLocalUrl(layer2.url);
      _setActiveBaseUrl(layer2.url);
      return layer2.url;
    }

    final savedLocal = _cleanUrl(await StorageService.getLocalUrl());
    if (savedLocal.isNotEmpty && savedLocal.startsWith('http://')) {
      _setActiveBaseUrl(savedLocal);
      return savedLocal;
    }
    _setActiveBaseUrl(defaultLocalUrl);
    return _activeBaseUrl;
  }

  bool _hasRecentLocalVerify() {
    if (_hasTestClient || modeNotifier.value != ConnectionMode.local) return false;
    final ts = _lastLocalVerifyAt ?? lastSuccessfulPingNotifier.value;
    if (ts == null) return false;
    return DateTime.now().difference(ts) < const Duration(seconds: 4);
  }

  Future<String> resolveBaseUrlForRequest() async {
    final mode = await StorageService.getConnectionMode();
    if (mode == StorageService.modeOffline) {
      if (_hasRecentLocalVerify()) return _activeBaseUrl;
      await ensureWifiBoundForLocal(timeoutMs: 800);
      if (modeNotifier.value == ConnectionMode.local &&
          await _verifyDiscoverEndpoint(
            _activeBaseUrl,
            houseId: await StorageService.getHouseId(),
            timeout: const Duration(milliseconds: 700),
          )) {
        return _activeBaseUrl;
      }
      return resolveOfflineBaseUrl();
    }
    if (mode == StorageService.modeOnline) {
      await _safeUnbindNetwork(force: true, reason: 'resolve_mode_online');
      final remote = await StorageService.getRemoteUrl();
      final clean = _cleanUrl(remote.isNotEmpty ? remote : defaultRemoteUrl);
      _setActiveBaseUrl(clean);
      return clean;
    }
    // تا وقتی لوکال جواب می‌دهد هیچ ترافیکی به ریموت نرود
    if (modeNotifier.value == ConnectionMode.local) {
      if (_hasRecentLocalVerify()) return _activeBaseUrl;
      await ensureWifiBoundForLocal(timeoutMs: 700);
      final houseId = await StorageService.getHouseId();
      if (await _verifyDiscoverEndpoint(
        _activeBaseUrl,
        houseId: houseId,
        timeout: const Duration(milliseconds: 750),
      )) {
        return _activeBaseUrl;
      }
    }
    await checkConnection();
    return _activeBaseUrl;
  }

  Future<void> _checkAndLockLocalOrRemote() async {
    if (_isChecking) return;
    _isChecking = true;
    final sw = Stopwatch()..start();

    try {
      await ensureWifiBoundForLocal(timeoutMs: 1100);
      final houseId = await StorageService.getHouseId();

      // لایه ۱: کش + mDNS هم‌زمان
      final layer1 = await _probeLayer1Local(houseId: houseId);
      if (layer1 != null) {
        sw.stop();
        _applyLocalSuccess(layer1.url, layer1.route, sw.elapsedMilliseconds, houseId: layer1.houseId ?? houseId);
        return;
      }

      // لایه ۲: اسکن موازی سابنت Wi-Fi (فقط پس از شکست لایه ۱ و تطبیق house_id)
      final layer2 = await _probeLayer2WifiScan(houseId: houseId);
      if (layer2 != null) {
        sw.stop();
        _applyLocalSuccess(layer2.url, layer2.route, sw.elapsedMilliseconds, houseId: layer2.houseId ?? houseId);
        return;
      }

      // لایه ۳: هر دو لایه لوکال شکست خورد -> آزادسازی بایند Wi-Fi (اگر WS لوکال باز نیست) و اتصال به ریموت
      await _safeUnbindNetwork(reason: 'local_layers_missed');
      await _lockToRemote(allowRetryLocalFromServerHint: true);
    } catch (e) {
      _logNetworkEvent('checkAndLock error: $e');
      await _safeUnbindNetwork(reason: 'checkAndLock_exception');
      await _lockToRemote();
    } finally {
      _isChecking = false;
    }
  }

  Future<void> _lockToRemote({bool allowRetryLocalFromServerHint = false}) async {
    final sw = Stopwatch()..start();
    final remoteUrl = await StorageService.getRemoteUrl();
    var targetRemote = _cleanUrl(remoteUrl.isNotEmpty ? remoteUrl : defaultRemoteUrl);
    var ok = await _pingHealth(targetRemote, const Duration(seconds: 3));

    if (!ok) {
      final discovered = await refreshRemoteUrlFromDiscovery(timeout: const Duration(seconds: 5));
      if (discovered != null && discovered.isNotEmpty && discovered != targetRemote) {
        if (await _pingHealth(discovered, const Duration(seconds: 3))) {
          targetRemote = discovered;
          ok = true;
        }
      }
    }

    _setActiveBaseUrl(targetRemote);
    if (ok) {
      if (allowRetryLocalFromServerHint) {
        final hintedLocal = await _fetchLatestLocalHintFromRemote(targetRemote);
        if (hintedLocal != null && hintedLocal.isNotEmpty) {
          await StorageService.setLocalUrl(hintedLocal);
          final results = await _safeCheckConnectivity();
          if (await _hasWifiAvailable(results)) {
            await ensureWifiBoundForLocal(timeoutMs: 900);
            final houseId = await StorageService.getHouseId();
            if (await _verifyDiscoverEndpoint(
              hintedLocal,
              houseId: houseId,
              timeout: const Duration(milliseconds: 1200),
            )) {
              sw.stop();
              _applyLocalSuccess(hintedLocal, 'cache', sw.elapsedMilliseconds, houseId: houseId);
              return;
            }
            await _safeUnbindNetwork(reason: 'hinted_local_miss');
          }
        }
      }

      sw.stop();
      modeNotifier.value = ConnectionMode.remote;
      lastSuccessfulPingNotifier.value = DateTime.now();
      lastRouteNotifier.value = 'remote';
      lastConnectMsNotifier.value = sw.elapsedMilliseconds;
      final mode = await StorageService.getConnectionMode();
      if (mode != StorageService.modeOnline) {
        _ensureBackgroundLocalRecheck();
      }
      unawaited(_reportConnectionTelemetry(
        baseUrl: targetRemote,
        route: 'remote',
        durationMs: sw.elapsedMilliseconds,
        stage: 'connect',
        success: true,
      ));
      final sec = (sw.elapsedMilliseconds / 1000.0).toStringAsFixed(2);
      _logNetworkEvent('Connected via remote in ${sec}s (${sw.elapsedMilliseconds}ms) -> $_activeBaseUrl');
    } else {
      modeNotifier.value = ConnectionMode.disconnected;
      _logNetworkEvent('سرور محلی و آنلاین در دسترس نیستند -> قطع ارتباط');
    }
  }

  Future<String?> _fetchLatestLocalHintFromRemote(String remoteBase) async {
    try {
      final token = await StorageService.getToken();
      if (token == null || token.trim().isEmpty) return null;
      final houseId = await StorageService.getHouseId();
      final resp = await _executeUriRequest(
        Uri.parse('$remoteBase/api/houses/discovery'),
        headers: {'Authorization': 'Bearer ${token.trim()}'},
        timeout: const Duration(seconds: 4),
      );
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      if (decoded['houses'] is List && houseId != null) {
        for (final h in (decoded['houses'] as List)) {
          if (h is Map && (h['house_id'] ?? '').toString().toLowerCase() == houseId) {
            final u = h['local_url']?.toString().trim() ?? '';
            if (u.startsWith('http://')) return _cleanUrl(u);
          }
        }
      }
      final fallback = decoded['local_url']?.toString().trim() ?? '';
      return fallback.startsWith('http://') ? _cleanUrl(fallback) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> recordNetworkFailure({
    required String stage,
    required String targetUrl,
    required String errorDetail,
    int? durationMs,
  }) async {
    final diag = await _nativeNet.getNetworkDiagnostics();
    final iface = diag != null
        ? (diag.wifiInterface.isNotEmpty ? diag.wifiInterface : (diag.vpnActive ? 'vpn' : 'unknown'))
        : 'dart';
    final clientIp = diag?.wifiIpv4 ?? '';
    _logNetworkEvent('PathError [$stage] target=$targetUrl iface=$iface ip=$clientIp vpn=${diag?.vpnActive} bound=${diag?.boundToWifi} err=$errorDetail');

    final payload = <String, dynamic>{
      'house_id': await StorageService.getHouseId() ?? 'floor1',
      'route': isLocalHttpUrl(targetUrl) ? 'local' : 'remote',
      'duration_ms': durationMs,
      'local_url': isLocalHttpUrl(targetUrl) ? targetUrl : '',
      'interface_name': iface,
      'client_ip': clientIp,
      'target_url': targetUrl,
      'vpn_active': diag?.vpnActive,
      'bound_to_wifi': diag?.boundToWifi ?? _nativeNet.isBoundToWifi,
      'stage': stage,
      'error_detail': errorDetail,
      'success': false,
    };
    _pendingFailureTelemetry = payload;
    if (_activeBaseUrl.isNotEmpty && modeNotifier.value != ConnectionMode.disconnected) {
      await _sendRawTelemetry(_activeBaseUrl, payload);
    }
  }

  Future<void> _sendRawTelemetry(String baseUrl, Map<String, dynamic> payload) async {
    try {
      final token = await StorageService.getToken();
      if (token == null || token.trim().isEmpty) return;
      final cleanBase = _cleanUrl(baseUrl);
      if (cleanBase.isEmpty) return;
      final resp = await _executeUriRequest(
        Uri.parse('$cleanBase/api/telemetry/connection'),
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${token.trim()}',
        },
        body: jsonEncode(payload),
        timeout: const Duration(seconds: 3),
      );
      if (resp.statusCode == 200 && identical(payload, _pendingFailureTelemetry)) {
        _pendingFailureTelemetry = null;
      }
    } catch (_) {}
  }

  Future<void> _reportConnectionTelemetry({
    required String baseUrl,
    required String route,
    required int durationMs,
    String? houseId,
    String stage = 'connect',
    String errorDetail = '',
    bool success = true,
  }) async {
    try {
      final token = await StorageService.getToken();
      if (token == null || token.trim().isEmpty) return;
      final resolvedHouseId = houseId ?? await StorageService.getHouseId() ?? 'floor1';
      final diag = await _nativeNet.getNetworkDiagnostics();
      final iface = diag != null
          ? (route == 'remote'
              ? (diag.vpnActive ? 'cellular_or_wifi+vpn' : 'internet')
              : (diag.wifiInterface.isNotEmpty ? diag.wifiInterface : 'wifi'))
          : 'dart';
      final payload = <String, dynamic>{
        'house_id': resolvedHouseId,
        'route': route,
        'duration_ms': durationMs,
        'local_url': baseUrl.startsWith('http://') ? baseUrl : '',
        'interface_name': iface,
        'client_ip': diag?.wifiIpv4 ?? '',
        'target_url': _cleanUrl(baseUrl),
        'vpn_active': diag?.vpnActive,
        'bound_to_wifi': diag?.boundToWifi ?? _nativeNet.isBoundToWifi,
        'stage': stage,
        'error_detail': errorDetail,
        'success': success,
      };
      await _sendRawTelemetry(baseUrl, payload);
      if (_pendingFailureTelemetry != null) {
        final pending = _pendingFailureTelemetry!;
        _pendingFailureTelemetry = null;
        await _sendRawTelemetry(baseUrl, pending);
      }
    } catch (_) {}
  }

  Future<DiscoveryResult> fetchRemoteUrlFromDiscovery({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final result = await StorageService.fetchRemoteUrlFromDiscovery(timeout: timeout);
    if (result.success && result.url != null && result.url!.isNotEmpty) {
      final clean = _cleanUrl(result.url!);
      final mode = await StorageService.getConnectionMode();
      _logNetworkEvent('دریافت موفق آدرس از دیسکاوری هاست: $clean');
      if (mode != StorageService.modeOffline &&
          (modeNotifier.value == ConnectionMode.remote ||
              _activeBaseUrl != defaultLocalUrl ||
              mode == StorageService.modeOnline)) {
        _setActiveBaseUrl(clean);
      }
      return DiscoveryResult(
        success: true,
        url: clean,
        statusCode: result.statusCode,
        message: result.message,
      );
    }
    _logNetworkEvent('خطا در استعلام دیسکاوری: ${result.message}');
    return result;
  }

  Future<String?> refreshRemoteUrlFromDiscovery({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final mode = await StorageService.getConnectionMode();
    if (mode == StorageService.modeOffline) {
      return null;
    }
    final res = await fetchRemoteUrlFromDiscovery(timeout: timeout);
    return res.success ? res.url : null;
  }

  /// با هر خطای اتصال، کل روند بازیابی (لایه ۱ -> لایه ۲ -> ریموت با رعایت حالت کاربر و قفل WS لوکال) اجرا می‌شود
  Future<String> handleRequestFailure(String failedUrl) async {
    final mode = await StorageService.getConnectionMode();
    final cleanFailed = _cleanUrl(failedUrl);

    if (mode == StorageService.modeOffline) {
      await _connectLocalOnly();
      return _activeBaseUrl;
    }

    if (mode == StorageService.modeOnline) {
      await _safeUnbindNetwork(force: true, reason: 'failover_mode_online');
      await _lockToRemote();
      return _activeBaseUrl;
    }

    final results = await _safeCheckConnectivity();
    if (await _hasWifiAvailable(results)) {
      await _checkAndLockLocalOrRemote();
      if (_activeBaseUrl != cleanFailed || modeNotifier.value != ConnectionMode.disconnected) {
        return _activeBaseUrl;
      }
    }

    await _safeUnbindNetwork(reason: 'failover_to_remote');
    await _lockToRemote();
    return _activeBaseUrl;
  }

  void recordSuccess() {
    lastSuccessfulPingNotifier.value = DateTime.now();
  }

  Future<void> applyConnectionMode(String mode) async {
    await StorageService.setConnectionMode(mode);
    modeNotifier.value = ConnectionMode.disconnected;
    await checkConnection();
  }

  Future<bool> checkConnection() async {
    final mode = await StorageService.getConnectionMode();
    if (mode == StorageService.modeOffline) {
      return _connectLocalOnly();
    }

    if (mode == StorageService.modeOnline) {
      _stopBackgroundLocalRecheck();
      await _safeUnbindNetwork(force: true, reason: 'check_mode_online');
      await _lockToRemote();
      return modeNotifier.value == ConnectionMode.remote;
    }

    try {
      final results = await _safeCheckConnectivity();
      await _handleNetworkChange(results);
      return modeNotifier.value != ConnectionMode.disconnected;
    } catch (_) {
      return false;
    }
  }

  Future<void> syncGatewayInfo(String localUrl) async {
    try {
      final clean = _cleanUrl(localUrl);
      final resp = await _executeUriRequest(
        Uri.parse('$clean/api/gateway-info'),
        timeout: const Duration(seconds: 3),
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        final newRemoteUrl = data['remote_url']?.toString().trim();
        if (newRemoteUrl != null && (newRemoteUrl.startsWith('http://') || newRemoteUrl.startsWith('https://'))) {
          final savedRemote = await StorageService.getRemoteUrl();
          if (savedRemote != newRemoteUrl) {
            await StorageService.setRemoteUrl(newRemoteUrl);
            _logNetworkEvent('لینک کلودفلر خودکار همگام‌سازی شد: $newRemoteUrl');
          }
        }
      }
    } catch (_) {}
  }

  Future<PingResult> pingEndpoint(String baseUrl, {Duration timeout = const Duration(seconds: 4)}) async {
    final clean = _cleanUrl(baseUrl);
    if (clean.isEmpty) {
      return const PingResult(
        success: false,
        latencyMs: 0,
        message: 'آدرس وارد نشده است.',
      );
    }

    final stopwatch = Stopwatch()..start();
    try {
      final apiUri = Uri.parse('$clean/api/health');
      http.Response resp = await _executeUriRequest(apiUri, timeout: timeout);
      if (resp.statusCode != 200) {
        resp = await _executeUriRequest(Uri.parse('$clean/health'), timeout: timeout);
      }
      stopwatch.stop();

      if (resp.statusCode == 200) {
        String? healthSummary;
        try {
          final jsonMap = jsonDecode(utf8.decode(resp.bodyBytes));
          if (jsonMap is Map<String, dynamic>) {
            final gemOk = jsonMap['gemini_configured'] == true;
            final f1 = jsonMap['ha_floor1'] is Map ? (jsonMap['ha_floor1']['online'] == true) : false;
            final f2 = jsonMap['ha_floor2'] is Map ? (jsonMap['ha_floor2']['online'] == true) : false;
            final routeMode = jsonMap['gemini_route_mode']?.toString() ?? '';
            final routeLabel = routeMode.isNotEmpty ? ' · مسیر: $routeMode' : '';
            healthSummary =
                'Gemini: ${gemOk ? "آماده" : "کلید ثبت نشده"} · HA ط۱: ${f1 ? "متصل" : "آفلاین"} · HA ط۲: ${f2 ? "متصل" : "آفلاین"}$routeLabel';
          }
        } catch (_) {}

        lastSuccessfulPingNotifier.value = DateTime.now();
        return PingResult(
          success: true,
          latencyMs: stopwatch.elapsedMilliseconds,
          message: 'پاسخ موفق (${stopwatch.elapsedMilliseconds} ms)',
          statusCode: 200,
          testedUrl: clean,
          details: healthSummary,
        );
      }

      return PingResult(
        success: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        message: 'خطای سرور: HTTP ${resp.statusCode}',
        statusCode: resp.statusCode,
        testedUrl: clean,
      );
    } on TimeoutException {
      stopwatch.stop();
      return PingResult(
        success: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        message: 'خطای مهلت زمانی (Timeout)',
        testedUrl: clean,
      );
    } on SocketException catch (e) {
      stopwatch.stop();
      return PingResult(
        success: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        message: 'خطای شبکه: ${e.message}',
        testedUrl: clean,
      );
    } catch (e) {
      stopwatch.stop();
      return PingResult(
        success: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        message: 'خطا در ارتباط: ${e.toString().replaceAll("Exception: ", "")}',
        testedUrl: clean,
      );
    }
  }

  Future<PingResult> pingOffline() async {
    await ensureWifiBoundForLocal(timeoutMs: 1000);
    final candidate = await resolveOfflineBaseUrl();
    var res = await pingEndpoint(candidate, timeout: const Duration(milliseconds: 1400));
    if (!res.success) {
      final houseId = await StorageService.getHouseId();
      final hit = await _probeLayer2WifiScan(houseId: houseId);
      if (hit != null && hit.url != _cleanUrl(candidate)) {
        res = await pingEndpoint(hit.url, timeout: const Duration(milliseconds: 1500));
        if (res.success) {
          await StorageService.setLocalUrl(hit.url);
          _setActiveBaseUrl(hit.url);
        }
      }
    }
    if (res.success) {
      unawaited(syncGatewayInfo(res.testedUrl ?? candidate));
    }
    return res;
  }

  Future<PingResult> pingOnline({String? overrideRemoteUrl}) async {
    await _safeUnbindNetwork(reason: 'ping_online');
    final hasOverride = overrideRemoteUrl?.trim().isNotEmpty == true;
    final remoteUrl = hasOverride ? overrideRemoteUrl!.trim() : await StorageService.getRemoteUrl();
    final target = remoteUrl.isNotEmpty ? remoteUrl : defaultRemoteUrl;
    var res = await pingEndpoint(target, timeout: const Duration(seconds: 5));
    if (!res.success && !hasOverride) {
      final disc = await fetchRemoteUrlFromDiscovery(timeout: const Duration(seconds: 6));
      if (disc.success && disc.url != null && disc.url != _cleanUrl(target)) {
        res = await pingEndpoint(disc.url!, timeout: const Duration(seconds: 5));
        if (res.success) {
          _setActiveBaseUrl(disc.url!);
        }
      }
    }
    return res;
  }

  Future<RemoteTestResult> testRemoteConnection(String remoteUrl) async {
    final trimmed = remoteUrl.trim();
    if (trimmed.isEmpty) {
      return const RemoteTestResult(
        success: false,
        message: 'لطفاً آدرس راه‌دور آنلاین را وارد کنید.',
      );
    }

    await _safeUnbindNetwork(reason: 'test_remote_connection');
    final ping = await pingEndpoint(trimmed, timeout: const Duration(seconds: 5));
    if (ping.success) {
      final urlPart = ping.testedUrl != null ? '\nآدرس: ${ping.testedUrl}' : '';
      final detailPart = ping.details != null ? '\n${ping.details}' : '';
      return RemoteTestResult(
        success: true,
        message: '✅ اتصال آنلاین برقرار و تایید شد (${ping.latencyMs} ms)$urlPart$detailPart',
        statusCode: ping.statusCode,
      );
    } else {
      final urlPart = ping.testedUrl != null ? '\nآدرس: ${ping.testedUrl}' : '';
      return RemoteTestResult(
        success: false,
        message: '❌ عدم برقراری ارتباط آنلاین: ${ping.message}$urlPart',
        statusCode: ping.statusCode,
      );
    }
  }

  Future<bool> _pingHealth(String baseUrl, Duration timeout) async {
    final clean = _cleanUrl(baseUrl);
    if (clean.isEmpty) return false;
    try {
      final apiUri = Uri.parse('$clean/api/health');
      final apiResp = await _executeUriRequest(apiUri, timeout: timeout);
      if (apiResp.statusCode == 200) {
        lastSuccessfulPingNotifier.value = DateTime.now();
        return true;
      }

      final uri = Uri.parse('$clean/health');
      final resp = await _executeUriRequest(uri, timeout: timeout);
      if (resp.statusCode == 200) {
        lastSuccessfulPingNotifier.value = DateTime.now();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static String sanitizeUrl(String url) {
    var s = url.trim();
    s = s.split('#').first;
    s = s.replaceAll(RegExp(r'''[()\[\]{}<>"'`#\s]'''), '');
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.isEmpty) return '';
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      s = 'https://$s';
    }
    return s;
  }

  @visibleForTesting
  static bool isPrivateLanIpv4(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final octets = <int>[];
    for (final p in parts) {
      final val = int.tryParse(p);
      if (val == null || val < 0 || val > 255) return false;
      octets.add(val);
    }
    final a = octets[0];
    final b = octets[1];
    if (a == 10) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    return false;
  }

  Future<List<(String, String)>> _getLocalPrivateInterfaces() async {
    final preferred = <(String, String)>[];
    final secondary = <(String, String)>[];
    final seenPrefixes = <String>{};

    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in ifaces) {
        final nameLower = iface.name.toLowerCase();
        if (nameLower.contains('tun') ||
            nameLower.contains('tap') ||
            nameLower.contains('ppp') ||
            nameLower.contains('rmnet') ||
            nameLower.contains('ccmni') ||
            nameLower.contains('pdp') ||
            nameLower.contains('clat') ||
            nameLower.contains('v4-') ||
            nameLower.contains('wg') ||
            nameLower.contains('ipsec') ||
            nameLower.contains('dummy') ||
            nameLower.contains('sit') ||
            nameLower == 'lo') {
          continue;
        }
        final isWifiOrHotspot = nameLower.contains('wlan') ||
            nameLower.contains('wifi') ||
            nameLower.contains('ap') ||
            nameLower.contains('swlan') ||
            nameLower.contains('softap');
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (!isPrivateLanIpv4(ip)) continue;
          final parts = ip.split('.');
          final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
          if (seenPrefixes.add(prefix)) {
            if (isWifiOrHotspot) {
              preferred.add((ip, prefix));
            } else {
              secondary.add((ip, prefix));
            }
          }
        }
      }
    } catch (_) {}

    return [...preferred, ...secondary];
  }

  Future<String?> _udpBroadcastDiscover({
    List<String> subnetBroadcasts = const [],
    String? selfBindIp,
    Duration timeout = const Duration(milliseconds: 700),
  }) async {
    RawDatagramSocket? socket;
    Timer? timer;
    Timer? retryTimer;
    try {
      final bindAddr = (selfBindIp != null && isPrivateLanIpv4(selfBindIp))
          ? InternetAddress(selfBindIp)
          : InternetAddress.anyIPv4;
      socket = await RawDatagramSocket.bind(bindAddr, 0);
      socket.broadcastEnabled = true;
      final completer = Completer<String?>();
      timer = Timer(timeout, () {
        if (!completer.isCompleted) completer.complete(null);
      });

      socket.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final dg = socket?.receive();
          if (dg != null && !completer.isCompleted) {
            try {
              final text = utf8.decode(dg.data);
              final decoded = jsonDecode(text);
              if (decoded is Map && decoded['service'] == 'ava-gateway') {
                final port = decoded['port'] ?? 8000;
                timer?.cancel();
                completer.complete('http://${dg.address.address}:$port');
              }
            } catch (_) {}
          }
        }
      });

      final msg = utf8.encode('AVA_DISCOVER');
      void sendAll() {
        try {
          socket?.send(msg, InternetAddress('255.255.255.255'), 8001);
        } catch (_) {}
        for (final bcast in subnetBroadcasts) {
          if (bcast.isEmpty) continue;
          try {
            socket?.send(msg, InternetAddress(bcast), 8001);
          } catch (_) {}
        }
        try {
          socket?.send(msg, InternetAddress('192.168.137.1'), 8001);
        } catch (_) {}
      }

      sendAll();
      retryTimer = Timer(const Duration(milliseconds: 160), () {
        if (!completer.isCompleted) sendAll();
      });
      return await completer.future;
    } catch (_) {
      return null;
    } finally {
      retryTimer?.cancel();
      timer?.cancel();
      socket?.close();
    }
  }

  /// اسکن موازی ۱..۲۵۴ با دسته‌های محدود و Timeout 700ms برای هر آدرس روی /api/discover و تطبیق اجباری house_id
  Future<String?> _fastParallelSubnetProbe(
    String prefix, {
    required String selfIp,
    String? houseId,
  }) async {
    final candidates = <String>[
      for (int i = 1; i <= 254; i++) '$prefix.$i',
    ]..remove(selfIp);

    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 700)
      ..idleTimeout = Duration.zero;

    final query = (houseId != null && houseId.isNotEmpty)
        ? '?house_id=${Uri.encodeQueryComponent(houseId)}'
        : '';

    Future<String?> probeIp(String ip) async {
      try {
        final req = await client
            .getUrl(Uri.parse('http://$ip:8000/api/discover$query'))
            .timeout(const Duration(milliseconds: 700));
        final resp = await req.close().timeout(const Duration(milliseconds: 700));
        if (resp.statusCode == 200) {
          final body = await resp.transform(utf8.decoder).join().timeout(const Duration(milliseconds: 400));
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['type'] == 'ava-gateway' && _matchesHouseId(decoded, houseId)) {
            return 'http://$ip:8000';
          }
        }
      } catch (_) {}
      return null;
    }

    try {
      const batchSize = 36;
      final deadline = DateTime.now().add(const Duration(milliseconds: 1800));
      for (int i = 0; i < candidates.length; i += batchSize) {
        if (DateTime.now().isAfter(deadline)) break;
        final batch = candidates.sublist(i, (i + batchSize).clamp(0, candidates.length));
        final results = await Future.wait(batch.map(probeIp));
        for (final hit in results) {
          if (hit != null) return hit;
        }
      }
      return null;
    } finally {
      client.close(force: true);
    }
  }

  String _cleanUrl(String url) => sanitizeUrl(url);
}
