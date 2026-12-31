import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';

/// Reusable lightweight 24-hour sparkline chart backed by [CustomPainter].
/// Supports either a single data series or an optional secondary series
/// (e.g., Temperature + Humidity for `living-temp`).
/// Matches the AVA Obsidian/Charcoal card & `#FF8A00` line geometry from
/// `DeviceDetailScreen.tsx`.
class Sparkline24hChart extends StatelessWidget {
  final String title;
  final String unit;
  final List<double> values;
  final List<double>? secondaryValues;
  final String? primaryLabel;
  final String? secondaryLabel;
  final Color primaryColor;
  final Color secondaryColor;
  final bool showStats;
  final int decimals;
  final double height;

  const Sparkline24hChart({
    super.key,
    this.title = 'نمودار ۲۴ ساعت گذشته',
    required this.unit,
    required this.values,
    this.secondaryValues,
    this.primaryLabel,
    this.secondaryLabel,
    this.primaryColor = AvaColors.orange,
    this.secondaryColor = AvaColors.cyan,
    this.showStats = true,
    this.decimals = 0,
    this.height = 104,
  });

  String _format(double v) {
    if (decimals <= 0) return v.round().toString();
    return v.toStringAsFixed(decimals);
  }

  @override
  Widget build(BuildContext context) {
    final List<double> safeValues =
        values.isEmpty ? const [0, 0] : (values.length == 1 ? [values.first, values.first] : values);
    final double minV = safeValues.reduce(math.min);
    final double maxV = safeValues.reduce(math.max);
    final double avgV =
        safeValues.reduce((a, b) => a + b) / safeValues.length;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AvaColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AvaColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AvaColors.textPrimary,
                  ),
                ),
              ),
              Text(
                unit,
                style: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AvaColors.textSecondary,
                  fontFeatures: AvaTheme.tabularNumbers,
                ),
              ),
            ],
          ),
          if (secondaryValues != null &&
              (primaryLabel != null || secondaryLabel != null)) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                if (primaryLabel != null)
                  _LegendDot(color: primaryColor, label: primaryLabel!),
                if (primaryLabel != null && secondaryLabel != null)
                  const SizedBox(width: 14),
                if (secondaryLabel != null)
                  _LegendDot(color: secondaryColor, label: secondaryLabel!),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Container(
            height: height,
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
            decoration: BoxDecoration(
              color: AvaColors.backgroundDeep,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AvaColors.borderSubtle),
            ),
            child: CustomPaint(
              painter: _SparklinePainter(
                primary: safeValues,
                secondary: secondaryValues,
                primaryColor: primaryColor,
                secondaryColor: secondaryColor,
              ),
              child: const SizedBox.expand(),
            ),
          ),
          const SizedBox(height: 6),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '۲۴ ساعت قبل',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 10,
                  color: AvaColors.textMuted,
                  fontFeatures: AvaTheme.tabularNumbers,
                ),
              ),
              Text(
                '۱۲ ساعت قبل',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 10,
                  color: AvaColors.textMuted,
                  fontFeatures: AvaTheme.tabularNumbers,
                ),
              ),
              Text(
                'الان',
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 10,
                  color: AvaColors.textMuted,
                ),
              ),
            ],
          ),
          if (showStats) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    label: 'کمینه',
                    value: _format(minV),
                    valueColor: AvaColors.textPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatTile(
                    label: 'میانگین',
                    value: _format(avgV),
                    valueColor: primaryColor,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatTile(
                    label: 'بیشینه',
                    value: _format(maxV),
                    valueColor: AvaColors.textPrimary,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontFamily: AvaTheme.fontFamily,
            fontSize: 11,
            color: AvaColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;

  const _StatTile({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        color: AvaColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AvaColors.borderSubtle),
      ),
      child: Column(
        children: [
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
            style: TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: valueColor,
              fontFeatures: AvaTheme.tabularNumbers,
            ),
          ),
        ],
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  final List<double> primary;
  final List<double>? secondary;
  final Color primaryColor;
  final Color secondaryColor;

  const _SparklinePainter({
    required this.primary,
    required this.secondary,
    required this.primaryColor,
    required this.secondaryColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || primary.isEmpty) return;

    // Subtle horizontal grid lines
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..strokeWidth = 1;
    for (int i = 0; i <= 2; i++) {
      final y = size.height * (i / 2);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Secondary series (e.g., Humidity) drawn first behind primary
    if (secondary != null && secondary!.length >= 2) {
      _drawSeries(
        canvas,
        size,
        secondary!,
        secondaryColor,
        strokeWidth: 2.0,
        fillAlpha: 0.08,
        drawEndDot: true,
      );
    }

    _drawSeries(
      canvas,
      size,
      primary,
      primaryColor,
      strokeWidth: 2.5,
      fillAlpha: 0.18,
      drawEndDot: true,
    );
  }

  void _drawSeries(
    Canvas canvas,
    Size size,
    List<double> data,
    Color color, {
    required double strokeWidth,
    required double fillAlpha,
    required bool drawEndDot,
  }) {
    final double minV = data.reduce(math.min);
    final double maxV = data.reduce(math.max);
    final double span = math.max(1e-6, (maxV - minV).abs() < 0.01 ? 1.0 : (maxV - minV));
    final double usableHeight = size.height - 8;

    final List<Offset> points = List.generate(data.length, (i) {
      final double dx = data.length == 1
          ? size.width / 2
          : (i / (data.length - 1)) * size.width;
      final double norm =
          (maxV - minV).abs() < 0.01 ? 0.5 : (data[i] - minV) / span;
      final double dy = 4 + (1.0 - norm) * usableHeight;
      return Offset(dx, dy);
    });

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final curr = points[i];
      final midX = (prev.dx + curr.dx) / 2;
      path.cubicTo(midX, prev.dy, midX, curr.dy, curr.dx, curr.dy);
    }

    // Soft vertical gradient fill under line
    final fillPath = Path.from(path)
      ..lineTo(points.last.dx, size.height)
      ..lineTo(points.first.dx, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: fillAlpha),
          color.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, strokePaint);

    if (drawEndDot && points.isNotEmpty) {
      final end = points.last;
      canvas.drawCircle(
        end,
        5.5,
        Paint()..color = color.withValues(alpha: 0.25),
      );
      canvas.drawCircle(end, 3.0, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) {
    return oldDelegate.primary != primary ||
        oldDelegate.secondary != secondary ||
        oldDelegate.primaryColor != primaryColor ||
        oldDelegate.secondaryColor != secondaryColor;
  }
}
