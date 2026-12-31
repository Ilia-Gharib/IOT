import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/tactile_3d_slider.dart';
import '../../widgets/ava/wheel_time_picker.dart';
import 'device_detail_widgets.dart';

/// Phase 05 — Exact Stitch detail screens for Curtain & Power (4 devices):
/// 1. `lcp-curtain` (پرده برقی)
/// 2. `lcp-plug` (پریز هوشمند)
/// 3. `lcp-breaker` (فیوز هوشمند — with trip confirmation dialog)
/// 4. `lcp-charger` (شارژر بی‌سیم)
class CurtainPowerDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const CurtainPowerDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<CurtainPowerDetailScreen> createState() =>
      _CurtainPowerDetailScreenState();
}

class _CurtainPowerDetailScreenState extends State<CurtainPowerDetailScreen> {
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

  Future<void> _confirmBreakerCut() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AvaColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AvaColors.border),
          ),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: AvaColors.red, size: 22),
              SizedBox(width: 8),
              Text(
                'قطع برق فیوز',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AvaColors.textPrimary,
                ),
              ),
            ],
          ),
          content: const Text(
            'آیا مطمئن هستید که می‌خواهید جریان این فیوز را قطع کنید؟ تمام تجهیزات متصل به آن خاموش خواهند شد.',
            style: TextStyle(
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
                backgroundColor: AvaColors.red,
                foregroundColor: Colors.white,
              ),
              child: const Text('بله، قطع کن'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      _commit(
        _device.copyWith(
          isOn: false,
          subtitle: 'قطع شده توسط کاربر',
          valueBadge: 'OFF',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = _device.iconKey;
    final bool isCurtain = key == 'curtain' || key == 'curtains';
    final bool isPlug = key == 'plug' || key == 'power';
    final bool isBreaker = key == 'breaker';
    final bool isCharger = key == 'wireless_charger';

    final int curtainPos =
        (_device.state['curtainPosition'] as num?)?.toInt() ??
            (_device.isOn ? 100 : 0);
    final int watts = _device.isOn
        ? ((_device.state['powerWatts'] as num?)?.toInt() ?? (isCharger ? 15 : 145))
        : 0;
    final int voltage = (_device.state['voltage'] as num?)?.toInt() ?? 229;
    final double amps = _device.isOn
        ? ((_device.state['currentAmps'] as num?)?.toDouble() ?? 12.4)
        : 0.0;
    final int tempC = (_device.state['temperatureC'] as num?)?.toInt() ?? 34;

    final String heroText = isCurtain
        ? '$curtainPos٪'
        : isBreaker
            ? (_device.isOn ? 'وصل · ${amps.toStringAsFixed(1)}A' : 'قطع شده')
            : '${watts}W';

    return DeviceDetailFrame(
      device: _device,
      onRetryConnection: () => _commit(
        _device.copyWith(connection: DeviceConnection.connected),
      ),
      children: [
        DeviceHeroCard(
          device: _device,
          heroValue: heroText,
          glowColor: isBreaker && !_device.isOn ? AvaColors.red : AvaColors.orange,
          onTogglePower: () async {
            if (isBreaker) {
              if (_device.isOn) {
                if (_device.state['accidentalLock'] == true) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'قفل جلوگیری از قطع تصادفی فعال است. ابتدا آن را خاموش کنید.',
                      ),
                    ),
                  );
                  return;
                }
                await _confirmBreakerCut();
              } else {
                _commit(
                  _device.copyWith(
                    isOn: true,
                    subtitle: 'وصل • ${amps > 0 ? amps.toStringAsFixed(1) : "12.4"}A',
                    valueBadge: '$tempC°',
                  ),
                );
              }
              return;
            }
            final nextOn = !_device.isOn;
            if (isCurtain) {
              final pos = nextOn ? (curtainPos > 0 ? curtainPos : 100) : 0;
              _setField(
                'curtainPosition',
                pos,
                isOn: nextOn,
                badge: '$pos%',
                subtitle: nextOn ? 'باز · $pos٪' : 'بسته · ۰٪',
              );
            } else {
              final nextW = nextOn
                  ? ((_device.state['powerWatts'] as num?)?.toInt() ??
                      (isCharger ? 15 : 145))
                  : 0;
              _commit(
                _device.copyWith(
                  isOn: nextOn,
                  valueBadge: '${nextW}W',
                  subtitle: nextOn ? 'فعال · ${nextW}W' : 'خاموش · 0W',
                ),
              );
            }
          },
        ),
        const SizedBox(height: 16),

        // 1. Electric Curtain (`curtain`)
        if (isCurtain) ...[
          DeviceSectionCard(
            title: 'موقعیت پرده',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Animated Drape Preview matching DeviceDetailScreen.tsx
                Container(
                  height: 112,
                  decoration: BoxDecoration(
                    color: AvaColors.backgroundDeep,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AvaColors.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final double panelW = constraints.maxWidth *
                              ((100 - curtainPos) / 200.0);
                          return Stack(
                            children: [
                              AnimatedPositioned(
                                duration: const Duration(milliseconds: 300),
                                curve: Curves.easeOutCubic,
                                top: 0,
                                bottom: 0,
                                right: 0,
                                width: panelW,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.centerRight,
                                      end: Alignment.centerLeft,
                                      colors: [
                                        AvaColors.orange.withValues(alpha: 0.4),
                                        AvaColors.orange.withValues(alpha: 0.1),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              AnimatedPositioned(
                                duration: const Duration(milliseconds: 300),
                                curve: Curves.easeOutCubic,
                                top: 0,
                                bottom: 0,
                                left: 0,
                                width: panelW,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.centerLeft,
                                      end: Alignment.centerRight,
                                      colors: [
                                        AvaColors.orange.withValues(alpha: 0.4),
                                        AvaColors.orange.withValues(alpha: 0.1),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      Center(
                        child: Icon(
                          Icons.curtains_rounded,
                          size: 36,
                          color: AvaColors.orange.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Tactile3DSlider(
                  label: 'میزان باز شدن پرده',
                  value: curtainPos.toDouble(),
                  min: 0,
                  max: 100,
                  unit: '٪',
                  disabled: _device.isDisconnected,
                  onChanged: (v) {
                    final pos = v.round();
                    _setField(
                      'curtainPosition',
                      pos,
                      isOn: pos > 0,
                      badge: '$pos%',
                      subtitle: pos > 0 ? 'باز · $pos٪' : 'بسته · ۰٪',
                    );
                  },
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _device.isDisconnected
                            ? null
                            : () => _setField(
                                  'curtainPosition',
                                  100,
                                  isOn: true,
                                  badge: '100%',
                                  subtitle: 'باز · ۱۰۰٪',
                                ),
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
                        child: const Text('باز کامل'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _device.isDisconnected
                            ? null
                            : () => _commit(
                                  _device.copyWith(
                                    subtitle: 'متوقف · $curtainPos٪',
                                  ),
                                ),
                        icon: const Icon(Icons.pause_rounded, size: 16),
                        label: const Text('توقف'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AvaColors.textPrimary,
                          side: const BorderSide(color: AvaColors.border),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _device.isDisconnected
                            ? null
                            : () => _setField(
                                  'curtainPosition',
                                  0,
                                  isOn: false,
                                  badge: '0%',
                                  subtitle: 'بسته · ۰٪',
                                ),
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
            title: 'تنظیمات موتور و زمان‌بندی پرده',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'موقعیت‌های سریع پرده',
                  options: const [
                    'بسته ۰٪',
                    'نیمه‌باز ۵۰٪',
                    'آفتاب‌گیر ۷۵٪',
                    'باز ۱۰۰٪',
                  ],
                  selected:
                      _device.state['presetPos']?.toString() ?? 'باز ۱۰۰٪',
                  disabled: _device.isDisconnected,
                  onSelected: (v) {
                    HapticFeedback.selectionClick();
                    final pos = v.contains('۰٪') && !v.contains('۵۰') && !v.contains('۱۰۰')
                        ? 0
                        : (v.contains('۵۰')
                            ? 50
                            : (v.contains('۷۵') ? 75 : 100));
                    final nextState = Map<String, dynamic>.from(_device.state)
                      ..['presetPos'] = v
                      ..['curtainPosition'] = pos;
                    _commit(
                      _device.copyWith(
                        state: nextState,
                        isOn: pos > 0,
                        valueBadge: '$pos%',
                        subtitle: pos > 0 ? 'باز · $pos٪' : 'بسته · ۰٪',
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),
                StitchChipSelector(
                  label: 'زاویه تیغه / نورگیر',
                  options: const ['۰°', '۴۵°', '۹۰°'],
                  selected: _device.state['slatTilt']?.toString() ?? '۴۵°',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('slatTilt', v),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'حالت حرکت بی‌صدا (Silent Mode)',
                  value: _device.state['silentMode'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('silentMode', v),
                ),
                StitchToggleRow(
                  label: 'کشیدن با دست (Touch & Go)',
                  value: _device.state['touchAndGo'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('touchAndGo', v),
                ),
                StitchToggleRow(
                  label: 'معکوس کردن جهت موتور',
                  value: _device.state['reverseDir'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('reverseDir', v),
                ),
                StitchToggleRow(
                  label: 'باز شدن خودکار با طلوع آفتاب',
                  value: _device.state['sunriseSchedule'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('sunriseSchedule', v),
                ),
                StitchToggleRow(
                  label: 'بسته شدن خودکار با غروب آفتاب',
                  value: _device.state['sunsetSchedule'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('sunsetSchedule', v),
                ),
              ],
            ),
          ),
        ],

        // 2. Smart Plug (`plug`)
        if (isPlug) ...[
          Row(
            children: [
              Expanded(
                child: _TelemetryTile(
                  icon: Icons.bolt_rounded,
                  iconColor: AvaColors.orange,
                  label: 'توان لحظه‌ای',
                  value: '$watts W',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _TelemetryTile(
                  icon: Icons.electrical_services_rounded,
                  iconColor: AvaColors.cyan,
                  label: 'ولتاژ خط',
                  value: '$voltage V',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'ایمنی و تنظیمات پریز',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'پس از قطع برق',
                  options: const ['آخرین وضعیت', 'روشن', 'خاموش'],
                  selected:
                      _device.state['powerLossMode']?.toString() ?? 'آخرین وضعیت',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('powerLossMode', v),
                ),
                const SizedBox(height: 16),
                StitchChipSelector(
                  label: 'حد ایمنی توان (Overload)',
                  options: const ['1500W', '2000W', '2500W'],
                  selected: _device.state['maxWatts']?.toString() ?? '2500W',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('maxWatts', v),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'محافظت اضافه‌بار خودکار',
                  value: _device.state['overloadProtect'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('overloadProtect', v),
                ),
                StitchToggleRow(
                  label: 'محافظ شارژ باتری (Charge Guard)',
                  value: _device.state['chargeGuard'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('chargeGuard', v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'تایمر خاموشی خودکار',
            child: WheelTimePicker(
              hour: (_device.state['timerHour'] as num?)?.toInt() ?? 0,
              minute: (_device.state['timerMin'] as num?)?.toInt() ?? 30,
              onChanged: (h, m) {
                final nextState = Map<String, dynamic>.from(_device.state)
                  ..['timerHour'] = h
                  ..['timerMin'] = m;
                _commit(_device.copyWith(state: nextState));
              },
            ),
          ),
        ],

        // 3. Smart Breaker (`breaker`)
        if (isBreaker) ...[
          Row(
            children: [
              Expanded(
                child: _TelemetryTile(
                  icon: Icons.bolt_rounded,
                  iconColor: AvaColors.orange,
                  label: 'جریان',
                  value: '${amps.toStringAsFixed(1)} A',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _TelemetryTile(
                  icon: Icons.electrical_services_rounded,
                  iconColor: AvaColors.cyan,
                  label: 'ولتاژ',
                  value: '$voltage V',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _TelemetryTile(
                  icon: Icons.thermostat_rounded,
                  iconColor: tempC >= 55 ? AvaColors.red : AvaColors.green,
                  label: 'دما',
                  value: '$tempC°C',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'حفاظت ولتاژ و جریان فیوز',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'حداقل ولتاژ مجاز',
                  options: const ['180V', '190V', '200V'],
                  selected: _device.state['minVoltLimit']?.toString() ?? '190V',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('minVoltLimit', v),
                ),
                const SizedBox(height: 16),
                StitchChipSelector(
                  label: 'حداکثر ولتاژ مجاز',
                  options: const ['240V', '245V', '250V'],
                  selected: _device.state['maxVoltLimit']?.toString() ?? '245V',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('maxVoltLimit', v),
                ),
                const SizedBox(height: 16),
                StitchChipSelector(
                  label: 'حداکثر جریان مجاز',
                  options: const ['16A', '25A', '32A'],
                  selected: _device.state['maxAmpLimit']?.toString() ?? '25A',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('maxAmpLimit', v),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'وصل مجدد خودکار پس از رفع خطا',
                  value: _device.state['autoReconnect'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('autoReconnect', v),
                ),
                StitchToggleRow(
                  label: 'قفل جلوگیری از قطع تصادفی',
                  value: _device.state['accidentalLock'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('accidentalLock', v),
                ),
              ],
            ),
          ),
        ],

        // 4. Wireless Charger (`wireless_charger`)
        if (isCharger) ...[
          Row(
            children: [
              Expanded(
                child: _TelemetryTile(
                  icon: Icons.battery_charging_full_rounded,
                  iconColor: AvaColors.green,
                  label: 'توان شارژ',
                  value: '$watts W',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _TelemetryTile(
                  icon: Icons.thermostat_rounded,
                  iconColor: AvaColors.cyan,
                  label: 'ولتاژ',
                  value: '$voltage V',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'تنظیمات شارژر بی‌سیم',
            child: Column(
              children: [
                StitchToggleRow(
                  label: 'شارژ سریع ۱۵ وات (Fast Charge)',
                  value: _device.state['fastCharge'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('fastCharge', v),
                ),
                StitchToggleRow(
                  label: 'خاموش کردن LED در شب',
                  value: _device.state['nightLedOff'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('nightLedOff', v),
                ),
                StitchToggleRow(
                  label: 'قطع خودکار هنگام شارژ کامل',
                  value: _device.state['autoCutoff'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('autoCutoff', v),
                ),
                StitchToggleRow(
                  label: 'اعلان تکمیل شارژ',
                  value: _device.state['notifyFull'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('notifyFull', v),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _TelemetryTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;

  const _TelemetryTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
  });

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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: iconColor),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 11,
                    color: AvaColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: AvaColors.textPrimary,
              fontFeatures: AvaTheme.tabularNumbers,
            ),
          ),
        ],
      ),
    );
  }
}
