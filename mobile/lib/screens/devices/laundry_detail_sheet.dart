import 'package:flutter/material.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/ava_bottom_sheet.dart';
import '../../widgets/ava/wheel_time_picker.dart';
import 'device_detail_widgets.dart';

/// Phase 14 — Exact Stitch detail screens for Laundry & Dish Care Appliances (4 devices):
/// 1. `app-washer` — لباسشویی (remaining time, program, temp/spin, delay start WheelTimePicker, child lock)
/// 2. `app-dryer` — خشک‌کن لباس (dryness level, program, antiCrease, lint filter status)
/// 3. `app-dishwasher` — ظرفشویی (program, extraDry, salt/rinse-aid status, delay start WheelTimePicker)
/// 4. `app-airdresser` — مراقبت لباس (program, deodorize, delicate toggle, water tank status)
class LaundryDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const LaundryDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<LaundryDetailScreen> createState() => _LaundryDetailScreenState();
}

class _LaundryDetailScreenState extends State<LaundryDetailScreen> {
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
    final int mins = (_device.state['remainingMinutes'] as num?)?.toInt() ?? 45;
    _commit(
      _device.copyWith(
        isOn: nextOn,
        subtitle: nextOn ? 'در حال کار · ${mins}m' : 'آماده‌باش · ${mins}m',
        valueBadge: '${mins}m',
      ),
    );
  }

  Future<void> _openDelayPicker({
    required String title,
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
                  ..['delayHour'] = selectedHour
                  ..['delayMinute'] = selectedMinute
                  ..['delayEnabled'] = true;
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
              child: const Text('ثبت شروع با تاخیر'),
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
        if (key == 'washer') ..._buildWasher(isDisconnected),
        if (key == 'dryer') ..._buildDryer(isDisconnected),
        if (key == 'dishwasher') ..._buildDishwasher(isDisconnected),
        if (key == 'airdresser') ..._buildAirdresser(isDisconnected),
      ],
    );
  }

  // ── 1. `app-washer` — لباسشویی ──
  List<Widget> _buildWasher(bool isDisconnected) {
    final int remainingMin =
        (_device.state['remainingMinutes'] as num?)?.toInt() ?? 55;
    final String program = _device.state['program']?.toString() ?? 'کتان';
    final String spinSpeed = _device.state['spinSpeed']?.toString() ?? '1200';
    final String waterTemp = _device.state['waterTemp']?.toString() ?? '۴۰°';
    final bool childLock = (_device.state['childLock'] as bool?) ?? false;
    final bool delayEnabled = (_device.state['delayEnabled'] as bool?) ?? false;
    final int delayHour = (_device.state['delayHour'] as num?)?.toInt() ?? 22;
    final int delayMin = (_device.state['delayMinute'] as num?)?.toInt() ?? 0;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? '$remainingMin دقیقه • $program' : 'برنامه: $program',
        helperText: 'دور خشک‌کن: $spinSpeed RPM · دمای آب: $waterTemp',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات برنامه شست‌وشو',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'برنامه شست‌وشو',
              options: const ['کتان', 'سریع ۱۵m', 'ظریف', 'بخارشوی'],
              selected: program,
              disabled: isDisconnected,
              onSelected: (v) => _setField(
                'program',
                v,
                subtitle: _device.isOn ? 'در حال کار · $v' : 'آماده‌باش · $v',
              ),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'دمای آب',
              options: const ['سرد', '۳۰°', '۴۰°', '۶۰°'],
              selected: waterTemp,
              disabled: isDisconnected,
              onSelected: (v) => _setField('waterTemp', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'دور خشک‌کن',
              options: const ['800', '1000', '1200', '1400'],
              selected: spinSpeed,
              disabled: isDisconnected,
              onSelected: (v) => _setField('spinSpeed', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'قفل کودک',
              value: childLock,
              disabled: isDisconnected,
              onChanged: (v) => _setField('childLock', v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _DelayStartCard(
        enabled: delayEnabled,
        timeText: _fmtTime(delayHour, delayMin),
        disabled: isDisconnected,
        onTapTime: () => _openDelayPicker(
          title: 'شروع با تاخیر لباسشویی',
          initialHour: delayHour,
          initialMinute: delayMin,
        ),
        onToggle: (v) => _setField('delayEnabled', v),
      ),
    ];
  }

  // ── 2. `app-dryer` — خشک‌کن لباس ──
  List<Widget> _buildDryer(bool isDisconnected) {
    final int remainingMin =
        (_device.state['remainingMinutes'] as num?)?.toInt() ?? 45;
    final String program = _device.state['program']?.toString() ?? 'خودکار';
    final String dryness = _device.state['dryness']?.toString() ?? 'کامل';
    final bool antiCrease = (_device.state['antiCrease'] as bool?) ?? true;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? '$remainingMin دقیقه • $program' : 'برنامه: $program',
        helperText: 'سطح خشکی: $dryness',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      const DeviceSectionCard(
        title: 'وضعیت فیلتر پرزگیر',
        child: _StatusProgressBar(
          label: 'سلامت فیلتر پرز',
          value: 0.86,
          text: 'تمیز • ۸۶٪',
          color: AvaColors.green,
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات برنامه خشک‌کن',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'برنامه خشک‌کن',
              options: const ['خودکار', 'کتان', 'ظریف', 'ضد چروک'],
              selected: program,
              disabled: isDisconnected,
              onSelected: (v) => _setField('program', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'میزان خشکی',
              options: const ['ملایم', 'کامل', 'فوق‌العاده'],
              selected: dryness,
              disabled: isDisconnected,
              onSelected: (v) => _setField('dryness', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'چرخش ضد چروک پس از پایان',
              value: antiCrease,
              disabled: isDisconnected,
              onChanged: (v) => _setField('antiCrease', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 3. `app-dishwasher` — ظرفشویی ──
  List<Widget> _buildDishwasher(bool isDisconnected) {
    final int remainingMin =
        (_device.state['remainingMinutes'] as num?)?.toInt() ?? 60;
    final String program = _device.state['program']?.toString() ?? 'Eco';
    final bool extraDry = (_device.state['extraDry'] as bool?) ?? true;
    final bool delayEnabled = (_device.state['delayEnabled'] as bool?) ?? false;
    final int delayHour = (_device.state['delayHour'] as num?)?.toInt() ?? 23;
    final int delayMin = (_device.state['delayMinute'] as num?)?.toInt() ?? 30;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? '$remainingMin دقیقه • $program' : 'برنامه: اقتصادی $program',
        helperText: extraDry ? 'خشک‌کن اضافی فعال' : 'آماده‌باش',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      const Row(
        children: [
          Expanded(
            child: _SmallStatusTile(
              icon: Icons.grain_rounded,
              color: AvaColors.green,
              label: 'نمک ظرفشویی',
              value: 'کافی • ۸۰٪',
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: _SmallStatusTile(
              icon: Icons.auto_awesome_rounded,
              color: AvaColors.cyan,
              label: 'مایع جلادهنده',
              value: 'مناسب • ۶۵٪',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات شست‌وشوی ظروف',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'برنامه شست‌وشو',
              options: const ['Eco', 'خودکار', 'سریع', 'قدرتمند'],
              selected: program,
              disabled: isDisconnected,
              onSelected: (v) => _setField('program', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'خشک‌کن اضافی (Extra Dry)',
              value: extraDry,
              disabled: isDisconnected,
              onChanged: (v) => _setField('extraDry', v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _DelayStartCard(
        enabled: delayEnabled,
        timeText: _fmtTime(delayHour, delayMin),
        disabled: isDisconnected,
        onTapTime: () => _openDelayPicker(
          title: 'شروع با تاخیر ظرفشویی',
          initialHour: delayHour,
          initialMinute: delayMin,
        ),
        onToggle: (v) => _setField('delayEnabled', v),
      ),
    ];
  }

  // ── 4. `app-airdresser` — مراقبت لباس ──
  List<Widget> _buildAirdresser(bool isDisconnected) {
    final int remainingMin =
        (_device.state['remainingMinutes'] as num?)?.toInt() ?? 35;
    final String program = _device.state['program']?.toString() ?? 'بخاردهی';
    final bool deodorize = (_device.state['deodorize'] as bool?) ?? true;
    final bool delicate = (_device.state['delicate'] as bool?) ?? false;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? '$remainingMin دقیقه • $program' : 'برنامه: $program',
        helperText: deodorize ? 'بوگیری هوشمند فعال' : 'آماده‌باش',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      const DeviceSectionCard(
        title: 'وضعیت مخزن آب بخار',
        child: _StatusProgressBar(
          label: 'سطح آب تمیز',
          value: 0.72,
          text: '۷۲٪ (آماده بخاردهی)',
          color: AvaColors.cyan,
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات مراقبت لباس',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'برنامه مراقبت لباس',
              options: const ['بخاردهی', 'ضدعفونی', 'خشک‌کن ملایم'],
              selected: program,
              disabled: isDisconnected,
              onSelected: (v) => _setField('program', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'بوگیری هوشمند',
              value: deodorize,
              disabled: isDisconnected,
              onChanged: (v) => _setField('deodorize', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'حالت مخصوص پارچه ظریف',
              value: delicate,
              disabled: isDisconnected,
              onChanged: (v) => _setField('delicate', v),
            ),
          ],
        ),
      ),
    ];
  }
}

class _DelayStartCard extends StatelessWidget {
  final bool enabled;
  final String timeText;
  final bool disabled;
  final VoidCallback onTapTime;
  final ValueChanged<bool> onToggle;

  const _DelayStartCard({
    required this.enabled,
    required this.timeText,
    required this.disabled,
    required this.onTapTime,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return DeviceSectionCard(
      title: 'شروع با تاخیر (زمان‌بندی)',
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: disabled ? null : onTapTime,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    timeText,
                    style: const TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: AvaColors.orange,
                      fontFeatures: AvaTheme.tabularNumbers,
                    ),
                  ),
                  const Text(
                    'برای تغییر ساعت شروع لمس کنید',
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
            value: enabled,
            activeThumbColor: AvaColors.orange,
            activeTrackColor: AvaColors.orangeSoft,
            onChanged: disabled ? null : onToggle,
          ),
        ],
      ),
    );
  }
}

class _StatusProgressBar extends StatelessWidget {
  final String label;
  final double value;
  final String text;
  final Color color;

  const _StatusProgressBar({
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

class _SmallStatusTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _SmallStatusTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: AvaColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AvaColors.borderSubtle),
      ),
      child: Column(
        children: [
          Icon(icon, size: 19, color: color),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 10.5,
              color: AvaColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 12.5,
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
