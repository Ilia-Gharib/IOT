import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/sparkline_24h_chart.dart';
import '../../widgets/ava/tactile_3d_slider.dart';
import 'device_detail_widgets.dart';

/// Phase 10 — Exact Stitch detail screens for Presence, Motion, Hub & Wall Panel (4 `alwaysOn` devices).
/// STRICTLY NO OFF TOGGLE on any of these devices (`ava-device-state-machine`):
/// 1. `sns-mmwave` — سنسور حضور mmWave (zone occupancy, sensitivity slider, hold timeout, 24h chart)
/// 2. `sns-pir` — سنسور حرکت (PIR) (last motion, lux level, event log, battery)
/// 3. `sns-hub` — هاب مرکزی آوا (uptime, Zigbee/Matter/Wi-Fi nodes, CPU/RAM bars, firmware, safe restart)
/// 4. `sns-touch-panel` — تاچ پنل دیواری (brightness slider, wake-on-approach, floor/theme selector, online status)
class SystemSensorDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const SystemSensorDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<SystemSensorDetailScreen> createState() =>
      _SystemSensorDetailScreenState();
}

class _SystemSensorDetailScreenState extends State<SystemSensorDetailScreen> {
  late SmartDevice _device;
  bool _restartingHub = false;

  @override
  void initState() {
    super.initState();
    _device = widget.device;
  }

  void _commit(SmartDevice next) {
    setState(() => _device = next);
    widget.onUpdate(next);
  }

  void _setField(String key, dynamic value, {String? subtitle, String? badge}) {
    final nextState = Map<String, dynamic>.from(_device.state)..[key] = value;
    _commit(
      _device.copyWith(
        state: nextState,
        subtitle: subtitle ?? _device.subtitle,
        valueBadge: badge ?? _device.valueBadge,
      ),
    );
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

  Future<void> _confirmHubRestart() async {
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
              Icon(Icons.restart_alt_rounded, color: AvaColors.orange, size: 22),
              SizedBox(width: 8),
              Text(
                'راه‌اندازی مجدد ایمن هاب',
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
            'اتصال دستگاه‌های Zigbee و Matter برای حدود ۲۰ ثانیه موقتاً قطع می‌شود. ادامه می‌دهید؟',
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
                'راه‌اندازی مجدد',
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
    HapticFeedback.mediumImpact();
    setState(() => _restartingHub = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('درخواست راه‌اندازی مجدد ایمن هاب ارسال شد.')),
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    setState(() => _restartingHub = false);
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
        if (key == 'mmwave') ..._buildMmWave(isDisconnected),
        if (key == 'motion_sensor_active') ..._buildPir(isDisconnected),
        if (key == 'smart_hub') ..._buildHub(isDisconnected),
        if (key == 'touch_panel') ..._buildTouchPanel(isDisconnected),
      ],
    );
  }

