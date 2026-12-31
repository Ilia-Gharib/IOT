import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/smart_device.dart';
import '../../services/security_lock_service.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/tactile_3d_slider.dart';
import 'device_detail_widgets.dart';

/// Phase 07 — Exact Stitch detail screens for Critical Access & Security (4 devices):
/// 1. `sec-lock` (قفل هوشمند ورودی — biometric/PIN gate on unlock)
/// 2. `sec-garage` (در پارکینگ — biometric/PIN gate on open)
/// 3. `sec-siren` (آژیر امنیتی — confirm dialog before test trigger)
/// 4. `sec-valve` (شیر قطع‌کن آب — confirm dialog before shutoff)
class SecurityAccessDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const SecurityAccessDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<SecurityAccessDetailScreen> createState() =>
      _SecurityAccessDetailScreenState();
}

class _SecurityAccessDetailScreenState
    extends State<SecurityAccessDetailScreen> {
  late SmartDevice _device;

  @override
  void initState() {
    super.initState();
    _device = widget.device;
  }

  void _commit(SmartDevice next) {
    setState(() => _device = next);
    widget.onUpdate(next);
  }

  void _setField(
    String key,
    dynamic value, {
    bool? isOn,
    String? subtitle,
    String? badge,
  }) {
    final nextState = Map<String, dynamic>.from(_device.state)..[key] = value;
    _commit(
      _device.copyWith(
        state: nextState,
        isOn: isOn ?? _device.isOn,
        subtitle: subtitle ?? _device.subtitle,
        valueBadge: badge ?? _device.valueBadge,
      ),
    );
  }

  Future<bool> _confirmCriticalAction({
    required String title,
    required String message,
    required String confirmLabel,
    Color color = AvaColors.red,
  }) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AvaColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AvaColors.border),
          ),
          title: Row(
            children: [
              Icon(Icons.shield_outlined, color: color, size: 22),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AvaColors.textPrimary,
                ),
              ),
            ],
          ),
          content: Text(
            message,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 13,
              color: AvaColors.textSecondary,
              height: 1.5,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('انصراف'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: color,
                foregroundColor: Colors.white,
              ),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ),
    );
    return res == true;
  }

  Future<void> _handleLockToggle() async {
    final bool isLocked = _device.state['isLocked'] ?? _device.isOn;
    if (isLocked) {
      final authorized =
          await SecurityLockService.instance.authorizeSensitiveAction(
        context,
        title: 'تأیید باز کردن قفل',
        subtitle: 'برای باز کردن قفل ورودی، اثر انگشت یا رمز را وارد کنید',
      );
      if (!authorized || !mounted) return;
      _setField(
        'isLocked',
        false,
        isOn: false,
        subtitle: 'باز شده',
      );
    } else {
      HapticFeedback.mediumImpact();
      _setField(
        'isLocked',
        true,
        isOn: true,
        subtitle: 'قفل شده',
      );
    }
  }

  Future<void> _handleGarageMove(int targetPos) async {
    final int currentPos =
        (_device.state['curtainPosition'] as num?)?.toInt() ?? 0;
    if (targetPos > currentPos && currentPos == 0) {
      final authorized =
          await SecurityLockService.instance.authorizeSensitiveAction(
        context,
        title: 'تأیید باز کردن پارکینگ',
        subtitle: 'برای باز کردن در پارکینگ، اثر انگشت یا رمز را وارد کنید',
      );
      if (!authorized || !mounted) return;
    }
    _setField(
      'curtainPosition',
      targetPos,
      isOn: targetPos > 0,
      badge: '$targetPos%',
      subtitle: targetPos == 0
          ? 'بسته'
          : (targetPos == 100 ? 'باز کامل' : 'باز · $targetPos٪'),
    );
  }

  Future<void> _handleValveToggle() async {
    if (_device.isOn) {
      final ok = await _confirmCriticalAction(
        title: 'قطع شیر اصلی آب',
        message: 'آیا مطمئن هستید که می‌خواهید جریان آب ساختمان را قطع کنید؟',
        confirmLabel: 'بله، قطع کن',
      );
      if (!ok || !mounted) return;
      _commit(
        _device.copyWith(isOn: false, subtitle: 'بسته · قطع شده'),
      );
    } else {
      HapticFeedback.mediumImpact();
      _commit(
        _device.copyWith(isOn: true, subtitle: 'باز · ایمن'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = _device.iconKey;
    final bool isLock = key == 'lock';
    final bool isGarage = key == 'garage_door';
    final bool isSiren = key == 'siren';
    final bool isValve = key == 'shutoff_valve';

    final bool isLocked = _device.state['isLocked'] ?? _device.isOn;
    final int garagePos =
        (_device.state['curtainPosition'] as num?)?.toInt() ?? 0;
    final int sirenVolume =
        (_device.state['sirenVolume'] as num?)?.toInt() ?? 85;
    final int battery = (_device.state['battery'] as num?)?.toInt() ?? 88;

    final String heroText = isLock
        ? (isLocked ? 'قفل شده' : 'باز شده')
        : isGarage
            ? (garagePos == 0 ? 'بسته' : 'باز · $garagePos٪')
            : isSiren
                ? (_device.isOn ? 'مسلح' : 'غیرمسلح')
                : (_device.isOn ? 'باز · ایمن' : 'بسته · قطع');

    final Color glow = isLock
        ? (isLocked ? AvaColors.green : AvaColors.red)
        : isSiren && _device.isOn
            ? AvaColors.red
            : isValve && !_device.isOn
                ? AvaColors.red
                : AvaColors.orange;

    return DeviceDetailFrame(
      device: _device,
      onRetryConnection: () => _commit(
        _device.copyWith(connection: DeviceConnection.connected),
      ),
      children: [
        DeviceHeroCard(
          device: _device,
          heroValue: heroText,
          glowColor: glow,
          onTogglePower: () async {
            if (isLock) {
              await _handleLockToggle();
            } else if (isGarage) {
              await _handleGarageMove(garagePos > 0 ? 0 : 100);
            } else if (isValve) {
              await _handleValveToggle();
            } else {
              final nextOn = !_device.isOn;
              _commit(
                _device.copyWith(
                  isOn: nextOn,
                  subtitle: nextOn ? 'مسلح' : 'غیرمسلح',
                ),
              );
            }
          },
        ),
        const SizedBox(height: 16),

        // 1. Smart Door Lock (`lock`)
        if (isLock) ...[
          DeviceSectionCard(
            title: 'وضعیت باتری و دسترسی',
            child: Row(
              children: [
                Expanded(
                  child: _MiniInfoBox(
                    icon: Icons.battery_charging_full_rounded,
                    color: AvaColors.green,
                    label: 'باتری قفل',
                    value: '$battery٪',
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: _MiniInfoBox(
                    icon: Icons.verified_user_outlined,
                    color: AvaColors.cyan,
                    label: 'احراز هویت',
                    value: 'اثر انگشت / رمز',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'تنظیمات امنیتی قفل',
            child: Column(
              children: [
                StitchToggleRow(
                  label: 'قفل خودکار پس از ۳۰ ثانیه',
                  value: _device.state['autoLock'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('autoLock', v),
                ),
                StitchToggleRow(
                  label: 'حالت خروج از خانه (هشدار دستکاری)',
                  value: _device.state['awayMode'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('awayMode', v),
                ),
                StitchToggleRow(
                  label: 'اعلان صوتی هنگام باز شدن',
                  value: _device.state['voiceAlert'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('voiceAlert', v),
                ),
              ],
            ),
          ),
        ],

        // 2. Garage Door (`garage_door`)
        if (isGarage) ...[
          DeviceSectionCard(
            title: 'کنترل جک پارکینگ',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Tactile3DSlider(
                  label: 'میزان باز شدن در',
                  value: garagePos.toDouble(),
                  min: 0,
                  max: 100,
                  unit: '٪',
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _handleGarageMove(v.round()),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _device.isDisconnected
                            ? null
                            : () => _handleGarageMove(100),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AvaColors.orangeSoft,
                          foregroundColor: AvaColors.orange,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: const BorderSide(color: AvaColors.orangeBorder),
                          ),
                        ),
                        child: const Text('باز کردن'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _device.isDisconnected
                            ? null
                            : () => _commit(
                                  _device.copyWith(
                                    subtitle: 'متوقف · $garagePos٪',
                                  ),
                                ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AvaColors.textPrimary,
                          side: const BorderSide(color: AvaColors.border),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('توقف'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _device.isDisconnected
                            ? null
                            : () => _handleGarageMove(0),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AvaColors.textSecondary,
                          side: const BorderSide(color: AvaColors.border),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('بستن'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'تنظیمات ایمنی پارکینگ',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'بسته شدن خودکار پس از',
                  options: const ['غیرفعال', '۵ دقیقه', '۱۰ دقیقه'],
                  selected: _device.state['autoClose']?.toString() ?? '۵ دقیقه',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('autoClose', v),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'چشمی ایمنی تشخیص مانع',
                  value: _device.state['obstacleSensor'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('obstacleSensor', v),
                ),
              ],
            ),
          ),
        ],

        // 3. Security Siren (`siren`)
        if (isSiren) ...[
          DeviceSectionCard(
            title: 'تنظیمات آژیر امنیتی',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Tactile3DSlider(
                  label: 'شدت صدا',
                  value: sirenVolume.toDouble(),
                  min: 20,
                  max: 100,
                  unit: '٪',
                  accentColor: AvaColors.red,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('sirenVolume', v.round()),
                ),
                const SizedBox(height: 16),
                StitchChipSelector(
                  label: 'نوع صدای آژیر',
                  options: const ['امنیتی', 'آتش', 'هشدار ملایم'],
                  selected: _device.state['alarmTone']?.toString() ?? 'امنیتی',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('alarmTone', v),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'چشمک‌زن هشدار LED',
                  value: _device.state['strobeLight'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('strobeLight', v),
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: _device.isDisconnected
                      ? null
                      : () async {
                          final ok = await _confirmCriticalAction(
                            title: 'تست صدای آژیر',
                            message:
                                'آژیر برای ۵ ثانیه با صدای بلند پخش خواهد شد. ادامه می‌دهید؟',
                            confirmLabel: 'اجرای تست',
                            color: AvaColors.orange,
                          );
                          if (ok && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('تست ۵ ثانیه‌ای آژیر فعال شد.'),
                              ),
                            );
                          }
                        },
                  icon: const Icon(Icons.campaign_rounded, size: 18),
                  label: const Text('تست آژیر (۵ ثانیه)'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AvaColors.red,
                    side: BorderSide(color: AvaColors.red.withValues(alpha: 0.4)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        // 4. Water Shutoff Valve (`shutoff_valve`)
        if (isValve) ...[
          const Row(
            children: [
              Expanded(
                child: _MiniInfoBox(
                  icon: Icons.water_drop_outlined,
                  color: AvaColors.cyan,
                  label: 'فشار خط',
                  value: '۳.۲ bar',
                ),
              ),
              SizedBox(width: 10),
              Expanded(
                child: _MiniInfoBox(
                  icon: Icons.speed_rounded,
                  color: AvaColors.green,
                  label: 'دبی لحظه‌ای',
                  value: '۲.۴ L/m',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'تنظیمات ایمنی شیر برقی آب',
            child: Column(
              children: [
                StitchToggleRow(
                  label: 'قطع خودکار هنگام تشخیص نشت',
                  value: _device.state['autoShutoff'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('autoShutoff', v),
                ),
                StitchToggleRow(
                  label: 'تست سلامت ماهانه شیر برقی',
                  value: _device.state['weeklyTest'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('weeklyTest', v),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _MiniInfoBox extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _MiniInfoBox({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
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
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 11,
                  color: AvaColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AvaColors.textPrimary,
              fontFeatures: AvaTheme.tabularNumbers,
            ),
          ),
        ],
      ),
    );
  }
}
