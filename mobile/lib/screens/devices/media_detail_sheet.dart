import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/tactile_3d_slider.dart';
import 'device_detail_widgets.dart';

/// Phase 11 — Exact Stitch detail screens for Audio & Displays (5 switchable devices):
/// 1. `med-tv` — تلویزیون پذیرایی (volume, mute, HDMI/input, D-pad remote, sleep timer, pictureMode, ambilight)
/// 2. `med-soundbar` — ساندبار (volume, EQ presets, bass/treble sliders, source, Dolby Atmos, bassBoost)
/// 3. `med-speaker` — اسپیکر هوشمند (now-playing card, play/pause/skip, volume, audioGroup, micMute)
/// 4. `med-projector` — پروژکتور سینمایی (source, focus/keystone sliders, lamp hours, ecoLamp, autoKeystone)
/// 5. `med-monitor` — مانیتور میز کار (brightness/contrast sliders, displayMode, eyeCare, input source)
class MediaDetailScreen extends StatefulWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const MediaDetailScreen({
    super.key,
    required this.device,
    required this.onUpdate,
  });

  @override
  State<MediaDetailScreen> createState() => _MediaDetailScreenState();
}

class _MediaDetailScreenState extends State<MediaDetailScreen> {
  late SmartDevice _device;
  bool _isPlaying = true;
  bool _isMuted = false;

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
    final int volume = (_device.state['volume'] as num?)?.toInt() ?? 40;
    final String source = _device.state['inputSource']?.toString() ?? 'HDMI 1';
    final String nextSubtitle = !nextOn
        ? 'خاموش'
        : (_device.iconKey == 'monitor'
            ? 'روشن · $source'
            : '$source · $volume٪');
    _commit(
      _device.copyWith(
        isOn: nextOn,
        subtitle: nextSubtitle,
        valueBadge: nextOn && _device.iconKey != 'monitor' ? '$volume%' : null,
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
        if (key == 'tv') ..._buildTv(isDisconnected),
        if (key == 'soundbar') ..._buildSoundbar(isDisconnected),
        if (key == 'speaker' || key == 'audio') ..._buildSpeaker(isDisconnected),
        if (key == 'projector') ..._buildProjector(isDisconnected),
        if (key == 'monitor') ..._buildMonitor(isDisconnected),
      ],
    );
  }

  // ── 1. `med-tv` — تلویزیون پذیرایی ──
  List<Widget> _buildTv(bool isDisconnected) {
    final int volume = (_device.state['volume'] as num?)?.toInt() ?? 40;
    final String inputSource =
        _device.state['inputSource']?.toString() ?? 'HDMI 1';
    final String pictureMode =
        _device.state['pictureMode']?.toString() ?? 'سینما';
    final bool ambilight = (_device.state['ambilight'] as bool?) ?? true;
    final String sleepTimer =
        _device.state['sleepTimer']?.toString() ?? 'خاموش';

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? '4K HDR • $volume٪' : 'خاموش',
        helperText: _device.isOn ? '$inputSource · حالت $pictureMode' : 'برای روشن کردن لمس کنید',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'میزان صدا و خروجی',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Tactile3DSlider(
                    label: _isMuted ? 'بی‌صدا (Mute)' : 'ولوم تلویزیون',
                    value: _isMuted ? 0 : volume.toDouble(),
                    min: 0,
                    max: 100,
                    step: 1,
                    unit: '٪',
                    disabled: isDisconnected,
                    onChanged: (v) {
                      setState(() => _isMuted = v == 0);
                      _setField(
                        'volume',
                        v.round(),
                        isOn: v > 0 ? true : _device.isOn,
                        badge: '${v.round()}%',
                        subtitle: '$inputSource · ${v.round()}٪',
                      );
                    },
                  ),
                ),
                const SizedBox(width: 10),
                _CircleIconAction(
                  icon: _isMuted
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded,
                  active: _isMuted,
                  disabled: isDisconnected,
                  onTap: () => setState(() => _isMuted = !_isMuted),
                ),
              ],
            ),
            const SizedBox(height: 14),
            StitchChipSelector(
              label: 'ورودی تصویر',
              options: const ['HDMI 1', 'HDMI 2', 'AirPlay', 'Bluetooth'],
              selected: inputSource,
              disabled: isDisconnected,
              onSelected: (v) => _setField(
                'inputSource',
                v,
                isOn: true,
                subtitle: '$v · $volume٪',
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      // D-pad Remote
      DeviceSectionCard(
        title: 'ریموت کنترل',
        child: Column(
          children: [
            _DpadRemote(
              disabled: isDisconnected || !_device.isOn,
              onPress: (label) {
                HapticFeedback.selectionClick();
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      duration: const Duration(milliseconds: 900),
                      content: Text('فرمان «$label» به تلویزیون ارسال شد.'),
                    ),
                  );
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _SmallRemoteButton(
                    icon: Icons.arrow_back_rounded,
                    label: 'بازگشت',
                    disabled: isDisconnected || !_device.isOn,
                    onTap: () => HapticFeedback.selectionClick(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _SmallRemoteButton(
                    icon: Icons.home_rounded,
                    label: 'خانه',
                    disabled: isDisconnected || !_device.isOn,
                    onTap: () => HapticFeedback.selectionClick(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _SmallRemoteButton(
                    icon: Icons.menu_rounded,
                    label: 'منو',
                    disabled: isDisconnected || !_device.isOn,
                    onTap: () => HapticFeedback.selectionClick(),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات تصویر و تایمر خواب',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'حالت تصویر',
              options: const ['سینما', 'استاندارد', 'ورزشی', 'گیم'],
              selected: pictureMode,
              disabled: isDisconnected,
              onSelected: (v) => _setField('pictureMode', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'هماهنگی نور پس‌زمینه',
              value: ambilight,
              disabled: isDisconnected,
              onChanged: (v) => _setField('ambilight', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'تایمر خاموشی (خواب)',
              options: const ['خاموش', '۳۰ دقیقه', '۶۰ دقیقه', '۹۰ دقیقه'],
              selected: sleepTimer,
              disabled: isDisconnected,
              onSelected: (v) => _setField('sleepTimer', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 2. `med-soundbar` — ساندبار ──
  List<Widget> _buildSoundbar(bool isDisconnected) {
    final int volume = (_device.state['volume'] as num?)?.toInt() ?? 55;
    final String inputSource =
        _device.state['inputSource']?.toString() ?? 'Bluetooth';
    final String eqMode = _device.state['eqMode']?.toString() ?? 'فیلم';
    final bool bassBoost = (_device.state['bassBoost'] as bool?) ?? true;
    final int bass = (_device.state['bass'] as num?)?.toInt() ?? 60;
    final int treble = (_device.state['treble'] as num?)?.toInt() ?? 50;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? 'Dolby Atmos • $volume٪' : 'خاموش',
        helperText: _device.isOn ? '$inputSource · اکولایزر $eqMode' : 'آماده پخش',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'کنترل صدا و اکولایزر',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Tactile3DSlider(
              label: 'میزان صدا',
              value: volume.toDouble(),
              min: 0,
              max: 100,
              step: 1,
              unit: '٪',
              disabled: isDisconnected,
              onChanged: (v) => _setField(
                'volume',
                v.round(),
                isOn: v > 0 ? true : _device.isOn,
                badge: '${v.round()}%',
                subtitle: 'در حال پخش · ${v.round()}٪',
              ),
            ),
            const SizedBox(height: 14),
            Tactile3DSlider(
              label: 'باس (Bass)',
              value: bass.toDouble(),
              min: 0,
              max: 100,
              step: 5,
              unit: '٪',
              disabled: isDisconnected,
              accentColor: AvaColors.cyan,
              onChanged: (v) => _setField('bass', v.round()),
            ),
            const SizedBox(height: 14),
            Tactile3DSlider(
              label: 'تریبل (Treble)',
              value: treble.toDouble(),
              min: 0,
              max: 100,
              step: 5,
              unit: '٪',
              disabled: isDisconnected,
              accentColor: AvaColors.orangeLight,
              onChanged: (v) => _setField('treble', v.round()),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات ساندبار',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'اکولایزر صدا',
              options: const ['فیلم', 'موسیقی', 'دیالوگ', 'شب'],
              selected: eqMode,
              disabled: isDisconnected,
              onSelected: (v) => _setField('eqMode', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'منبع ورودی صدا',
              options: const ['HDMI eARC', 'Bluetooth', 'Optical', 'AirPlay'],
              selected: inputSource,
              disabled: isDisconnected,
              onSelected: (v) => _setField(
                'inputSource',
                v,
                isOn: true,
                subtitle: '$v · $volume٪',
              ),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'تقویت باس (Subwoofer)',
              value: bassBoost,
              disabled: isDisconnected,
              onChanged: (v) => _setField('bassBoost', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 3. `med-speaker` — اسپیکر هوشمند ──
  List<Widget> _buildSpeaker(bool isDisconnected) {
    final int volume = (_device.state['volume'] as num?)?.toInt() ?? 50;
    final String inputSource =
        _device.state['inputSource']?.toString() ?? 'AirPlay';
    final String audioGroup =
        _device.state['audioGroup']?.toString() ?? 'تکی';
    final bool micMute = (_device.state['micMute'] as bool?) ?? false;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? 'در حال پخش · $volume٪' : 'آماده پخش',
        helperText: 'گروه: $audioGroup · $inputSource',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      // Now Playing Card
      DeviceSectionCard(
        title: 'در حال پخش',
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    gradient: AvaColors.activeOrangeGradient,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.graphic_eq_rounded,
                    color: Colors.black,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _device.isOn && _isPlaying
                            ? 'پلی‌لیست آرامش شبانه'
                            : 'متوقف شده',
                        style: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AvaColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$inputSource · پخش چنداتاقه: $audioGroup',
                        style: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 11.5,
                          color: AvaColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _CircleIconAction(
                  icon: Icons.skip_next_rounded,
                  disabled: isDisconnected,
                  onTap: () => HapticFeedback.selectionClick(),
                ),
                const SizedBox(width: 18),
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: isDisconnected
                        ? null
                        : () {
                            HapticFeedback.lightImpact();
                            setState(() => _isPlaying = !_isPlaying);
                            if (!_device.isOn) {
                              _commit(_device.copyWith(isOn: true));
                            }
                          },
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: AvaColors.orange,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: AvaColors.orange.withValues(alpha: 0.35),
                            blurRadius: 18,
                          ),
                        ],
                      ),
                      child: Icon(
                        (_device.isOn && _isPlaying)
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.black,
                        size: 30,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 18),
                _CircleIconAction(
                  icon: Icons.skip_previous_rounded,
                  disabled: isDisconnected,
                  onTap: () => HapticFeedback.selectionClick(),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        child: Tactile3DSlider(
          label: 'میزان صدا',
          value: volume.toDouble(),
          min: 0,
          max: 100,
          step: 1,
          unit: '٪',
          disabled: isDisconnected,
          onChanged: (v) => _setField(
            'volume',
            v.round(),
            isOn: v > 0 ? true : _device.isOn,
            badge: '${v.round()}%',
            subtitle: '$inputSource · ${v.round()}٪',
          ),
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات اسپیکر هوشمند',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'گروه پخش صوتی',
              options: const ['تکی', 'طبقه اول', 'کل خانه'],
              selected: audioGroup,
              disabled: isDisconnected,
              onSelected: (v) => _setField('audioGroup', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'قطع میکروفون دستیار',
              value: micMute,
              disabled: isDisconnected,
              onChanged: (v) => _setField('micMute', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 4. `med-projector` — پروژکتور سینمایی ──
  List<Widget> _buildProjector(bool isDisconnected) {
    final String inputSource =
        _device.state['inputSource']?.toString() ?? 'HDMI 2';
    final bool ecoLamp = (_device.state['ecoLamp'] as bool?) ?? false;
    final bool autoKeystone = (_device.state['autoKeystone'] as bool?) ?? true;
    final int focus = (_device.state['focus'] as num?)?.toInt() ?? 52;
    final int keystone = (_device.state['keystone'] as num?)?.toInt() ?? 0;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? 'حالت سینمایی • $inputSource' : 'خاموش',
        helperText: _device.isOn
            ? (ecoLamp ? 'لامپ اقتصادی فعال' : 'روشنایی کامل سینمایی')
            : 'خنک‌کننده آماده • بدون گرمای باقیمانده',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      const Row(
        children: [
          Expanded(
            child: _StatCard(
              icon: Icons.light_mode_outlined,
              color: AvaColors.orange,
              label: 'عمر لامپ',
              value: '۱٬۲۴۰ ساعت',
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: _StatCard(
              icon: Icons.thermostat_rounded,
              color: AvaColors.cyan,
              label: 'وضعیت خنک‌سازی',
              value: 'عادی · ۴۱°C',
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیم لنز و تصویر',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Tactile3DSlider(
              label: 'فوکوس لنز',
              value: focus.toDouble(),
              min: 0,
              max: 100,
              step: 2,
              unit: '٪',
              disabled: isDisconnected,
              onChanged: (v) => _setField('focus', v.round()),
            ),
            const SizedBox(height: 14),
            Tactile3DSlider(
              label: 'اصلاح زاویه (Keystone)',
              value: keystone.toDouble(),
              min: -30,
              max: 30,
              step: 2,
              unit: '°',
              disabled: isDisconnected || autoKeystone,
              accentColor: AvaColors.cyan,
              onChanged: (v) => _setField('keystone', v.round()),
            ),
            const SizedBox(height: 14),
            StitchChipSelector(
              label: 'ورودی تصویر',
              options: const ['HDMI 1', 'HDMI 2', 'AirPlay', 'USB'],
              selected: inputSource,
              disabled: isDisconnected,
              onSelected: (v) => _setField(
                'inputSource',
                v,
                isOn: true,
                subtitle: 'روشن · $v',
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'تنظیمات پروژکتور',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchToggleRow(
              label: 'حالت اقتصادی لامپ',
              value: ecoLamp,
              disabled: isDisconnected,
              onChanged: (v) => _setField('ecoLamp', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'تنظیم خودکار تصویر (Keystone)',
              value: autoKeystone,
              disabled: isDisconnected,
              onChanged: (v) => _setField('autoKeystone', v),
            ),
          ],
        ),
      ),
    ];
  }

  // ── 5. `med-monitor` — مانیتور میز کار ──
  List<Widget> _buildMonitor(bool isDisconnected) {
    final String inputSource =
        _device.state['inputSource']?.toString() ?? 'HDMI 2';
    final String displayMode =
        _device.state['displayMode']?.toString() ?? 'کدنویسی';
    final bool eyeCare = (_device.state['eyeCare'] as bool?) ?? true;
    final int brightness = (_device.state['brightness'] as num?)?.toInt() ?? 72;
    final int contrast = (_device.state['contrast'] as num?)?.toInt() ?? 65;

    return [
      DeviceHeroCard(
        device: _device,
        heroValue: _device.isOn ? 'HDR آماده · $displayMode' : 'خاموش',
        helperText: _device.isOn ? 'ورودی: $inputSource' : 'برای روشن کردن لمس کنید',
        onTogglePower: _togglePower,
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'نور و کنتراست صفحه',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Tactile3DSlider(
              label: 'روشنایی نمایشگر',
              value: brightness.toDouble(),
              min: 10,
              max: 100,
              step: 2,
              unit: '٪',
              disabled: isDisconnected,
              onChanged: (v) => _setField('brightness', v.round()),
            ),
            const SizedBox(height: 14),
            Tactile3DSlider(
              label: 'کنتراست',
              value: contrast.toDouble(),
              min: 10,
              max: 100,
              step: 2,
              unit: '٪',
              disabled: isDisconnected,
              accentColor: AvaColors.cyan,
              onChanged: (v) => _setField('contrast', v.round()),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      DeviceSectionCard(
        title: 'پروفایل رنگ و ورودی',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StitchChipSelector(
              label: 'پروفایل رنگ',
              options: const ['sRGB', 'مطالعه', 'گیم', 'کدنویسی'],
              selected: displayMode,
              disabled: isDisconnected,
              onSelected: (v) => _setField('displayMode', v),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchChipSelector(
              label: 'ورودی تصویر',
              options: const ['HDMI 2', 'DisplayPort', 'USB-C'],
              selected: inputSource,
              disabled: isDisconnected,
              onSelected: (v) => _setField(
                'inputSource',
                v,
                isOn: true,
                subtitle: 'روشن · $v',
              ),
            ),
            const SizedBox(height: 12),
            const Divider(color: AvaColors.borderSubtle, height: 1),
            const SizedBox(height: 12),
            StitchToggleRow(
              label: 'فیلتر نور آبی شبانه',
              value: eyeCare,
              disabled: isDisconnected,
              onChanged: (v) => _setField('eyeCare', v),
            ),
          ],
        ),
      ),
    ];
  }
}

class _DpadRemote extends StatelessWidget {
  final bool disabled;
  final ValueChanged<String> onPress;

  const _DpadRemote({required this.disabled, required this.onPress});

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: Center(
        child: Container(
          width: 176,
          height: 176,
          decoration: BoxDecoration(
            color: AvaColors.background,
            shape: BoxShape.circle,
            border: Border.all(color: AvaColors.border),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned(
                top: 10,
                child: IconButton(
                  onPressed: disabled ? null : () => onPress('بالا'),
                  icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 28),
                  color: AvaColors.textPrimary,
                ),
              ),
              Positioned(
                bottom: 10,
                child: IconButton(
                  onPressed: disabled ? null : () => onPress('پایین'),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 28),
                  color: AvaColors.textPrimary,
                ),
              ),
              Positioned(
                right: 10,
                child: IconButton(
                  onPressed: disabled ? null : () => onPress('راست'),
                  icon: const Icon(Icons.keyboard_arrow_right_rounded, size: 28),
                  color: AvaColors.textPrimary,
                ),
              ),
              Positioned(
                left: 10,
                child: IconButton(
                  onPressed: disabled ? null : () => onPress('چپ'),
                  icon: const Icon(Icons.keyboard_arrow_left_rounded, size: 28),
                  color: AvaColors.textPrimary,
                ),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: disabled ? null : () => onPress('تأیید'),
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    width: 62,
                    height: 62,
                    decoration: BoxDecoration(
                      color: AvaColors.surfaceElevated,
                      shape: BoxShape.circle,
                      border: Border.all(color: AvaColors.orangeBorder),
                    ),
                    child: const Center(
                      child: Text(
                        'OK',
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: AvaColors.orange,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SmallRemoteButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool disabled;
  final VoidCallback onTap;

  const _SmallRemoteButton({
    required this.icon,
    required this.label,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: disabled ? null : onTap,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: AvaColors.textPrimary,
        backgroundColor: AvaColors.background,
        side: const BorderSide(color: AvaColors.border),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: const TextStyle(
          fontFamily: AvaTheme.fontFamily,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _CircleIconAction extends StatelessWidget {
  final IconData icon;
  final bool active;
  final bool disabled;
  final VoidCallback onTap;

  const _CircleIconAction({
    required this.icon,
    this.active = false,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: active ? AvaColors.orangeSoft : AvaColors.background,
            shape: BoxShape.circle,
            border: Border.all(
              color: active ? AvaColors.orange : AvaColors.border,
            ),
          ),
          child: Icon(
            icon,
            color: active ? AvaColors.orange : AvaColors.textPrimary,
            size: 20,
          ),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _StatCard({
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
              fontSize: 13,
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
