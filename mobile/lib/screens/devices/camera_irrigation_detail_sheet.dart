import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../data/device_icon_map.dart';
import '../../models/smart_device.dart';
import '../../services/security_lock_service.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/tactile_3d_slider.dart';
import '../../widgets/ava/wheel_time_picker.dart';
import 'device_detail_widgets.dart';

/// Phase 08 — Exact Stitch detail screens for Cameras, Intercom & Irrigation (3 devices):
/// 1. `sec-cam` (دوربین حیاط — preview frame, Live/HD badges, PTZ pad, quality/night/privacy)
/// 2. `sec-intercom` (آیفون تصویری — preview frame, Talk/Mute, gated door release)
/// 3. `sec-irrigation` (آبیاری هوشمند باغچه — weekly scheduler `ش`–`ج` + WheelTimePicker)
class CameraIrrigationDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const CameraIrrigationDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<CameraIrrigationDetailScreen> createState() =>
      _CameraIrrigationDetailScreenState();
}

class _CameraIrrigationDetailScreenState
    extends State<CameraIrrigationDetailScreen> {
  static const List<({String id, String label})> _weekdays = [
    (id: 'sat', label: 'ش'),
    (id: 'sun', label: 'ی'),
    (id: 'mon', label: 'د'),
    (id: 'tue', label: 'س'),
    (id: 'wed', label: 'چ'),
    (id: 'thu', label: 'پ'),
    (id: 'fri', label: 'ج'),
  ];

  late SmartDevice _device;
  bool _isRecording = true;
  bool _isMuted = false;
  bool _isTalking = false;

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

  Future<void> _releaseIntercomDoor() async {
    final ok = await SecurityLockService.instance.authorizeSensitiveAction(
      context,
      title: 'تأیید باز کردن در ساختمان',
      subtitle: 'برای باز کردن در از طریق آیفون، اثر انگشت یا رمز را وارد کنید',
    );
    if (!ok || !mounted) return;
    HapticFeedback.heavyImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('فرمان باز کردن در ارسال شد.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final key = _device.iconKey;
    final bool isCamera = key == 'videocam' || key == 'security';
    final bool isIntercom = key == 'intercom';
    final bool isIrrigation = key == 'irrigation';

    final int durationMin =
        (_device.state['durationMinutes'] as num?)?.toInt() ?? 20;
    final List<String> days = (_device.state['scheduleDays'] is List)
        ? List<String>.from(
            (_device.state['scheduleDays'] as List).map((e) => e.toString()),
          )
        : ['sat', 'mon', 'wed'];
    final int startHour = (_device.state['startHour'] as num?)?.toInt() ?? 6;
    final int startMin = (_device.state['startMinute'] as num?)?.toInt() ?? 30;
    final String quality = _device.state['quality']?.toString() ?? '4K HDR';

    final String heroText = isCamera
        ? (_device.isOn ? quality : 'خاموش')
        : isIntercom
            ? (_isTalking ? 'در حال مکالمه' : 'آماده‌باش')
            : (_device.isOn ? 'در حال آبیاری · ${durationMin}m' : 'زمان‌بندی: $durationMin دقیقه');

    return DeviceDetailFrame(
      device: _device,
      onRetryConnection: () => _commit(
        _device.copyWith(connection: DeviceConnection.connected),
      ),
      children: [
        // Live Preview Frame for Camera & Intercom
        if (isCamera || isIntercom) ...[
          _LivePreviewFrame(
            quality: isCamera ? quality : 'HD Live',
            isLive: _device.isOn && !_device.isDisconnected,
            isPrivacy: _device.state['privacyLens'] == true,
            isRecording: isCamera && _isRecording,
          ),
          const SizedBox(height: 16),
        ] else ...[
          DeviceHeroCard(
            device: _device,
            heroValue: heroText,
            glowColor: _device.isOn ? AvaColors.cyan : AvaColors.orange,
            onTogglePower: () {
              final nextOn = !_device.isOn;
              _commit(
                _device.copyWith(
                  isOn: nextOn,
                  valueBadge: '${durationMin}m',
                  subtitle: nextOn
                      ? 'در حال آبیاری · $durationMin دقیقه'
                      : 'زمان‌بندی: $durationMin دقیقه',
                ),
              );
            },
          ),
          const SizedBox(height: 16),
        ],

        // 1. Yard Camera (`videocam`)
        if (isCamera) ...[
          DeviceSectionCard(
            title: 'کنترل‌های سریع دوربین',
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _ActionTile(
                        icon: Icons.camera_alt_outlined,
                        label: 'اسنپ‌شات',
                        active: false,
                        onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('تصویر ذخیره شد.')),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ActionTile(
                        icon: _isRecording
                            ? Icons.stop_circle_outlined
                            : Icons.fiber_manual_record_rounded,
                        label: _isRecording ? 'توقف ضبط' : 'شروع ضبط',
                        active: _isRecording,
                        activeColor: AvaColors.red,
                        onTap: () =>
                            setState(() => _isRecording = !_isRecording),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ActionTile(
                        icon: _isMuted
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                        label: _isMuted ? 'بی‌صدا' : 'صدا وصل',
                        active: !_isMuted,
                        onTap: () => setState(() => _isMuted = !_isMuted),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // Compact PTZ Direction Pad
                Center(
                  child: Container(
                    width: 146,
                    height: 146,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AvaColors.background,
                      border: Border.all(color: AvaColors.border),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned(
                          top: 8,
                          child: _PtzIcon(
                            icon: Icons.keyboard_arrow_up_rounded,
                            onTap: () => HapticFeedback.selectionClick(),
                          ),
                        ),
                        Positioned(
                          bottom: 8,
                          child: _PtzIcon(
                            icon: Icons.keyboard_arrow_down_rounded,
                            onTap: () => HapticFeedback.selectionClick(),
                          ),
                        ),
                        Positioned(
                          left: 8,
                          child: _PtzIcon(
                            icon: Icons.keyboard_arrow_left_rounded,
                            onTap: () => HapticFeedback.selectionClick(),
                          ),
                        ),
                        Positioned(
                          right: 8,
                          child: _PtzIcon(
                            icon: Icons.keyboard_arrow_right_rounded,
                            onTap: () => HapticFeedback.selectionClick(),
                          ),
                        ),
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AvaColors.surfaceElevated,
                            border: Border.all(color: AvaColors.border),
                          ),
                          child: const Icon(
                            Icons.control_camera_rounded,
                            size: 18,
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
          DeviceSectionCard(
            title: 'تنظیمات تصویر و هوش مصنوعی',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'کیفیت تصویر',
                  options: const ['1080p', '2K', '4K HDR'],
                  selected: quality,
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('quality', v),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'حالت حریم خصوصی (بستن لنز)',
                  value: _device.state['privacyLens'] == true,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('privacyLens', v),
                ),
                StitchToggleRow(
                  label: 'دید در شب رنگی',
                  value: _device.state['nightVision'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('nightVision', v),
                ),
                StitchToggleRow(
                  label: 'تشخیص هوشمند انسان (AI)',
                  value: _device.state['personDetect'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('personDetect', v),
                ),
              ],
            ),
          ),
        ],

        // 2. Video Intercom (`intercom`)
        if (isIntercom) ...[
          DeviceSectionCard(
            title: 'پاسخ‌گویی و باز کردن در',
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _ActionTile(
                        icon: _isTalking
                            ? Icons.call_end_rounded
                            : Icons.mic_rounded,
                        label: _isTalking ? 'پایان مکالمه' : 'مکالمه',
                        active: _isTalking,
                        activeColor: AvaColors.green,
                        onTap: () => setState(() => _isTalking = !_isTalking),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ActionTile(
                        icon: _isMuted
                            ? Icons.mic_off_rounded
                            : Icons.volume_up_rounded,
                        label: _isMuted ? 'بی‌صدا' : 'وصل صدا',
                        active: !_isMuted,
                        onTap: () => setState(() => _isMuted = !_isMuted),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ActionTile(
                        icon: Icons.camera_alt_outlined,
                        label: 'ثبت تصویر',
                        active: false,
                        onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('تصویر مهمان ثبت شد.')),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed:
                        _device.isDisconnected ? null : _releaseIntercomDoor,
                    icon: const Icon(Icons.lock_open_rounded, size: 18),
                    label: const Text('باز کردن در (نیاز به تأیید امنیتی)'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AvaColors.orange,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 14),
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
              ],
            ),
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'تنظیمات آیفون تصویری',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'زنگ آیفون',
                  options: const ['کلاسیک', 'مدرن', 'بی‌صدا'],
                  selected: _device.state['chimeMode']?.toString() ?? 'مدرن',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('chimeMode', v),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'ثبت تصویر خودکار هنگام زنگ',
                  value: _device.state['autoSnapshot'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('autoSnapshot', v),
                ),
                StitchToggleRow(
                  label: 'مکالمه دوطرفه با حذف نویز',
                  value: _device.state['twoWayAudio'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('twoWayAudio', v),
                ),
              ],
            ),
          ),
        ],

        // 3. Smart Irrigation (`irrigation`)
        if (isIrrigation) ...[
          DeviceSectionCard(
            title: 'مدت زمان آبیاری',
            child: Tactile3DSlider(
              label: 'زمان اجرا',
              value: durationMin.toDouble(),
              min: 5,
              max: 60,
              step: 5,
              unit: ' دقیقه',
              accentColor: AvaColors.cyan,
              disabled: _device.isDisconnected,
              onChanged: (v) {
                final m = v.round();
                _setField(
                  'durationMinutes',
                  m,
                  badge: '${m}m',
                  subtitle: _device.isOn
                      ? 'در حال آبیاری · $m دقیقه'
                      : 'زمان‌بندی: $m دقیقه',
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'برنامه هفتگی آبیاری',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: _weekdays.map((d) {
                    final active = days.contains(d.id);
                    return GestureDetector(
                      onTap: _device.isDisconnected
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              final nextDays = List<String>.from(days);
                              if (active) {
                                nextDays.remove(d.id);
                              } else {
                                nextDays.add(d.id);
                              }
                              _setField('scheduleDays', nextDays);
                            },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: active ? AvaColors.cyan : AvaColors.background,
                          border: Border.all(
                            color: active ? AvaColors.cyan : AvaColors.border,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          d.label,
                          style: TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: active
                                ? Colors.black
                                : AvaColors.textSecondary,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                WheelTimePicker(
                  hour: startHour,
                  minute: startMin,
                  onChanged: (h, m) {
                    final nextState = Map<String, dynamic>.from(_device.state)
                      ..['startHour'] = h
                      ..['startMinute'] = m;
                    _commit(_device.copyWith(state: nextState));
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          DeviceSectionCard(
            title: 'تنظیمات مناطق و هواشناسی',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StitchChipSelector(
                  label: 'منطقه آبیاری',
                  options: const ['همه', 'باغچه جلو', 'حیاط پشت', 'تراس'],
                  selected: _device.state['zoneSelect']?.toString() ?? 'همه',
                  disabled: _device.isDisconnected,
                  onSelected: (v) => _setField('zoneSelect', v),
                ),
                const Divider(height: 24, color: AvaColors.borderSubtle),
                StitchToggleRow(
                  label: 'تاخیر خودکار هنگام بارندگی',
                  value: _device.state['rainDelay'] != false,
                  disabled: _device.isDisconnected,
                  onChanged: (v) => _setField('rainDelay', v),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _LivePreviewFrame extends StatelessWidget {
  final String quality;
  final bool isLive;
  final bool isPrivacy;
  final bool isRecording;

  const _LivePreviewFrame({
    required this.quality,
    required this.isLive,
    required this.isPrivacy,
    required this.isRecording,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 210,
      decoration: BoxDecoration(
        color: AvaColors.surfaceDim,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AvaColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (isPrivacy || !isLive)
            const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.videocam_off_outlined,
                    size: 42,
                    color: AvaColors.textMuted,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'تصویر در حالت حریم خصوصی / خاموش',
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 12,
                      color: AvaColors.textSecondary,
                    ),
                  ),
                ],
              ),
            )
          else
            Image.asset(
              DeviceIconMap.cameraPreviewAsset,
              fit: BoxFit.cover,
              cacheWidth: 720,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
              errorBuilder: (_, __, ___) => const Center(
                child: Icon(
                  Icons.videocam_rounded,
                  size: 48,
                  color: AvaColors.textMuted,
                ),
              ),
            ),
          Positioned(
            top: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isLive && isRecording
                          ? AvaColors.red
                          : (isLive ? AvaColors.green : AvaColors.textMuted),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isLive ? (isRecording ? 'REC • زنده' : 'زنده') : 'آفلاین',
                    style: const TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            top: 12,
            left: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                quality,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  fontFeatures: AvaTheme.tabularNumbers,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final Color? activeColor;
  final VoidCallback onTap;

  const _ActionTile({
    required this.icon,
    required this.label,
    required this.active,
    this.activeColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = activeColor ?? AvaColors.orange;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: active ? c.withValues(alpha: 0.16) : AvaColors.background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: active ? c.withValues(alpha: 0.5) : AvaColors.border,
          ),
        ),
        child: Column(
          children: [
            Icon(icon, size: 20, color: active ? c : AvaColors.textSecondary),
            const SizedBox(height: 5),
            Text(
              label,
              style: TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: active ? AvaColors.textPrimary : AvaColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PtzIcon extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _PtzIcon({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Icon(icon, size: 24, color: AvaColors.textSecondary),
      ),
    );
  }
}
