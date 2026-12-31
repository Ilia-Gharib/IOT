import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../data/device_catalog.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/sparkline_24h_chart.dart';
import 'device_detail_widgets.dart';
import 'security_access_detail_sheet.dart';

/// Phase 09 — Exact Stitch detail screens for Environmental & Safety Sensors (5 `alwaysOn` devices).
/// STRICTLY NO OFF TOGGLE on any of these sensors (`ava-device-state-machine`):
/// 1. `living-temp` — سنسور دما و رطوبت (dual 24h chart, comfort zone badge, battery)
/// 2. `sns-air` — سنسور کیفیت هوا (AQI score ring, PM2.5 / CO2 / TVOC tiles, 24h chart)
/// 3. `sns-smoke` — سنسور دود و گاز (safe/alert banner, ppm readouts, silence/test, battery)
/// 4. `sns-water` — سنسور نشت آب (dry/leak banner, linked shutoff valve shortcut, battery)
/// 5. `sns-door` — سنسور در و پنجره (open/closed timeline log, chime toggle, battery)
class EnvSensorDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const EnvSensorDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<EnvSensorDetailScreen> createState() => _EnvSensorDetailScreenState();
}

class _EnvSensorDetailScreenState extends State<EnvSensorDetailScreen> {
  late SmartDevice _device;
  bool _smokeTestActive = false;

  @override
  void initState() {
    super.initState();
    _device = widget.device;
  }

  void _commit(SmartDevice next) {
    setState(() => _device = next);
    widget.onUpdate(next);
  }

  void _setField(String key, dynamic value) {
    final nextState = Map<String, dynamic>.from(_device.state)..[key] = value;
    _commit(_device.copyWith(state: nextState));
  }

  List<double> _history(List<double> fallback) {
    final raw = _device.state['sensorHistory'];
    if (raw is List && raw.isNotEmpty) {
      return raw
          .map((e) => e is num ? e.toDouble() : double.tryParse(e.toString()) ?? 0.0)
          .toList();
    }
    return fallback;
  }

