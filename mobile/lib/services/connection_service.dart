import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/connection_mode.dart';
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

/// سرویس مدیریت اتصال چسبنده (Sticky Failover) با حذف پینگ‌های عصبی و تغییر وضعیت لحظه‌ای
class ConnectionService {
  static final ConnectionService _instance = ConnectionService._internal();
  factory ConnectionService() => _instance;
  ConnectionService._internal();

  /// آدرس‌های پیش‌فرض دائمی
  static const String defaultLocalUrl = StorageService.defaultLocalUrl;
  static const String defaultRemoteUrl = StorageService.defaultRemoteUrl;
  static const String defaultDiscoveryUrl = StorageService.defaultDiscoveryUrl;

  /// مهلت دریافت پاسخ برای پردازش فرمان‌های صوتی و درخواست‌های شبکه (۳۰ ثانیه)
  static const Duration receiveTimeout = Duration(seconds: 30);
  Duration get commandReceiveTimeout => receiveTimeout;

  final ValueNotifier<ConnectionMode> modeNotifier =
      ValueNotifier<ConnectionMode>(ConnectionMode.disconnected);

  String _activeBaseUrl = StorageService.defaultLocalUrl;
  String get activeBaseUrl => _activeBaseUrl;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _isChecking = false;
  int _consecutiveFailures = 0;

