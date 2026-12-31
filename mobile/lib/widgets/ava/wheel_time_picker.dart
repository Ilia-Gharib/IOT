import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';

/// 2-Column vertical scrollable wheel time picker (`DESIGN.md`):
/// - Hours (`00–23`) and Minutes (`00–59`) with `FontFeature.tabularFigures()`
/// - Center selection band + top/bottom fade masks
/// - Quick preset chips (`۱۵ دقیقه`, `۳۰ دقیقه`, `۱ ساعت`, `۲ ساعت`)
class WheelTimePicker extends StatefulWidget {
  final int hour;
  final int minute;
  final void Function(int hour, int minute) onChanged;

  const WheelTimePicker({
    super.key,
    required this.hour,
    required this.minute,
    required this.onChanged,
  });

  @override
  State<WheelTimePicker> createState() => _WheelTimePickerState();
}

class _WheelTimePickerState extends State<WheelTimePicker> {
  static const List<({String label, int totalMinutes})> _presets = [
    (label: '۱۵ دقیقه', totalMinutes: 15),
    (label: '۳۰ دقیقه', totalMinutes: 30),
    (label: '۱ ساعت', totalMinutes: 60),
    (label: '۲ ساعت', totalMinutes: 120),
  ];

  late final FixedExtentScrollController _hourCtrl;
  late final FixedExtentScrollController _minuteCtrl;

  @override
  void initState() {
    super.initState();
    _hourCtrl = FixedExtentScrollController(initialItem: widget.hour.clamp(0, 23));
    _minuteCtrl =
        FixedExtentScrollController(initialItem: widget.minute.clamp(0, 59));
  }

  @override
  void didUpdateWidget(covariant WheelTimePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hour != widget.hour &&
        _hourCtrl.hasClients &&
        _hourCtrl.selectedItem != widget.hour) {
      _hourCtrl.animateToItem(
        widget.hour.clamp(0, 23),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
    if (oldWidget.minute != widget.minute &&
        _minuteCtrl.hasClients &&
        _minuteCtrl.selectedItem != widget.minute) {
      _minuteCtrl.animateToItem(
        widget.minute.clamp(0, 59),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _hourCtrl.dispose();
    _minuteCtrl.dispose();
    super.dispose();
  }

  void _applyPreset(int totalMinutes) {
    HapticFeedback.lightImpact();
    final int h = (totalMinutes ~/ 60) % 24;
    final int m = totalMinutes % 60;
    if (_hourCtrl.hasClients) {
      _hourCtrl.animateToItem(
        h,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
    if (_minuteCtrl.hasClients) {
      _minuteCtrl.animateToItem(
        m,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
    widget.onChanged(h, m);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AvaColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AvaColors.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              children: [
                Expanded(
                  child: _WheelColumn(
                    label: 'ساعت',
                    count: 24,
                    selected: widget.hour,
                    controller: _hourCtrl,
                    onSelected: (h) => widget.onChanged(h, widget.minute),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.only(top: 22, left: 10, right: 10),
                  child: Text(
                    ':',
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: AvaColors.orange,
                      fontFeatures: AvaTheme.tabularNumbers,
                    ),
                  ),
                ),
                Expanded(
                  child: _WheelColumn(
                    label: 'دقیقه',
                    count: 60,
                    selected: widget.minute,
                    controller: _minuteCtrl,
                    onSelected: (m) => widget.onChanged(widget.hour, m),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: _presets.map((preset) {
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: GestureDetector(
                    onTap: () => _applyPreset(preset.totalMinutes),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AvaColors.border),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        preset.label,
                        maxLines: 1,
                        style: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: AvaColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class _WheelColumn extends StatelessWidget {
  final String label;
  final int count;
  final int selected;
  final FixedExtentScrollController controller;
  final ValueChanged<int> onSelected;

  const _WheelColumn({
    required this.label,
    required this.count,
    required this.selected,
    required this.controller,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontFamily: AvaTheme.fontFamily,
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: AvaColors.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          height: 120,
          decoration: BoxDecoration(
            color: AvaColors.surfaceDim,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AvaColors.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              // Center highlight band
              Center(
                child: Container(
                  height: 40,
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: AvaColors.orangeSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AvaColors.orangeBorder),
                  ),
                ),
              ),
              ListWheelScrollView.useDelegate(
                controller: controller,
                itemExtent: 40,
                physics: const FixedExtentScrollPhysics(),
                perspective: 0.002,
                diameterRatio: 1.6,
                onSelectedItemChanged: (idx) {
                  HapticFeedback.selectionClick();
                  onSelected(idx);
                },
                childDelegate: ListWheelChildBuilderDelegate(
                  childCount: count,
                  builder: (context, idx) {
                    final bool isActive = idx == selected;
                    final String text = idx.toString().padLeft(2, '0');
                    return Center(
                      child: Text(
                        text,
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: isActive ? 20 : 15,
                          fontWeight:
                              isActive ? FontWeight.w700 : FontWeight.w500,
                          color: isActive
                              ? AvaColors.orange
                              : AvaColors.textMuted,
                          fontFeatures: AvaTheme.tabularNumbers,
                        ),
                      ),
                    );
                  },
                ),
              ),
              // Top fade mask
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 36,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [AvaColors.surfaceDim, Color(0x000A0B0E)],
                      ),
                    ),
                  ),
                ),
              ),
              // Bottom fade mask
              const Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: 36,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [AvaColors.surfaceDim, Color(0x000A0B0E)],
                      ),
                    ),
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
