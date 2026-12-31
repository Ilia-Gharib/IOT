import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import 'ava_icon_box.dart';

/// Signature AVA Bento Device Card (`DESIGN.md` + Stitch `AVA`):
/// - Flat `#141619` surface, `22px` radius, `rgba(255,255,255,0.06)` border.
/// - `switchable`: Apple Split Hit-Zone (icon toggles ON/OFF with 550ms radial
///   `#FF8A00` fill from top-right RTL start corner; body opens details).
/// - `alwaysOn`: No power toggle; tapping anywhere opens details.
/// - `disconnected` (`قطع`): Muted opacity, subtle dashed border, `Icons.link_off_rounded` badge.
/// - Compact `2x1` wide cards strictly enforce max 2 lines of text with zero ellipsis.
class BentoDeviceCard extends StatefulWidget {
  final String title;
  final String subtitle;
  final String iconKey;
  final DeviceMode mode;
  final DeviceSpan span;
  final bool isOn;
  final bool disconnected;
  final String? valueBadge;
  final VoidCallback? onToggle;
  final VoidCallback? onOpenDetails;
  final Widget? child;
  final double? height;

  const BentoDeviceCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.iconKey,
    this.mode = DeviceMode.switchable,
    this.span = DeviceSpan.oneByOne,
    this.isOn = false,
    this.disconnected = false,
    this.valueBadge,
    this.onToggle,
    this.onOpenDetails,
    this.child,
    this.height,
  });

  /// Convenience constructor bound straight to a [SmartDevice] model.
  factory BentoDeviceCard.fromDevice({
    Key? key,
    required SmartDevice device,
    VoidCallback? onToggle,
    VoidCallback? onOpenDetails,
    Widget? child,
    double? height,
  }) {
    return BentoDeviceCard(
      key: key,
      title: device.name,
      subtitle: device.subtitle,
      iconKey: device.iconKey,
      mode: device.mode,
      span: device.span,
      isOn: device.isOn,
      disconnected: device.isDisconnected,
      valueBadge: device.valueBadge,
      onToggle: onToggle,
      onOpenDetails: onOpenDetails,
      height: height,
      child: child,
    );
  }

  @override
  State<BentoDeviceCard> createState() => _BentoDeviceCardState();
}

