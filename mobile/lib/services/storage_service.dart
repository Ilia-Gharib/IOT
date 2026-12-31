import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/auth_user.dart';

class DiscoveryResult {
  final bool success;
  final String? url;
  final String message;
  final int? statusCode;

  const DiscoveryResult({
    required this.success,
    required this.message,
    this.url,
    this.statusCode,
  });
}

class StorageService {
  static final http.Client _httpClient = http.Client();
  static const String _keyLocalUrl = 'local_gateway_url';
  static const String _keyRemoteUrl = 'remote_gateway_url';
  static const String _keyDiscoveryUrl = 'discovery_gateway_url';
  static const String _keyToken = 'auth_token';
  static const String _keyUserJson = 'auth_user_json';
  static const String _keyLastUsername = 'last_username';
  static const String _keyUserFloor = 'user_floor';
  static const String _keyHouseId = 'user_house_id';
  static const String _keyConnectionMode = 'network_connection_mode';
  static const String _keyWakeWordEnabled = 'wake_word_ava_enabled';
  static const String _keyShowTranscriptText = 'show_transcript_text';
  static const String _keyActiveBaseUrl = 'active_base_url';

  static final ValueNotifier<bool> wakeWordEnabledNotifier = ValueNotifier<bool>(true);
  static final ValueNotifier<bool> showTranscriptTextNotifier = ValueNotifier<bool>(true);

  static const String modeAuto = 'auto';
  static const String modeOffline = 'offline';
  static const String modeOnline = 'online';

  static const String defaultLocalUrl = 'http://192.168.137.1:8000';
  static const String defaultRemoteUrl = 'https://fossil-walker-leaf-authentic.trycloudflare.com';
  static const String defaultDiscoveryUrl = 'https://expo.loxssaz.ir/ava-gateway.php';