  Future<void> _confirmSmokeTest() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: AvaColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: AvaColors.border),
          ),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: AvaColors.orange, size: 22),
              SizedBox(width: 8),
              Text(
                'تست هشدار دود و گاز',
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
            'بوق آزمایشی سنسور دود به صورت کوتاه فعال می‌شود. آیا ادامه می‌دهید؟',
            style: TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 13,
              color: AvaColors.textSecondary,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text(
                'انصراف',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  color: AvaColors.textSecondary,
                ),
              ),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AvaColors.orange,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text(
                'اجرای تست',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    HapticFeedback.heavyImpact();
    setState(() => _smokeTestActive = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('تست هشدار فعال شد. برای قطع صدا دکمه «سکوت هشدار» را بزنید.'),
      ),
    );
  }

  void _openLinkedValve() {
    HapticFeedback.selectionClick();
    final valve = DeviceCatalog.initialDevices.firstWhere(
      (d) => d.id == 'sec-valve',
      orElse: () => const SmartDevice(
        id: 'sec-valve',
        name: 'شیر قطع‌کن آب',
        roomId: 'security-access',
        category: DeviceCategory.security,
        mode: DeviceMode.switchable,
        isOn: true,
        subtitle: 'باز · ایمن',
        iconKey: 'shutoff_valve',
        span: DeviceSpan.oneByOne,
        gridCols: 3,
        order: 4,
        deviceType: 'switch',
      ),
    );
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SecurityAccessDetailScreen(
          device: valve,
          onUpdate: (_) {},
        ),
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
        if (key == 'sensor') ..._buildTempHumidity(isDisconnected),
        if (key == 'air_quality') ..._buildAirQuality(isDisconnected),
        if (key == 'smoke_gas') ..._buildSmokeGas(isDisconnected),
        if (key == 'water_drop') ..._buildWaterLeak(isDisconnected),
        if (key == 'sensor_door') ..._buildDoorSensor(isDisconnected),
      ],
    );
  }

  // ── 1. `living-temp` — سنسور دما و رطوبت ──
  List<Widget> _buildTempHumidity(bool isDisconnected) {
    final List<double> tempHistory =
        _history(const [22.0, 22.5, 23.0, 23.2, 23.5, 23.4, 23.6, 23.5]);
    final List<double> humidityHistory = (_device.state['humidityHistory'] is List)
        ? List<double>.from(
            (_device.state['humidityHistory'] as List)
                .map((e) => (e as num).toDouble()),
          )
        : const [48, 47, 46, 45, 46, 47, 46, 46];

    final double currentTemp = tempHistory.last;
    final int currentHumidity = humidityHistory.last.round();
    final int battery = (_device.state['batteryPct'] as num?)?.toInt() ?? 94;
    final bool inComfortZone =
        currentTemp >= 20 && currentTemp <= 26 && currentHumidity >= 35 && currentHumidity <= 60;

    final String reportInterval =
        _device.state['reportInterval']?.toString() ?? '۵ دقیقه';
    final bool comfortAlert = (_device.state['comfortAlert'] as bool?) ?? true;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: '${currentTemp.toStringAsFixed(1)}°C · $currentHumidity٪',
        helperText: inComfortZone
            ? 'محدوده آسایش ایده‌آل • پایش زنده'
            : 'خارج از محدوده آسایش • پایش زنده',
        glowColor: inComfortZone ? AvaColors.green : AvaColors.orange,
      ),
      const SizedBox(height: 14),
      // Comfort Zone + Telemetry Tiles
      Row(
        children: [
          Expanded(
            child: _MetricTile(
              icon: Icons.thermostat_rounded,
              iconColor: AvaColors.orange,
              label: 'دمای فعلی',
              value: '${currentTemp.toStringAsFixed(1)}°C',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.water_drop_rounded,
              iconColor: AvaColors.cyan,
              label: 'رطوبت نسبی',
              value: '$currentHumidity٪',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.battery_charging_full_rounded,
              iconColor: AvaColors.green,
              label: 'باتری',
              value: '$battery٪',
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      _StatusBanner(
        icon: inComfortZone
            ? Icons.verified_rounded
            : Icons.info_outline_rounded,
        color: inComfortZone ? AvaColors.green : AvaColors.orange,
        title: inComfortZone
            ? 'محدوده آسایش: مناسب'
            : 'محدوده آسایش: نیاز به تنظیم',
        subtitle: 'بازه‌ی پیشنهادی دما ۲۰ تا ۲۶°C و رطوبت ۳۵ تا ۶۰٪ است.',
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'نمودار ۲۴ ساعت دما و رطوبت',
        unit: '°C / %',
        values: tempHistory,
        secondaryValues: humidityHistory,
        primaryLabel: 'دما (°C)',
        secondaryLabel: 'رطوبت (٪)',
        primaryColor: AvaColors.orange,
        secondaryColor: AvaColors.cyan,
        decimals: 1,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات گزارش زنده محیط',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'فاصله به‌روزرسانی',
              options: const ['۱ دقیقه', '۵ دقیقه', '۱۵ دقیقه'],
              selected: reportInterval,
              disabled: isDisconnected,
              onSelected: (v) => _setField('reportInterval', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'اعلان خروج از محدوده آسایش',
              value: comfortAlert,
              disabled: isDisconnected,
              onChanged: (v) => _setField('comfortAlert', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 2. `sns-air` — سنسور کیفیت هوا ──
  List<Widget> _buildAirQuality(bool isDisconnected) {
    final List<double> history =
        _history(const [18, 16, 15, 22, 20, 17, 15, 14, 13, 14]);
    final int pm25 = history.last.round();
    final int aqi = (_device.state['aqi'] as num?)?.toInt() ?? (pm25 * 2);
    final int co2 = (_device.state['co2Ppm'] as num?)?.toInt() ?? 620;
    final int tvoc = (_device.state['tvocPpb'] as num?)?.toInt() ?? 110;
    final bool autoPurifier = (_device.state['autoPurifier'] as bool?) ?? true;
    final String co2Threshold =
        _device.state['co2Threshold']?.toString() ?? '1000 ppm';

    final Color aqiColor = aqi <= 50
        ? AvaColors.green
        : (aqi <= 100 ? AvaColors.orange : AvaColors.red);
    final String aqiLabel = aqi <= 50
        ? 'پاک'
        : (aqi <= 100 ? 'قابل قبول' : 'ناسالم');

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: 'AQI $aqi • $aqiLabel',
        helperText: 'پایش پیوسته CO2 و TVOC',
        glowColor: aqiColor,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'شاخص لحظه‌ای کیفیت هوا',
        child: Row(
          children: [
            _AqiRing(score: aqi, label: aqiLabel, color: aqiColor),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                children: [
                  _CompactReadoutRow(
                    label: 'PM2.5',
                    value: '$pm25 µg/m³',
                    dotColor: aqiColor,
                  ),
                  const SizedBox(height: 8),
                  _CompactReadoutRow(
                    label: 'CO₂',
                    value: '$co2 ppm',
                    dotColor: co2 > 1000 ? AvaColors.orange : AvaColors.cyan,
                  ),
                  const SizedBox(height: 8),
                  _CompactReadoutRow(
                    label: 'TVOC',
                    value: '$tvoc ppb',
                    dotColor: AvaColors.green,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'نمودار ۲۴ ساعت PM2.5',
        unit: 'µg/m³',
        values: history,
        primaryColor: aqiColor,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات اختصاصی پایش هوا',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchToggleRow(
              label: 'اجرای خودکار تصفیه هوا در PM>35',
              value: autoPurifier,
              disabled: isDisconnected,
              onChanged: (v) => _setField('autoPurifier', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'آستانه هشدار CO2',
              options: const ['800 ppm', '1000 ppm', '1200 ppm'],
              selected: co2Threshold,
              disabled: isDisconnected,
              onSelected: (v) => _setField('co2Threshold', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 3. `sns-smoke` — سنسور دود و گاز ──
  List<Widget> _buildSmokeGas(bool isDisconnected) {
    final List<double> history =
        _history(const [0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
    final int smokePpm = (_device.state['smokePpm'] as num?)?.toInt() ?? 0;
    final int coPpm = (_device.state['coPpm'] as num?)?.toInt() ?? 0;
    final int battery = (_device.state['batteryPct'] as num?)?.toInt() ?? 92;
    final String sensitivity =
        _device.state['sensitivity']?.toString() ?? 'بالا';
    final bool autoExhaust = (_device.state['autoExhaust'] as bool?) ?? true;
    final bool alertState = _smokeTestActive || smokePpm > 10 || coPpm > 25;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: alertState ? 'هشدار فعال' : 'ایمن • ۰ ppm',
        helperText: 'پایش پیوسته دود و گاز CO',
        glowColor: alertState ? AvaColors.red : AvaColors.green,
      ),
      const SizedBox(height: 14),
      _StatusBanner(
        icon: alertState ? Icons.local_fire_department_rounded : Icons.shield_rounded,
        color: alertState ? AvaColors.red : AvaColors.green,
        title: alertState
            ? (_smokeTestActive
                ? 'حالت تست هشدار فعال است'
                : 'هشدار دود یا گاز شناسایی شد')
            : 'محیط ایمن است • بدون دود و گاز',
        subtitle: alertState
            ? 'در صورت ایمن بودن محیط، دکمه سکوت هشدار را بزنید.'
            : 'آخرین خودآزمایی سنسور: امروز، ۰۸:۰۰',
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: _MetricTile(
              icon: Icons.smoke_free_rounded,
              iconColor: alertState ? AvaColors.red : AvaColors.green,
              label: 'دود',
              value: '$smokePpm ppm',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.co2_rounded,
              iconColor: coPpm > 25 ? AvaColors.red : AvaColors.cyan,
              label: 'گاز CO',
              value: '$coPpm ppm',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.battery_charging_full_rounded,
              iconColor: AvaColors.green,
              label: 'باتری',
              value: '$battery٪',
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: isDisconnected ? null : _confirmSmokeTest,
              icon: const Icon(Icons.notifications_active_rounded, size: 17),
              label: const Text('تست هشدار'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AvaColors.orange,
                backgroundColor: AvaColors.surface,
                padding: const EdgeInsets.symmetric(vertical: 12),
                side: const BorderSide(color: AvaColors.orangeBorder),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ElevatedButton.icon(
              onPressed: (!isDisconnected && alertState)
                  ? () {
                      HapticFeedback.mediumImpact();
                      setState(() => _smokeTestActive = false);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('صدای هشدار متوقف شد.')),
                      );
                    }
                  : null,
              icon: const Icon(Icons.volume_off_rounded, size: 17),
              label: const Text('سکوت هشدار'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AvaColors.red,
                foregroundColor: Colors.white,
                disabledBackgroundColor: AvaColors.surface,
                disabledForegroundColor: AvaColors.textMuted,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: alertState ? Colors.transparent : AvaColors.border,
                  ),
                ),
                textStyle: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'نمودار ۲۴ ساعت غلظت دود و گاز',
        unit: 'ppm',
        values: history,
        primaryColor: alertState ? AvaColors.red : AvaColors.green,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات پایش دود و گاز CO',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'حساسیت تشخیص',
              options: const ['استاندارد', 'بالا'],
              selected: sensitivity,
              disabled: isDisconnected,
              onSelected: (v) => _setField('sensitivity', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'روشن کردن خودکار تهویه و قطع گاز',
              value: autoExhaust,
              disabled: isDisconnected,
              onChanged: (v) => _setField('autoExhaust', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 4. `sns-water` — سنسور نشت آب ──
  List<Widget> _buildWaterLeak(bool isDisconnected) {
    final List<double> history =
        _history(const [12, 12, 13, 12, 11, 12, 12, 12, 12, 12]);
    final bool isLeaking = (_device.state['isLeaking'] as bool?) ?? false;
    final int moisturePct = history.last.round();
    final int battery = (_device.state['batteryPct'] as num?)?.toInt() ?? 96;
    final bool autoCloseValve =
        (_device.state['autoCloseValve'] as bool?) ?? true;
    final bool sirenLink = (_device.state['sirenLink'] as bool?) ?? true;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: isLeaking ? 'نشت آب شناسایی شد!' : 'خشک • ایمن',
        helperText: 'پایش نشت آب کف آشپزخانه',
        glowColor: isLeaking ? AvaColors.red : AvaColors.cyan,
      ),
      const SizedBox(height: 14),
      _StatusBanner(
        icon: isLeaking ? Icons.water_damage_rounded : Icons.water_drop_rounded,
        color: isLeaking ? AvaColors.red : AvaColors.cyan,
        title: isLeaking ? 'هشدار فوری نشت آب!' : 'سطح کف خشک و ایمن است',
        subtitle: isLeaking
            ? 'شیر قطع‌کن اصلی را فوراً بررسی کنید.'
            : 'هیچ رطوبت غیرعادی در ۲۴ ساعت گذشته ثبت نشده است.',
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: _MetricTile(
              icon: Icons.grain_rounded,
              iconColor: AvaColors.cyan,
              label: 'رطوبت سطح',
              value: '$moisturePct٪',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.battery_charging_full_rounded,
              iconColor: AvaColors.green,
              label: 'باتری',
              value: '$battery٪',
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      // Linked Shutoff Valve Shortcut
      Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _openLinkedValve,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AvaColors.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AvaColors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AvaColors.cyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AvaColors.cyan.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Icon(
                    Icons.plumbing_rounded,
                    color: AvaColors.cyan,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'شیر قطع‌کن آب مرتبط',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AvaColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'باز • آماده قطع اضطراری',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 11.5,
                          color: AvaColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_left_rounded,
                  color: AvaColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'نمودار ۲۴ ساعت رطوبت کف',
        unit: '%',
        values: history,
        primaryColor: AvaColors.cyan,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات پایش نشت آب',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchToggleRow(
              label: 'بستن خودکار شیر اصلی هنگام نشت',
              value: autoCloseValve,
              disabled: isDisconnected,
              onChanged: (v) => _setField('autoCloseValve', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'فعال‌سازی آژیر امنیتی',
              value: sirenLink,
              disabled: isDisconnected,
              onChanged: (v) => _setField('sirenLink', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 5. `sns-door` — سنسور در و پنجره ──
  List<Widget> _buildDoorSensor(bool isDisconnected) {
    final List<double> history =
        _history(const [0, 0, 1, 0, 0, 0, 0, 0, 0, 0]);
    final bool isOpen = (_device.state['isOpen'] as bool?) ?? false;
    final int battery = (_device.state['batteryPct'] as num?)?.toInt() ?? 90;
    final bool openAlert = (_device.state['openAlert'] as bool?) ?? true;
    final bool chimeEnabled = (_device.state['chimeEnabled'] as bool?) ?? true;
    final String leftOpenTimer =
        _device.state['leftOpenTimer']?.toString() ?? '۵ دقیقه';

    final List<({String event, String time, bool opened})> log = [
      (event: 'بسته شد', time: 'امروز • ۱۸:۴۲', opened: false),
      (event: 'باز شد', time: 'امروز • ۱۸:۳۹', opened: true),
      (event: 'بسته شد', time: 'امروز • ۱۴:۱۱', opened: false),
      (event: 'باز شد', time: 'امروز • ۱۴:۰۸', opened: true),
    ];

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: isOpen ? 'باز' : 'بسته • ایمن',
        helperText: 'پایش پیوسته در و پنجره',
        glowColor: isOpen ? AvaColors.orange : AvaColors.green,
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: _MetricTile(
              icon: isOpen ? Icons.door_front_door_outlined : Icons.door_front_door_rounded,
              iconColor: isOpen ? AvaColors.orange : AvaColors.green,
              label: 'وضعیت فعلی',
              value: isOpen ? 'باز' : 'بسته',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _MetricTile(
              icon: Icons.battery_charging_full_rounded,
              iconColor: AvaColors.green,
              label: 'باتری',
              value: '$battery٪',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تاریخچه باز و بسته شدن',
        child: Column(
          children: List.generate(log.length, (i) {
            final item = log[i];
            return Column(
              children: [
                if (i > 0)
                  const Divider(color: AvaColors.borderSubtle, height: 16),
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: item.opened ? AvaColors.orange : AvaColors.green,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        item.event,
                        style: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AvaColors.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      item.time,
                      style: const TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 11.5,
                        color: AvaColors.textSecondary,
                        fontFeatures: AvaTheme.tabularNumbers,
                      ),
                    ),
                  ],
                ),
              ],
            );
          }),
        ),
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'نمودار فعالیت ۲۴ ساعت گذشته',
        unit: 'باز/بسته',
        values: history,
        primaryColor: AvaColors.orange,
        showStats: false,
        height: 88,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات سنسور در و پنجره',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchToggleRow(
              label: 'اعلان فوری هنگام باز شدن',
              value: openAlert,
              disabled: isDisconnected,
              onChanged: (v) => _setField('openAlert', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'صدای زنگ هنگام باز شدن (Chime)',
              value: chimeEnabled,
              disabled: isDisconnected,
              onChanged: (v) => _setField('chimeEnabled', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'هشدار باز ماندن بیش از',
              options: const ['۱ دقیقه', '۵ دقیقه', '۱۵ دقیقه'],
              selected: leftOpenTimer,
              disabled: isDisconnected,
              onSelected: (v) => _setField('leftOpenTimer', v),
            ),
          ],
        ),
      ),
    ];
  }
}

class _MetricTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;

  const _MetricTile({
    required this.icon,
    required this.iconColor,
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
          Icon(icon, size: 19, color: iconColor),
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
            maxLines: 1,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 13.5,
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

class _StatusBanner extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;

  const _StatusBanner({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 11,
                    color: AvaColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AqiRing extends StatelessWidget {
  final int score;
  final String label;
  final Color color;

  const _AqiRing({
    required this.score,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final double progress = (score / 200.0).clamp(0.08, 1.0);
    return SizedBox(
      width: 96,
      height: 96,
      child: CustomPaint(
        painter: _AqiRingPainter(progress: progress, color: color),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$score',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: color,
                  fontFeatures: AvaTheme.tabularNumbers,
                ),
              ),
              Text(
                label,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 10.5,
                  color: AvaColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AqiRingPainter extends CustomPainter {
  final double progress;
  final Color color;

  const _AqiRingPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - 6;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.08)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7,
    );

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _AqiRingPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}

class _CompactReadoutRow extends StatelessWidget {
  final String label;
  final String value;
  final Color dotColor;

  const _CompactReadoutRow({
    required this.label,
    required this.value,
    required this.dotColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AvaColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AvaColors.borderSubtle),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AvaColors.textSecondary,
            ),
          ),
          const Spacer(),
          Text(
            value,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 12.5,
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
