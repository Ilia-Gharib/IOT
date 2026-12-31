import 'package:flutter/material.dart';
import '../services/connection_service.dart';
import '../theme/ava_colors.dart';
import '../theme/ava_theme.dart';

class PingTestPanel extends StatefulWidget {
  const PingTestPanel({super.key});

  @override
  State<PingTestPanel> createState() => _PingTestPanelState();
}

class _PingTestPanelState extends State<PingTestPanel> {
  final _conn = ConnectionService();

  bool _isTestingOffline = false;
  PingResult? _offlineResult;

  bool _isTestingOnline = false;
  PingResult? _onlineResult;

  Future<void> _testOffline() async {
    setState(() {
      _isTestingOffline = true;
      _offlineResult = null;
    });

    final res = await _conn.pingOffline();
    if (res.success) {
      await _conn.checkConnection();
    }

    if (!mounted) return;
    setState(() {
      _isTestingOffline = false;
      _offlineResult = res;
    });
  }

  Future<void> _testOnline() async {
    setState(() {
      _isTestingOnline = true;
      _onlineResult = null;
    });

    final res = await _conn.pingOnline();
    if (res.success) {
      await _conn.checkConnection();
    }

    if (!mounted) return;
    setState(() {
      _isTestingOnline = false;
      _onlineResult = res;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AvaColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AvaColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.network_ping_rounded, color: AvaColors.orange, size: 17),
              SizedBox(width: 8),
              Text(
                'تست زنده اتصال و پینگ (Health Ping)',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  color: AvaColors.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildPingButton(
                  title: 'آفلاین (وای‌فای محلی)',
                  subtext: _offlineResult?.testedUrl ?? 'LAN / Hotspot',
                  icon: Icons.wifi_rounded,
                  activeColor: AvaColors.green,
                  isLoading: _isTestingOffline,
                  result: _offlineResult,
                  onTap: _isTestingOffline ? null : _testOffline,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildPingButton(
                  title: 'آنلاین (کلودفلر)',
                  subtext: _onlineResult?.testedUrl ?? 'Cloudflare Tunnel',
                  icon: Icons.public_rounded,
                  activeColor: AvaColors.cyan,
                  isLoading: _isTestingOnline,
                  result: _onlineResult,
                  onTap: _isTestingOnline ? null : _testOnline,
                ),
              ),
            ],
          ),
          if (_offlineResult != null || _onlineResult != null) ...[
            const SizedBox(height: 10),
            if (_offlineResult != null)
              Text(
                'آفلاین (${_offlineResult!.testedUrl ?? "LAN"}): ${_offlineResult!.message}',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  color: _offlineResult!.success
                      ? AvaColors.green
                      : AvaColors.red,
                  fontSize: 10.5,
                  fontFeatures: AvaTheme.tabularNumbers,
                ),
              ),
            if (_onlineResult != null)
              Text(
                'آنلاین (${_onlineResult!.testedUrl ?? "Cloud"}): ${_onlineResult!.message}${_onlineResult!.details != null ? " | ${_onlineResult!.details}" : ""}',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  color: _onlineResult!.success
                      ? AvaColors.cyan
                      : AvaColors.red,
                  fontSize: 10.5,
                  fontFeatures: AvaTheme.tabularNumbers,
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildPingButton({
    required String title,
    required String subtext,
    required IconData icon,
    required Color activeColor,
    required bool isLoading,
    required PingResult? result,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: AvaColors.backgroundDeep,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: result == null
                ? activeColor.withValues(alpha: 0.35)
                : (result.success ? AvaColors.green : AvaColors.red),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(icon, size: 15, color: activeColor),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      color: activeColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    subtext,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      color: AvaColors.textMuted,
                      fontSize: 9.5,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                if (isLoading)
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      color: activeColor,
                    ),
                  )
                else if (result != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: (result.success ? AvaColors.green : AvaColors.red)
                          .withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          result.success
                              ? Icons.check_circle_rounded
                              : Icons.cancel_rounded,
                          size: 10,
                          color: result.success
                              ? AvaColors.green
                              : AvaColors.red,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          result.success ? '${result.latencyMs}ms' : 'قطع',
                          style: TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            color: result.success
                                ? AvaColors.green
                                : AvaColors.red,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            fontFeatures: AvaTheme.tabularNumbers,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Text(
                    'تست',
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      color: activeColor.withValues(alpha: 0.8),
                      fontSize: 9.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
