import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/tactile_3d_slider.dart';
import '../../widgets/ava/wheel_time_picker.dart';
import 'device_detail_widgets.dart';

/// Phase 06 — Exact Stitch detail screens for Climate & HVAC (5 devices):
/// 1. `hvac-split` (اسپلیت سالن)
/// 2. `hvac-thermostat` (ترموستات مرکزی — persistent presets + `+ حالت جدید`)
/// 3. `hvac-fan` (فن تهویه هوا)
/// 4. `hvac-purifier` (تصفیه هوا)
/// 5. `hvac-dehumidifier` (رطوبت‌گیر)
class ClimateDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const ClimateDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<ClimateDetailScreen> createState() => _ClimateDetailScreenState();
}

class _ClimateDetailScreenState extends State<ClimateDetailScreen> {
  static const List<({String id, String label, IconData icon})> _hvacModes = [
    (id: 'cool', label: 'سرمایش', icon: Icons.ac_unit_rounded),
    (id: 'heat', label: 'گرمایش', icon: Icons.local_fire_department_rounded),
    (id: 'fan', label: 'فن', icon: Icons.air_rounded),
    (id: 'auto', label: 'خودکار', icon: Icons.auto_awesome_rounded),
  ];

  late SmartDevice _device;
  List<Map<String, dynamic>> _presets = [];

  String get _presetStorageKey => 'ava_hvac_presets_${_device.id}';

  @override
  void initState() {
    super.initState();
    _device = widget.device;
    _presets = _defaultPresets();
    _loadPresets();
  }

  List<Map<String, dynamic>> _defaultPresets() {
    if (_device.iconKey == 'thermostat') {
      return [
        {'id': 'warm', 'label': 'گرم', 'tempC': 25, 'mode': 'heat'},
        {'id': 'away', 'label': 'خروج', 'tempC': 18, 'mode': 'auto'},
      ];
    }
    return [
      {'id': 'eco', 'label': 'اقتصادی', 'tempC': 25, 'mode': 'cool'},
      {'id': 'comfort', 'label': 'راحتی', 'tempC': 22, 'mode': 'cool'},
      {'id': 'sleep', 'label': 'خواب', 'tempC': 24, 'mode': 'auto'},
    ];
  }

