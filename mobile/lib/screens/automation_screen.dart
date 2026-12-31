import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/device_catalog.dart';
import '../models/smart_device.dart';
import '../services/device_state_controller.dart';
import '../theme/ava_colors.dart';
import '../theme/ava_theme.dart';
import '../widgets/ava/index.dart';

/// Phase 16 — Automation Tab:
/// - 6 Quick Scenes horizontal carousel (`DeviceCatalog.initialScenes`)
/// - 4 Initial Automation Rules (`DeviceCatalog.initialAutomations`) with ON/OFF switches
/// - `+ سناریو جدید` builder bottom sheet with `WheelTimePicker`, trigger type & weekday chips
class AutomationScreen extends StatefulWidget {
  final int floor;
  final VoidCallback onOpenProfile;
  final DeviceStateController? controller;

  const AutomationScreen({
    super.key,
    required this.floor,
    required this.onOpenProfile,
    this.controller,
  });

  @override
  State<AutomationScreen> createState() => _AutomationScreenState();
}

class _AutomationScreenState extends State<AutomationScreen> {
  static const List<({String id, String label})> _weekDays = [
    (id: 'sat', label: 'ش'),
    (id: 'sun', label: 'ی'),
    (id: 'mon', label: 'د'),
    (id: 'tue', label: 'س'),
    (id: 'wed', label: 'چ'),
    (id: 'thu', label: 'پ'),
    (id: 'fri', label: 'ج'),
  ];

  static const List<({String id, String label, IconData icon})> _ruleIcons = [
    (id: 'thermometer', label: 'دما', icon: Icons.thermostat_rounded),
    (id: 'sunset', label: 'غروب', icon: Icons.wb_twilight_rounded),
    (id: 'shield', label: 'امنیت', icon: Icons.shield_outlined),
    (id: 'leaf', label: 'اقتصادی', icon: Icons.eco_outlined),
    (id: 'light', label: 'روشنایی', icon: Icons.lightbulb_outline_rounded),
    (id: 'clock', label: 'زمان', icon: Icons.schedule_rounded),
  ];

  DeviceStateController? _ownedController;
  DeviceStateController get _ctrl => widget.controller ?? _ownedController!;

