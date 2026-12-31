import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';

/// Signature AVA Tactile 3D Recessed Slider (`DESIGN.md`):
/// - `38px` concave recessed pill track
/// - Embedded `30px` tactile circular knob with 3D bevel highlight
/// - Sequential open chevron shimmer pointing toward the increase direction (RTL left)
/// - Haptic tick feedback on step change
class Tactile3DSlider extends StatefulWidget {
  final double value;
  final double min;
  final double max;
  final double step;
  final String unit;
  final String? label;
  final bool disabled;
  final ValueChanged<double> onChanged;
  final Color? accentColor;

  const Tactile3DSlider({
    super.key,
    required this.value,
    this.min = 0,
    this.max = 100,
    this.step = 1,
    this.unit = '%',
    this.label,
    this.disabled = false,
    required this.onChanged,
    this.accentColor,
  });

  @override
  State<Tactile3DSlider> createState() => _Tactile3DSliderState();
}

class _Tactile3DSliderState extends State<Tactile3DSlider>
    with SingleTickerProviderStateMixin {
  static const double _trackHeight = 38.0;
  static const double _knobSize = 30.0;
  static const double _knobPadding = 4.0;

  late final AnimationController _shimmerCtrl;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    super.dispose();
  }

  void _updateFromLocalX(double localX, double width, bool isRtl) {
    if (widget.disabled || width <= 0) return;
    final double rawRatio = isRtl ? (width - localX) / width : localX / width;
    final double ratio = rawRatio.clamp(0.0, 1.0);
    final double rawVal = widget.min + ratio * (widget.max - widget.min);
    final double stepped =
        (rawVal / widget.step).roundToDouble() * widget.step;
    final double clamped = stepped.clamp(widget.min, widget.max);
    if ((clamped - widget.value).abs() > 0.0001) {
      HapticFeedback.selectionClick();
      widget.onChanged(clamped);
    }
  }

  String _formatValue(double v) {
    if (widget.step >= 1) {
      return v.round().toString();
    }
    return v.toStringAsFixed(1);
  }

  @override
  Widget build(BuildContext context) {
    final bool isRtl = Directionality.of(context) == TextDirection.rtl;
    final double clamped = widget.value.clamp(widget.min, widget.max);
    final double percent = widget.max == widget.min
        ? 0.0
        : (clamped - widget.min) / (widget.max - widget.min);
    final Color active = widget.accentColor ?? AvaColors.orange;

    return Opacity(
      opacity: widget.disabled ? 0.45 : 1.0,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.label != null || widget.unit.isNotEmpty) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  widget.label ?? '',
                  style: const TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AvaColors.textSecondary,
                  ),
                ),
                Text(
                  '${_formatValue(clamped)}${widget.unit}',
                  style: const TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AvaColors.textPrimary,
                    fontFeatures: AvaTheme.tabularNumbers,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              final double trackWidth = constraints.maxWidth;
              const double minFillWidth = _trackHeight;
              final double fillWidth =
                  math.max(minFillWidth, trackWidth * percent);
              final double knobTravel =
                  math.max(0.0, trackWidth - _knobSize - _knobPadding * 2);
              final double knobOffset = _knobPadding + knobTravel * percent;

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: widget.disabled
                    ? null
                    : (d) {
                        setState(() => _dragging = true);
                        _updateFromLocalX(d.localPosition.dx, trackWidth, isRtl);
                      },
                onHorizontalDragUpdate: widget.disabled
                    ? null
                    : (d) => _updateFromLocalX(
                        d.localPosition.dx, trackWidth, isRtl),
                onHorizontalDragEnd: widget.disabled
                    ? null
                    : (_) => setState(() => _dragging = false),
                onHorizontalDragCancel: widget.disabled
                    ? null
                    : () => setState(() => _dragging = false),
                onTapDown: widget.disabled
                    ? null
                    : (d) => _updateFromLocalX(
                        d.localPosition.dx, trackWidth, isRtl),
                child: Container(
                  height: _trackHeight,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: AvaColors.recessedTrackGradient,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.07),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Inner top recess shadow
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.55),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),

                      // Active orange fill from start edge (RTL: right)
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: isRtl ? 0 : null,
                        left: isRtl ? null : 0,
                        width: fillWidth,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: widget.disabled
                                ? const LinearGradient(
                                    colors: [
                                      Color(0xFF2A2D33),
                                      Color(0xFF2A2D33),
                                    ],
                                  )
                                : LinearGradient(
                                    begin: isRtl
                                        ? Alignment.centerRight
                                        : Alignment.centerLeft,
                                    end: isRtl
                                        ? Alignment.centerLeft
                                        : Alignment.centerRight,
                                    colors: [
                                      widget.accentColor ??
                                          AvaColors.orangeAmber,
                                      active,
                                      widget.accentColor != null
                                          ? active.withValues(alpha: 0.85)
                                          : AvaColors.orangeLight,
                                    ],
                                  ),
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: widget.disabled
                                ? null
                                : [
                                    BoxShadow(
                                      color: active.withValues(alpha: 0.35),
                                      blurRadius: 16,
                                    ),
                                  ],
                          ),
                        ),
                      ),

                      // Sequential open chevron shimmer pointing toward increase
                      if (!widget.disabled && percent < 0.82)
                        Positioned(
                          left: isRtl ? 12 : null,
                          right: isRtl ? null : 12,
                          child: IgnorePointer(
                            child: AnimatedBuilder(
                              animation: _shimmerCtrl,
                              builder: (context, _) {
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: List.generate(3, (i) {
                                    final int phaseIdx = isRtl ? 2 - i : i;
                                    final double phase = (_shimmerCtrl.value -
                                            phaseIdx * 0.14) %
                                        1.0;
                                    final double pulse =
                                        0.5 + 0.5 * math.sin(phase * 2 * math.pi);
                                    final double opacity = 0.22 + 0.63 * pulse;
                                    final double dx =
                                        (isRtl ? -2.0 : 2.0) * pulse;
                                    return Transform.translate(
                                      offset: Offset(dx, 0),
                                      child: Icon(
                                        isRtl
                                            ? Icons.chevron_left_rounded
                                            : Icons.chevron_right_rounded,
                                        size: 16,
                                        color: Colors.white
                                            .withValues(alpha: opacity),
                                      ),
                                    );
                                  }),
                                );
                              },
                            ),
                          ),
                        ),

                      // Embedded 30px tactile circular knob
                      Positioned(
                        right: isRtl ? knobOffset : null,
                        left: isRtl ? null : knobOffset,
                        child: AnimatedScale(
                          duration: const Duration(milliseconds: 120),
                          scale: _dragging ? 1.06 : 1.0,
                          child: Container(
                            width: _knobSize,
                            height: _knobSize,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: AvaColors.knobGradient,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.45),
                                width: 1,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