  Future<void> _loadPresets() async {
    if (_device.iconKey != 'climate' &&
        _device.iconKey != 'ac_unit' &&
        _device.iconKey != 'thermostat') {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_presetStorageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List && mounted) {
        setState(() {
          _presets = decoded
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _savePresets() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_presetStorageKey, jsonEncode(_presets));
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

  String _modeLabel(String id) {
    for (final m in _hvacModes) {
      if (m.id == id) return m.label;
    }
    return 'سرمایش';
  }

  Future<void> _openAddPresetDialog(int currentTemp, String currentMode) async {
    final ctrl = TextEditingController();
    final label = await showDialog<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AvaColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AvaColors.border),
          ),
          title: const Text(
            'حالت دمایی جدید',
            style: TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AvaColors.textPrimary,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'ذخیره دمای $currentTemp°C در حالت ${_modeLabel(currentMode)}',
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 12,
                  color: AvaColors.textSecondary,
                  fontFeatures: AvaTheme.tabularNumbers,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  color: AvaColors.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: 'مثلاً مهمان یا شب آرام',
                  filled: true,
                  fillColor: AvaColors.surfaceDim,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: AvaColors.border),
                  ),
                ),
              ),
            ],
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
    if (label == null || label.isEmpty) return;
    setState(() {
      _presets = [
        ..._presets,
        {
          'id': 'preset-${DateTime.now().millisecondsSinceEpoch}',
          'label': label,
          'tempC': currentTemp,
          'mode': currentMode,
        },
      ];
    });
    await _savePresets();
  }

  @override
  Widget build(BuildContext context) {
    final key = _device.iconKey;
    final bool isSplitOrThermo =
        key == 'climate' || key == 'ac_unit' || key == 'thermostat';
    final bool isThermo = key == 'thermostat';
    final bool isFan = key == 'fan' || key == 'mode_fan';
    final bool isPurifier = key == 'purifier';
    final bool isDehumidifier = key == 'dehumidifier';

    final int targetTemp = (_device.state['targetTempC'] as num?)?.toInt() ?? 22;
    final int currentTemp =
        (_device.state['currentTempC'] as num?)?.toInt() ?? 24;
    final String hvacMode = _device.state['hvacMode']?.toString() ?? 'cool';
    final int targetHumidity =
        (_device.state['targetHumidityNum'] as num?)?.toInt() ?? 45;
    final int pm25 = (_device.state['pm25'] as num?)?.toInt() ?? 12;
    final int filterLife = (_device.state['filterLife'] as num?)?.toInt() ?? 84;
    final int tankPercent =
        (_device.state['tankPercent'] as num?)?.toInt() ?? 35;

    final String heroText = isSplitOrThermo
        ? (_device.isOn ? '$targetTemp°C' : 'خاموش')
        : isPurifier
            ? (_device.isOn ? 'PM $pm25' : 'خاموش')
            : isDehumidifier
                ? (_device.isOn ? 'هدف $targetHumidity٪' : 'خاموش')
                : (_device.isOn ? 'روشن' : 'خاموش');

    return DeviceDetailFrame(
      device: _device,
      onRetryConnection: () => _commit(
        _device.copyWith(connection: DeviceConnection.connected),
      ),
      children: [
        DeviceHeroCard(
          device: _device,
          heroValue: heroText,
          glowColor:
              hvacMode == 'cool' && isSplitOrThermo ? AvaColors.cyan : AvaColors.orange,
          onTogglePower: () {
            final nextOn = !_device.isOn;
            if (isSplitOrThermo) {
              _commit(
                _device.copyWith(
                  isOn: nextOn,
                  valueBadge: '$targetTemp°',
                  subtitle: nextOn
                      ? '${_modeLabel(hvacMode)} · $targetTemp°C'
                      : 'خاموش · $targetTemp°C',
                ),
              );
            } else {
              _commit(
                _device.copyWith(
                  isOn: nextOn,
                  subtitle: nextOn ? 'روشن' : 'خاموش',
                ),
              );
            }
          },
        ),
        const SizedBox(height: 16),

        // 1 & 2. Split AC / Central Thermostat
        if (isSplitOrThermo) ...[
          DeviceSectionCard(
            title: 'تنظیم دمای هدف',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _RoundStepButton(
                      icon: Icons.remove_rounded,
                      highlighted: false,
                      disabled: _device.isDisconnected,
                      onTap: () {
                        final next = (targetTemp - 1).clamp(16, 30);
                        _setField(
                          'targetTempC',
                          next,
                          isOn: true,
                          badge: '$next°',
                          subtitle: '${_modeLabel(hvacMode)} · $next°C',
                        );
                      },
                    ),
                    Column(
                      children: [
                        Text(
                          '$targetTemp°',
                          style: const TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            fontSize: 40,
                            fontWeight: FontWeight.w800,
                            color: AvaColors.textPrimary,
                            fontFeatures: AvaTheme.tabularNumbers,
                            height: 1.05,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'دمای محیط: $currentTemp°C',
                          style: const TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            fontSize: 11.5,
                            color: AvaColors.textSecondary,
                            fontFeatures: AvaTheme.tabularNumbers,
                          ),
                        ),
                      ],
                    ),
                    _RoundStepButton(
                      icon: Icons.add_rounded,
                      highlighted: true,
                      disabled: _device.isDisconnected,
                      onTap: () {
                        final next = (targetTemp + 1).clamp(16, 30);
                        _setField(
                          'targetTempC',
                          next,
                          isOn: true,
                          badge: '$next°',
                          subtitle: '${_modeLabel(hvacMode)} · $next°C',
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Tactile3DSlider(
                  label: 'محدوده دما',
                  value: targetTemp.toDouble(),
                  min: 16,
                  max: 30,
                  unit: '°C',
                  accentColor:
                      hvacMode == 'cool' ? AvaColors.cyan : AvaColors.orange,
                  disabled: _device.isDisconnected,
                  onChanged: (v) {
                    final next = v.round();
                    _setField(
                      'targetTempC',
                      next,
                      isOn: true,
                      badge: '$next°',
                      subtitle: '${_modeLabel(hvacMode)} · $next°C',
                    );
                  },
                ),
                const SizedBox(height: 18),
                Row(
                  children: _hvacModes.map((m) {
                    final bool active = hvacMode == m.id;
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: GestureDetector(
                          onTap: _device.isDisconnected
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  _setField(
                                    'hvacMode',
                                    m.id,
                                    isOn: true,
                                    subtitle: '${m.label} · $targetTemp°C',
                                  );
                                },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(vertical: 10),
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
                            child: Column(
                              children: [
                                Icon(
                                  m.icon,
                                  size: 18,
                                  color: active
                                      ? AvaColors.orange
                                      : AvaColors.textSecondary,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  m.label,
                                  style: TextStyle(
                                    fontFamily: AvaTheme.fontFamily,
                                    fontSize: 11,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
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
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Persistent Presets + Add New Preset
          DeviceSectionCard(
            title: 'حالت‌های ذخیره‌شده',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ..._presets.map((p) {
                  final int pTemp = (p['tempC'] as num?)?.toInt() ?? 22;
                  final String pMode = p['mode']?.toString() ?? 'cool';
                  final bool isCurrent =
                      pTemp == targetTemp && pMode == hvacMode;
                  return GestureDetector(
                    onTap: _device.isDisconnected
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            final nextState =
                                Map<String, dynamic>.from(_device.state)
                                  ..['targetTempC'] = pTemp
                                  ..['hvacMode'] = pMode;
                            _commit(
                              _device.copyWith(
                                state: nextState,
                                isOn: true,
                                valueBadge: '$pTemp°',
                                subtitle: '${_modeLabel(pMode)} · $pTemp°C',
                              ),
                            );
                          },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? AvaColors.orangeSoft
                            : AvaColors.background,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isCurrent ? AvaColors.orange : AvaColors.border,
                        ),
                      ),
                      child: Text(
                        '${p['label']} · $pTemp°',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 12,
                          fontWeight:
                              isCurrent ? FontWeight.w700 : FontWeight.w500,
                          color: isCurrent
                              ? AvaColors.textPrimary
                              : AvaColors.textSecondary,
                          fontFeatures: AvaTheme.tabularNumbers,
                        ),
                      ),
                    ),
                  );
                }),
                GestureDetector(
                  onTap: _device.isDisconnected
                      ? null
                      : () => _openAddPresetDialog(targetTemp, hvacMode),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: AvaColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AvaColors.orangeBorder),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.add_rounded,
                          size: 15,
                          color: AvaColors.orange,
                        ),
                        SizedBox(width: 4),
                        Text(
                          'حالت جدید',
                          style: TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AvaColors.orange,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Exact Stitch Options for Split vs Thermostat
          DeviceSectionCard(
            title: isThermo ? 'تنظیمات ترموستات مرکزی' : 'تنظیمات هوشمند اسپلیت',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: isThermo
                  ? [
                      StitchChipSelector(
                        label: 'مرجع دماسنجی',
                        options: const ['داخلی', 'نشیمن', 'اتاق خواب', 'میانگین'],
                        selected:
                            _device.state['sensorSource']?.toString() ?? 'داخلی',
                        disabled: _device.isDisconnected,
                        onSelected: (v) => _setField('sensorSource', v),
                      ),
                      const Divider(height: 24, color: AvaColors.borderSubtle),
                      StitchToggleRow(
                        label: 'تشخیص باز بودن پنجره',
                        value: _device.state['openWindowDetect'] != false,
                        disabled: _device.isDisconnected,
                        onChanged: (v) => _setField('openWindowDetect', v),
                      ),
                      StitchToggleRow(
                        label: 'محافظت ضد یخ‌زدگی',
                        value: _device.state['antiFreeze'] != false,
                        disabled: _device.isDisconnected,
                        onChanged: (v) => _setField('antiFreeze', v),
                      ),
                    ]
                  : [
                      StitchChipSelector(
                        label: 'چرخش باد (Swing)',
                        options: const ['ثابت', 'عمودی', 'افقی', 'چهارجهته'],
                        selected:
                            _device.state['swingMode']?.toString() ?? 'عمودی',
                        disabled: _device.isDisconnected,
                        onSelected: (v) => _setField('swingMode', v),
                      ),
                      const Divider(height: 24, color: AvaColors.borderSubtle),
                      StitchToggleRow(
                        label: 'حالت اقتصادی Eco',
                        value: _device.state['ecoMode'] == true,
                        disabled: _device.isDisconnected,
                        onChanged: (v) => _setField('ecoMode', v),
                      ),
                      StitchToggleRow(
                        label: 'حالت خواب بی‌صدا',
                        value: _device.state['quietSleep'] != false,
                        disabled: _device.isDisconnected,
                        onChanged: (v) => _setField('quietSleep', v),
                      ),
                    ],
            ),
          ),
        ],

        // 3. Exhaust Fan (`fan`)
        if (isFan) ...[
          DeviceSectionCard(
            title: 'تنظیمات فن تهویه',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'سرعت تهویه',
                  options: const ['کم', 'متوسط', 'زیاد', 'خودکار'],
                  selected: _device.state['fanSpeedLabel']?.toString() ?? 'متوسط',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField(
                    'fanSpeedLabel',
                    v,
                    isOn: true,
                    subtitle: 'روشن · سرعت $v',
                  ),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'گردش هوای پیوسته',
                  value: _device.state['circulation'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('circulation', v),
                ),
                StitchToggleRow(
                  label: 'روشن شدن خودکار با رطوبت بالا',
                  value: _device.state['humidityTrigger'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('humidityTrigger', v),
                ),
              ],
            ),
          ),
        ],

        // 4. Air Purifier (`purifier`)
        if (isPurifier) ...[
          DeviceSectionCard(
            title: 'وضعیت فیلتر HEPA و کیفیت هوا',
            child: Column(
              children: [
                _ProgressStatRow(
                  label: 'عمر باقی‌مانده فیلتر HEPA',
                  valueLabel: '$filterLife٪',
                  progress: filterLife / 100.0,
                  color: AvaColors.green,
                ),
                const SizedBox(height: 12),
                _ProgressStatRow(
                  label: 'شاخص ذرات معلق (PM2.5)',
                  valueLabel: '$pm25 µg/m³',
                  progress: (pm25 / 100.0).clamp(0.0, 1.0),
                  color: pm25 <= 25 ? AvaColors.cyan : AvaColors.orange,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'تنظیمات تصفیه هوا',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'حالت تصفیه هوا',
                  options: const ['خودکار', 'خواب', 'توربو', 'دستی'],
                  selected: _device.state['mode']?.toString() ?? 'خودکار',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField(
                    'mode',
                    v,
                    isOn: true,
                    subtitle: '$v · PM $pm25',
                  ),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'یون‌ساز هوا (Ionizer)',
                  value: _device.state['ionizer'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('ionizer', v),
                ),
                StitchToggleRow(
                  label: 'یادآور تعویض فیلتر HEPA',
                  value: _device.state['filterAlert'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('filterAlert', v),
                ),
              ],
            ),
          ),
        ],

        // 5. Dehumidifier (`dehumidifier`)
        if (isDehumidifier) ...[
          DeviceSectionCard(
            title: 'کنترل رطوبت و مخزن',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Tactile3DSlider(
                  label: 'رطوبت هدف',
                  value: targetHumidity.toDouble(),
                  min: 30,
                  max: 70,
                  unit: '٪',
                  accentColor: AvaColors.cyan,
                  disabled: _device.isDisconnected,
                  onChanged: (v) {
                    final h = v.round();
                    _setField(
                      'targetHumidityNum',
                      h,
                      isOn: true,
                      badge: '$h%',
                      subtitle: 'هدف · $h٪',
                    );
                  },
                ),
                const SizedBox(height: 16),
                _ProgressStatRow(
                  label: 'سطح مخزن آب',
                  valueLabel: '$tankPercent٪',
                  progress: tankPercent / 100.0,
                  color: tankPercent > 80 ? AvaColors.red : AvaColors.cyan,
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchChipSelector(
                  label: 'رطوبت هدف',
                  options: const ['۴۰٪', '۴۵٪', '۵۰٪', '۵۵٪'],
                  selected:
                      _device.state['targetHumidity']?.toString() ?? '۴۵٪',
                  disabled: _device.isDisconnected,
                  onSelected: (v) {
                    final numVal = v.contains('۴۰')
                        ? 40
                        : (v.contains('۵۰') ? 50 : (v.contains('۵۵') ? 55 : 45));
                    final nextState = Map<String, dynamic>.from(_device.state)
                      ..['targetHumidity'] = v
                      ..['targetHumidityNum'] = numVal;
                    _commit(
                      _device.copyWith(
                        state: nextState,
                        isOn: true,
                        valueBadge: '$numVal%',
                        subtitle: 'هدف · $numVal٪',
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),
                StitchToggleRow(
                  label: 'حالت خشک‌کن لباس (Laundry)',
                  value: _device.state['laundryMode'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('laundryMode', v),
                ),
                StitchToggleRow(
                  label: 'توقف خودکار هنگام پر شدن مخزن',
                  value: _device.state['autoStopFull'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('autoStopFull', v),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 16),
        DeviceSectionCard(
          title: 'تایمر خاموشی',
          child: WheelTimePicker(
            hour: (_device.state['timerHour'] as num?)?.toInt() ?? 1,
            minute: (_device.state['timerMin'] as num?)?.toInt() ?? 0,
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
}

class _RoundStepButton extends StatelessWidget {
  final IconData icon;
  final bool highlighted;
  final bool disabled;
  final VoidCallback onTap;

  const _RoundStepButton({
    required this.icon,
    required this.highlighted,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: disabled
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap();
            },
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: highlighted ? AvaColors.orangeSoft : AvaColors.background,
          border: Border.all(
            color: highlighted ? AvaColors.orangeBorder : AvaColors.border,
          ),
        ),
        child: Icon(
          icon,
          color: highlighted ? AvaColors.orange : AvaColors.textPrimary,
          size: 22,
        ),
      ),
    );
  }
}

class _ProgressStatRow extends StatelessWidget {
  final String label;
  final String valueLabel;
  final double progress;
  final Color color;

  const _ProgressStatRow({
    required this.label,
    required this.valueLabel,
    required this.progress,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 12,
                color: AvaColors.textSecondary,
              ),
            ),
            Text(
              valueLabel,
              style: TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: color,
                fontFeatures: AvaTheme.tabularNumbers,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress.clamp(0.0, 1.0),
            minHeight: 7,
            backgroundColor: AvaColors.background,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}
