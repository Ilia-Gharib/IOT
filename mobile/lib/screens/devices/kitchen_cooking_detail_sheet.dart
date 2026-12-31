import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/ava_bottom_sheet.dart';
import '../../widgets/ava/tactile_3d_slider.dart';
import '../../widgets/ava/wheel_time_picker.dart';
import 'device_detail_widgets.dart';

/// Phase 13 — Exact Stitch detail screens for Kitchen Cooking Appliances (5 devices):
/// 1. `app-coffee` — قهوه‌ساز هوشمند (drink, strength, autoClean, water/bean level, scheduled brew)
/// 2. `app-cooktop` — اجاق گاز القایی (4 zone power sliders, childLock, residualHeat, powerLevel)
/// 3. `app-oven` — فر برقی (temp slider, mode, preheat, WheelTimePicker cook timer)
/// 4. `app-microwave` — مایکروویو (power %, program, +30s quick preset, silentBeep, door status)
/// 5. `app-hood` — هود آشپزخانه (speed, hoodLight, filter reminder, auto-delay off)
class KitchenCookingDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const KitchenCookingDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<KitchenCookingDetailScreen> createState() =>
      _KitchenCookingDetailScreenState();
}

class _KitchenCookingDetailScreenState
    extends State<KitchenCookingDetailScreen> {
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

  void _togglePower() {
    final bool nextOn = !_device.isOn;
    final int mins = (_device.state['remainingMinutes'] as num?)?.toInt() ?? 15;
    _commit(
      _device.copyWith(
        isOn: nextOn,
        subtitle: nextOn ? 'در حال کار · $mins دقیقه' : 'خاموش',
        valueBadge: nextOn ? '${mins}m' : null,
      ),
    );
  }

  Future<void> _openTimePicker({
    required String title,
    required String stateHourKey,
    required String stateMinKey,
    required int initialHour,
    required int initialMinute,
  }) async {
    int selectedHour = initialHour;
    int selectedMinute = initialMinute;
    await AvaBottomSheet.show<void>(
      context: context,
      title: title,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WheelTimePicker(
            hour: selectedHour,
            minute: selectedMinute,
            onChanged: (h, m) {
              selectedHour = h;
              selectedMinute = m;
            },
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () {
                final nextState = Map<String, dynamic>.from(_device.state)
                  ..[stateHourKey] = selectedHour
                  ..[stateMinKey] = selectedMinute;
                _commit(_device.copyWith(state: nextState));
                Navigator.of(ctx).pop();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AvaColors.orange,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('ذخیره زمان'),
            ),
          ),
        ],
      ),
    );
  }

  String _fmtTime(int h, int m) =>
      '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final String key = _device.iconKey;
    final bool isDisconnected = _device.isDisconnected;

    return DeviceDetailFrame(
      device: _device,
      onRetryConnection: () => _commit(
        _device.copyWith(connection: DeviceConnection.connected),
      ),
      children: [
        if (key == 'coffee_maker') ..._buildCoffee(isDisconnected),
        if (key == 'cooktop') ..._buildCooktop(isDisconnected),
        if (key == 'oven') ..._buildOven(isDisconnected),
        if (key == 'microwave') ..._buildMicrowave(isDisconnected),
        if (key == 'range_hood') ..._buildHood(isDisconnected),
      ],
    );
  }

  // ── 1. `app-coffee` — قهوه‌ساز هوشمند ──
  List<Widget> _buildCoffee(bool isDisconnected) {
    final String drink = _device.state['drink']?.toString() ?? 'اسپرسو';
    final String strength = _device.state['strength']?.toString() ?? 'متوسط';
    final bool autoClean = (_device.state['autoClean'] as bool?) ?? true;
    final int brewHour = (_device.state['brewHour'] as num?)?.toInt() ?? 7;
    final int brewMinute = (_device.state['brewMinute'] as num?)?.toInt() ?? 30;
    final bool scheduleOn = (_device.state['brewScheduleOn'] as bool?) ?? false;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? 'در حال دم‌آوری · $drink' : 'آماده دم‌آوری',
        helperText: 'غلظت: $strength',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      const DeviceSectionCard(
        title: 'سطح مخازن',
        child: Column(
          children: [
            _LevelBar(label: 'مخزن آب', value: 0.76, text: '۷۶٪', color: AvaColors.cyan),
            SizedBox(height: 12),
            _LevelBar(label: 'دانه قهوه', value: 0.62, text: '۶۲٪', color: AvaColors.orange),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'انتخاب نوشیدنی و غلظت',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'نوع نوشیدنی',
              options: const ['اسپرسو', 'آمریکانو', 'کاپوچینو', 'لاته'],
              selected: drink,
              disabled: isDisconnected,
              onSelected: (v) => _setField(
                'drink',
                v,
                subtitle: _device.isOn ? 'دم‌آوری · $v' : 'آماده‌باش · $v',
              ),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'غلظت',
              options: const ['ملایم', 'متوسط', 'قوی'],
              selected: strength,
              disabled: isDisconnected,
              onSelected: (v) => _setField('strength', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'شست‌وشوی خودکار نازل',
              value: autoClean,
              disabled: isDisconnected,
              onChanged: (v) => _setField('autoClean', v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'دم‌آوری زمان‌بندی‌شده',
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: isDisconnected
                    ? null
                    : () => _openTimePicker(
                          title: 'زمان دم‌آوری خودکار',
                          stateHourKey: 'brewHour',
                          stateMinKey: 'brewMinute',
                          initialHour: brewHour,
                          initialMinute: brewMinute,
                        ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _fmtTime(brewHour, brewMinute),
                      style: const TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AvaColors.orange,
                        fontFeatures: AvaTheme.tabularNumbers,
                      ),
                    ),
                    const Text(
                      'برای تغییر ساعت لمس کنید',
                      style: TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 11,
                        color: AvaColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Switch(
              value: scheduleOn,
              activeThumbColor: AvaColors.orange,
              activeTrackColor: AvaColors.orangeSoft,
              onChanged: isDisconnected
                  ? null
                  : (v) => _setField('brewScheduleOn', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 2. `app-cooktop` — اجاق گاز القایی ──
  List<Widget> _buildCooktop(bool isDisconnected) {
    final String powerLevel = _device.state['powerLevel']?.toString() ?? 'متوسط';
    final bool childLock = (_device.state['childLock'] as bool?) ?? true;
    final bool residualHeat = (_device.state['residualHeat'] as bool?) ?? true;
    final List<int> zones = (_device.state['zones'] is List)
        ? List<int>.from(
            (_device.state['zones'] as List).map((e) => (e as num).toInt()),
          )
        : [0, 0, 0, 0];

    final bool anyHot = zones.any((z) => z > 0) || _device.isOn;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: anyHot ? 'پایش ایمنی فعال' : 'خاموش · خنک',
        helperText: residualHeat ? 'هشدار سطح داغ فعال است' : 'پایش حرارت',
        onTogglePower: _togglePower,
        glowColor: anyHot ? AvaColors.orange : AvaColors.green,
      ),
      const SizedBox(height: 14),
      if (residualHeat && anyHot) ...[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AvaColors.orangeSoft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AvaColors.orangeBorder),
          ),
          child: const Row(
            children: [
              Icon(Icons.whatshot_rounded, color: AvaColors.orange, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'هشدار: سطح شعله ممکن است داغ باشد.',
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AvaColors.orange,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
      ],
      DeviceSectionCard(
        title: 'توان ۴ شعله القایی',
        child: Column(
          children: List.generate(4, (i) {
            return Padding(
              padding: EdgeInsets.only(bottom: i < 3 ? 12 : 0),
              child: Tactile3DSlider(
                label: 'شعله ${i + 1}',
                value: zones[i].toDouble(),
                min: 0,
                max: 9,
                step: 1,
                unit: '',
                disabled: isDisconnected || childLock,
                onChanged: (v) {
                  final nextZones = List<int>.from(zones)..[i] = v.round();
                  final bool isAnyOn = nextZones.any((z) => z > 0);
                  _setField(
                    'zones',
                    nextZones,
                    isOn: isAnyOn,
                    subtitle: isAnyOn ? 'فعال · ${nextZones.where((z) => z > 0).length} شعله' : 'خاموش',
                  );
                },
              ),
            );
          }),
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات و ایمنی اجاق',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'توان شعله فعال',
              options: const ['کم', 'متوسط', 'زیاد', 'Boost'],
              selected: powerLevel,
              disabled: isDisconnected,
              onSelected: (v) => _setField('powerLevel', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'قفل کودک و ایمنی لمسی',
              value: childLock,
              disabled: isDisconnected,
              onChanged: (v) => _setField('childLock', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'هشدار سطح داغ',
              value: residualHeat,
              disabled: isDisconnected,
              onChanged: (v) => _setField('residualHeat', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 3. `app-oven` — فر برقی ──
  List<Widget> _buildOven(bool isDisconnected) {
    final String mode = _device.state['mode']?.toString() ?? 'کانوکشن';
    final bool preheat = (_device.state['preheat'] as bool?) ?? true;
    final int tempC = (_device.state['ovenTempC'] as num?)?.toInt() ?? 180;
    final int cookHour = (_device.state['cookHour'] as num?)?.toInt() ?? 0;
    final int cookMinute = (_device.state['cookMinute'] as num?)?.toInt() ?? 25;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? '$tempC°C · $mode' : 'خاموش',
        helperText: preheat && _device.isOn
            ? 'پیش‌گرمایش خودکار فعال'
            : 'زمان پخت: ${_fmtTime(cookHour, cookMinute)}',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'دمای پخت',
        child: Tactile3DSlider(
          label: 'دمای هدف فر',
          value: tempC.toDouble(),
          min: 50,
          max: 250,
          step: 5,
          unit: '°C',
          disabled: isDisconnected,
          onChanged: (v) => _setField(
            'ovenTempC',
            v.round(),
            subtitle: _device.isOn ? '$mode · ${v.round()}°C' : 'خاموش',
          ),
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تایمر پخت فر',
        child: InkWell(
          onTap: isDisconnected
              ? null
              : () => _openTimePicker(
                    title: 'مدت زمان پخت فر',
                    stateHourKey: 'cookHour',
                    stateMinKey: 'cookMinute',
                    initialHour: cookHour,
                    initialMinute: cookMinute,
                  ),
          borderRadius: BorderRadius.circular(14),
          child: Row(
            children: [
              const Icon(Icons.timer_outlined, color: AvaColors.orange, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _fmtTime(cookHour, cookMinute),
                  style: const TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AvaColors.textPrimary,
                    fontFeatures: AvaTheme.tabularNumbers,
                  ),
                ),
              ),
              const Text(
                'تغییر زمان',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AvaColors.orange,
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'حالت پخت فر',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'حالت پخت',
              options: const ['کانوکشن', 'گریل', 'بالا/پایین', 'بخارپز'],
              selected: mode,
              disabled: isDisconnected,
              onSelected: (v) => _setField('mode', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'پیش‌گرمایش خودکار',
              value: preheat,
              disabled: isDisconnected,
              onChanged: (v) => _setField('preheat', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 4. `app-microwave` — مایکروویو ──
  List<Widget> _buildMicrowave(bool isDisconnected) {
    final String program = _device.state['program']?.toString() ?? 'گرم‌کردن';
    final bool silentBeep = (_device.state['silentBeep'] as bool?) ?? false;
    final int powerPct = (_device.state['powerPct'] as num?)?.toInt() ?? 80;
    final int seconds = (_device.state['timerSeconds'] as num?)?.toInt() ?? 90;

    final String mm = (seconds ~/ 60).toString().padLeft(2, '0');
    final String ss = (seconds % 60).toString().padLeft(2, '0');

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? '$mm:$ss · $program' : 'خاموش · در بسته',
        helperText: 'توان خروجی: $powerPct٪',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'زمان‌سنج و توان',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Tactile3DSlider(
              label: 'توان مایکروویو',
              value: powerPct.toDouble(),
              min: 20,
              max: 100,
              step: 10,
              unit: '٪',
              disabled: isDisconnected,
              onChanged: (v) => _setField('powerPct', v.round()),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: isDisconnected
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            _setField('timerSeconds', seconds + 30, isOn: true);
                          },
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('+۳۰ ثانیه'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AvaColors.orange,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      textStyle: const TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: isDisconnected
                        ? null
                        : () => _setField('timerSeconds', 60, isOn: false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AvaColors.textPrimary,
                      side: const BorderSide(color: AvaColors.border),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'ریست تایمر',
                      style: TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات مایکروویو',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'برنامه سریع',
              options: const ['گرم‌کردن', 'یخ‌زدایی', 'گریل', 'بخارپز'],
              selected: program,
              disabled: isDisconnected,
              onSelected: (v) => _setField('program', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'حالت بی‌صدای بوق پایان',
              value: silentBeep,
              disabled: isDisconnected,
              onChanged: (v) => _setField('silentBeep', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 5. `app-hood` — هود آشپزخانه ──
  List<Widget> _buildHood(bool isDisconnected) {
    final String speed = _device.state['speed']?.toString() ?? 'خودکار';
    final bool hoodLight = (_device.state['hoodLight'] as bool?) ?? true;
    final String delayOff = _device.state['delayOff']?.toString() ?? '۵ دقیقه';

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? 'مکش هوشمند · $speed' : 'خاموش',
        helperText: hoodLight ? 'چراغ LED روشن' : 'چراغ LED خاموش',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      const DeviceSectionCard(
        title: 'سلامت فیلتر چربی و کربن',
        child: _LevelBar(
          label: 'عمر باقی‌مانده فیلتر',
          value: 0.68,
          text: '۶۸٪ (سالم)',
          color: AvaColors.green,
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات مکش و روشنایی هود',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'سرعت مکش',
              options: const ['کم', 'متوسط', 'توربو', 'خودکار'],
              selected: speed,
              disabled: isDisconnected,
              onSelected: (v) => _setField(
                'speed',
                v,
                isOn: true,
                subtitle: 'روشن · $v',
              ),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'چراغ LED هود',
              value: hoodLight,
              disabled: isDisconnected,
              onChanged: (v) => _setField('hoodLight', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'خاموشی خودکار با تاخیر',
              options: const ['غیرفعال', '۵ دقیقه', '۱۰ دقیقه', '۱۵ دقیقه'],
              selected: delayOff,
              disabled: isDisconnected,
              onSelected: (v) => _setField('delayOff', v),
            ),
          ],
        ),
      ),
    ];
  }
}

class _LevelBar extends StatelessWidget {
  final String label;
  final double value;
  final String text;
  final Color color;

  const _LevelBar({
    required this.label,
    required this.value,
    required this.text,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AvaColors.textPrimary,
              ),
            ),
            Text(
              text,
              style: TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
                fontFeatures: AvaTheme.tabularNumbers,
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: value.clamp(0.0, 1.0),
            minHeight: 8,
            backgroundColor: AvaColors.background,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}
