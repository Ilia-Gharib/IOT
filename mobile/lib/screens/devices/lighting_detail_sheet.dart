import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/tactile_3d_slider.dart';
import '../../widgets/ava/wheel_time_picker.dart';
import 'device_detail_widgets.dart';

/// Phase 04 — Exact Stitch detail screens for the 4 Lighting devices:
/// 1. `lcp-switch` (کلید ۴ پل)
/// 2. `lcp-chandelier` (لوستر سقفی)
/// 3. `lcp-lamp` (آباژور هوشمند)
/// 4. `lcp-led-strip` (ریسه LED)
class LightingDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const LightingDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<LightingDetailScreen> createState() => _LightingDetailScreenState();
}

class _LightingDetailScreenState extends State<LightingDetailScreen> {
  static const List<({String id, String label, Color swatch})> _colorTemps = [
    (id: 'warm', label: 'گرم', swatch: Color(0xFFFFB347)),
    (id: 'neutral', label: 'طبیعی', swatch: Color(0xFFFFF1DC)),
    (id: 'cool', label: 'سفید سرد', swatch: Color(0xFFCBE7FF)),
  ];

  static const List<Color> _rgbSwatches = [
    Color(0xFFFF8A00),
    Color(0xFFFFB347),
    Color(0xFFFF5E7E),
    Color(0xFFA78BFA),
    Color(0xFF38BDF8),
    Color(0xFF34D399),
  ];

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

