import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import '../screens/app_lock_screen.dart';

enum AutoLockDelay {
  immediate(Duration.zero, 'فوری'),
  thirtySeconds(Duration(seconds: 30), '۳۰ ثانیه'),
  oneMinute(Duration(minutes: 1), '۱ دقیقه'),
  fiveMinutes(Duration(minutes: 5), '۵ دقیقه');

  final Duration duration;
  final String persianLabel;

  const AutoLockDelay(this.duration, this.persianLabel);

  static AutoLockDelay fromStorage(String? value) {
    return AutoLockDelay.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AutoLockDelay.immediate,
    );
  }
}

class SecurityLockState {
  final bool isPinEnabled;
  final bool biometricEnabled;
  final AutoLockDelay autoLockDelay;

  const SecurityLockState({
    required this.isPinEnabled,
    required this.biometricEnabled,
    required this.autoLockDelay,
  });
}

/// Android Keystore-backed PIN + Biometrics security service.
/// Stores only a salted SHA-256 hash of the user's 4-digit PIN.
class SecurityLockService {
  SecurityLockService._();
  static final SecurityLockService instance = SecurityLockService._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static const String _keyPinHash = 'ava_lock_pin_hash_v1';
  static const String _keyPinSalt = 'ava_lock_pin_salt_v1';
  static const String _keyBiometricEnabled = 'ava_lock_biometric_enabled_v1';
  static const String _keyAutoLockDelay = 'ava_lock_auto_delay_v1';
  static const String _keyFailedAttempts = 'ava_lock_failed_attempts_v1';
  static const String _keyCooldownUntil = 'ava_lock_cooldown_until_v1';

  static const int maxAttemptsBeforeCooldown = 5;
  static const Duration baseCooldownDuration = Duration(seconds: 30);

  final LocalAuthentication _localAuth = LocalAuthentication();

  final ValueNotifier<bool> lockEnabledNotifier = ValueNotifier<bool>(false);

  String _hashPin(String pin, String salt) {
    final bytes = utf8.encode('$salt::$pin::ava-smart-home');
    return sha256.convert(bytes).toString();
  }

  String _generateSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  Future<SecurityLockState> loadState() async {
    final hash = await _storage.read(key: _keyPinHash);
    final bioRaw = await _storage.read(key: _keyBiometricEnabled);
    final delayRaw = await _storage.read(key: _keyAutoLockDelay);
    final enabled = hash != null && hash.isNotEmpty;
    lockEnabledNotifier.value = enabled;
    return SecurityLockState(
      isPinEnabled: enabled,
      biometricEnabled: bioRaw == 'true',
      autoLockDelay: AutoLockDelay.fromStorage(delayRaw),
    );
  }

  Future<bool> isPinEnabled() async {
    final hash = await _storage.read(key: _keyPinHash);
    final enabled = hash != null && hash.isNotEmpty;
    lockEnabledNotifier.value = enabled;
    return enabled;
  }

  Future<void> setPin(String pin) async {
    if (!RegExp(r'^\d{4}$').hasMatch(pin)) {
      throw ArgumentError('PIN must be exactly 4 digits');
    }
    final salt = _generateSalt();
    final hash = _hashPin(pin, salt);
    await _storage.write(key: _keyPinSalt, value: salt);
    await _storage.write(key: _keyPinHash, value: hash);
    await _resetFailures();
    lockEnabledNotifier.value = true;
  }

  Future<void> clearPin() async {
    await _storage.delete(key: _keyPinHash);
    await _storage.delete(key: _keyPinSalt);
    await _storage.write(key: _keyBiometricEnabled, value: 'false');
    await _resetFailures();
    lockEnabledNotifier.value = false;
  }

  Future<bool> isBiometricEnabled() async {
    return (await _storage.read(key: _keyBiometricEnabled)) == 'true';
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    await _storage.write(
      key: _keyBiometricEnabled,
      value: enabled ? 'true' : 'false',
    );
  }

  Future<AutoLockDelay> getAutoLockDelay() async {
    final raw = await _storage.read(key: _keyAutoLockDelay);
    return AutoLockDelay.fromStorage(raw);
  }

