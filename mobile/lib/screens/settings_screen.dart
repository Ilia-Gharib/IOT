import 'package:flutter/material.dart';
import '../models/auth_user.dart';
import '../models/connection_mode.dart';
import '../services/connection_service.dart';
import '../services/native_audio_bridge.dart';
import '../services/security_lock_service.dart';
import '../services/storage_service.dart';
import '../theme/ava_colors.dart';
import '../theme/ava_theme.dart';
import '../widgets/ping_test_panel.dart';
import 'admin_webview_screen.dart';
import 'app_lock_screen.dart';
import 'login_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _localUrlController = TextEditingController();
  final _remoteUrlController = TextEditingController();
  final _conn = ConnectionService();
  final _nativeAudio = NativeAudioBridge();
  final _securityLock = SecurityLockService.instance;

  String _connectionMode = StorageService.modeAuto;
  bool _wakeWordEnabled = true;
  bool _showTranscriptText = true;
  bool _hasOverlayPerm = false;
  bool _ignoringBatteryOpt = true;

  bool _pinEnabled = false;
  bool _biometricEnabled = false;
  bool _canUseBiometrics = false;
  AutoLockDelay _autoLockDelay = AutoLockDelay.immediate;

  AuthUser? _user;
  bool _isTesting = false;
  String? _testResult;

  bool _isTestingRemote = false;
  RemoteTestResult? _remoteTestResult;
  bool _isTestingOffline = false;
  PingResult? _offlineTestResult;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final local = await StorageService.getLocalUrl();
    final remote = await StorageService.getRemoteUrl();
    final mode = await StorageService.getConnectionMode();
    final wakeWord = await StorageService.getWakeWordEnabled();
    final showText = await StorageService.getShowTranscriptText();
    final overlayPerm = await _nativeAudio.hasOverlayPermission();
    final batteryOk = await _nativeAudio.isIgnoringBatteryOptimizations();
    final u = await StorageService.getUser();
    final lockState = await _securityLock.loadState();
    final canBio = await _securityLock.canUseBiometrics();

    if (mounted) {
      setState(() {
        _localUrlController.text = local;
        _remoteUrlController.text = remote;
        _connectionMode = mode;
        _wakeWordEnabled = wakeWord;
        _showTranscriptText = showText;
        _hasOverlayPerm = overlayPerm;
        _ignoringBatteryOpt = batteryOk;
        _user = u;
        _pinEnabled = lockState.isPinEnabled;
        _biometricEnabled = lockState.biometricEnabled;
        _autoLockDelay = lockState.autoLockDelay;
        _canUseBiometrics = canBio;
      });
    }
  }

  @override
  void dispose() {
    _localUrlController.dispose();
    _remoteUrlController.dispose();
    super.dispose();
  }

  static bool _isValidHttpUrl(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  Future<void> _saveSettings() async {
    final local = ConnectionService.sanitizeUrl(_localUrlController.text);
    final remote = ConnectionService.sanitizeUrl(_remoteUrlController.text);
    if ((local.isNotEmpty && !_isValidHttpUrl(local)) ||
        (remote.isNotEmpty && !_isValidHttpUrl(remote))) {
      setState(() {
        _testResult =
            '❌ لطفاً آدرس معتبر با فرمت http:// یا https:// وارد کنید.';
      });
      return;
    }
    _localUrlController.text = local;
    _remoteUrlController.text = remote;
    await StorageService.setLocalUrl(local);
    await StorageService.setRemoteUrl(remote);
    await _testConnection();
  }

  Future<void> _testConnection() async {
    setState(() {
      _isTesting = true;
      _testResult = null;
    });

    final success = await _conn.checkConnection();

    if (!mounted) return;
    final mode = _conn.modeNotifier.value;
    String resultMessage;

    if (success) {
      if (mode == ConnectionMode.local) {
        resultMessage = '✅ اتصال برقرار شد (شبکه محلی / هات‌اسپات)';
      } else {
        resultMessage = '✅ اتصال برقرار شد (آنلاین از طریق کلودفلر)';
      }
    } else {
      final remote = _remoteUrlController.text.trim();
      if (remote.isNotEmpty) {
        final remoteRes = await _conn.testRemoteConnection(remote);
        if (remoteRes.success) {
          resultMessage =
              '✅ اتصال آنلاین کلودفلر برقرار است (سرور محلی در دسترس نیست).';
        } else {
          resultMessage =
              '❌ خطا: شبکه محلی و اتصال کلودفلر پاسخ ندادند (${remoteRes.message})';
        }
      } else {
        resultMessage =
            '❌ خطا: هیچ پاسخی از سرور محلی دریافت نشد و آدرس کلودفلر وارد نشده است.';
      }
    }

    if (!mounted) return;
    setState(() {
      _isTesting = false;
      _testResult = resultMessage;
    });
  }

  Future<void> _testOfflineLocal() async {
    setState(() {
      _isTestingOffline = true;
      _offlineTestResult = null;
    });

    final manualLocal = ConnectionService.sanitizeUrl(_localUrlController.text);
    if (manualLocal.isNotEmpty) {
      await StorageService.setLocalUrl(manualLocal);
    }

    final res = await _conn.pingOffline();

    if (!mounted) return;
    if (res.success && res.testedUrl != null && res.testedUrl!.isNotEmpty) {
      _localUrlController.text = res.testedUrl!;
    }
    setState(() {
      _isTestingOffline = false;
      _offlineTestResult = res;
    });
  }

  Future<void> _testRemoteCloudflare() async {
    final remoteUrl = ConnectionService.sanitizeUrl(_remoteUrlController.text);
    _remoteUrlController.text = remoteUrl;
    setState(() {
      _isTestingRemote = true;
      _remoteTestResult = null;
    });

    final result = await _conn.testRemoteConnection(remoteUrl);

    if (!mounted) return;
    setState(() {
      _isTestingRemote = false;
      _remoteTestResult = result;
    });
  }

  Future<void> _fetchFromDiscovery() async {
    setState(() {
      _isTestingRemote = true;
      _remoteTestResult = null;
    });

    final res = await _conn.fetchRemoteUrlFromDiscovery(
      timeout: const Duration(seconds: 6),
    );
    if (!mounted) return;

    if (res.success && res.url != null && res.url!.isNotEmpty) {
      _remoteUrlController.text = res.url!;
      setState(() {
        _isTestingRemote = false;
        _remoteTestResult = RemoteTestResult(
          success: true,
          message: '✅ ${res.message}\n${res.url!}',
          statusCode: res.statusCode ?? 200,
        );
      });
    } else {
      setState(() {
        _isTestingRemote = false;
        _remoteTestResult = RemoteTestResult(
          success: false,
          message: '❌ ${res.message}',
          statusCode: res.statusCode,
        );
      });
    }
  }

  Future<void> _setConnectionMode(String newMode) async {
    if (_connectionMode == newMode) return;
    setState(() => _connectionMode = newMode);
    await _conn.applyConnectionMode(newMode);

    if (!mounted) return;
    final String label = switch (newMode) {
      StorageService.modeOffline => 'فقط آفلاین (هات‌اسپات)',
      StorageService.modeOnline => 'فقط آنلاین (کلودفلر)',
      _ => 'خودکار (Auto)',
    };

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Directionality(
          textDirection: TextDirection.rtl,
          child: Text(
            'حالت اتصال شبکه روی «$label» تنظیم شد.',
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              color: Colors.white,
              fontSize: 13,
            ),
          ),
        ),
        backgroundColor: AvaColors.surfaceElevated,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _setupOrChangePin() async {
    if (_pinEnabled) {
      final authorized = await _securityLock.authorizeSensitiveAction(
        context,
        title: 'تغییر رمز عبور',
        subtitle: 'ابتدا رمز فعلی خود را تأیید کنید',
      );
      if (!authorized || !mounted) return;
    }

    final nav = Navigator.of(context);
    final changed = await nav.push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => AppLockScreen(
          mode: AppLockMode.setup,
          titleOverride: _pinEnabled ? 'تنظیم رمز جدید' : 'ایجاد رمز امنیتی',
          subtitleOverride: 'یک رمز ۴ رقمی برای قفل برنامه انتخاب کنید',
          canCancel: true,
          onUnlocked: () => Navigator.of(context).pop(true),
        ),
      ),
    );
    if (changed == true && mounted) {
      await _loadSettings();
    }
  }

  Future<void> _disablePin() async {
    final authorized = await _securityLock.authorizeSensitiveAction(
      context,
      title: 'حذف قفل امنیتی',
      subtitle: 'برای غیرفعال‌سازی قفل، رمز فعلی را وارد کنید',
    );
    if (!authorized) return;
    await _securityLock.clearPin();
    if (mounted) await _loadSettings();
  }

  Future<void> _toggleBiometrics(bool enabled) async {
    if (!_pinEnabled) return;
    if (enabled) {
      final ok = await _securityLock.authenticateWithBiometrics(
        reason: 'برای فعال‌سازی اثر انگشت، هویت خود را تأیید کنید',
      );
      if (!ok) return;
    }
    await _securityLock.setBiometricEnabled(enabled);
    if (mounted) setState(() => _biometricEnabled = enabled);
  }

  Future<void> _setAutoLockDelay(AutoLockDelay delay) async {
    await _securityLock.setAutoLockDelay(delay);
    if (mounted) setState(() => _autoLockDelay = delay);
  }

  String _getModeDescription() {
    switch (_connectionMode) {
      case StorageService.modeOffline:
        return 'حالت فقط آفلاین (Offline): با کشف خودکار (UDP + اسکن /24 وای‌فای/هات‌اسپات + 192.168.137.1) مستقیماً به سرور محلی متصل می‌شود و ترافیکی به اینترنت نمی‌فرستد.';
      case StorageService.modeOnline:
        return 'حالت فقط آنلاین (Online): کل سیستم منحصراً روی آدرس کلودفلر قفل است و شبکه محلی بررسی نمی‌شود.';
      default:
        return 'حالت خودکار (Auto): سیستم ابتدا سرور محلی روی وای‌فای یا هات‌اسپات مشترک را خودکار پیدا و تست می‌کند؛ در صورت عدم دسترسی به آدرس کلودفلر سوییچ خواهد کرد.';
    }
  }

  Widget _buildModeSelector() {
    final (IconData icon, String label, Color color) = switch (_connectionMode) {
      StorageService.modeOffline => (
          Icons.wifi_rounded,
          'آفلاین',
          AvaColors.orange,
        ),
      StorageService.modeOnline => (
          Icons.cloud_rounded,
          'آنلاین',
          AvaColors.cyan,
        ),
      _ => (Icons.sync_alt_rounded, 'اتو', AvaColors.green),
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: PopupMenuButton<String>(
        tooltip: 'انتخاب حالت اتصال شبکه',
        initialValue: _connectionMode,
        onSelected: _setConnectionMode,
        color: AvaColors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AvaColors.borderStrong),
        ),
        elevation: 8,
        itemBuilder: (context) => [
          _buildModeMenuItem(
            value: StorageService.modeAuto,
            icon: Icons.sync_alt_rounded,
            color: AvaColors.green,
            title: 'حالت خودکار (Auto)',
            subtitle: 'سوییچ هوشمند بین هات‌اسپات و کلودفلر',
          ),
          const PopupMenuDivider(height: 1),
          _buildModeMenuItem(
            value: StorageService.modeOffline,
            icon: Icons.wifi_rounded,
            color: AvaColors.orange,
            title: 'فقط آفلاین (Offline)',
            subtitle: 'کشف خودکار روی وای‌فای / هات‌اسپات محلی',
          ),
          const PopupMenuDivider(height: 1),
          _buildModeMenuItem(
            value: StorageService.modeOnline,
            icon: Icons.cloud_rounded,
            color: AvaColors.cyan,
            title: 'فقط آنلاین (Online)',
            subtitle: 'منحصراً روی آدرس ریموت کلودفلر',
          ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 15),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  color: color,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Icon(Icons.arrow_drop_down_rounded, color: color, size: 16),
            ],
          ),
        ),
      ),
    );
  }

  PopupMenuItem<String> _buildModeMenuItem({
    required String value,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
  }) {
    return PopupMenuItem<String>(
      value: value,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Row(
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      color: AvaColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      color: AvaColors.textSecondary,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ),
            if (_connectionMode == value)
              Icon(Icons.check_rounded, color: color, size: 18),
          ],
        ),
      ),
    );
  }

  Future<void> _handleLogout() async {
    await NativeAudioBridge().stopWakeWord();
    await StorageService.clearAuth();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  Widget _sectionCard({required String title, required IconData icon, required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AvaColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AvaColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: AvaColors.orange),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  color: AvaColors.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _bannerBox(String text, {required bool success}) {
    final color = success ? AvaColors.green : AvaColors.red;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: AvaTheme.fontFamily,
          color: color,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          height: 1.4,
          fontFeatures: AvaTheme.tabularNumbers,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AvaColors.background,
        appBar: AppBar(
          backgroundColor: AvaColors.background,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Container(height: 1, color: AvaColors.borderSubtle),
          ),
          title: const Text(
            'پروفایل و تنظیمات',
            style: TextStyle(
              fontFamily: AvaTheme.fontFamily,
              color: AvaColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          actions: [_buildModeSelector()],
        ),
        body: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── 1. Profile Header Card ──
              if (_user != null) ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AvaColors.surface,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: AvaColors.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AvaColors.orangeSoft,
                          border: Border.all(color: AvaColors.orangeBorder),
                        ),
                        child: const Icon(
                          Icons.person_rounded,
                          color: AvaColors.orange,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _user!.username,
                              style: const TextStyle(
                                fontFamily: AvaTheme.fontFamily,
                                color: AvaColors.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'نقش: ${_user!.role} · طبقه پیش‌فرض: ${_user!.floor}',
                              style: const TextStyle(
                                fontFamily: AvaTheme.fontFamily,
                                color: AvaColors.textSecondary,
                                fontSize: 12,
                                fontFeatures: AvaTheme.tabularNumbers,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'خروج از حساب',
                        onPressed: _handleLogout,
                        style: IconButton.styleFrom(
                          backgroundColor: AvaColors.red.withValues(alpha: 0.12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(
                          Icons.logout_rounded,
                          color: AvaColors.red,
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // ── 2. Security, PIN & Biometrics Card ──
              _sectionCard(
                title: 'امنیت و قفل برنامه',
                icon: Icons.shield_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'قفل رمز ۴ رقمی (PIN)',
                                style: TextStyle(
                                  fontFamily: AvaTheme.fontFamily,
                                  color: AvaColors.textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _pinEnabled
                                    ? 'فعال — قبل از ورود و فرمان‌های حساس'
                                    : 'غیرفعال — برای امنیت بیشتر فعال کنید',
                                style: const TextStyle(
                                  fontFamily: AvaTheme.fontFamily,
                                  color: AvaColors.textSecondary,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _pinEnabled,
                          activeThumbColor: AvaColors.orange,
                          activeTrackColor: AvaColors.orangeSoft,
                          inactiveThumbColor: AvaColors.textSecondary,
                          inactiveTrackColor: AvaColors.backgroundDeep,
                          onChanged: (v) {
                            if (v) {
                              _setupOrChangePin();
                            } else {
                              _disablePin();
                            }
                          },
                        ),
                      ],
                    ),
                    if (_pinEnabled) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: _setupOrChangePin,
                          icon: const Icon(Icons.password_rounded, size: 16),
                          label: const Text('تغییر رمز عبور'),
                          style: TextButton.styleFrom(
                            foregroundColor: AvaColors.orange,
                            textStyle: const TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const Divider(height: 1, color: AvaColors.borderSubtle),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        value: _biometricEnabled,
                        onChanged:
                            _canUseBiometrics ? _toggleBiometrics : null,
                        activeThumbColor: AvaColors.orange,
                        activeTrackColor: AvaColors.orangeSoft,
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'ورود با اثر انگشت / چهره',
                          style: TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            color: AvaColors.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          _canUseBiometrics
                              ? 'احراز هویت سریع برای باز کردن قفل'
                              : 'حسگر بیومتریک در این دستگاه در دسترس نیست',
                          style: const TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            color: AvaColors.textSecondary,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      const Divider(height: 1, color: AvaColors.borderSubtle),
                      const SizedBox(height: 10),
                      const Text(
                        'زمان قفل خودکار',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: AutoLockDelay.values.map((d) {
                          final active = _autoLockDelay == d;
                          return GestureDetector(
                            onTap: () => _setAutoLockDelay(d),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? AvaColors.orangeSoft
                                    : AvaColors.backgroundDeep,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: active
                                      ? AvaColors.orange
                                      : AvaColors.border,
                                ),
                              ),
                              child: Text(
                                d.persianLabel,
                                style: TextStyle(
                                  fontFamily: AvaTheme.fontFamily,
                                  fontSize: 11.5,
                                  fontWeight: active
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: active
                                      ? AvaColors.textPrimary
                                      : AvaColors.textSecondary,
                                  fontFeatures: AvaTheme.tabularNumbers,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // ── 3. Live Health Ping Panel ──
              const PingTestPanel(),
              const SizedBox(height: 12),

              // Active Endpoint Diagnostics
              ValueListenableBuilder<ConnectionMode>(
                valueListenable: _conn.modeNotifier,
                builder: (context, connMode, _) {
                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AvaColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AvaColors.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(connMode.icon, color: connMode.color, size: 16),
                            const SizedBox(width: 8),
                            Text(
                              connMode.persianLabel,
                              style: TextStyle(
                                fontFamily: AvaTheme.fontFamily,
                                color: connMode.color,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'آدرس فعال فعلی: ${_conn.activeBaseUrl}',
                          style: const TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            color: AvaColors.textSecondary,
                            fontSize: 11,
                          ),
                        ),
                        if (_user != null)
                          Text(
                            'شناسه خانه: ${_user!.houseId} · مسیر: ${_conn.lastRouteNotifier.value ?? "—"} (${_conn.lastConnectMsNotifier.value ?? 0} ms)',
                            style: const TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              color: AvaColors.textMuted,
                              fontSize: 10.5,
                              fontFeatures: AvaTheme.tabularNumbers,
                            ),
                          ),
                        ValueListenableBuilder<String?>(
                          valueListenable: _conn.lastNetworkLogNotifier,
                          builder: (context, lastLog, _) {
                            if (lastLog == null || lastLog.isEmpty) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                lastLog,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontFamily: AvaTheme.fontFamily,
                                  color: AvaColors.textSecondary,
                                  fontSize: 10,
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 14),

              // ── 4. Server / Connection Configuration ──
              _sectionCard(
                title: 'پیکربندی سرور گیت‌وی صوتی',
                icon: Icons.dns_rounded,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _getModeDescription(),
                      style: const TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        color: AvaColors.textSecondary,
                        fontSize: 11,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _localUrlController,
                      style: const TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        color: AvaColors.textPrimary,
                        fontSize: 13,
                      ),
                      decoration: InputDecoration(
                        labelText: 'آدرس شبکه داخلی / هات‌اسپات (Local)',
                        helperText: 'پیش‌فرض: http://192.168.137.1:8000',
                        helperStyle: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textMuted,
                          fontSize: 10,
                        ),
                        prefixIcon: const Icon(
                          Icons.wifi_rounded,
                          color: AvaColors.green,
                        ),
                        filled: true,
                        fillColor: AvaColors.backgroundDeep,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: AvaColors.border),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _remoteUrlController,
                      style: const TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        color: AvaColors.textPrimary,
                        fontSize: 13,
                      ),
                      onChanged: (val) {
                        final sanitized = ConnectionService.sanitizeUrl(val);
                        if (sanitized != val &&
                            (val.contains('(') ||
                                val.contains('[') ||
                                val.contains(' '))) {
                          _remoteUrlController.value = TextEditingValue(
                            text: sanitized,
                            selection: TextSelection.collapsed(
                              offset: sanitized.length,
                            ),
                          );
                        }
                      },
                      decoration: InputDecoration(
                        labelText: 'آدرس راه‌دور / آنلاین (Remote)',
                        helperText:
                            'پیش‌فرض: https://fossil-walker-leaf-authentic.trycloudflare.com',
                        helperStyle: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textMuted,
                          fontSize: 10,
                        ),
                        prefixIcon: const Icon(
                          Icons.cloud_outlined,
                          color: AvaColors.cyan,
                        ),
                        filled: true,
                        fillColor: AvaColors.backgroundDeep,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: AvaColors.border),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed:
                              _isTestingOffline ? null : _testOfflineLocal,
                          icon: _isTestingOffline
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AvaColors.green,
                                  ),
                                )
                              : const Icon(
                                  Icons.wifi_find_rounded,
                                  size: 16,
                                  color: AvaColors.green,
                                ),
                          label: const Text(
                            'تست آفلاین',
                            style: TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              color: AvaColors.green,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: AvaColors.green),
                            backgroundColor:
                                AvaColors.green.withValues(alpha: 0.1),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed:
                              _isTestingRemote ? null : _testRemoteCloudflare,
                          icon: _isTestingRemote
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AvaColors.cyan,
                                  ),
                                )
                              : const Icon(
                                  Icons.cloud_sync_outlined,
                                  size: 16,
                                  color: AvaColors.cyan,
                                ),
                          label: const Text(
                            'تست آنلاین',
                            style: TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              color: AvaColors.cyan,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: AvaColors.cyan),
                            backgroundColor:
                                AvaColors.cyan.withValues(alpha: 0.1),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed:
                              _isTestingRemote ? null : _fetchFromDiscovery,
                          icon: const Icon(
                            Icons.travel_explore_rounded,
                            size: 16,
                            color: AvaColors.orange,
                          ),
                          label: const Text(
                            'دیسکاوری هاست',
                            style: TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              color: AvaColors.orange,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side:
                                const BorderSide(color: AvaColors.orangeBorder),
                            backgroundColor: AvaColors.orangeSoft,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_offlineTestResult != null) ...[
                      const SizedBox(height: 10),
                      _bannerBox(
                        '${_offlineTestResult!.success ? "✅" : "❌"} تست آفلاین\nآدرس: ${_offlineTestResult!.testedUrl ?? "پیدا نشد"}\nنتیجه: ${_offlineTestResult!.message}${_offlineTestResult!.details != null ? "\n${_offlineTestResult!.details}" : ""}',
                        success: _offlineTestResult!.success,
                      ),
                    ],
                    if (_remoteTestResult != null) ...[
                      const SizedBox(height: 10),
                      _bannerBox(
                        _remoteTestResult!.message,
                        success: _remoteTestResult!.success,
                      ),
                    ],
                    if (_testResult != null) ...[
                      const SizedBox(height: 10),
                      _bannerBox(
                        _testResult!,
                        success: _testResult!.contains('برقرار'),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _isTesting ? null : _saveSettings,
                            icon: _isTesting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.black,
                                    ),
                                  )
                                : const Icon(Icons.check_rounded, size: 18),
                            label: const Text('ذخیره و تست اتصال'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AvaColors.orange,
                              foregroundColor: Colors.black,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              textStyle: const TextStyle(
                                fontFamily: AvaTheme.fontFamily,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: () {
                            _localUrlController.text =
                                StorageService.defaultLocalUrl;
                            _remoteUrlController.text =
                                StorageService.defaultRemoteUrl;
                          },
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: AvaColors.borderStrong),
                            padding: const EdgeInsets.symmetric(
                              vertical: 12,
                              horizontal: 14,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text(
                            'بازنشانی',
                            style: TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              color: AvaColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // ── 5. Admin Panel Link (Admin role only) ──
              if (_user?.role.toLowerCase() == 'admin') ...[
                ElevatedButton.icon(
                  onPressed: () async {
                    final nav = Navigator.of(context);
                    final baseUrl = await _conn.resolveBaseUrlForRequest();
                    if (!mounted) return;
                    await nav.push(
                      MaterialPageRoute(
                        builder: (_) => AdminWebViewScreen(baseUrl: baseUrl),
                      ),
                    );
                  },
                  icon: const Icon(Icons.admin_panel_settings_rounded, size: 20),
                  label: const Text(
                    'مدیریت (باز کردن پنل وب /admin)',
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AvaColors.surfaceElevated,
                    foregroundColor: AvaColors.cyan,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        color: AvaColors.cyan.withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // ── 6. Voice & AVA Settings ──
              _sectionCard(
                title: 'تنظیمات دستیار صوتی آوا',
                icon: Icons.record_voice_over_rounded,
                child: Column(
                  children: [
                    SwitchListTile(
                      value: _wakeWordEnabled,
                      onChanged: (val) async {
                        setState(() => _wakeWordEnabled = val);
                        await StorageService.setWakeWordEnabled(val);
                        if (!val) {
                          await _nativeAudio.stopWakeWord();
                        }
                      },
                      activeThumbColor: AvaColors.orange,
                      activeTrackColor: AvaColors.orangeSoft,
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'شنود پس‌زمینه («هی آوا»)',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: const Text(
                        'در حالت خاموش میکروفون کاملاً متوقف است. در حالت روشن، صدا فقط پس از گفتن «هی آوا» ارسال می‌شود.',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textSecondary,
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                    ),
                    const Divider(height: 1, color: AvaColors.borderSubtle),
                    SwitchListTile(
                      value: _showTranscriptText,
                      onChanged: (val) async {
                        setState(() => _showTranscriptText = val);
                        await StorageService.setShowTranscriptText(val);
                        await _nativeAudio.syncOverlayTextVisibility(val);
                      },
                      activeThumbColor: AvaColors.cyan,
                      activeTrackColor: AvaColors.cyan.withValues(alpha: 0.2),
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'نمایش متن مکالمه',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: const Text(
                        'نمایش یا پنهان‌کردن متن صحبت شما و پاسخ آوا.',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    const Divider(height: 1, color: AvaColors.borderSubtle),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.layers_outlined,
                        color: _hasOverlayPerm
                            ? AvaColors.green
                            : AvaColors.orange,
                      ),
                      title: const Text(
                        'پنجره پاپ‌آپ دستیار',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        _hasOverlayPerm
                            ? 'مجوز فعال است.'
                            : 'برای نمایش کارت پاپ‌آپ وقتی اپ بسته است فعال کنید.',
                        style: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          await _nativeAudio.requestOverlayPermission();
                          await Future.delayed(
                            const Duration(milliseconds: 500),
                          );
                          await _loadSettings();
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: AvaColors.orange,
                        ),
                        child: Text(_hasOverlayPerm ? 'بررسی' : 'فعال‌سازی'),
                      ),
                    ),
                    const Divider(height: 1, color: AvaColors.borderSubtle),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.battery_saver_outlined,
                        color: _ignoringBatteryOpt
                            ? AvaColors.green
                            : AvaColors.orange,
                      ),
                      title: const Text(
                        'بهینه‌سازی باتری (بیدارباش دائمی)',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        _ignoringBatteryOpt
                            ? 'اپ از محدودیت باتری معاف است.'
                            : 'برای پایداری شنود پس‌زمینه معافیت را تایید کنید.',
                        style: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          await _nativeAudio.requestIgnoreBatteryOptimizations();
                          await Future.delayed(
                            const Duration(milliseconds: 500),
                          );
                          await _loadSettings();
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: AvaColors.orange,
                        ),
                        child: Text(_ignoringBatteryOpt ? 'فعال' : 'تنظیم'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // ── 7. Logout Button ──
              if (_user != null) ...[
                OutlinedButton.icon(
                  onPressed: _handleLogout,
                  icon: const Icon(Icons.logout_rounded, color: AvaColors.red),
                  label: const Text(
                    'خروج از حساب کاربری',
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      color: AvaColors.red,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                      color: AvaColors.red.withValues(alpha: 0.55),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
              ],

              // ── 8. About Footer ──
              const Center(
                child: Text(
                  'AVA Smart Home · نسخه 3.0.0',
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    color: AvaColors.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    fontFeatures: AvaTheme.tabularNumbers,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