  // ── 1. `sns-mmwave` — سنسور حضور mmWave ──
  List<Widget> _buildMmWave(bool isDisconnected) {
    final List<double> history =
        _history(const [0, 0, 1, 1, 2, 2, 1, 2, 2, 2]);
    final int count = history.last.round();
    final String range = _device.state['range']?.toString() ?? '۴m';
    final bool staticPresence =
        (_device.state['staticPresence'] as bool?) ?? true;
    final double sensitivity =
        (_device.state['mmwaveSensitivity'] as num?)?.toDouble() ?? 70;
    final String holdTimeout =
        _device.state['holdTimeout']?.toString() ?? '۳۰ ثانیه';

    final bool occupied = count > 0;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: occupied ? 'فعال · $count نفر' : 'خالی',
        helperText: 'پایش حضور دقیق و تنفس',
        glowColor: occupied ? AvaColors.orange : AvaColors.cyan,
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: _InfoTile(
              icon: Icons.groups_rounded,
              color: occupied ? AvaColors.orange : AvaColors.textSecondary,
              label: 'تعداد افراد',
              value: '$count نفر',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _InfoTile(
              icon: Icons.radar_rounded,
              color: AvaColors.cyan,
              label: 'محدوده فعال',
              value: range,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _InfoTile(
              icon: Icons.timer_outlined,
              color: AvaColors.green,
              label: 'نگهداری وضعیت',
              value: holdTimeout,
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'حساسیت تشخیص حضور',
        child: Tactile3DSlider(
          label: 'شدت حساسیت رادار',
          value: sensitivity,
          min: 10,
          max: 100,
          step: 10,
          unit: '٪',
          disabled: isDisconnected,
          onChanged: (v) => _setField('mmwaveSensitivity', v.round()),
        ),
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'نمودار ۲۴ ساعت حضور در فضا',
        unit: 'نفر',
        values: history,
        primaryColor: AvaColors.orange,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات اختصاصی mmWave',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'محدوده تشخیص (متر)',
              options: const ['۲m', '۴m', '۶m'],
              selected: range,
              disabled: isDisconnected,
              onSelected: (v) => _setField('range', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'تاخیر خروج از حالت حضور',
              options: const ['۱۵ ثانیه', '۳۰ ثانیه', '۱ دقیقه', '۵ دقیقه'],
              selected: holdTimeout,
              disabled: isDisconnected,
              onSelected: (v) => _setField('holdTimeout', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'تشخیص حضور ثابت (تنفس)',
              value: staticPresence,
              disabled: isDisconnected,
              onChanged: (v) => _setField('staticPresence', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 2. `sns-pir` — سنسور حرکت (PIR) ──
  List<Widget> _buildPir(bool isDisconnected) {
    final List<double> history =
        _history(const [0, 1, 0, 0, 1, 0, 0, 0, 0, 0]);
    final int lux = (_device.state['lux'] as num?)?.toInt() ?? 145;
    final int battery = (_device.state['batteryPct'] as num?)?.toInt() ?? 88;
    final String lastMotion =
        _device.state['lastMotion']?.toString() ?? '۲۴ دقیقه پیش';
    final String sensitivity =
        _device.state['sensitivity']?.toString() ?? 'متوسط';
    final bool petIgnore = (_device.state['petIgnore'] as bool?) ?? true;

    const List<({String title, String time, String meta})> events = [
      (title: 'تشخیص حرکت', time: 'امروز • ۱۹:۲۸', meta: 'نور ۱۴۰ lx'),
      (title: 'آرامش محیط', time: 'امروز • ۱۹:۰۵', meta: 'نور ۱۳۸ lx'),
      (title: 'تشخیص حرکت', time: 'امروز • ۱۶:۴۰', meta: 'نور ۳۲۰ lx'),
      (title: 'تشخیص حرکت', time: 'امروز • ۱۲:۱۲', meta: 'نور ۵۱۰ lx'),
    ];

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: 'بدون حرکت',
        helperText: 'آخرین حرکت: $lastMotion',
        glowColor: AvaColors.green,
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: _InfoTile(
              icon: Icons.directions_run_rounded,
              color: AvaColors.orange,
              label: 'آخرین حرکت',
              value: lastMotion,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _InfoTile(
              icon: Icons.wb_sunny_outlined,
              color: AvaColors.cyan,
              label: 'شدت نور',
              value: '$lux lx',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _InfoTile(
              icon: Icons.battery_charging_full_rounded,
              color: AvaColors.green,
              label: 'باتری',
              value: '$battery٪',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تاریخچه رویدادهای حرکت',
        child: Column(
          children: List.generate(events.length, (i) {
            final ev = events[i];
            final bool isMove = ev.title == 'تشخیص حرکت';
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
                        color: isMove ? AvaColors.orange : AvaColors.green,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ev.title,
                            style: const TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AvaColors.textPrimary,
                            ),
                          ),
                          Text(
                            ev.meta,
                            style: const TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 11,
                              color: AvaColors.textSecondary,
                              fontFeatures: AvaTheme.tabularNumbers,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      ev.time,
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
        title: 'نمودار فعالیت ۲۴ ساعت PIR',
        unit: 'رویداد',
        values: history,
        primaryColor: AvaColors.orange,
        showStats: false,
        height: 88,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات پایش حرکت PIR',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'حساسیت تشخیص',
              options: const ['کم', 'متوسط', 'زیاد'],
              selected: sensitivity,
              disabled: isDisconnected,
              onSelected: (v) => _setField('sensitivity', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'نادیده گرفتن حیوان خانگی',
              value: petIgnore,
              disabled: isDisconnected,
              onChanged: (v) => _setField('petIgnore', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 3. `sns-hub` — هاب مرکزی آوا ──
  List<Widget> _buildHub(bool isDisconnected) {
    final List<double> latencyHistory =
        _history(const [15, 14, 16, 13, 14, 15, 12, 14, 14, 14]);
    final int latencyMs = latencyHistory.last.round();
    final bool pairingMode = (_device.state['pairingMode'] as bool?) ?? false;
    final bool localBackup = (_device.state['localBackup'] as bool?) ?? true;
    final double cpuPct = (_device.state['cpuPct'] as num?)?.toDouble() ?? 24;
    final double ramPct = (_device.state['ramPct'] as num?)?.toDouble() ?? 42;
    final String uptime =
        _device.state['uptime']?.toString() ?? '۱۴ روز و ۷ ساعت';
    final String firmware =
        _device.state['firmware']?.toString() ?? 'v3.2.4-lts';

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _restartingHub ? 'در حال راه‌اندازی…' : 'آنلاین · $latencyMs ms',
        helperText: 'Zigbee / Thread / Matter آنلاین',
        glowColor: _restartingHub ? AvaColors.orange : AvaColors.green,
      ),
      const SizedBox(height: 14),
      // Connected Protocol Node Counts
      const Row(
        children: [
          Expanded(
            child: _InfoTile(
              icon: Icons.hub_rounded,
              color: AvaColors.orange,
              label: 'Zigbee',
              value: '۲۸ نود',
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: _InfoTile(
              icon: Icons.device_hub_rounded,
              color: AvaColors.cyan,
              label: 'Matter',
              value: '۱۲ نود',
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: _InfoTile(
              icon: Icons.wifi_rounded,
              color: AvaColors.green,
              label: 'Wi-Fi',
              value: '۱۰ نود',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      // CPU / RAM & Firmware Info
      DeviceSectionCard(
        title: 'منابع سخت‌افزاری و اطلاعات سیستم',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ResourceBar(
              label: 'پردازنده (CPU)',
              pct: cpuPct,
              color: AvaColors.orange,
            ),
            const SizedBox(height: 12),
            _ResourceBar(
              label: 'حافظه (RAM)',
              pct: ramPct,
              color: AvaColors.cyan,
            ),
            const SizedBox(height: 14),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            _KeyValueRow(label: 'مدت زمان فعالیت (Uptime)', value: uptime),
            const SizedBox(height: 8),
            _KeyValueRow(label: 'نسخه فریم‌ور', value: firmware),
            const SizedBox(height: 8),
            _KeyValueRow(label: 'میانگین تاخیر شبکه', value: '$latencyMs ms'),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'نمودار ۲۴ ساعت تاخیر شبکه',
        unit: 'ms',
        values: latencyHistory,
        primaryColor: AvaColors.green,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات هاب مرکزی',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchToggleRow(
              label: 'حالت جفت‌سازی دستگاه جدید',
              subtitle: pairingMode
                  ? 'هاب آماده افزودن نود Zigbee/Matter است'
                  : 'غیرفعال',
              value: pairingMode,
              disabled: isDisconnected || _restartingHub,
              onChanged: (v) => _setField('pairingMode', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'پشتیبان‌گیری خودکار شبانه',
              value: localBackup,
              disabled: isDisconnected || _restartingHub,
              onChanged: (v) => _setField('localBackup', v),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed:
                  (isDisconnected || _restartingHub) ? null : _confirmHubRestart,
              icon: _restartingHub
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AvaColors.orange,
                      ),
                    )
                  : const Icon(Icons.restart_alt_rounded, size: 18),
              label: Text(
                _restartingHub
                    ? 'در حال راه‌اندازی مجدد…'
                    : 'راه‌اندازی مجدد ایمن هاب',
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AvaColors.orange,
                backgroundColor: AvaColors.orangeSoft,
                side: const BorderSide(color: AvaColors.orangeBorder),
                padding: const EdgeInsets.symmetric(vertical: 12),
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
          ],
        ),
      ),
    ];
  }

  // ── 4. `sns-touch-panel` — تاچ پنل دیواری ──
  List<Widget> _buildTouchPanel(bool isDisconnected) {
    final double brightness =
        (_device.state['panelBrightness'] as num?)?.toDouble() ?? 75;
    final bool autoBrightness =
        (_device.state['autoBrightness'] as bool?) ?? true;
    final bool screensaver = (_device.state['screensaver'] as bool?) ?? true;
    final bool wakeOnApproach =
        (_device.state['wakeOnApproach'] as bool?) ?? true;
    final String activeFloor =
        _device.state['activeFloor']?.toString() ?? 'طبقه اول';
    final String panelTheme =
        _device.state['panelTheme']?.toString() ?? 'ابسیدین تاریک';

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: 'آنلاین • $activeFloor',
        helperText: 'پنل دیواری آنلاین • همیشه آماده',
        glowColor: AvaColors.green,
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: _InfoTile(
              icon: Icons.brightness_6_rounded,
              color: AvaColors.orange,
              label: 'روشنایی صفحه',
              value: '${brightness.round()}٪',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _InfoTile(
              icon: Icons.layers_rounded,
              color: AvaColors.cyan,
              label: 'طبقه فعال',
              value: activeFloor,
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'نور نمایشگر پنل',
        child: Tactile3DSlider(
          label: 'روشنایی صفحه',
          value: brightness,
          min: 10,
          max: 100,
          step: 5,
          unit: '٪',
          disabled: isDisconnected || autoBrightness,
          onChanged: (v) => _setField('panelBrightness', v.round()),
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات پنل دیواری',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchToggleRow(
              label: 'روشنایی خودکار نمایشگر',
              subtitle: autoBrightness ? 'تنظیم خودکار بر اساس نور محیط' : null,
              value: autoBrightness,
              disabled: isDisconnected,
              onChanged: (v) => _setField('autoBrightness', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'محافظ صفحه ساعت و دما',
              value: screensaver,
              disabled: isDisconnected,
              onChanged: (v) => _setField('screensaver', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'بیدار شدن هنگام نزدیک شدن (Wake-on-Approach)',
              value: wakeOnApproach,
              disabled: isDisconnected,
              onChanged: (v) => _setField('wakeOnApproach', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'طبقه / فضای فعال پیش‌فرض',
              options: const ['طبقه اول', 'طبقه دوم', 'کل خانه'],
              selected: activeFloor,
              disabled: isDisconnected,
              onSelected: (v) => _setField(
                'activeFloor',
                v,
                subtitle: 'آنلاین · $v',
              ),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'تم نمایشگر پنل',
              options: const ['ابسیدین تاریک', 'مینیمال ساعت', 'تیره کم‌نور'],
              selected: panelTheme,
              disabled: isDisconnected,
              onSelected: (v) => _setField('panelTheme', v),
            ),
          ],
        ),
      ),
    ];
  }
}

class _InfoTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _InfoTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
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
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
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
            overflow: TextOverflow.ellipsis,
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

class _ResourceBar extends StatelessWidget {
  final String label;
  final double pct;
  final Color color;

  const _ResourceBar({
    required this.label,
    required this.pct,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final double clamped = (pct / 100.0).clamp(0.0, 1.0);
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
              '${pct.round()}٪',
              style: TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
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
            value: clamped,
            minHeight: 8,
            backgroundColor: AvaColors.background,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

class _KeyValueRow extends StatelessWidget {
  final String label;
  final String value;

  const _KeyValueRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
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
    );
  }
}
