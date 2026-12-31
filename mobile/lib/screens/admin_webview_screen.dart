import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/ava_colors.dart';
import '../theme/ava_theme.dart';

class AdminWebViewScreen extends StatefulWidget {
  final String baseUrl;

  const AdminWebViewScreen({super.key, required this.baseUrl});

  @override
  State<AdminWebViewScreen> createState() => _AdminWebViewScreenState();
}

class _AdminWebViewScreenState extends State<AdminWebViewScreen> {
  static const String _viewType = 'com.smartbuilding.ava/admin_webview';

  MethodChannel? _channel;
  bool _isLoading = true;
  String? _loadError;

  String? get _validatedAdminUrl {
    final clean = widget.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final parsed = Uri.tryParse(clean);
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      return null;
    }
    return '${parsed.scheme}://${parsed.authority}${parsed.path.replaceAll(RegExp(r'/+$'), '')}/admin';
  }

  String get _adminUrl => _validatedAdminUrl ?? '';

  void _onPlatformViewCreated(int id) {
    final ch = MethodChannel('${_viewType}_$id');
    _channel = ch;
    ch.setMethodCallHandler((call) async {
      if (!mounted) return;
      switch (call.method) {
        case 'onPageStarted':
          setState(() {
            _isLoading = true;
            _loadError = null;
          });
          break;
        case 'onPageFinished':
          setState(() => _isLoading = false);
          break;
        case 'onError':
          final args = call.arguments as Map?;
          final desc = args?['description']?.toString() ?? 'خطای بارگذاری صفحه';
          setState(() {
            _isLoading = false;
            _loadError = 'بارگذاری پنل مدیریت ناموفق بود: $desc';
          });
          break;
      }
    });
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = !kIsWeb && Platform.isAndroid;
    return Scaffold(
      backgroundColor: AvaColors.background,
      appBar: AppBar(
        backgroundColor: AvaColors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: AvaColors.borderSubtle),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'پنل مدیریت AVA',
              style: TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AvaColors.textPrimary,
              ),
            ),
            Text(
              _adminUrl,
              style: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 10,
                color: AvaColors.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AvaColors.textPrimary),
            tooltip: 'بارگذاری مجدد',
            onPressed: () {
              setState(() {
                _loadError = null;
                _isLoading = true;
              });
              _channel?.invokeMethod('reload');
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          if (isAndroid && _validatedAdminUrl != null)
            AndroidView(
              viewType: _viewType,
              creationParams: {'url': _validatedAdminUrl!},
              creationParamsCodec: const StandardMessageCodec(),
              onPlatformViewCreated: _onPlatformViewCreated,
            )
          else
            Center(
              child: Text(
                _validatedAdminUrl == null
                    ? 'آدرس پنل مدیریت نامعتبر است.'
                    : 'برای مدیریت از مرورگر به آدرس $_adminUrl مراجعه کنید.',
                style: const TextStyle(color: Colors.white),
              ),
            ),
          if (_loadError != null)
            Container(
              color: AvaColors.background,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.cloud_off_rounded, color: AvaColors.red, size: 42),
                      const SizedBox(height: 12),
                      Text(
                        _loadError!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          color: AvaColors.red,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AvaColors.orange,
                          foregroundColor: Colors.black,
                        ),
                        onPressed: _validatedAdminUrl == null
                            ? null
                            : () {
                                setState(() {
                                  _loadError = null;
                                  _isLoading = true;
                                });
                                _channel?.invokeMethod('loadUrl', {'url': _validatedAdminUrl});
                              },
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('تلاش مجدد'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_isLoading)
            const LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: AvaColors.surface,
              color: AvaColors.orange,
            ),
        ],
      ),
    );
  }
}