class _BentoDeviceCardState extends State<BentoDeviceCard>
    with SingleTickerProviderStateMixin {
  static const Cubic _fillForwardCurve = Curves.easeOutCubic;
  static const Cubic _fillReverseCurve = Curves.easeInCubic;
  late final AnimationController _fillController;
  late final Animation<double> _fillAnim;
  bool _pressed = false;

  bool get _isSwitchable => widget.mode == DeviceMode.switchable;
  bool get _showActive => _isSwitchable && widget.isOn && !widget.disconnected;
  bool get _isWideCompact => widget.span == DeviceSpan.twoByOne;

  @override
  void initState() {
    super.initState();
    _fillController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 240),
      value: _showActive ? 1.0 : 0.0,
    );
    _fillAnim = CurvedAnimation(
      parent: _fillController,
      curve: _fillForwardCurve,
      reverseCurve: _fillReverseCurve,
    );
  }

  @override
  void didUpdateWidget(covariant BentoDeviceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasActive =
        oldWidget.mode == DeviceMode.switchable &&
        oldWidget.isOn &&
        !oldWidget.disconnected;
    if (_showActive != wasActive) {
      if (_showActive) {
        _fillController.forward();
      } else {
        _fillController.reverse();
      }
    }
  }

  @override
  void dispose() {
    _fillController.dispose();
    super.dispose();
  }

  void _handleIconTap() {
    if (widget.disconnected || !_isSwitchable) {
      widget.onOpenDetails?.call();
      return;
    }
    HapticFeedback.lightImpact();
    widget.onToggle?.call();
  }

  void _handleCardTap() {
    widget.onOpenDetails?.call();
  }

  @override
  Widget build(BuildContext context) {
    final BorderRadius radius = BorderRadius.circular(22);
    final Color subtitleColor = _showActive
        ? Colors.white
        : (widget.disconnected ? AvaColors.textSecondary : AvaColors.orange);

    return RepaintBoundary(
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: widget.disconnected ? 0.72 : 1.0,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 100),
          scale: _pressed ? 0.985 : 1.0,
          child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapCancel: () => setState(() => _pressed = false),
          onTapUp: (_) => setState(() => _pressed = false),
          onTap: _handleCardTap,
          child: CustomPaint(
            foregroundPainter: widget.disconnected
                ? const _DashedBorderPainter(
                    radius: 22,
                    color: AvaColors.borderStrong,
                  )
                : null,
            child: Container(
              height: widget.height,
              decoration: BoxDecoration(
                color: AvaColors.surface,
                borderRadius: radius,
                border: widget.disconnected
                    ? null
                    : Border.all(
                        color: _showActive
                            ? Colors.transparent
                            : AvaColors.borderSubtle,
                        width: 1,
                      ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  // 550ms radial #FF8A00 expanding circle from top-right (RTL start) icon corner
                  if (_isSwitchable)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedBuilder(
                          animation: _fillAnim,
                          builder: (context, _) {
                            if (_fillAnim.value <= 0.001) {
                              return const SizedBox.shrink();
                            }
                            return ClipPath(
                              clipper: _RadialFillClipper(
                                progress: _fillAnim.value,
                                isRtl: Directionality.of(context) ==
                                    TextDirection.rtl,
                              ),
                              child: const ColoredBox(color: AvaColors.orange),
                            );
                          },
                        ),
                      ),
                    ),

                  // Foreground content
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: _isWideCompact
                        ? _buildWideCompactContent(subtitleColor)
                        : _buildStandardContent(subtitleColor),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildWideCompactContent(Color subtitleColor) {
    return Row(
      children: [
        AvaIconBox(
          iconKey: widget.iconKey,
          isOn: widget.isOn && !widget.disconnected,
          isActiveCard: _showActive,
          size: 48,
          onTap: _handleIconTap,
          semanticLabel: _isSwitchable
              ? (widget.isOn ? 'خاموش کردن ${widget.title}' : 'روشن کردن ${widget.title}')
              : 'جزئیات ${widget.title}',
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Strict max 2 lines total, zero ellipsis on 2x1 cards
              Text(
                widget.title,
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 2),
              if (widget.disconnected)
                _DisconnectedInlineLabel()
              else
                Text(
                  widget.subtitle,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: subtitleColor,
                    fontFeatures: AvaTheme.tabularNumbers,
                    height: 1.3,
                  ),
                ),
            ],
          ),
        ),
        if (!widget.disconnected && widget.valueBadge != null) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _showActive
                  ? Colors.black.withValues(alpha: 0.2)
                  : AvaColors.surfaceElevated,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.1),
              ),
            ),
            child: Text(
              widget.valueBadge!,
              style: TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: _showActive ? Colors.white : AvaColors.textSecondary,
                fontFeatures: AvaTheme.tabularNumbers,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStandardContent(Color subtitleColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AvaIconBox(
              iconKey: widget.iconKey,
              isOn: widget.isOn && !widget.disconnected,
              isActiveCard: _showActive,
              size: 44,
              onTap: _handleIconTap,
              semanticLabel: _isSwitchable
                  ? (widget.isOn
                      ? 'خاموش کردن ${widget.title}'
                      : 'روشن کردن ${widget.title}')
                  : 'جزئیات ${widget.title}',
            ),
            if (widget.disconnected)
              const _DisconnectedPill()
            else if (widget.valueBadge != null)
              Text(
                widget.valueBadge!,
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _showActive ? Colors.white : AvaColors.orange,
                  fontFeatures: AvaTheme.tabularNumbers,
                ),
              ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.child != null) ...[
              widget.child!,
              const SizedBox(height: 8),
            ],
            Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              widget.disconnected ? 'عدم اتصال' : widget.subtitle,
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: subtitleColor,
                fontFeatures: AvaTheme.tabularNumbers,
                height: 1.3,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DisconnectedPill extends StatelessWidget {
  const _DisconnectedPill();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AvaColors.border),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.link_off_rounded,
            size: 12,
            color: AvaColors.textSecondary,
          ),
          SizedBox(width: 4),
          Text(
            'قطع',
            style: TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: AvaColors.textSecondary,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _DisconnectedInlineLabel extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.link_off_rounded,
          size: 12,
          color: AvaColors.textSecondary,
        ),
        SizedBox(width: 4),
        Text(
          'قطع',
          style: TextStyle(
            fontFamily: AvaTheme.fontFamily,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: AvaColors.textSecondary,
            height: 1.3,
          ),
        ),
      ],
    );
  }
}

class _RadialFillClipper extends CustomClipper<Path> {
  final double progress;
  final bool isRtl;

  const _RadialFillClipper({
    required this.progress,
    required this.isRtl,
  });

  @override
  Path getClip(Size size) {
    final double cx = isRtl ? size.width - 36 : 36;
    const double cy = 36;
    // Exact distance from icon center to the farthest corner (zero invisible overshoot frames on reverse!)
    final double dx = math.max(cx, size.width - cx);
    final double dy = math.max(cy, size.height - cy);
    final double maxRadius = math.sqrt(dx * dx + dy * dy) * 1.02;
    final double radius = maxRadius * progress;
    return Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: radius));
  }

  @override
  bool shouldReclip(covariant _RadialFillClipper oldClipper) {
    return oldClipper.progress != progress || oldClipper.isRtl != isRtl;
  }
}

class _DashedBorderPainter extends CustomPainter {
  final double radius;
  final Color color;

  const _DashedBorderPainter({
    required this.radius,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final RRect rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final Path path = Path()..addRRect(rrect);
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    const double dashWidth = 6.0;
    const double dashSpace = 4.0;
    for (final metric in path.computeMetrics()) {
      double distance = 0.0;
      while (distance < metric.length) {
        final double next = math.min(distance + dashWidth, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dashWidth + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) {
    return oldDelegate.radius != radius || oldDelegate.color != color;
  }
}
