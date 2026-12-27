import 'package:flutter/material.dart';
import '../services/connection_service.dart';
import '../services/native_audio_bridge.dart';
import '../services/storage_service.dart';
import '../models/auth_user.dart';
import '../models/connection_mode.dart';
import '../widgets/ping_test_panel.dart';
import 'admin_webview_screen.dart';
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

  String _connectionMode = StorageService.modeAuto;
  bool _wakeWordEnabled = true;
  bool _showTranscriptText = true;
  bool _hasOverlayPerm = false;
  bool _ignoringBatteryOpt = true;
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
        _testResult = '❌ لطفاً آدرس معتبر با فرمت http:// یا https:// وارد کنید.';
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
          resultMessage = '✅ اتصال آنلاین کلودفلر برقرار است (سرور محلی در دسترس نیست).';
        } else {
          resultMessage = '❌ خطا: شبکه محلی و اتصال کلودفلر پاسخ ندادند (${remoteRes.message})';
        }
      } else {
        resultMessage = '❌ خطا: هیچ پاسخی از سرور محلی دریافت نشد و آدرس کلودفلر وارد نشده است.';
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

    final res = await _conn.fetchRemoteUrlFromDiscovery(timeout: const Duration(seconds: 6));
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
    setState(() {
      _connectionMode = newMode;
    });
    await _conn.applyConnectionMode(newMode);

    if (!mounted) return;

    String label;
    switch (newMode) {
      case StorageService.modeOffline:
        label = 'فقط آفلاین (هات‌اسپات)';
        break;
      case StorageService.modeOnline:
        label = 'فقط آنلاین (کلودفلر)';
        break;
      case StorageService.modeAuto:
      default:
        label = 'خودکار (Auto)';
        break;
    }

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Directionality(
          textDirection: TextDirection.rtl,
          child: Text(
            'حالت اتصال شبکه روی «$label» تنظیم شد.',
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
        backgroundColor: const Color(0xFF1E293B),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  String _getModeDescription() {
    switch (_connectionMode) {
      case StorageService.modeOffline:
        return 'حالت فقط آفلاین (Offline): با کشف خودکار (UDP + اسکن /24 وای‌فای/هات‌اسپات + 192.168.137.1) مستقیماً به سرور محلی متصل می‌شود و ترافیکی به اینترنت نمی‌فرستد.';
      case StorageService.modeOnline:
        return 'حالت فقط آنلاین (Online): کل سیستم منحصراً روی آدرس کلودفلر قفل است و شبکه محلی بررسی نمی‌شود.';
      case StorageService.modeAuto:
      default:
        return 'حالت خودکار (Auto): سیستم ابتدا سرور محلی روی وای‌فای یا هات‌اسپات مشترک را خودکار پیدا و تست می‌کند؛ در صورت عدم دسترسی به آدرس کلودفلر سوییچ خواهد کرد.';
    }
  }

  Widget _buildModeSelector() {
    IconData icon;
    String label;
    Color color;

    switch (_connectionMode) {
      case StorageService.modeOffline:
        icon = Icons.wifi;
        label = 'آفلاین';
        color = const Color(0xFFF59E0B); // Amber
        break;
      case StorageService.modeOnline:
        icon = Icons.cloud;
        label = 'آنلاین';
        color = const Color(0xFF38BDF8); // Sky Blue
        break;
      case StorageService.modeAuto:
      default:
        icon = Icons.sync_alt;
        label = 'اتو';
        color = const Color(0xFF10B981); // Emerald
        break;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: PopupMenuButton<String>(
        tooltip: 'انتخاب حالت اتصال شبکه',
        initialValue: _connectionMode,
        onSelected: _setConnectionMode,
        color: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFF334155)),
        ),
        elevation: 8,
        itemBuilder: (context) => [
          PopupMenuItem<String>(
            value: StorageService.modeAuto,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Row(
                children: [
                  const Icon(Icons.sync_alt, color: Color(0xFF10B981), size: 18),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('حالت خودکار (Auto)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        Text('سوییچ هوشمند بین هات‌اسپات و کلودفلر', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10)),
                      ],
                    ),
                  ),
                  if (_connectionMode == StorageService.modeAuto)
                    const Icon(Icons.check, color: Color(0xFF10B981), size: 18),
                ],
              ),
            ),
          ),
          const PopupMenuDivider(height: 1),
          PopupMenuItem<String>(
            value: StorageService.modeOffline,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Row(
                children: [
                  const Icon(Icons.wifi, color: Color(0xFFF59E0B), size: 18),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('فقط آفلاین (Offline)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        Text('کشف خودکار روی وای‌فای / هات‌اسپات محلی', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10)),
                      ],
                    ),
                  ),
                  if (_connectionMode == StorageService.modeOffline)
                    const Icon(Icons.check, color: Color(0xFFF59E0B), size: 18),
                ],
              ),
            ),
          ),
          const PopupMenuDivider(height: 1),
          PopupMenuItem<String>(
            value: StorageService.modeOnline,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Row(
                children: [
                  const Icon(Icons.cloud, color: Color(0xFF38BDF8), size: 18),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('فقط آنلاین (Online)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        Text('منحصراً روی آدرس ریموت کلودفلر', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10)),
                      ],
                    ),
                  ),
                  if (_connectionMode == StorageService.modeOnline)
                    const Icon(Icons.check, color: Color(0xFF38BDF8), size: 18),
                ],
              ),
            ),
          ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: color.withOpacity(0.14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withOpacity(0.5), width: 1.2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 15),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 3),
              Icon(Icons.arrow_drop_down, color: color, size: 16),
            ],
          ),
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
        title: const Text(
          'تنظیمات AVA 12',
          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
        actions: [
          _buildModeSelector(),
        ],
      ),
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // User info card if logged in
              if (_user != null) ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFF10B981).withOpacity(0.15),
                        ),
                        child: const Icon(Icons.person, color: Color(0xFF10B981)),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _user!.username,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'نقش: ${_user!.role} | طبقه پیش‌فرض: ${_user!.floor}',
                              style: const TextStyle(
                                color: Color(0xFF94A3B8),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],

              // Live Health Ping Panel (moved from MainScreen)
              const PingTestPanel(),
              const SizedBox(height: 16),

              // Active Endpoint Diagnostics
              ValueListenableBuilder<ConnectionMode>(
                valueListenable: _conn.modeNotifier,
                builder: (context, connMode, _) {
                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF334155)),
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
                                color: connMode.color,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'آدرس فعال فعلی: ${_conn.activeBaseUrl}',
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                        ),
                        if (_user != null)
                          Text(
                            'شناسه خانه: ${_user!.houseId} · مسیر: ${_conn.lastRouteNotifier.value ?? "—"} (${_conn.lastConnectMsNotifier.value ?? 0} ms)',
                            style: const TextStyle(color: Color(0xFF64748B), fontSize: 10),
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
                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),

              // Network URLs Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'پیکربندی سرور گیت‌وی صوتی',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _getModeDescription(),
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, height: 1.4),
                    ),
                    const SizedBox(height: 16),

                    // Local URL (Hotspot)
                    TextField(
                      controller: _localUrlController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        labelText: 'آدرس شبکه داخلی / هات‌اسپات (Local)',
                        helperText: 'پیش‌فرض: http://192.168.137.1:8000',
                        helperStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 10),
                        labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.wifi, color: Color(0xFF10B981)),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Remote URL (Cloudflare)
                    TextField(
                      controller: _remoteUrlController,
                      style: const TextStyle(color: Colors.white),
                      onChanged: (val) {
                        final sanitized = ConnectionService.sanitizeUrl(val);
                        if (sanitized != val && (val.contains('(') || val.contains('[') || val.contains(' '))) {
                          _remoteUrlController.value = TextEditingValue(
                            text: sanitized,
                            selection: TextSelection.collapsed(offset: sanitized.length),
                          );
                        }
                      },
                      decoration: InputDecoration(
                        labelText: 'آدرس راه‌دور / آنلاین (Remote)',
                        helperText: 'پیش‌فرض: https://fossil-walker-leaf-authentic.trycloudflare.com',
                        helperStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 10),
                        labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.cloud_outlined, color: Color(0xFF3B82F6)),
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Dedicated Offline (LAN Wi-Fi) & Online (Cloudflare) Test + Discovery Buttons
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _isTestingOffline ? null : _testOfflineLocal,
                          icon: _isTestingOffline
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF10B981),
                                  ),
                                )
                              : const Icon(Icons.wifi_find, size: 16, color: Color(0xFF10B981)),
                          label: const Text(
                            'تست آفلاین (وای‌فای محلی)',
                            style: TextStyle(
                              color: Color(0xFF10B981),
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFF10B981)),
                            backgroundColor: const Color(0xFF10B981).withOpacity(0.12),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _isTestingRemote ? null : _testRemoteCloudflare,
                          icon: _isTestingRemote
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF38BDF8),
                                  ),
                                )
                              : const Icon(Icons.cloud_sync_outlined, size: 16, color: Color(0xFF38BDF8)),
                          label: const Text(
                            'تست آنلاین (کلادفلر)',
                            style: TextStyle(
                              color: Color(0xFF38BDF8),
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFF0284C7)),
                            backgroundColor: const Color(0xFF0284C7).withOpacity(0.12),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _isTestingRemote ? null : _fetchFromDiscovery,
                          icon: const Icon(Icons.travel_explore, size: 16, color: Color(0xFFA78BFA)),
                          label: const Text(
                            'دریافت از دیسکاوری هاست',
                            style: TextStyle(
                              color: Color(0xFFA78BFA),
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFF7C3AED)),
                            backgroundColor: const Color(0xFF7C3AED).withOpacity(0.12),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ],
                    ),

                    if (_offlineTestResult != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _offlineTestResult!.success
                              ? const Color(0xFF10B981).withOpacity(0.14)
                              : const Color(0xFFEF4444).withOpacity(0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _offlineTestResult!.success
                                ? const Color(0xFF10B981).withOpacity(0.4)
                                : const Color(0xFFEF4444).withOpacity(0.4),
                          ),
                        ),
                        child: Text(
                          '${_offlineTestResult!.success ? "✅" : "❌"} تست آفلاین\nآدرس: ${_offlineTestResult!.testedUrl ?? "پیدا نشد"}\nنتیجه: ${_offlineTestResult!.message}${_offlineTestResult!.details != null ? "\n${_offlineTestResult!.details}" : ""}',
                          style: TextStyle(
                            color: _offlineTestResult!.success
                                ? const Color(0xFF10B981)
                                : const Color(0xFFEF4444),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],

                    if (_remoteTestResult != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _remoteTestResult!.success
                              ? const Color(0xFF10B981).withOpacity(0.14)
                              : const Color(0xFFEF4444).withOpacity(0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _remoteTestResult!.success
                                ? const Color(0xFF10B981).withOpacity(0.4)
                                : const Color(0xFFEF4444).withOpacity(0.4),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              _remoteTestResult!.success ? Icons.check_circle : Icons.error_outline,
                              color: _remoteTestResult!.success
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFFEF4444),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _remoteTestResult!.message,
                                style: TextStyle(
                                  color: _remoteTestResult!.success
                                      ? const Color(0xFF10B981)
                                      : const Color(0xFFEF4444),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 20),

                    // Test result banner for Save & Test
                    if (_testResult != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _testResult!.contains('برقرار')
                              ? const Color(0xFF10B981).withOpacity(0.12)
                              : const Color(0xFFEF4444).withOpacity(0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _testResult!.contains('برقرار')
                                ? const Color(0xFF10B981).withOpacity(0.4)
                                : const Color(0xFFEF4444).withOpacity(0.4),
                          ),
                        ),
                        child: Text(
                          _testResult!,
                          style: TextStyle(
                            color: _testResult!.contains('برقرار')
                                ? const Color(0xFF10B981)
                                : const Color(0xFFEF4444),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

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
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.check, size: 18),
                            label: const Text('ذخیره و تست اتصال'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF10B981),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: () {
                            _localUrlController.text = StorageService.defaultLocalUrl;
                            _remoteUrlController.text = StorageService.defaultRemoteUrl;
                          },
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFF475569)),
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          child: const Text('بازنشانی', style: TextStyle(color: Color(0xFF94A3B8))),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              if (_user?.role.toLowerCase() == 'admin') ...[
                // Admin WebView Panel button (opens /admin on active local or remote base URL)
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
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1D4ED8),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Wake-Word (ava) Toggle Card
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: SwitchListTile(
                  value: _wakeWordEnabled,
                  onChanged: (val) async {
                    setState(() {
                      _wakeWordEnabled = val;
                    });
                    await StorageService.setWakeWordEnabled(val);
                    if (!val) {
                      await _nativeAudio.stopWakeWord();
                    }
                  },
                  activeColor: const Color(0xFF10B981),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  secondary: const Icon(
                    Icons.record_voice_over_rounded,
                    color: Color(0xFF10B981),
                  ),
                  title: const Text(
                    'شنود پس‌زمینه (بیدارباش صوتی «هی آوا»)',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: const Text(
                    'در حالت خاموش، سرویس پس‌زمینه و میکروفون کاملاً متوقف می‌شوند و مصرف باتری صفر است. در حالت روشن، صدا فقط پس از گفتن «هی آوا» ارسال می‌شود.',
                    style: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 11,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Show Transcript Toggle + Overlay & Battery Permissions
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: Column(
                  children: [
                    SwitchListTile(
                      value: _showTranscriptText,
                      onChanged: (val) async {
                        setState(() => _showTranscriptText = val);
                        await StorageService.setShowTranscriptText(val);
                        await _nativeAudio.syncOverlayTextVisibility(val);
                      },
                      activeColor: const Color(0xFF38BDF8),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      secondary: const Icon(Icons.subtitles_outlined, color: Color(0xFF38BDF8)),
                      title: const Text(
                        'نمایش متن مکالمه',
                        style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                      subtitle: const Text(
                        'نمایش یا پنهان‌کردن متن صحبت شما و پاسخ آوا در صفحه اصلی و پنجره پاپ‌آپ.',
                        style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                      ),
                    ),
                    const Divider(height: 1, color: Color(0xFF334155)),
                    ListTile(
                      leading: Icon(
                        Icons.layers_outlined,
                        color: _hasOverlayPerm ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                      ),
                      title: const Text(
                        'پنجره پاپ‌آپ دستیار (روی سایر برنامه‌ها)',
                        style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        _hasOverlayPerm
                            ? 'مجوز فعال است — با گفتن «هی آوا» در زمان بسته بودن اپ نمایش داده می‌شود.'
                            : 'برای نمایش کارت پاپ‌آپ دستیار وقتی اپ بسته است، این مجوز را فعال کنید.',
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          await _nativeAudio.requestOverlayPermission();
                          await Future.delayed(const Duration(milliseconds: 500));
                          await _loadSettings();
                        },
                        child: Text(_hasOverlayPerm ? 'بررسی' : 'فعال‌سازی'),
                      ),
                    ),
                    const Divider(height: 1, color: Color(0xFF334155)),
                    ListTile(
                      leading: Icon(
                        Icons.battery_saver_outlined,
                        color: _ignoringBatteryOpt ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                      ),
                      title: const Text(
                        'بهینه‌سازی باتری (بیدارباش دائمی)',
                        style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        _ignoringBatteryOpt
                            ? 'اپ از محدودیت باتری معاف است.'
                            : 'برای جلوگیری از قطع شدن شنود توسط سیستم‌عامل، معافیت باتری را تایید کنید.',
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          await _nativeAudio.requestIgnoreBatteryOptimizations();
                          await Future.delayed(const Duration(milliseconds: 500));
                          await _loadSettings();
                        },
                        child: Text(_ignoringBatteryOpt ? 'فعال' : 'تنظیم'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Logout Button
              if (_user != null) ...[
                OutlinedButton.icon(
                  onPressed: _handleLogout,
                  icon: const Icon(Icons.logout, color: Color(0xFFEF4444)),
                  label: const Text('خروج از حساب کاربری', style: TextStyle(color: Color(0xFFEF4444))),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFEF4444)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 24),
              ],

              // Version info footer
              const Center(
                child: Text(
                  'AVA 12 · نسخه 2.0.15+15',
                  style: TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