  void _setStateField(String key, dynamic value, {bool? isOn, String? subtitle, String? badge}) {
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

  Color _parseHexColor(String hex) {
    final clean = hex.replaceAll('#', '');
    final intVal = int.tryParse(clean.length == 6 ? 'FF$clean' : clean, radix: 16);
    return Color(intVal ?? 0xFFFF8A00);
  }

  String _colorToHex(Color c) {
    final r = (c.r * 255).round().toRadixString(16).padLeft(2, '0');
    final g = (c.g * 255).round().toRadixString(16).padLeft(2, '0');
    final b = (c.b * 255).round().toRadixString(16).padLeft(2, '0');
    return '#${r.toUpperCase()}${g.toUpperCase()}${b.toUpperCase()}';
  }

  @override
  Widget build(BuildContext context) {
    final iconKey = _device.iconKey;
    final bool isWallSwitch = iconKey == 'wall_switch';
    final bool isChandelier = iconKey == 'light' || iconKey == 'chandelier';
    final bool isLamp = iconKey == 'lamp' || iconKey == 'table_lamp';
    final bool isLedStrip = iconKey == 'led_strip';

    final int brightness = (_device.state['brightness'] as num?)?.toInt() ?? 75;
    final String colorTemp = _device.state['colorTemp']?.toString() ?? 'warm';
    final String colorHex = _device.state['colorHex']?.toString() ?? '#FFB347';
    final Color rgbColor = _parseHexColor(colorHex);

    final List<bool> gangs = (_device.state['gangs'] is List)
        ? List<bool>.from((_device.state['gangs'] as List).map((e) => e == true))
        : [true, true, false, false];
    final int activeGangs = gangs.where((g) => g).length;

    final String heroText = isWallSwitch
        ? (_device.isOn ? '$activeGangs از ۴ پل روشن' : 'همه پل‌ها خاموش')
        : (_device.isOn ? '$brightness٪' : 'خاموش');

    return DeviceDetailFrame(
      device: _device,
      onRetryConnection: () => _commit(
        _device.copyWith(
          connection: DeviceConnection.connected,
          subtitle: _device.isOn ? 'روشن' : 'خاموش',
        ),
      ),
      children: [
        DeviceHeroCard(
          device: _device,
          heroValue: heroText,
          glowColor: isLedStrip ? rgbColor : AvaColors.orange,
          onTogglePower: () {
            final nextOn = !_device.isOn;
            if (isWallSwitch) {
              final nextGangs = List<bool>.filled(4, nextOn);
              _commit(
                _device.copyWith(
                  isOn: nextOn,
                  subtitle: nextOn ? '۴ از ۴ پل روشن' : 'خاموش',
                  state: Map<String, dynamic>.from(_device.state)
                    ..['gangs'] = nextGangs,
                ),
              );
            } else {
              _commit(
                _device.copyWith(
                  isOn: nextOn,
                  valueBadge: '$brightness%',
                  subtitle: nextOn ? 'روشن · $brightness٪' : 'خاموش · $brightness٪',
                ),
              );
            }
          },
        ),
        const SizedBox(height: 16),

        // 1. 4-Gang Wall Switch (`wall_switch`)
        if (isWallSwitch) ...[
          DeviceSectionCard(
            title: 'کنترل ۴ پل مستقل',
            child: Column(
              children: [
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: 4,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 2.0,
                  ),
                  itemBuilder: (_, idx) {
                    final bool on = gangs[idx];
                    final names = (_device.state['gangNames'] is List)
                        ? List<String>.from(
                            (_device.state['gangNames'] as List)
                                .map((e) => e.toString()),
                          )
                        : ['پل ۱', 'پل ۲', 'پل ۳', 'پل ۴'];
                    return GestureDetector(
                      onTap: _device.isDisconnected
                          ? null
                          : () {
                              HapticFeedback.lightImpact();
                              final nextGangs = List<bool>.from(gangs);
                              nextGangs[idx] = !nextGangs[idx];
                              final count = nextGangs.where((g) => g).length;
                              _setStateField(
                                'gangs',
                                nextGangs,
                                isOn: count > 0,
                                subtitle: count > 0
                                    ? '$count از ۴ پل روشن'
                                    : 'خاموش',
                              );
                            },
                      onLongPress: () => _renameGangDialog(idx, names),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: on ? AvaColors.orange : AvaColors.background,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: on ? AvaColors.orange : AvaColors.border,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  names[idx],
                                  style: TextStyle(
                                    fontFamily: AvaTheme.fontFamily,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: on
                                        ? Colors.black
                                        : AvaColors.textPrimary,
                                  ),
                                ),
                                Text(
                                  on ? 'روشن' : 'خاموش',
                                  style: TextStyle(
                                    fontFamily: AvaTheme.fontFamily,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: on
                                        ? Colors.black.withValues(alpha: 0.72)
                                        : AvaColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                            Icon(
                              Icons.power_settings_new_rounded,
                              size: 20,
                              color: on ? Colors.black : AvaColors.textMuted,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 10),
                const Text(
                  'برای تغییر نام هر پل، آن را کمی نگه دارید.',
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 11,
                    color: AvaColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'تنظیمات کلید',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'پس از قطع برق',
                  options: const ['آخرین وضعیت', 'روشن', 'خاموش'],
                  selected:
                      _device.state['powerLossMode']?.toString() ?? 'آخرین وضعیت',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setStateField('powerLossMode', v),
                ),
                const SizedBox(height: 16),
                StitchChipSelector(
                  label: 'تایمر خاموشی',
                  options: const ['غیرفعال', '۱۵ دقیقه', '۳۰ دقیقه', '۶۰ دقیقه'],
                  selected:
                      _device.state['countdownMin']?.toString() ?? '۱۵ دقیقه',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setStateField('countdownMin', v),
                ),
                const Divider(height: 26, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'چراغ نشانگر شبانه (Night LED)',
                  value: _device.state['nightLed'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setStateField('nightLed', v),
                ),
                const SizedBox(height: 6),
                StitchToggleRow(
                  label: 'قفل کودک لمسی',
                  value: _device.state['childLock'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setStateField('childLock', v),
                ),
              ],
            ),
          ),
        ],

        // 2–4. Chandelier / Smart Lamp / LED Strip Shared Dimmer + Color Temp
        if (isChandelier || isLamp || isLedStrip) ...[
          DeviceSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Tactile3DSlider(
                  label: 'شدت روشنایی',
                  value: brightness.toDouble(),
                  min: 5,
                  max: 100,
                  unit: '٪',
                  disabled: _device.isDisconnected,
                  accentColor: isLedStrip ? rgbColor : AvaColors.orange,
                  onChanged: (val) {
                    final int b = val.round();
                    _setStateField(
                      'brightness',
                      b,
                      isOn: true,
                      badge: '$b%',
                      subtitle: 'روشن · $b٪',
                    );
                  },
                ),
                const SizedBox(height: 18),
                const Text(
                  'دمای رنگ نور',
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AvaColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: _colorTemps.map((opt) {
                    final bool active = colorTemp == opt.id;
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: GestureDetector(
                          onTap: _device.isDisconnected
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  _setStateField('colorTemp', opt.id, isOn: true);
                                },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            height: 44,
                            decoration: BoxDecoration(
                              color: active
                                  ? AvaColors.orangeSoft
                                  : AvaColors.background,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: active
                                    ? AvaColors.orange
                                    : AvaColors.border,
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 13,
                                  height: 13,
                                  decoration: BoxDecoration(
                                    color: opt.swatch,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.2),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  opt.label,
                                  style: TextStyle(
                                    fontFamily: AvaTheme.fontFamily,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: active
                                        ? AvaColors.textPrimary
                                        : AvaColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                if (isLedStrip) ...[
                  const SizedBox(height: 18),
                  const Text(
                    'طیف رنگ RGB',
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AvaColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: _rgbSwatches.map((swatch) {
                      final hex = _colorToHex(swatch);
                      final bool active = colorHex.toUpperCase() == hex;
                      return GestureDetector(
                        onTap: _device.isDisconnected
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                _setStateField('colorHex', hex, isOn: true);
                              },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: active ? 42 : 38,
                          height: active ? 42 : 38,
                          decoration: BoxDecoration(
                            color: swatch,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: active
                                  ? Colors.white
                                  : Colors.white.withValues(alpha: 0.14),
                              width: active ? 2.5 : 1,
                            ),
                            boxShadow: active
                                ? [
                                    BoxShadow(
                                      color: swatch.withValues(alpha: 0.45),
                                      blurRadius: 16,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        // 2. Chandelier Stitch options (`light`)
        if (isChandelier)
          DeviceSectionCard(
            title: 'صحنه و تنظیمات لوستر',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'صحنه‌های آماده (با دمای رنگ K)',
                  options: const ['مطالعه', 'شب', 'سینما', 'طلوع'],
                  selected: _device.state['scenePreset']?.toString() ?? 'مطالعه',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setStateField('scenePreset', v, isOn: true),
                ),
                const SizedBox(height: 16),
                StitchChipSelector(
                  label: 'پس از قطع برق',
                  options: const ['آخرین وضعیت', 'روشن', 'خاموش'],
                  selected:
                      _device.state['powerLossMode']?.toString() ?? 'آخرین وضعیت',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setStateField('powerLossMode', v),
                ),
                const SizedBox(height: 16),
                StitchChipSelector(
                  label: 'خاموشی خودکار',
                  options: const ['غیرفعال', '۱۵ دقیقه', '۳۰ دقیقه', '۶۰ دقیقه'],
                  selected: _device.state['autoOffMin']?.toString() ?? 'غیرفعال',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setStateField('autoOffMin', v),
                ),
              ],
            ),
          ),

        // 3. Smart Lamp Stitch options (`lamp`)
        if (isLamp)
          DeviceSectionCard(
            title: 'افکت و تنظیمات آباژور',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'افکت نوری',
                  options: const ['ثابت', 'شمع', 'تنفس', 'غروب'],
                  selected: _device.state['effect']?.toString() ?? 'ثابت',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setStateField('effect', v, isOn: true),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'حالت شب (Night Mode)',
                  value: _device.state['nightMode'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setStateField('nightMode', v),
                ),
                const SizedBox(height: 14),
                StitchChipSelector(
                  label: 'پس از قطع برق',
                  options: const ['آخرین وضعیت', 'روشن', 'خاموش'],
                  selected:
                      _device.state['powerLossMode']?.toString() ?? 'آخرین وضعیت',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setStateField('powerLossMode', v),
                ),
              ],
            ),
          ),

        // 4. LED Strip Stitch options (`led_strip`)
        if (isLedStrip)
          DeviceSectionCard(
            title: 'افکت‌های پویا RGBWW',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'افکت پویا RGBWW',
                  options: const ['رنگین‌کمان', 'ثابت', 'موج', 'تنفس'],
                  selected: _device.state['effect']?.toString() ?? 'رنگین‌کمان',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setStateField('effect', v, isOn: true),
                ),
                const SizedBox(height: 16),
                StitchChipSelector(
                  label: 'سرعت افکت',
                  options: const ['۳۰٪', '۶۰٪', '۱۰۰٪'],
                  selected: _device.state['effectSpeed']?.toString() ?? '۶۰٪',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setStateField('effectSpeed', v),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'هماهنگی با موزیک (Music Sync)',
                  value: _device.state['musicSync'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setStateField('musicSync', v),
                ),
                const SizedBox(height: 14),
                StitchChipSelector(
                  label: 'پس از قطع برق',
                  options: const ['آخرین وضعیت', 'روشن', 'خاموش'],
                  selected:
                      _device.state['powerLossMode']?.toString() ?? 'آخرین وضعیت',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setStateField('powerLossMode', v),
                ),
              ],
            ),
          ),

        const SizedBox(height: 16),

        // Shared Sleep / Auto-Off WheelTimePicker
        DeviceSectionCard(
          title: 'زمان‌بندی خاموشی',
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
    );
  }

  Future<void> _renameGangDialog(int idx, List<String> names) async {
    final ctrl = TextEditingController(text: names[idx]);
    final nextName = await showDialog<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AvaColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AvaColors.border),
          ),
          title: Text(
            'تغییر نام پل ${idx + 1}',
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AvaColors.textPrimary,
            ),
          ),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              color: AvaColors.textPrimary,
            ),
            decoration: const InputDecoration(hintText: 'مثلاً چراغ پذیرایی'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('انصراف'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
              style: ElevatedButton.styleFrom(
                backgroundColor: AvaColors.orange,
                foregroundColor: Colors.black,
              ),
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (nextName != null && nextName.isNotEmpty) {
      final updated = List<String>.from(names);
      updated[idx] = nextName;
      _setStateField('gangNames', updated);
    }
  }
}
