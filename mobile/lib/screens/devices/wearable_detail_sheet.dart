import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/sparkline_24h_chart.dart';
import 'device_detail_widgets.dart';

/// Phase 12 — Exact Stitch detail screens for Wearables (3 `alwaysOn` devices).
/// STRICTLY NO OFF TOGGLE on any of these devices (`ava-device-state-machine`):
/// 1. `bed-watch` — ساعت هوشمند (battery %, heart rate, sleep score, presence, steps, 24h trend)
/// 2. `med-ring` — حلقه هوشمند (battery %, sleep stage summary, readiness score, skin temp delta, SpO2)
/// 3. `med-tag` — تگ ردیاب کلید (battery %, signal/distance meter, last seen room & time, Ring Tag button)
class WearableDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const WearableDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<WearableDetailScreen> createState() => _WearableDetailScreenState();
}

class _WearableDetailScreenState extends State<WearableDetailScreen> {
  late SmartDevice _device;
  bool _ringingTag = false;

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

  Future<void> _toggleRingTag() async {
    HapticFeedback.heavyImpact();
    final bool next = !_ringingTag;
    setState(() => _ringingTag = next);
    if (next) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 2),
            content: Text('صدای ردیابی روی تگ کلید فعال شد.'),
          ),
        );
    }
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
        if (key == 'wearable' || key == 'smart_watch') ..._buildWatch(isDisconnected),
        if (key == 'smart_ring') ..._buildRing(isDisconnected),
        if (key == 'tracker_tag') ..._buildTag(isDisconnected),
      ],
    );
  }

  // ── 1. `bed-watch` — ساعت هوشمند ──
  List<Widget> _buildWatch(bool isDisconnected) {
    final List<double> batteryHistory =
        _history(const [92, 90, 89, 88, 87, 86, 85, 84]);
    final int batteryPct = batteryHistory.last.round();
    final int heartRate = (_device.state['heartRate'] as num?)?.toInt() ?? 68;
    final int sleepScore = (_device.state['sleepScore'] as num?)?.toInt() ?? 86;
    final int steps = (_device.state['steps'] as num?)?.toInt() ?? 6420;
    final bool healthSync = (_device.state['healthSync'] as bool?) ?? true;
    final bool findAlert = (_device.state['findAlert'] as bool?) ?? true;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: 'متصل · باتری $batteryPct٪',
        helperText: 'همگام با آوا • حاضر در منزل',
        glowColor: AvaColors.green,
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: _WearableMetricTile(
              icon: Icons.favorite_rounded,
              color: AvaColors.red,
              label: 'ضربان قلب',
              value: '$heartRate bpm',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _WearableMetricTile(
              icon: Icons.bedtime_rounded,
              color: AvaColors.cyan,
              label: 'امتیاز خواب',
              value: '$sleepScore / ۱۰۰',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _WearableMetricTile(
              icon: Icons.directions_walk_rounded,
              color: AvaColors.orange,
              label: 'قدم‌های امروز',
              value: '$steps',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'روند باتری ۲۴ ساعت گذشته',
        unit: '%',
        values: batteryHistory,
        primaryColor: AvaColors.green,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات همگام‌سازی ساعت',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchToggleRow(
              label: 'همگام‌سازی ضربان و خواب',
              value: healthSync,
              disabled: isDisconnected,
              onChanged: (v) => _setField('healthSync', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'اعلان لرزشی ردیابی',
              value: findAlert,
              disabled: isDisconnected,
              onChanged: (v) => _setField('findAlert', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 2. `med-ring` — حلقه هوشمند ──
  List<Widget> _buildRing(bool isDisconnected) {
    final List<double> batteryHistory =
        _history(const [98, 97, 96, 95, 95, 94, 93, 92]);
    final int batteryPct = batteryHistory.last.round();
    final int readiness = (_device.state['readiness'] as num?)?.toInt() ?? 89;
    final int spo2 = (_device.state['spo2'] as num?)?.toInt() ?? 98;
    final String skinTempDelta =
        _device.state['skinTempDelta']?.toString() ?? '+۰.۱°C';
    final bool sleepSync = (_device.state['sleepSync'] as bool?) ?? true;
    final bool airplaneMode =
        (_device.state['airplaneMode'] as bool?) ?? false;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: 'آمادگی $readiness · باتری $batteryPct٪',
        helperText: 'پایش خواب و استرس • متصل',
        glowColor: AvaColors.cyan,
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: _WearableMetricTile(
              icon: Icons.bolt_rounded,
              color: AvaColors.green,
              label: 'امتیاز آمادگی',
              value: '$readiness / ۱۰۰',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _WearableMetricTile(
              icon: Icons.thermostat_rounded,
              color: AvaColors.orange,
              label: 'تغییر دمای پوست',
              value: skinTempDelta,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _WearableMetricTile(
              icon: Icons.air_rounded,
              color: AvaColors.cyan,
              label: 'اکسیژن خون SpO₂',
              value: '$spo2٪',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      // Sleep Stage Summary Card
      const DeviceSectionCard(
        title: 'خلاصه مراحل خواب دیشب (۷ ساعت و ۲۸ دقیقه)',
        child: Column(
          children: [
            _SleepStageBar(label: 'خواب عمیق', duration: '۱ ساعت و ۴۵ دقیقه', fraction: 0.24, color: AvaColors.cyan),
            SizedBox(height: 10),
            _SleepStageBar(label: 'خواب REM', duration: '۱ ساعت و ۵۲ دقیقه', fraction: 0.25, color: AvaColors.orange),
            SizedBox(height: 10),
            _SleepStageBar(label: 'خواب سبک', duration: '۳ ساعت و ۵۱ دقیقه', fraction: 0.51, color: AvaColors.green),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'روند باتری ۲۴ ساعت گذشته',
        unit: '%',
        values: batteryHistory,
        primaryColor: AvaColors.cyan,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات حلقه هوشمند',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchToggleRow(
              label: 'اجرای خودکار سناریو خواب با حلقه',
              value: sleepSync,
              disabled: isDisconnected,
              onChanged: (v) => _setField('sleepSync', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'حالت کم‌مصرف شبانه',
              value: airplaneMode,
              disabled: isDisconnected,
              onChanged: (v) => _setField('airplaneMode', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 3. `med-tag` — تگ ردیاب کلید ──
  List<Widget> _buildTag(bool isDisconnected) {
    final List<double> batteryHistory =
        _history(const [90, 90, 89, 89, 89, 88, 88, 88]);
    final int batteryPct = batteryHistory.last.round();
    final int signalPct = (_device.state['signalPct'] as num?)?.toInt() ?? 84;
    final String lastRoom =
        _device.state['lastRoom']?.toString() ?? 'پذیرایی • روی میز';
    final String lastSeen =
        _device.state['lastSeen']?.toString() ?? 'همین الان';
    final bool leftBehindAlert =
        (_device.state['leftBehindAlert'] as bool?) ?? true;
    final bool lostMode = (_device.state['lostMode'] as bool?) ?? false;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _ringingTag ? 'در حال پخش زنگ…' : 'در محدوده خانه',
        helperText: 'آخرین مشاهده: $lastRoom ($lastSeen)',
        glowColor: _ringingTag ? AvaColors.orange : AvaColors.green,
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: _WearableMetricTile(
              icon: Icons.battery_charging_full_rounded,
              color: AvaColors.green,
              label: 'باتری تگ',
              value: '$batteryPct٪',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _WearableMetricTile(
              icon: Icons.bluetooth_connected_rounded,
              color: AvaColors.cyan,
              label: 'قدرت سیگنال',
              value: '$signalPct٪',
            ),
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: _WearableMetricTile(
              icon: Icons.near_me_rounded,
              color: AvaColors.orange,
              label: 'فاصله تقریبی',
              value: '۲.۴ متر',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      // Ring Tag Action Button + Signal Meter
      DeviceSectionCard(
        title: 'پیدا کردن کلید',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'نزدیکی سیگنال بلوتوث / UWB',
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 12,
                    color: AvaColors.textSecondary,
                  ),
                ),
                Text(
                  'بسیار نزدیک',
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AvaColors.green,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: (signalPct / 100.0).clamp(0.1, 1.0),
                minHeight: 8,
                backgroundColor: AvaColors.background,
                valueColor: const AlwaysStoppedAnimation<Color>(AvaColors.green),
              ),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: isDisconnected ? null : _toggleRingTag,
              icon: Icon(
                _ringingTag
                    ? Icons.notifications_off_rounded
                    : Icons.notifications_active_rounded,
                size: 19,
              ),
              label: Text(
                _ringingTag ? 'توقف زنگ تگ' : 'به صدا درآوردن تگ (Ring Tag)',
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    _ringingTag ? AvaColors.red : AvaColors.orange,
                foregroundColor: _ringingTag ? Colors.white : Colors.black,
                elevation: 0,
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
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Sparkline24hChart(
        title: 'روند باتری ۲۴ ساعت گذشته',
        unit: '%',
        values: batteryHistory,
        primaryColor: AvaColors.orange,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات ردیاب',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchToggleRow(
              label: 'هشدار جا ماندن از منزل',
              value: leftBehindAlert,
              disabled: isDisconnected,
              onChanged: (v) => _setField('leftBehindAlert', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'حالت گمشده (پایش گسترده)',
              value: lostMode,
              disabled: isDisconnected,
              onChanged: (v) => _setField('lostMode', v),
            ),
          ],
        ),
      ),
    ];
  }
}

class _WearableMetricTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _WearableMetricTile({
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

class _SleepStageBar extends StatelessWidget {
  final String label;
  final String duration;
  final double fraction;
  final Color color;

  const _SleepStageBar({
    required this.label,
    required this.duration,
    required this.fraction,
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
              duration,
              style: TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 11.5,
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
            value: fraction.clamp(0.05, 1.0),
            minHeight: 7,
            backgroundColor: AvaColors.background,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}