  List<SceneItem> get _scenes => _ctrl.scenes;
  List<AutomationRule> get _rules => _ctrl.automations;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = DeviceStateController()..loadPersisted();
    }
    _ctrl.addListener(_onStateChanged);
  }

  @override
  void didUpdateWidget(covariant AutomationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _ownedController)
          ?.removeListener(_onStateChanged);
      _ctrl.addListener(_onStateChanged);
    }
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onStateChanged);
    _ownedController?.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  IconData _iconForRule(String iconId) {
    for (final opt in _ruleIcons) {
      if (opt.id == iconId) return opt.icon;
    }
    return Icons.auto_awesome_rounded;
  }

  String _formatTime(int h, int m) =>
      '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';

  String _triggerSummary(AutomationRule rule) {
    switch (rule.triggerType) {
      case AutomationTriggerType.time:
        return 'ساعت ${_formatTime(rule.hour, rule.minute)}';
      case AutomationTriggerType.sun:
        return rule.sunEvent == 'sunrise' ? 'طلوع آفتاب' : 'غروب آفتاب';
      case AutomationTriggerType.presence:
        return rule.geofenceMode == 'first_arrive'
            ? 'اولین ورود به خانه'
            : 'آخرین خروج از خانه';
    }
  }

  String _triggerLabel(AutomationTriggerType type) {
    switch (type) {
      case AutomationTriggerType.time:
        return 'زمان';
      case AutomationTriggerType.sun:
        return 'خورشید';
      case AutomationTriggerType.presence:
        return 'حضور';
    }
  }

  void _toggleScene(SceneItem scene) {
    HapticFeedback.lightImpact();
    final nextOn = !scene.isOn;
    _ctrl.toggleScene(scene);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Directionality(
          textDirection: TextDirection.rtl,
          child: Text(
            nextOn
                ? 'سناریو «${scene.name}» اجرا شد'
                : 'سناریو «${scene.name}» غیرفعال شد',
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 12.5,
              color: Colors.white,
            ),
          ),
        ),
        backgroundColor: AvaColors.surfaceElevated,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 1700),
      ),
    );
  }

  void _toggleRule(AutomationRule rule, bool enabled) {
    HapticFeedback.selectionClick();
    _ctrl.toggleAutomation(rule.id, enabled);
  }

  Future<void> _openRuleBuilder({AutomationRule? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final hintCtrl = TextEditingController(text: existing?.summaryHint ?? '');
    String selectedIcon = existing?.iconId ?? 'clock';
    AutomationTriggerType triggerType =
        existing?.triggerType ?? AutomationTriggerType.time;
    int hour = existing?.hour ?? 8;
    int minute = existing?.minute ?? 0;
    String sunEvent = existing?.sunEvent ?? 'sunset';
    String geofenceMode = existing?.geofenceMode ?? 'last_leave';
    Set<String> selectedDays = existing != null
        ? existing.days.toSet()
        : {'sat', 'sun', 'mon', 'tue', 'wed', 'thu', 'fri'};

    final result = await AvaBottomSheet.show<AutomationRule?>(
      context: context,
      title: existing == null ? 'سناریو جدید' : 'ویرایش اتوماسیون',
      subtitle: 'شرط اجرا، زمان و تکرار هفتگی را مشخص کنید',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: nameCtrl,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  color: AvaColors.textPrimary,
                  fontSize: 13.5,
                ),
                decoration: InputDecoration(
                  labelText: 'نام قانون اتوماسیون',
                  hintText: 'مثلاً: روشن شدن نور ورودی',
                  filled: true,
                  fillColor: AvaColors.backgroundDeep,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AvaColors.border),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: hintCtrl,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  color: AvaColors.textPrimary,
                  fontSize: 13,
                ),
                decoration: InputDecoration(
                  labelText: 'خلاصه فرمان (اختیاری)',
                  hintText: 'مثلاً: چراغ پذیرایی • ۷۰٪',
                  filled: true,
                  fillColor: AvaColors.backgroundDeep,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AvaColors.border),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'آیکون',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 12,
                  color: AvaColors.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _ruleIcons.map((item) {
                  final active = selectedIcon == item.id;
                  return GestureDetector(
                    onTap: () => setSheetState(() => selectedIcon = item.id),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: active
                            ? AvaColors.orangeSoft
                            : AvaColors.backgroundDeep,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: active ? AvaColors.orange : AvaColors.border,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            item.icon,
                            size: 16,
                            color: active
                                ? AvaColors.orange
                                : AvaColors.textSecondary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            item.label,
                            style: TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 11.5,
                              color: active
                                  ? AvaColors.textPrimary
                                  : AvaColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              const Text(
                'نوع محرک',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 12,
                  color: AvaColors.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: AutomationTriggerType.values.map((t) {
                  final active = triggerType == t;
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: GestureDetector(
                        onTap: () => setSheetState(() => triggerType = t),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: active
                                ? AvaColors.orangeSoft
                                : AvaColors.backgroundDeep,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color:
                                  active ? AvaColors.orange : AvaColors.border,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            _triggerLabel(t),
                            style: TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 12,
                              fontWeight:
                                  active ? FontWeight.w700 : FontWeight.w500,
                              color: active
                                  ? AvaColors.textPrimary
                                  : AvaColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              if (triggerType == AutomationTriggerType.time)
                WheelTimePicker(
                  hour: hour,
                  minute: minute,
                  onChanged: (h, m) {
                    hour = h;
                    minute = m;
                  },
                )
              else if (triggerType == AutomationTriggerType.sun)
                Row(
                  children: [
                    Expanded(
                      child: _ChoicePill(
                        label: 'طلوع آفتاب',
                        selected: sunEvent == 'sunrise',
                        onTap: () =>
                            setSheetState(() => sunEvent = 'sunrise'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ChoicePill(
                        label: 'غروب آفتاب',
                        selected: sunEvent == 'sunset',
                        onTap: () => setSheetState(() => sunEvent = 'sunset'),
                      ),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: _ChoicePill(
                        label: 'اولین ورود',
                        selected: geofenceMode == 'first_arrive',
                        onTap: () =>
                            setSheetState(() => geofenceMode = 'first_arrive'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ChoicePill(
                        label: 'آخرین خروج',
                        selected: geofenceMode == 'last_leave',
                        onTap: () =>
                            setSheetState(() => geofenceMode = 'last_leave'),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 14),
              const Text(
                'روزهای اجرا',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 12,
                  color: AvaColors.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: _weekDays.map((d) {
                  final active = selectedDays.contains(d.id);
                  return GestureDetector(
                    onTap: () => setSheetState(() {
                      if (active) {
                        selectedDays.remove(d.id);
                      } else {
                        selectedDays.add(d.id);
                      }
                    }),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: active
                            ? AvaColors.orange
                            : AvaColors.backgroundDeep,
                        border: Border.all(
                          color: active ? AvaColors.orange : AvaColors.border,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        d.label,
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 12,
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
              const SizedBox(height: 18),
              Row(
                children: [
                  if (existing != null) ...[
                    IconButton(
                      tooltip: 'حذف قانون',
                      onPressed: () {
                        _ctrl.deleteAutomation(existing.id);
                        Navigator.of(ctx).pop();
                      },
                      style: IconButton.styleFrom(
                        backgroundColor: AvaColors.red.withValues(alpha: 0.14),
                        side: BorderSide(
                          color: AvaColors.red.withValues(alpha: 0.4),
                        ),
                      ),
                      icon: const Icon(
                        Icons.delete_outline_rounded,
                        color: AvaColors.red,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () {
                        final cleanName = nameCtrl.text.trim();
                        if (cleanName.isEmpty) return;
                        final cleanHint = hintCtrl.text.trim();
                        Navigator.of(ctx).pop(
                          AutomationRule(
                            id: existing?.id ??
                                'au-${DateTime.now().millisecondsSinceEpoch}',
                            name: cleanName,
                            iconId: selectedIcon,
                            enabled: existing?.enabled ?? true,
                            triggerType: triggerType,
                            hour: hour,
                            minute: minute,
                            days: selectedDays.toList(),
                            sunEvent: sunEvent,
                            geofenceMode: geofenceMode,
                            summaryHint:
                                cleanHint.isEmpty ? null : cleanHint,
                          ),
                        );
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
                      child: Text(
                        existing == null ? 'افزودن سناریو' : 'ذخیره تغییرات',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );

    nameCtrl.dispose();
    hintCtrl.dispose();

    if (result == null || !mounted) return;
    _ctrl.upsertAutomation(result);
  }

  @override
  Widget build(BuildContext context) {
    final int activeRulesCount = _rules.where((r) => r.enabled).length;

    return Column(
      children: [
        AvaHeader(
          houseTitle: 'اتوماسیون',
          floor: widget.floor,
          onOpenProfile: widget.onOpenProfile,
        ),
        Expanded(
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
            children: [
              // ── Section 1: 6 Quick Scenes Carousel ──
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'سناریوهای سریع',
                      style: TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AvaColors.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    '${_scenes.length} سناریو',
                    style: const TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 11.5,
                      color: AvaColors.textSecondary,
                      fontFeatures: AvaTheme.tabularNumbers,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 112,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  itemCount: _scenes.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, idx) {
                    final scene = _scenes[idx];
                    return _SceneCard(
                      scene: scene,
                      onTap: () => _toggleScene(scene),
                    );
                  },
                ),
              ),
              const SizedBox(height: 22),

              // ── Section 2: Automation Rules Header + Add Button ──
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'قوانین خودکار',
                          style: TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AvaColors.textPrimary,
                          ),
                        ),
                        Text(
                          '$activeRulesCount از ${_rules.length} قانون فعال',
                          style: const TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            fontSize: 11.5,
                            color: AvaColors.textSecondary,
                            fontFeatures: AvaTheme.tabularNumbers,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => _openRuleBuilder(),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('سناریو جدید'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AvaColors.orange,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: const TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // ── Automation Rules List ──
              ..._rules.map(
                (rule) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _AutomationRuleCard(
                    rule: rule,
                    icon: _iconForRule(rule.iconId),
                    triggerSummary: _triggerSummary(rule),
                    onToggle: (v) => _toggleRule(rule, v),
                    onTap: () => _openRuleBuilder(existing: rule),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SceneCard extends StatelessWidget {
  final SceneItem scene;
  final VoidCallback onTap;

  const _SceneCard({
    required this.scene,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bool active = scene.isOn;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        width: 144,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: active
              ? const LinearGradient(
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                  colors: [AvaColors.orange, AvaColors.orangeAmber],
                )
              : null,
          color: active ? null : AvaColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active
                ? AvaColors.orangeLight.withValues(alpha: 0.45)
                : AvaColors.borderSubtle,
          ),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: AvaColors.orange.withValues(alpha: 0.25),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: active
                    ? Colors.black.withValues(alpha: 0.16)
                    : AvaColors.backgroundDeep,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: active
                      ? Colors.black.withValues(alpha: 0.12)
                      : AvaColors.borderStrong,
                ),
              ),
              child: Icon(
                DeviceCatalog.iconForScene(scene.iconId),
                size: 19,
                color: active ? Colors.black : AvaColors.orange,
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  scene.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: active ? Colors.black : AvaColors.textPrimary,
                  ),
                ),
                Text(
                  scene.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: active
                        ? Colors.black.withValues(alpha: 0.72)
                        : AvaColors.textSecondary,
                    fontFeatures: AvaTheme.tabularNumbers,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AutomationRuleCard extends StatelessWidget {
  final AutomationRule rule;
  final IconData icon;
  final String triggerSummary;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTap;

  const _AutomationRuleCard({
    required this.rule,
    required this.icon,
    required this.triggerSummary,
    required this.onToggle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bool active = rule.enabled;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AvaColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: active
                  ? AvaColors.orangeBorder
                  : AvaColors.borderSubtle,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: active ? AvaColors.orangeSoft : AvaColors.backgroundDeep,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: active ? AvaColors.orangeBorder : AvaColors.border,
                  ),
                ),
                child: Icon(
                  icon,
                  size: 22,
                  color: active ? AvaColors.orange : AvaColors.textSecondary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rule.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AvaColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AvaColors.backgroundDeep,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AvaColors.borderSubtle),
                          ),
                          child: Text(
                            triggerSummary,
                            style: const TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: AvaColors.textSecondary,
                              fontFeatures: AvaTheme.tabularNumbers,
                            ),
                          ),
                        ),
                        if (rule.summaryHint != null) ...[
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              rule.summaryHint!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: AvaTheme.fontFamily,
                                fontSize: 10.5,
                                color: AvaColors.textMuted,
                                fontFeatures: AvaTheme.tabularNumbers,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Switch(
                value: rule.enabled,
                activeThumbColor: AvaColors.orange,
                activeTrackColor: AvaColors.orangeSoft,
                inactiveThumbColor: AvaColors.textSecondary,
                inactiveTrackColor: AvaColors.backgroundDeep,
                onChanged: onToggle,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChoicePill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ChoicePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
          color: selected ? AvaColors.orangeSoft : AvaColors.backgroundDeep,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AvaColors.orange : AvaColors.border,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AvaTheme.fontFamily,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AvaColors.textPrimary : AvaColors.textSecondary,
          ),
        ),
      ),
    );
  }
}