  static Future<String> getLocalUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString(_keyLocalUrl);
    if (url == null || url.trim().isEmpty) {
      return defaultLocalUrl;
    }
    return url.trim();
  }

  static Future<void> setLocalUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLocalUrl, url.trim());
  }

  static Future<String> getRemoteUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString(_keyRemoteUrl);
    if (url == null || url.trim().isEmpty) {
      return defaultRemoteUrl;
    }
    return url.trim();
  }

  static Future<void> setRemoteUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyRemoteUrl, url.trim());
  }

  static Future<String> getDiscoveryUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString(_keyDiscoveryUrl);
    if (url == null || url.trim().isEmpty) {
      return defaultDiscoveryUrl;
    }
    return url.trim();
  }

  static Future<void> setDiscoveryUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDiscoveryUrl, url.trim());
  }

  static Future<String> getConnectionMode() async {
    final prefs = await SharedPreferences.getInstance();
    final mode = prefs.getString(_keyConnectionMode);
    if (mode == modeOffline || mode == modeOnline) {
      return mode!;
    }
    return modeAuto;
  }

  static Future<void> setConnectionMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = (mode == modeOffline || mode == modeOnline) ? mode : modeAuto;
    await prefs.setString(_keyConnectionMode, clean);
  }

  /// دریافت خودکار آدرس کلودفلر از اندپوینت دیسکاوری هاست با مهلت مناسب و گزارش خطای دقیق
  static Future<DiscoveryResult> fetchRemoteUrlFromDiscovery({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    try {
      final discoveryUrl = await getDiscoveryUrl();
      final uri = Uri.tryParse(discoveryUrl);
      if (uri == null || !uri.hasScheme || (!uri.isScheme('http') && !uri.isScheme('https'))) {
        return const DiscoveryResult(
          success: false,
          message: 'آدرس هاست دیسکاوری نامعتبر است.',
        );
      }

      final response = await _httpClient.get(
        uri,
        headers: const {
          'Accept': 'application/json',
          'Cache-Control': 'no-cache',
        },
      ).timeout(timeout);

      if (response.statusCode != 200) {
        return DiscoveryResult(
          success: false,
          statusCode: response.statusCode,
          message: 'خطای سرور دیسکاوری (HTTP ${response.statusCode})',
        );
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        return const DiscoveryResult(
          success: false,
          statusCode: 200,
          message: 'فرمت پاسخ هاست دیسکاوری (JSON) نامعتبر است.',
        );
      }

      final newRemoteUrl = decoded['url']?.toString().trim();
      if (newRemoteUrl == null ||
          (!newRemoteUrl.startsWith('http://') && !newRemoteUrl.startsWith('https://'))) {
        return const DiscoveryResult(
          success: false,
          statusCode: 200,
          message: 'هنوز آدرس تانل معتبری در هاست دیسکاوری ثبت نشده است.',
        );
      }

      var clean = newRemoteUrl.replaceAll(RegExp(r'''[()\[\]{}<>"'`\s]'''), '');
      while (clean.endsWith('/')) {
        clean = clean.substring(0, clean.length - 1);
      }
      if (clean.isEmpty) {
        return const DiscoveryResult(
          success: false,
          statusCode: 200,
          message: 'آدرس دریافتی از هاست دیسکاوری خالی است.',
        );
      }

      await setRemoteUrl(clean);
      return DiscoveryResult(
        success: true,
        url: clean,
        statusCode: 200,
        message: 'آدرس جدید از دیسکاوری دریافت و جایگزین شد.',
      );
    } on TimeoutException {
      return const DiscoveryResult(
        success: false,
        message: 'مهلت زمانی اتصال به هاست دیسکاوری (ava-gateway.php) به پایان رسید.',
      );
    } on SocketException catch (e) {
      return DiscoveryResult(
        success: false,
        message: 'خطای شبکه هنگام اتصال به هاست دیسکاوری: ${e.message}',
      );
    } on FormatException {
      return const DiscoveryResult(
        success: false,
        message: 'پاسخ دریافتی از هاست دیسکاوری قابل خواندن نیست (JSON نامعتبر).',
      );
    } catch (e) {
      return DiscoveryResult(
        success: false,
        message: 'خطا در استعلام دیسکاوری: ${e.toString().replaceFirst("Exception: ", "")}',
      );
    }
  }

  /// دریافت خودکار و سریع آدرس کلودفلر از اندپوینت دیسکاوری هاست و ذخیره آن
  static Future<String?> refreshRemoteUrlFromDiscovery({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final result = await fetchRemoteUrlFromDiscovery(timeout: timeout);
    return result.success ? result.url : null;
  }

  static Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyToken);
  }

  static Future<void> saveAuth(AuthUser user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyToken, user.token);
    await prefs.setString(_keyUserJson, jsonEncode(user.toJson()));
    await prefs.setString(_keyLastUsername, user.username);
    await prefs.setInt(_keyUserFloor, user.floor);
    await prefs.setString(_keyHouseId, user.houseId);
  }

  static Future<String?> getHouseId() async {
    final prefs = await SharedPreferences.getInstance();
    final hid = prefs.getString(_keyHouseId);
    if (hid != null && hid.trim().isNotEmpty) {
      return hid.trim().toLowerCase();
    }
    final floor = prefs.getInt(_keyUserFloor);
    return floor != null ? 'floor$floor' : null;
  }

  static Future<void> setHouseId(String houseId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyHouseId, houseId.trim().toLowerCase());
  }

  static Future<int?> getUserFloor() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyUserFloor);
  }

  static Future<AuthUser?> getUser() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyUserJson);
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return AuthUser.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  static Future<String> getLastUsername() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyLastUsername) ?? 'ilia';
  }

  static Future<void> clearAuth() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyToken);
    await prefs.remove(_keyUserJson);
    await prefs.remove(_keyUserFloor);
    await prefs.remove(_keyHouseId);
  }

  static Future<bool> getWakeWordEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(_keyWakeWordEnabled) ?? false;
    wakeWordEnabledNotifier.value = enabled;
    return enabled;
  }

  static Future<void> setWakeWordEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyWakeWordEnabled, enabled);
    wakeWordEnabledNotifier.value = enabled;
  }

  static Future<bool> getShowTranscriptText() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(_keyShowTranscriptText) ?? true;
    showTranscriptTextNotifier.value = enabled;
    return enabled;
  }

  static Future<void> setShowTranscriptText(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShowTranscriptText, enabled);
    showTranscriptTextNotifier.value = enabled;
  }

  static Future<String?> getActiveBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString(_keyActiveBaseUrl);
    return (url != null && url.trim().isNotEmpty) ? url.trim() : null;
  }

  static Future<void> setActiveBaseUrl(String url) async {
    final clean = url.trim();
    if (clean.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyActiveBaseUrl, clean);
  }
}