  Future<void> setAutoLockDelay(AutoLockDelay delay) async {
    await _storage.write(key: _keyAutoLockDelay, value: delay.name);
  }

  Future<Duration> getRemainingCooldown() async {
    final raw = await _storage.read(key: _keyCooldownUntil);
    if (raw == null || raw.isEmpty) return Duration.zero;
    final untilMs = int.tryParse(raw);
    if (untilMs == null) return Duration.zero;
    final diff = untilMs - DateTime.now().millisecondsSinceEpoch;
    return diff > 0 ? Duration(milliseconds: diff) : Duration.zero;
  }

  Future<void> _resetFailures() async {
    await _storage.delete(key: _keyFailedAttempts);
    await _storage.delete(key: _keyCooldownUntil);
  }

  Future<({bool success, Duration cooldown})> verifyPin(String pin) async {
    final remaining = await getRemainingCooldown();
    if (remaining > Duration.zero) {
      return (success: false, cooldown: remaining);
    }

    final salt = await _storage.read(key: _keyPinSalt);
    final storedHash = await _storage.read(key: _keyPinHash);
    if (salt == null || storedHash == null || storedHash.isEmpty) {
      return (success: true, cooldown: Duration.zero);
    }

    final candidate = _hashPin(pin, salt);
    if (_constantTimeEquals(candidate, storedHash)) {
      await _resetFailures();
      return (success: true, cooldown: Duration.zero);
    }

    final prevAttempts =
        int.tryParse(await _storage.read(key: _keyFailedAttempts) ?? '0') ?? 0;
    final nextAttempts = prevAttempts + 1;
    await _storage.write(
      key: _keyFailedAttempts,
      value: nextAttempts.toString(),
    );

    if (nextAttempts >= maxAttemptsBeforeCooldown) {
      final multiplier =
          ((nextAttempts - maxAttemptsBeforeCooldown) ~/ 3) + 1;
      final cooldown = baseCooldownDuration * multiplier;
      final untilMs =
          DateTime.now().add(cooldown).millisecondsSinceEpoch.toString();
      await _storage.write(key: _keyCooldownUntil, value: untilMs);
      return (success: false, cooldown: cooldown);
    }

    return (success: false, cooldown: Duration.zero);
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    int result = 0;
    for (int i = 0; i < a.length; i++) {
      result |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return result == 0;
  }

  Future<bool> canUseBiometrics() async {
    try {
      final bool isSupported = await _localAuth.isDeviceSupported();
      if (!isSupported) return false;
      final bool canCheck = await _localAuth.canCheckBiometrics;
      if (!canCheck) return false;
      final List<BiometricType> available =
          await _localAuth.getAvailableBiometrics();
      return available.isNotEmpty;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticateWithBiometrics({
    String reason = 'برای ورود به خانه هوشمند آوا، هویت خود را تأیید کنید.',
  }) async {
    try {
      final available = await canUseBiometrics();
      if (!available) return false;
      return await _localAuth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
          useErrorDialogs: true,
        ),
      );
    } on PlatformException catch (e) {
      debugPrint('[SecurityLock] Biometric auth error: ${e.code}');
      return false;
    } catch (e) {
      debugPrint('[SecurityLock] Biometric unexpected error: $e');
      return false;
    }
  }

  /// Gates sensitive device actions (doors, garage, intercom door release).
  /// Returns `true` immediately if no PIN lock is configured.
  Future<bool> authorizeSensitiveAction(
    BuildContext context, {
    String title = 'تأیید امنیتی',
    String subtitle = 'برای انجام این فرمان حساس، رمز عبور یا اثر انگشت را وارد کنید',
  }) async {
    final state = await loadState();
    if (!state.isPinEnabled) return true;

    if (state.biometricEnabled) {
      final ok = await authenticateWithBiometrics(reason: subtitle);
      if (ok) return true;
    }

    if (!context.mounted) return false;
    final bool? verified = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => AppLockScreen(
          mode: AppLockMode.unlock,
          titleOverride: title,
          subtitleOverride: subtitle,
          canCancel: true,
          onUnlocked: () => Navigator.of(context).pop(true),
        ),
      ),
    );
    return verified == true;
  }
}
