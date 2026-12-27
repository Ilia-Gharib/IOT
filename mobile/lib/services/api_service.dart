import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../models/auth_user.dart';
import 'connection_service.dart';
import 'storage_service.dart';

class ApiService {
  final ConnectionService _conn = ConnectionService();

  Future<T> _withFailover<T>(Future<T> Function(String baseUrl) action) async {
    final baseUrl = await _conn.resolveBaseUrlForRequest();
    try {
      final res = await action(baseUrl);
      _conn.recordSuccess();
      return res;
    } catch (err) {
      await _conn.recordNetworkFailure(
        stage: 'api_http',
        targetUrl: baseUrl,
        errorDetail: err.toString(),
      );
      final failoverUrl = await _conn.handleRequestFailure(baseUrl);
      if (failoverUrl == baseUrl) rethrow;
      debugPrint('[ApiService] تلاش مجدد روی آدرس جایگزین: $failoverUrl');
      try {
        final res = await action(failoverUrl);
        _conn.recordSuccess();
        return res;
      } catch (_) {
        final secondFailover = await _conn.handleRequestFailure(failoverUrl);
        if (secondFailover != failoverUrl && secondFailover != baseUrl) {
          debugPrint('[ApiService] تلاش سوم روی آدرس: $secondFailover');
          final res = await action(secondFailover);
          _conn.recordSuccess();
          return res;
        }
        rethrow;
      }
    }
  }

  Future<AuthUser> login(String username, String password) {
    return _withFailover((baseUrl) => _loginInternal(baseUrl, username, password));
  }

  Future<AuthUser> _loginInternal(String baseUrl, String username, String password) async {
    final response = await _conn.sendHttpRequest(
      baseUrl: baseUrl,
      path: '/api/login',
      method: 'POST',
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({'username': username.trim(), 'password': password}),
      timeout: const Duration(seconds: 10),
    );

    final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;

    if (response.statusCode == 200 && data['authenticated'] == true) {
      return AuthUser.fromJson(data);
    }

    final detail = data['detail']?.toString() ?? 'نام کاربری یا رمز عبور اشتباه است.';
    throw Exception(detail);
  }

  Future<AuthUser> registerResident({
    required String fullName,
    required String phone,
    required String email,
    required String password,
    required String floorCode,
  }) async {
    final user = await _withFailover(
      (baseUrl) => _registerInternal(
        baseUrl: baseUrl,
        fullName: fullName,
        phone: phone,
        email: email,
        password: password,
        floorCode: floorCode,
      ),
    );
    await StorageService.saveAuth(user);
    return user;
  }

  Future<AuthUser> _registerInternal({
    required String baseUrl,
    required String fullName,
    required String phone,
    required String email,
    required String password,
    required String floorCode,
  }) async {
    final response = await _conn.sendHttpRequest(
      baseUrl: baseUrl,
      path: '/api/auth/register',
      method: 'POST',
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({
        'full_name': fullName.trim(),
        'phone': phone.trim(),
        'email': email.trim(),
        'password': password,
        'floor_code': floorCode.trim(),
      }),
      timeout: const Duration(seconds: 10),
    );

    Map<String, dynamic> data;
    try {
      data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw Exception('پاسخ سرور قابل پردازش نیست (HTTP ${response.statusCode})');
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (data['user'] is Map<String, dynamic>) {
        final userMap = Map<String, dynamic>.from(data['user'] as Map);
        if (!userMap.containsKey('token') &&
            (data.containsKey('token') || data.containsKey('access_token'))) {
          userMap['token'] = data['token'] ?? data['access_token'];
        }
        return AuthUser.fromJson(userMap);
      }
      return AuthUser.fromJson(data);
    }

    final detail = data['detail']?.toString() ??
        data['message']?.toString() ??
        'خطا در ثبت‌نام ساکن جدید (HTTP ${response.statusCode})';
    throw Exception(detail);
  }

  Future<AuthUser?> tryRefreshToken(String currentToken) async {
    final cleanToken = currentToken.trim();
    if (cleanToken.isEmpty) return null;
    try {
      final baseUrl = await _conn.resolveBaseUrlForRequest();
      final response = await _conn.sendHttpRequest(
        baseUrl: baseUrl,
        path: '/api/auth/refresh',
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $cleanToken',
        },
        timeout: const Duration(seconds: 6),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        if (data['authenticated'] == true) {
          final refreshed = AuthUser.fromJson(data);
          await StorageService.saveAuth(refreshed);
          _conn.recordSuccess();
          return refreshed;
        }
      }
    } catch (_) {}
    return null;
  }

  /// بررسی اعتبار توکن ذخیره‌شده و تمدید خودکار در صورت انقضا؛
  /// اگر سرور به‌طور قطعی توکن را رد کرد (401)، null برمی‌گرداند.
  Future<AuthUser?> validateOrRefreshSession(AuthUser currentUser) async {
    try {
      final baseUrl = await _conn.resolveBaseUrlForRequest();
      final response = await _conn.sendHttpRequest(
        baseUrl: baseUrl,
        path: '/api/me',
        method: 'GET',
        headers: {'Authorization': 'Bearer ${currentUser.token}'},
        timeout: const Duration(seconds: 4),
      );

      if (response.statusCode == 200) {
        _conn.recordSuccess();
        return currentUser;
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        return await tryRefreshToken(currentUser.token);
      }
      return currentUser;
    } catch (_) {
      return currentUser;
    }
  }

  /// فراخوانی مستقیم ابزارهای محلی Home Assistant بدون وابستگی به اینترنت یا Gemini
  Future<Map<String, dynamic>> executeHaTool({
    required String token,
    required String name,
    Map<String, dynamic> args = const {},
  }) async {
    return _withFailover((baseUrl) async {
      final resp = await _conn.sendHttpRequest(
        baseUrl: baseUrl,
        path: '/api/live/tool-call',
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${token.trim()}',
        },
        body: jsonEncode({'name': name, 'args': args}),
        timeout: const Duration(seconds: 6),
      );
      dynamic decoded;
      try {
        decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      } catch (_) {
        decoded = null;
      }
      if (decoded is Map<String, dynamic>) {
        if (!decoded.containsKey('status_code')) {
          decoded['status_code'] = resp.statusCode;
        }
        if (resp.statusCode >= 400 && decoded['ok'] != false) {
          decoded['ok'] = false;
        }
        return decoded;
      }
      throw Exception('پاسخ نامعتبر از سرور محلی (HTTP ${resp.statusCode})');
    });
  }

  Future<Map<String, dynamic>> listFloorDevices({
    required String token,
    int? floor,
  }) {
    return executeHaTool(
      token: token,
      name: 'list_floor_devices',
      args: floor != null ? {'floor': floor} : const {},
    );
  }
}
