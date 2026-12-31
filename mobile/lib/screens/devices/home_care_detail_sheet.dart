import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/sparkline_24h_chart.dart';
import '../../widgets/ava/tactile_3d_slider.dart';
import 'device_detail_widgets.dart';

/// Phase 15 — Exact Stitch detail screens for Kitchen Cooling, Water & Vacuums (4 devices):
/// 1. `kitchen-fridge` (`iconKey: 'kitchen'`, **alwaysOn — NO OFF toggle!**)
/// 2. `app-purifier` (`iconKey: 'water_purifier'`, **alwaysOn — NO OFF toggle!**)
/// 3. `app-robot` (`iconKey: 'robot_vacuum'`, switchable)
/// 4. `app-stick` (`iconKey: 'stick_vacuum'`, **alwaysOn — NO OFF toggle!**)
class HomeCareDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const HomeCareDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<HomeCareDetailScreen> createState() => _HomeCareDetailScreenState();
}

class _HomeCareDetailScreenState extends State<HomeCareDetailScreen> {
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

  List<double> _readHistory(List<double> fallback) {
    final raw = _device.state['sensorHistory'];
    if (raw is List && raw.isNotEmpty) {
      final parsed = raw
          .whereType<num>()
          .map((n) => n.toDouble())
          .toList(growable: false);
      if (parsed.isNotEmpty) return parsed;
    }
    return fallback;
  }