  /// شروع مانیتورینگ رویدادمحور بر اساس تغییر وضعیت واقعی شبکه اندروید
  void startMonitoring() {
    _connectivitySub?.cancel();
    _checkInitialNetwork();
    unawaited(refreshRemoteUrlFromDiscovery());

    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
      _handleNetworkChange(results);
    });
  }

  void stopMonitoring() {
    _connectivitySub?.cancel();
    _connectivitySub = null;
  }

  Future<void> _checkInitialNetwork() async {
    try {
      final mode = await StorageService.getConnectionMode();
      if (mode == StorageService.modeOffline) {
        final localUrl = await StorageService.getLocalUrl();
        _activeBaseUrl = _cleanUrl(localUrl.isNotEmpty ? localUrl : defaultLocalUrl);
        final ok = await _pingHealth(_activeBaseUrl, const Duration(seconds: 2));
        modeNotifier.value = ok ? ConnectionMode.local : ConnectionMode.disconnected;
        return;
      }
      if (mode == StorageService.modeOnline) {
        await _lockToRemote();
        return;
      }
      final results = await Connectivity().checkConnectivity();
      await _handleNetworkChange(results);
    } catch (_) {
      await checkConnection();
    }
  }

  /// مدیریت هوشمند تغییر شبکه بدون ایجاد تاخیر و بدون چشمک زدن
  Future<void> _handleNetworkChange(List<ConnectivityResult> results) async {
    final mode = await StorageService.getConnectionMode();
    if (mode == StorageService.modeOffline) {
      final localUrl = await StorageService.getLocalUrl();
      _activeBaseUrl = _cleanUrl(localUrl.isNotEmpty ? localUrl : defaultLocalUrl);
      final ok = await _pingHealth(_activeBaseUrl, const Duration(seconds: 2));
      modeNotifier.value = ok ? ConnectionMode.local : ConnectionMode.disconnected;
      return;
    }
    if (mode == StorageService.modeOnline) {
      await _lockToRemote();
      return;
    }

    final hasWifi = results.contains(ConnectivityResult.wifi);
    final hasVpn = results.contains(ConnectivityResult.vpn);
    final hasEthernet = results.contains(ConnectivityResult.ethernet);

    if (hasWifi || hasVpn || hasEthernet) {
      // اگر به وای‌فای یا VPN (یا اترنت) متصل است، حتماً ابتدا تست سلامت لوکال (http://192.168.137.1:8000/health) را با مهلت ۱.۲ ثانیه تست می‌کنیم
      await _checkAndLockLocalOrRemote();
    } else {
      // فقط اگر وای‌فای/VPN خاموش است و صرفاً دیتای موبایل فعال است، مستقیم روی کلودفلر قفل شو
      await _lockToRemote();
    }
  }

  Future<void> _checkAndLockLocalOrRemote() async {
    if (_isChecking) return;
    _isChecking = true;

    try {
      final localUrl = await StorageService.getLocalUrl();
      final targetLocal = localUrl.isNotEmpty ? localUrl : defaultLocalUrl;

      // تست سریع هات‌اسپات/آدرس محلی ذخیره شده با مهلت ۱.۲ ثانیه
      final localSuccess = await _pingHealth(targetLocal, const Duration(milliseconds: 1200));
      if (localSuccess) {
        _activeBaseUrl = _cleanUrl(targetLocal);
        modeNotifier.value = ConnectionMode.local;
        _consecutiveFailures = 0;
        _isChecking = false;
        unawaited(syncGatewayInfo(targetLocal));
        debugPrint('[ConnectionService] قفل چسبنده روی حالت محلی: $_activeBaseUrl');
        return;
      }

      // کشف هوشمند لپ‌تاپ روی وای‌فای خانگی (UDP Broadcast + Subnet /24 Fast Parallel HTTP Probe)
      final discoveredLanUrl = await _discoverLanGateway();
      if (discoveredLanUrl != null) {
        _activeBaseUrl = discoveredLanUrl;
        await StorageService.setLocalUrl(discoveredLanUrl);
        modeNotifier.value = ConnectionMode.local;
        _consecutiveFailures = 0;
        _isChecking = false;
        unawaited(syncGatewayInfo(discoveredLanUrl));
        debugPrint('[ConnectionService] کشف خودکار وای‌فای لوکال: $_activeBaseUrl');
        return;
      }

      // سرور محلی در دسترس نیست؛ قفل روی کلودفلر
      await _lockToRemote();
    } catch (_) {
      await _lockToRemote();
    } finally {
      _isChecking = false;
    }
  }

  Future<void> _lockToRemote() async {
    final remoteUrl = await StorageService.getRemoteUrl();
    final targetRemote = remoteUrl.isNotEmpty ? remoteUrl : defaultRemoteUrl;
    _activeBaseUrl = _cleanUrl(targetRemote);
    modeNotifier.value = ConnectionMode.remote;
    _consecutiveFailures = 0;
    debugPrint('[ConnectionService] قفل چسبنده روی حالت آنلاین (کلودفلر): $_activeBaseUrl');
  }

  /// استعلام سریع آدرس کلودفلر از هاست دیسکاوری (با مهلت ۲ ثانیه) و به‌روزرسانی ریموت
  Future<String?> refreshRemoteUrlFromDiscovery({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final mode = await StorageService.getConnectionMode();
    if (mode == StorageService.modeOffline) {
      debugPrint('[ConnectionService] حالت فقط آفلاین فعال است؛ از استعلام دیسکاوری هاست صرف‌نظر شد.');
      return null;
    }
    try {
      final updatedUrl = await StorageService.refreshRemoteUrlFromDiscovery(timeout: timeout);
      if (updatedUrl != null && updatedUrl.isNotEmpty) {
        final clean = _cleanUrl(updatedUrl);
        debugPrint('[ConnectionService] دریافت موفق آدرس از دیسکاوری هاست: $clean');
        if (modeNotifier.value == ConnectionMode.remote || _activeBaseUrl != defaultLocalUrl || mode == StorageService.modeOnline) {
          _activeBaseUrl = clean;
        }
        return clean;
      }
    } catch (e) {
      debugPrint('[ConnectionService] خطا در استعلام دیسکاوری: $e');
    }
    return null;
  }

  /// سوییچ کاملاً دوطرفه (Bidirectional Failover) با رعایت حالت انتخابی کاربر (Auto / Offline / Online)
  Future<String> handleRequestFailure(String failedUrl) async {
    _consecutiveFailures++;
    final mode = await StorageService.getConnectionMode();
    final localUrl = await StorageService.getLocalUrl();
    final remoteUrl = await StorageService.getRemoteUrl();
    final cleanFailed = _cleanUrl(failedUrl);
    final cleanLocal = _cleanUrl(localUrl.isNotEmpty ? localUrl : defaultLocalUrl);
    final cleanRemote = _cleanUrl(remoteUrl.isNotEmpty ? remoteUrl : defaultRemoteUrl);

    // ۱. اگر در حالت فقط آفلاین باشد: به هیچ وجه سراغ ریموت یا دیسکاوری نمی‌رود
    if (mode == StorageService.modeOffline) {
      debugPrint('[ConnectionService] حالت فقط آفلاین: شکست درخواست محلی ($cleanFailed) -> ماندن منحصراً روی لوکال: $cleanLocal');
      _activeBaseUrl = cleanLocal;
      if (_consecutiveFailures >= 2) {
        modeNotifier.value = ConnectionMode.disconnected;
      }
      return _activeBaseUrl;
    }

    // ۲. اگر در حالت فقط آنلاین باشد: به هیچ وجه سراغ لوکال نمی‌رود و صرفاً دیسکاوری را امتحان می‌کند
    if (mode == StorageService.modeOnline) {
      debugPrint('[ConnectionService] حالت فقط آنلاین: شکست درخواست ریموت ($cleanFailed) -> استعلام از دیسکاوری هاست...');
      try {
        final discoveredUrl = await refreshRemoteUrlFromDiscovery(timeout: const Duration(seconds: 2));
        if (discoveredUrl != null && discoveredUrl.isNotEmpty && discoveredUrl != cleanFailed) {
          _activeBaseUrl = discoveredUrl;
          modeNotifier.value = ConnectionMode.remote;
          return _activeBaseUrl;
        }
      } catch (e) {
        debugPrint('[ConnectionService] خطا در استعلام دیسکاوری: $e');
      }
      _activeBaseUrl = cleanRemote;
      if (_consecutiveFailures >= 2) {
        modeNotifier.value = ConnectionMode.disconnected;
      }
      return _activeBaseUrl;
    }

    // ۳. حالت خودکار (Auto): سوییچ کاملاً هوشمند و دوطرفه
    final isFailedLocal = cleanFailed == cleanLocal;

    // اگر در حالت محلی بود و درخواست واقعی خطا داد، همان لحظه به کلودفلر سوییچ کن
    if (isFailedLocal) {
      debugPrint('[ConnectionService] شکست درخواست محلی ($cleanFailed) -> سوییچ فوری به کلودفلر: $cleanRemote');
      _activeBaseUrl = cleanRemote;
      modeNotifier.value = ConnectionMode.remote;
      return _activeBaseUrl;
    }

    // اگر در حالت ریموت (کلودفلر) بود و با خطای شبکه مواجه شد:
    debugPrint('[ConnectionService] شکست درخواست ریموت ($cleanFailed) -> استعلام آخرین آدرس از دیسکاوری هاست...');
    try {
      final discoveredUrl = await refreshRemoteUrlFromDiscovery(timeout: const Duration(seconds: 2));
      if (discoveredUrl != null && discoveredUrl.isNotEmpty && discoveredUrl != cleanFailed) {
        final isAlive = await _pingHealth(discoveredUrl, const Duration(milliseconds: 1200));
        if (isAlive) {
          debugPrint('[ConnectionService] آدرس جدید از دیسکاوری تایید شد: $discoveredUrl');
          _activeBaseUrl = discoveredUrl;
          modeNotifier.value = ConnectionMode.remote;
          _consecutiveFailures = 0;
          return _activeBaseUrl;
        }
      }
    } catch (e) {
      debugPrint('[ConnectionService] خطا در استعلام دیسکاوری هاست: $e');
    }

    // اگر آدرس دیسکاوری در دسترس نبود یا پاسخی نداد، بلافاصله به آدرس لوکال سوییچ کن
    debugPrint('[ConnectionService] ریموت در دسترس نیست -> سوییچ فوری به سرور محلی: $cleanLocal');
    _activeBaseUrl = cleanLocal;
    modeNotifier.value = ConnectionMode.local;

    if (_consecutiveFailures >= 2) {
      modeNotifier.value = ConnectionMode.disconnected;
    }
    return _activeBaseUrl;
  }

  /// ثبت موفقیت درخواست واقعی جهت بازنشانی شمارنده خطاها
  void recordSuccess() {
    _consecutiveFailures = 0;
  }

  /// اعمال صریح حالت اتصال انتخاب شده توسط کاربر (Auto / Offline / Online)
  Future<void> applyConnectionMode(String mode) async {
    await StorageService.setConnectionMode(mode);
    _consecutiveFailures = 0;

    if (mode == StorageService.modeOffline) {
      final localUrl = await StorageService.getLocalUrl();
      _activeBaseUrl = _cleanUrl(localUrl.isNotEmpty ? localUrl : defaultLocalUrl);
      modeNotifier.value = ConnectionMode.local;
      debugPrint('[ConnectionService] اعمال حالت منحصراً آفلاین: $_activeBaseUrl');
      unawaited(checkConnection());
    } else if (mode == StorageService.modeOnline) {
      final remoteUrl = await StorageService.getRemoteUrl();
      _activeBaseUrl = _cleanUrl(remoteUrl.isNotEmpty ? remoteUrl : defaultRemoteUrl);
      modeNotifier.value = ConnectionMode.remote;
      debugPrint('[ConnectionService] اعمال حالت منحصراً آنلاین: $_activeBaseUrl');
      unawaited(checkConnection());
    } else {
      debugPrint('[ConnectionService] اعمال حالت خودکار (Auto)');
      await checkConnection();
    }
  }

  /// بررسی دستی اتصال در صورت نیاز
  Future<bool> checkConnection() async {
    final mode = await StorageService.getConnectionMode();
    if (mode == StorageService.modeOffline) {
      final localUrl = await StorageService.getLocalUrl();
      final target = localUrl.isNotEmpty ? localUrl : defaultLocalUrl;
      _activeBaseUrl = _cleanUrl(target);
      final ok = await _pingHealth(_activeBaseUrl, const Duration(seconds: 2));
      modeNotifier.value = ok ? ConnectionMode.local : ConnectionMode.disconnected;
      return ok;
    }

    if (mode == StorageService.modeOnline) {
      final remoteUrl = await StorageService.getRemoteUrl();
      final target = remoteUrl.isNotEmpty ? remoteUrl : defaultRemoteUrl;
      _activeBaseUrl = _cleanUrl(target);
      final ok = await _pingHealth(_activeBaseUrl, const Duration(seconds: 4));
      if (!ok) {
        final discovered = await refreshRemoteUrlFromDiscovery();
        if (discovered != null) {
          final okDisc = await _pingHealth(discovered, const Duration(seconds: 3));
          if (okDisc) {
            _activeBaseUrl = discovered;
            modeNotifier.value = ConnectionMode.remote;
            return true;
          }
        }
      }
      modeNotifier.value = ok ? ConnectionMode.remote : ConnectionMode.disconnected;
      return ok;
    }

    try {
      final results = await Connectivity().checkConnectivity();
      await _handleNetworkChange(results);
      return modeNotifier.value != ConnectionMode.disconnected;
    } catch (_) {
      return false;
    }
  }

  /// همگام‌سازی خودکار و بی‌صدا جدیدترین آدرس کلودفلر از سرور محلی
  Future<void> syncGatewayInfo(String localUrl) async {
    try {
      final clean = _cleanUrl(localUrl);
      final uri = Uri.parse('$clean/api/gateway-info');
      final resp = await http.get(uri).timeout(const Duration(seconds: 3));
      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        final newRemoteUrl = data['remote_url']?.toString().trim();
        if (newRemoteUrl != null && (newRemoteUrl.startsWith('http://') || newRemoteUrl.startsWith('https://'))) {
          final savedRemote = await StorageService.getRemoteUrl();
          if (savedRemote != newRemoteUrl) {
            await StorageService.setRemoteUrl(newRemoteUrl);
            debugPrint('[ConnectionService] لینک کلودفلر خودکار همگام‌سازی شد: $newRemoteUrl');
          }
        }
      }
    } catch (_) {}
  }

  /// تست پینگ دستی با محاسبه زمان رفت و برگشت و خواندن وضعیت Gemini و Home Assistant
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
      http.Response resp = await http.get(apiUri).timeout(timeout);
      if (resp.statusCode != 200) {
        resp = await http.get(Uri.parse('$clean/health')).timeout(timeout);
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
            healthSummary =
                'Gemini: ${gemOk ? "آماده" : "کلید ثبت نشده"} · HA ط۱: ${f1 ? "متصل" : "آفلاین"} · HA ط۲: ${f2 ? "متصل" : "آفلاین"}';
          }
        } catch (_) {}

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

  /// تست دسترسی آفلاین (شبکه محلی وای‌فای / هات‌اسپات) با کشف خودکار آی‌پی لپ‌تاپ
  Future<PingResult> pingOffline() async {
    final localUrl = await StorageService.getLocalUrl();
    final candidate = localUrl.isNotEmpty ? localUrl : defaultLocalUrl;
    var res = await pingEndpoint(candidate, timeout: const Duration(milliseconds: 1400));
    if (!res.success) {
      final discovered = await _discoverLanGateway();
      if (discovered != null && discovered != _cleanUrl(candidate)) {
        res = await pingEndpoint(discovered, timeout: const Duration(milliseconds: 1500));
        if (res.success) {
          await StorageService.setLocalUrl(discovered);
          _activeBaseUrl = discovered;
        }
      }
    }
    if (res.success) {
      unawaited(syncGatewayInfo(res.testedUrl ?? candidate));
    }
    return res;
  }

  /// تست دسترسی آنلاین (اینترنت / کلودفلر)
  Future<PingResult> pingOnline({String? overrideRemoteUrl}) async {
    final remoteUrl = overrideRemoteUrl?.trim().isNotEmpty == true
        ? overrideRemoteUrl!.trim()
        : await StorageService.getRemoteUrl();
    final target = remoteUrl.isNotEmpty ? remoteUrl : defaultRemoteUrl;
    return pingEndpoint(target, timeout: const Duration(seconds: 5));
  }

  /// تست اختصاصی اتصال آنلاین
  Future<RemoteTestResult> testRemoteConnection(String remoteUrl) async {
    final trimmed = remoteUrl.trim();
    if (trimmed.isEmpty) {
      return const RemoteTestResult(
        success: false,
        message: 'لطفاً آدرس راه‌دور آنلاین را وارد کنید.',
      );
    }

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
    try {
      final uri = Uri.parse('$clean/health');
      final resp = await http.get(uri).timeout(timeout);
      if (resp.statusCode == 200) return true;

      final apiUri = Uri.parse('$clean/api/health');
      final apiResp = await http.get(apiUri).timeout(timeout);
      return apiResp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// پاکسازی آدرس از پرانتز، براکت، آکولاد، گیومه، فاصله و کاراکترهای اضافی
  static String sanitizeUrl(String url) {
    var s = url.trim();
    s = s.replaceAll(RegExp(r'''[()\[\]{}<>"'`\s]'''), '');
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.isEmpty) return '';
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      s = 'https://$s';
    }
    return s;
  }

  /// کشف هوشمند سرور آوا روی شبکه وای‌فای:
  /// ۱) ارسال UDP Broadcast هم به 255.255.255.255 و هم به Broadcast سابنت گوشی
  /// ۲) اسکن موازی سریع (Fast Parallel HTTP Probe) سابنت /24 روی پورت 8000
  Future<String?> _discoverLanGateway() async {
    final phoneInfo = await _getPhoneWifiIpv4AndPrefix();

    // الف) UDP Broadcast روی Global + Subnet Broadcast
    final udpUrl = await _udpBroadcastDiscover(
      subnetBroadcast: phoneInfo != null ? '${phoneInfo.$2}.255' : null,
      timeout: const Duration(milliseconds: 900),
    );
    if (udpUrl != null) return udpUrl;

    // ب) اسکن موازی سریع سابنت /24 گوشی روی پورت 8000 (مسیر /api/health)
    if (phoneInfo != null) {
      return _fastParallelSubnetProbe(phoneInfo.$2, selfIp: phoneInfo.$1);
    }
    return null;
  }

  Future<(String, String)?> _getPhoneWifiIpv4AndPrefix() async {
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in ifaces) {
        final nameLower = iface.name.toLowerCase();
        if (nameLower.contains('tun') || nameLower.contains('ppp') || nameLower.contains('rmnet')) {
          continue;
        }
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('192.168.') || ip.startsWith('10.') || ip.startsWith('172.')) {
            final parts = ip.split('.');
            if (parts.length == 4) {
              return (ip, '${parts[0]}.${parts[1]}.${parts[2]}');
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _udpBroadcastDiscover({
    String? subnetBroadcast,
    Duration timeout = const Duration(milliseconds: 900),
  }) async {
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      final completer = Completer<String?>();
      final timer = Timer(timeout, () {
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
                timer.cancel();
                completer.complete('http://${dg.address.address}:$port');
              }
            } catch (_) {}
          }
        }
      });

      final msg = utf8.encode('AVA_DISCOVER');
      socket.send(msg, InternetAddress('255.255.255.255'), 8001);
      if (subnetBroadcast != null && subnetBroadcast.isNotEmpty) {
        try {
          socket.send(msg, InternetAddress(subnetBroadcast), 8001);
        } catch (_) {}
      }
      return await completer.future;
    } catch (_) {
      return null;
    } finally {
      socket?.close();
    }
  }

  Future<String?> _fastParallelSubnetProbe(String prefix, {required String selfIp}) async {
    const int batchSize = 64;
    final candidates = <String>[
      for (int i = 1; i <= 254; i++) '$prefix.$i',
    ]..remove(selfIp);

    for (int start = 0; start < candidates.length; start += batchSize) {
      final end = (start + batchSize < candidates.length) ? start + batchSize : candidates.length;
      final batch = candidates.sublist(start, end);
      String? found;
      await Future.wait(
        batch.map((ip) async {
          if (found != null) return;
          final client = HttpClient()..connectionTimeout = const Duration(milliseconds: 600);
          try {
            final req = await client
                .getUrl(Uri.parse('http://$ip:8000/api/health'))
                .timeout(const Duration(milliseconds: 800));
            final resp = await req.close().timeout(const Duration(milliseconds: 800));
            if (resp.statusCode == 200) {
              final body = await resp.transform(utf8.decoder).join().timeout(const Duration(milliseconds: 500));
              if (body.contains('smart-building-voice-gateway')) {
                found ??= 'http://$ip:8000';
              }
            }
          } catch (_) {
          } finally {
            client.close(force: true);
          }
        }),
      );
      if (found != null) return found;
    }
    return null;
  }

  String _cleanUrl(String url) => sanitizeUrl(url);
}
