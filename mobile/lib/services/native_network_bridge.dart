import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class MdnsResolveResult {
  final String host;
  final int port;
  final String? houseId;

  const MdnsResolveResult({
    required this.host,
    required this.port,
    this.houseId,
  });
}

class NativeNetworkDiagnostics {
  final bool wifiConnected;
  final String wifiIpv4;
  final String wifiInterface;
  final bool vpnActive;
  final bool boundToWifi;
  final bool lockToWifi;

  const NativeNetworkDiagnostics({
    required this.wifiConnected,
    required this.wifiIpv4,
    required this.wifiInterface,
    required this.vpnActive,
    required this.boundToWifi,
    required this.lockToWifi,
  });

  String get summary =>
      'wifi=$wifiConnected(${wifiInterface.isNotEmpty ? wifiInterface : "-"}:$wifiIpv4) vpn=$vpnActive bound=$boundToWifi';
}

class WifiHttpResponse {
  final bool ok;
  final int statusCode;
  final String body;
  final String error;
  final String wifiIpv4;
  final bool vpnActive;

  const WifiHttpResponse({
    required this.ok,
    required this.statusCode,
    required this.body,
    required this.error,
    required this.wifiIpv4,
    required this.vpnActive,
  });
}

/// پل ارتباطی نیتیو اندروید برای:
/// ۱) بایند کردن فرآیند و هر سوکت منفرد به رابط Wi-Fi (عبور قطعی از VPN گوشی)
/// ۲) درخواست HTTP مستقیم روی سوکت Wi-Fi (`Network.openConnection`)
/// ۳) اسکن سابنت و کشف UDP/mDNS روی سوکت بایندشده به Wi-Fi
class NativeNetworkBridge {
  static final NativeNetworkBridge _instance = NativeNetworkBridge._internal();
  factory NativeNetworkBridge() => _instance;
  NativeNetworkBridge._internal();

  static const MethodChannel _channel = MethodChannel('com.smartbuilding.ava/network');

  bool _isBoundToWifi = false;
  bool get isBoundToWifi => _isBoundToWifi;

  Future<bool> bindToWifi({int timeoutMs = 1200}) async {
    try {
      final res = await _channel.invokeMethod<bool>('bindToWifi', {'timeoutMs': timeoutMs});
      _isBoundToWifi = res ?? false;
      return _isBoundToWifi;
    } catch (e) {
      debugPrint('[NativeNetworkBridge] bindToWifi fallback: $e');
      return false;
    }
  }

  Future<void> unbindNetwork() async {
    _isBoundToWifi = false;
    try {
      await _channel.invokeMethod('unbindNetwork');
    } catch (e) {
      debugPrint('[NativeNetworkBridge] unbindNetwork fallback: $e');
    }
  }

  Future<String?> getWifiIpv4() async {
    try {
      final ip = await _channel.invokeMethod<String>('getWifiIpv4');
      if (ip != null && ip.trim().isNotEmpty) {
        return ip.trim();
      }
    } catch (e) {
      debugPrint('[NativeNetworkBridge] getWifiIpv4 fallback: $e');
    }
    return null;
  }

  Future<NativeNetworkDiagnostics?> getNetworkDiagnostics() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getNetworkDiagnostics');
      if (res == null) return null;
      final diag = NativeNetworkDiagnostics(
        wifiConnected: res['wifiConnected'] == true,
        wifiIpv4: res['wifiIpv4']?.toString().trim() ?? '',
        wifiInterface: res['wifiInterface']?.toString().trim() ?? '',
        vpnActive: res['vpnActive'] == true,
        boundToWifi: res['boundToWifi'] == true,
        lockToWifi: res['lockToWifi'] == true,
      );
      _isBoundToWifi = diag.boundToWifi;
      return diag;
    } catch (_) {
      return null;
    }
  }

  Future<WifiHttpResponse?> wifiHttpRequest({
    required String url,
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
    int timeoutMs = 1500,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('wifiHttpRequest', {
        'url': url,
        'method': method,
        'headers': headers,
        'body': body,
        'timeoutMs': timeoutMs,
      });
      if (res == null) return null;
      return WifiHttpResponse(
        ok: res['ok'] == true,
        statusCode: (res['statusCode'] is int) ? res['statusCode'] as int : 0,
        body: res['body']?.toString() ?? '',
        error: res['error']?.toString() ?? '',
        wifiIpv4: res['wifiIpv4']?.toString() ?? '',
        vpnActive: res['vpnActive'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> wifiSubnetScan({
    required String subnetPrefix,
    required String selfIp,
    int port = 8000,
    String? houseId,
    int timeoutMs = 2200,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('wifiSubnetScan', {
        'subnetPrefix': subnetPrefix,
        'selfIp': selfIp,
        'port': port,
        'houseId': houseId ?? '',
        'timeoutMs': timeoutMs,
      });
      final url = res?['url']?.toString().trim();
      return (url != null && url.isNotEmpty) ? url : null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> wifiUdpDiscover({
    List<String> broadcasts = const [],
    int port = 8001,
    int timeoutMs = 800,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('wifiUdpDiscover', {
        'broadcasts': broadcasts,
        'port': port,
        'timeoutMs': timeoutMs,
      });
      final url = res?['url']?.toString().trim();
      return (url != null && url.isNotEmpty) ? url : null;
    } catch (_) {
      return null;
    }
  }

  Future<MdnsResolveResult?> discoverMdns({
    String? targetHouseId,
    int timeoutMs = 1400,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('discoverMdns', {
        'houseId': targetHouseId ?? '',
        'timeoutMs': timeoutMs,
      });
      if (res == null) return null;
      final host = res['host']?.toString().trim() ?? '';
      final port = res['port'] is int
          ? res['port'] as int
          : int.tryParse(res['port']?.toString() ?? '') ?? 8000;
      if (host.isEmpty) return null;
      return MdnsResolveResult(
        host: host,
        port: port,
        houseId: res['houseId']?.toString(),
      );
    } catch (e) {
      debugPrint('[NativeNetworkBridge] discoverMdns fallback: $e');
      return null;
    }
  }
}