  void _toggleRobotPower() {
    final bool nextOn = !_device.isOn;
    final int mins = (_device.state['remainingMinutes'] as num?)?.toInt() ?? 40;
    final nextState = Map<String, dynamic>.from(_device.state)
      ..['robotStatus'] = nextOn ? 'cleaning' : 'paused';
    _commit(
      _device.copyWith(
        state: nextState,
        isOn: nextOn,
        subtitle: nextOn ? 'در حال نظافت · ${mins}m' : 'متوقف · روی داک',
        valueBadge: nextOn ? '${mins}m' : 'داک',
      ),
    );
  }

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
        if (key == 'kitchen') ..._buildFridge(isDisconnected),
        if (key == 'water_purifier') ..._buildPurifier(isDisconnected),
        if (key == 'robot_vacuum') ..._buildRobotVacuum(isDisconnected),
        if (key == 'stick_vacuum') ..._buildStickVacuum(isDisconnected),
      ],
    );
  }

  // ── 1. `kitchen-fridge` — یخچال و فریزر (alwaysOn — NO OFF toggle!) ──
  List<Widget> _buildFridge(bool isDisconnected) {
    final double fridgeTemp =
        (_device.state['fridgeTemp'] as num?)?.toDouble() ?? 4.0;
    final double freezerTemp =
        (_device.state['freezerTemp'] as num?)?.toDouble() ?? -18.0;
    final String fridgeMode =
        _device.state['fridgeMode']?.toString() ?? 'استاندارد';
    final bool aiEnergy = (_device.state['aiEnergy'] as bool?) ?? true;
    final bool doorOpenAlert =
        (_device.state['doorOpenAlert'] as bool?) ?? true;
    final List<double> history =
        _readHistory(const [4.0, 4.0, 4.0, 3.8, 4.1, 4.0, 4.0, 4.0]);

    final String tempText = fridgeTemp == fridgeTemp.roundToDouble()
        ? '${fridgeTemp.round()}°C'
        : '${fridgeTemp.toStringAsFixed(1)}°C';

    return [
      DeviceHeroCard(
        device: _device,
        glowColor: AvaColors.cyan,
        heroValue: '$tempText / ${freezerTemp.round()}°C',
        helperText: isDisconnected
            ? 'ارتباط با یخچال قطع شده است'
            : 'یخچال و فریزر متصل • حالت $fridgeMode',
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: _MetricTile(
              icon: Icons.kitchen_rounded,
              color: AvaColors.cyan,
              label: 'دمای یخچال',
              value: tempText,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.ac_unit_rounded,
              color: AvaColors.cyan,
              label: 'دمای فریزر',
              value: '${freezerTemp.round()}°C',
            ),
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: _MetricTile(
              icon: Icons.door_front_door_rounded,
              color: AvaColors.green,
              label: 'وضعیت در',
              value: 'بسته',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیم دمای محفظه‌ها',
        child: Column(
          children: [
            Tactile3DSlider(
              label: 'دمای یخچال',
              value: fridgeTemp,
              min: 1,
              max: 8,
              step: 0.5,
              unit: '°C',
              accentColor: AvaColors.cyan,
              disabled: isDisconnected,
              onChanged: (v) {
                final badge = v == v.roundToDouble()
                    ? '${v.round()}°'
                    : '${v.toStringAsFixed(1)}°';
                _setField(
                  'fridgeTemp',
                  v,
                  subtitle: 'متصل · $badge C',
                  badge: badge,
                );
              },
            ),
            const SizedBox(height: 14),
            Tactile3DSlider(
              label: 'دمای فریزر',
              value: freezerTemp,
              min: -24,
              max: -14,
              step: 1,
              unit: '°C',
              accentColor: AvaColors.cyan,
              disabled: isDisconnected,
              onChanged: (v) => _setField('freezerTemp', v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'حالت‌های سرمایش و هشدار',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'حالت کاری یخچال',
              options: const ['استاندارد', 'سریع', 'سفر (Eco)'],
              selected: fridgeMode,
              disabled: isDisconnected,
              onSelected: (v) => _setField('fridgeMode', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'حالت هوشمند AI Energy',
              subtitle: 'بهینه‌سازی مصرف برق کمپرسور',
              value: aiEnergy,
              disabled: isDisconnected,
              onChanged: (v) => _setField('aiEnergy', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'هشدار باز ماندن در یخچال',
              subtitle: 'اعلان فوری پس از ۶۰ ثانیه باز ماندن',
              value: doorOpenAlert,
              disabled: isDisconnected,
              onChanged: (v) => _setField('doorOpenAlert', v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      const DeviceSectionCard(
        title: 'سلامت فیلتر آب یخچال',
        child: _StatusBarRow(
          label: 'فیلتر تصفیه آب داخلی',
          value: 0.78,
          text: 'مناسب • ۷۸٪',
          color: AvaColors.green,
        ),
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'روند دمای یخچال (۲۴ ساعت گذشته)',
        unit: '°C',
        values: history,
        primaryColor: AvaColors.cyan,
        decimals: 1,
      ),
    ];
  }

  // ── 2. `app-purifier` — تصفیه آب (alwaysOn — NO OFF toggle!) ──
  List<Widget> _buildPurifier(bool isDisconnected) {
    final String temp = _device.state['temp']?.toString() ?? 'محیط';
    final bool uvSterilize = (_device.state['uvSterilize'] as bool?) ?? true;
    final List<double> history =
        _readHistory(const [85, 85, 84, 84, 83, 83, 83, 82, 82, 82]);

    return [
      DeviceHeroCard(
        device: _device,
        glowColor: AvaColors.cyan,
        heroValue: '۲۴ ppm • آب سالم',
        helperText: isDisconnected
            ? 'ارتباط با دستگاه تصفیه آب قطع شده است'
            : 'فیلتر ۸۲٪ • دمای خروجی: $temp',
      ),
      const SizedBox(height: 14),
      const Row(
        children: [
          Expanded(
            child: _MetricTile(
              icon: Icons.science_rounded,
              color: AvaColors.cyan,
              label: 'سختی (TDS)',
              value: '24 ppm',
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.water_drop_rounded,
              color: AvaColors.orange,
              label: 'مصرف امروز',
              value: '12.4 L',
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.verified_user_rounded,
              color: AvaColors.green,
              label: 'وضعیت نشتی',
              value: 'ایمن',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات خروجی آب',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'دمای آب خروجی',
              options: const ['سرد', 'محیط', 'گرم', 'جوش'],
              selected: temp,
              disabled: isDisconnected,
              onSelected: (v) => _setField('temp', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'ضدعفونی UV خودکار',
              subtitle: 'پاک‌سازی مخزن هر ۲ ساعت یک‌بار',
              value: uvSterilize,
              disabled: isDisconnected,
              onChanged: (v) => _setField('uvSterilize', v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      const DeviceSectionCard(
        title: 'سلامت مراحل فیلتراسیون',
        child: Column(
          children: [
            _StatusBarRow(
              label: 'مرحله ۱ • فیلتر PP رسوب‌گیر',
              value: 0.76,
              text: '۷۶٪',
              color: AvaColors.green,
            ),
            SizedBox(height: 12),
            _StatusBarRow(
              label: 'مرحله ۲ • کربن فعال (UDF/CTO)',
              value: 0.82,
              text: '۸۲٪',
              color: AvaColors.green,
            ),
            SizedBox(height: 12),
            _StatusBarRow(
              label: 'مرحله ۳ • ممبران RO',
              value: 0.90,
              text: '۹۰٪',
              color: AvaColors.cyan,
            ),
            SizedBox(height: 12),
            _StatusBarRow(
              label: 'مرحله ۴ • فیلتر مینرال',
              value: 0.68,
              text: '۶۸٪',
              color: AvaColors.orange,
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'روند سلامت فیلتر (۲۴ ساعت گذشته)',
        unit: '%',
        values: history,
        primaryColor: AvaColors.cyan,
      ),
    ];
  }

  // ── 3. `app-robot` — جارو رباتیک (switchable) ──
  List<Widget> _buildRobotVacuum(bool isDisconnected) {
    final int remainingMin =
        (_device.state['remainingMinutes'] as num?)?.toInt() ?? 40;
    final String suction = _device.state['suction']?.toString() ?? 'استاندارد';
    final bool mopMode = (_device.state['mopMode'] as bool?) ?? true;
    final bool autoEmpty = (_device.state['autoEmpty'] as bool?) ?? true;
    final double suctionPct =
        (_device.state['suctionPct'] as num?)?.toDouble() ?? 50.0;
    final double mopPct =
        (_device.state['mopPct'] as num?)?.toDouble() ?? 50.0;
    final int battery = (_device.state['battery'] as num?)?.toInt() ?? 78;
    final String robotStatus = _device.state['robotStatus']?.toString() ??
        (_device.isOn ? 'cleaning' : 'docked');
    final List<String> selectedRooms =
        (_device.state['selectedRooms'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const ['پذیرایی', 'آشپزخانه'];

    final String statusLabel = switch (robotStatus) {
      'cleaning' => 'در حال نظافت · $remainingMin دقیقه',
      'returning' => 'بازگشت به داک شارژ',
      'paused' => 'متوقف شده',
      _ => 'آماده‌باش روی داک',
    };

    const List<String> allRooms = ['پذیرایی', 'آشپزخانه', 'اتاق خواب', 'راهرو'];

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? statusLabel : 'آماده‌باش • باتری $battery%',
        helperText: 'قدرت مکش: $suction • تی‌کشی: ${mopMode ? 'فعال' : 'غیرفعال'}',
        onTogglePower: _toggleRobotPower,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'کنترل سریع حرکت',
        child: Row(
          children: [
            Expanded(
              child: _ActionPillButton(
                icon: Icons.play_arrow_rounded,
                label: 'شروع',
                active: robotStatus == 'cleaning' && _device.isOn,
                disabled: isDisconnected,
                onTap: () {
                  HapticFeedback.lightImpact();
                  final nextState = Map<String, dynamic>.from(_device.state)
                    ..['robotStatus'] = 'cleaning';
                  _commit(
                    _device.copyWith(
                      state: nextState,
                      isOn: true,
                      subtitle: 'در حال نظافت · ${remainingMin}m',
                      valueBadge: '${remainingMin}m',
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _ActionPillButton(
                icon: Icons.pause_rounded,
                label: 'توقف',
                active: robotStatus == 'paused',
                disabled: isDisconnected,
                onTap: () {
                  HapticFeedback.lightImpact();
                  final nextState = Map<String, dynamic>.from(_device.state)
                    ..['robotStatus'] = 'paused';
                  _commit(
                    _device.copyWith(
                      state: nextState,
                      isOn: false,
                      subtitle: 'متوقف · ${remainingMin}m',
                      valueBadge: 'مکث',
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _ActionPillButton(
                icon: Icons.home_rounded,
                label: 'داک',
                active: robotStatus == 'returning' || robotStatus == 'docked',
                disabled: isDisconnected,
                onTap: () {
                  HapticFeedback.lightImpact();
                  final nextState = Map<String, dynamic>.from(_device.state)
                    ..['robotStatus'] = 'returning';
                  _commit(
                    _device.copyWith(
                      state: nextState,
                      isOn: false,
                      subtitle: 'بازگشت به داک',
                      valueBadge: '$battery%',
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات مکش و تی‌کشی',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'حالت قدرت مکش',
              options: const ['ساکت', 'استاندارد', 'قوی', 'توربو'],
              selected: suction,
              disabled: isDisconnected,
              onSelected: (v) {
                final double mappedPct = switch (v) {
                  'ساکت' => 25,
                  'قوی' => 75,
                  'توربو' => 100,
                  _ => 50,
                };
                final nextState = Map<String, dynamic>.from(_device.state)
                  ..['suction'] = v
                  ..['suctionPct'] = mappedPct;
                _commit(_device.copyWith(state: nextState));
              },
            ),
            const SizedBox(height: 14),
            Tactile3DSlider(
              label: 'شدت مکش',
              value: suctionPct,
              min: 25,
              max: 100,
              step: 25,
              unit: '%',
              disabled: isDisconnected,
              onChanged: (v) {
                final String mappedLabel = switch (v.round()) {
                  <= 25 => 'ساکت',
                  <= 50 => 'استاندارد',
                  <= 75 => 'قوی',
                  _ => 'توربو',
                };
                final nextState = Map<String, dynamic>.from(_device.state)
                  ..['suctionPct'] = v
                  ..['suction'] = mappedLabel;
                _commit(_device.copyWith(state: nextState));
              },
            ),
            const SizedBox(height: 14),
            Tactile3DSlider(
              label: 'رطوبت تی‌کشی',
              value: mopPct,
              min: 0,
              max: 100,
              step: 25,
              unit: '%',
              accentColor: AvaColors.cyan,
              disabled: isDisconnected || !mopMode,
              onChanged: (v) => _setField('mopPct', v),
            ),
            const SizedBox(height: 14),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'تی‌کشی هوشمند هم‌زمان',
              value: mopMode,
              disabled: isDisconnected,
              onChanged: (v) => _setField('mopMode', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'تخلیه خودکار مخزن در داک',
              value: autoEmpty,
              disabled: isDisconnected,
              onChanged: (v) => _setField('autoEmpty', v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'انتخاب اتاق‌ها برای نظافت',
        child: Opacity(
          opacity: isDisconnected ? 0.45 : 1.0,
          child: Column(
            children: allRooms.map((room) {
              final bool checked = selectedRooms.contains(room);
              return CheckboxListTile(
                value: checked,
                onChanged: isDisconnected
                    ? null
                    : (next) {
                        HapticFeedback.selectionClick();
                        final updated = List<String>.from(selectedRooms);
                        if (next == true && !updated.contains(room)) {
                          updated.add(room);
                        } else if (next == false) {
                          updated.remove(room);
                        }
                        _setField('selectedRooms', updated);
                      },
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.trailing,
                activeColor: AvaColors.orange,
                checkColor: Colors.black,
                title: Text(
                  room,
                  style: const TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AvaColors.textPrimary,
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: _MetricTile(
              icon: Icons.battery_charging_full_rounded,
              color: AvaColors.green,
              label: 'شارژ باتری',
              value: '$battery%',
            ),
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: _MetricTile(
              icon: Icons.square_foot_rounded,
              color: AvaColors.orange,
              label: 'مساحت امروز',
              value: '46 m²',
            ),
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: _MetricTile(
              icon: Icons.schedule_rounded,
              color: AvaColors.cyan,
              label: 'آخرین نظافت',
              value: '11:20',
            ),
          ),
        ],
      ),
    ];
  }

  // ── 4. `app-stick` — جارو شارژی (alwaysOn — NO OFF toggle!) ──
  List<Widget> _buildStickVacuum(bool isDisconnected) {
    final String powerMode =
        _device.state['powerMode']?.toString() ?? 'خودکار';
    final bool batteryCare = (_device.state['batteryCare'] as bool?) ?? true;
    final List<double> history =
        _readHistory(const [65, 72, 80, 88, 94, 98, 100, 100, 100, 100]);

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: 'شارژ کامل · ۱۰۰٪',
        helperText: isDisconnected
            ? 'ارتباط با داک جارو شارژی قطع شده است'
            : 'روی داک شارژ • حالت $powerMode',
      ),
      const SizedBox(height: 14),
      const Row(
        children: [
          Expanded(
            child: _MetricTile(
              icon: Icons.ev_station_rounded,
              color: AvaColors.green,
              label: 'وضعیت داک',
              value: 'متصل',
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.cleaning_services_rounded,
              color: AvaColors.cyan,
              label: 'سلامت برس',
              value: '91%',
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.history_rounded,
              color: AvaColors.orange,
              label: 'آخرین استفاده',
              value: '18 min',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات قدرت و باتری',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'حالت قدرت',
              options: const ['Eco', 'خودکار', 'Boost'],
              selected: powerMode,
              disabled: isDisconnected,
              onSelected: (v) => _setField('powerMode', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'محافظت عمر باتری در شارژ',
              subtitle: 'توقف شارژ سریع بالای ۸۰٪ در حالت آماده‌باش',
              value: batteryCare,
              disabled: isDisconnected,
              onChanged: (v) => _setField('batteryCare', v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      const DeviceSectionCard(
        title: 'وضعیت نگهداری و فیلتر',
        child: Column(
          children: [
            _StatusBarRow(
              label: 'سلامت برس چرخشی',
              value: 0.91,
              text: 'تمیز • ۹۱٪',
              color: AvaColors.green,
            ),
            SizedBox(height: 12),
            _StatusBarRow(
              label: 'فیلتر HEPA خروجی',
              value: 0.74,
              text: 'مناسب • ۷۴٪',
              color: AvaColors.cyan,
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'روند شارژ باتری (۲۴ ساعت گذشته)',
        unit: '%',
        values: history,
        primaryColor: AvaColors.orange,
      ),
    ];
  }
}

class _MetricTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _MetricTile({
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
          Icon(icon, color: color, size: 19),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: AvaColors.textPrimary,
              fontFeatures: AvaTheme.tabularNumbers,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 10.5,
              color: AvaColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBarRow extends StatelessWidget {
  final String label;
  final double value;
  final String text;
  final Color color;

  const _StatusBarRow({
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
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 12,
                  color: AvaColors.textSecondary,
                ),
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
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: value.clamp(0.0, 1.0),
            minHeight: 7,
            backgroundColor: AvaColors.backgroundDeep,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

class _ActionPillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final bool disabled;
  final VoidCallback onTap;

  const _ActionPillButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: disabled ? null : onTap,
          borderRadius: BorderRadius.circular(14),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: BoxDecoration(
              color: active ? AvaColors.orange : AvaColors.backgroundDeep,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active ? AvaColors.orange : AvaColors.border,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: active ? Colors.black : AvaColors.textPrimary,
                ),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: active ? Colors.black : AvaColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
