import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/ava_colors.dart';

enum LiveAuraMode {
  idle,
  connecting,
  listening,
  muted,
  speaking,
}

/// AVA Live Obsidian + Orange/Cyan pulsing aura wave driven directly by live audio amplitude.
/// Zero allocations outside CustomPainter; automatically pauses when idle or backgrounded.
class LiveAuraWave extends StatefulWidget {
  final LiveAuraMode mode;
  final ValueListenable<double> amplitudeDbListenable;
  final double height;

  const LiveAuraWave({
    super.key,
    required this.mode,
    required this.amplitudeDbListenable,
    this.height = 104,
  });

  @override
  State<LiveAuraWave> createState() => _LiveAuraWaveState();
}

class _LiveAuraWaveState extends State<LiveAuraWave>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  late Listenable _mergedAnimation;
  bool _isAppForeground = true;

  bool get _shouldAnimate =>
      _isAppForeground && widget.mode != LiveAuraMode.idle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    _mergedAnimation =
        Listenable.merge([_controller, widget.amplitudeDbListenable]);
    _syncAnimationState();
  }

  void _syncAnimationState() {
    if (_shouldAnimate) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else if (_controller.isAnimating) {
      _controller.stop(canceled: false);
    }
  }

  @override
  void didUpdateWidget(covariant LiveAuraWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(
      oldWidget.amplitudeDbListenable,
      widget.amplitudeDbListenable,
    )) {
      _mergedAnimation =
          Listenable.merge([_controller, widget.amplitudeDbListenable]);
    }
    _syncAnimationState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (_isAppForeground != active) {
      _isAppForeground = active;
      _syncAnimationState();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  (Color primary, Color secondary, Color tertiary) _colorsForMode(
    LiveAuraMode mode,
  ) {
    switch (mode) {
      case LiveAuraMode.speaking:
        return (AvaColors.orange, AvaColors.cyan, AvaColors.orangeAmber);
      case LiveAuraMode.listening:
        return (AvaColors.orange, AvaColors.orangeLight, AvaColors.cyan);
      case LiveAuraMode.connecting:
        return (AvaColors.cyan, AvaColors.orange, AvaColors.orangeAmber);
      case LiveAuraMode.muted:
        return (AvaColors.textMuted, AvaColors.surfaceElevated, AvaColors.textSecondary);
      case LiveAuraMode.idle:
        return (AvaColors.orange, AvaColors.surfaceElevated, AvaColors.surface);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (primary, secondary, tertiary) = _colorsForMode(widget.mode);

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: _mergedAnimation,
        builder: (context, _) {
          final db = widget.amplitudeDbListenable.value;
          // Normalize -55 dB .. -10 dB -> 0.0 .. 1.0
          final normalizedAmp = ((db + 55.0) / 45.0).clamp(0.0, 1.0);
          final energy = switch (widget.mode) {
            LiveAuraMode.speaking =>
              0.72 + 0.28 * math.sin(_controller.value * math.pi * 2),
            LiveAuraMode.listening => 0.26 + 0.74 * normalizedAmp,
            LiveAuraMode.connecting =>
              0.42 + 0.16 * math.sin(_controller.value * math.pi * 4),
            LiveAuraMode.muted => 0.14,
            LiveAuraMode.idle => 0.09,
          };

          return CustomPaint(
            painter: _AuraWavePainter(
              phase: _controller.value * math.pi * 2,
              energy: energy,
              primary: primary,
              secondary: secondary,
              tertiary: tertiary,
              active: widget.mode != LiveAuraMode.idle,
            ),
          );
        },
      ),
    );
  }
}

class _AuraWavePainter extends CustomPainter {
  final double phase;
  final double energy;
  final Color primary;
  final Color secondary;
  final Color tertiary;
  final bool active;

  _AuraWavePainter({
    required this.phase,
    required this.energy,
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.active,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height * 0.60;
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);

    // Obsidian radial bottom aura glow
    final glowPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0, 0.85),
        radius: 1.08,
        colors: [
          primary.withValues(alpha: active ? 0.28 * (0.45 + energy * 0.55) : 0.09),
          secondary.withValues(alpha: active ? 0.13 * (0.4 + energy * 0.6) : 0.03),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawRect(rect, glowPaint);

    // Triple layered flowing waves (Orange + Cyan + Amber depth)
    _drawWave(
      canvas,
      size,
      centerY,
      amplitude: (active ? 22.0 : 4.5) * energy,
      freq: 2.0,
      speedPhase: phase,
      color: primary.withValues(alpha: active ? 0.92 : 0.28),
      strokeWidth: active ? 2.6 : 1.3,
    );
    _drawWave(
      canvas,
      size,
      centerY,
      amplitude: (active ? 16.0 : 3.2) * energy,
      freq: 2.9,
      speedPhase: -phase * 1.25 + 1.0,
      color: secondary.withValues(alpha: active ? 0.68 : 0.18),
      strokeWidth: active ? 2.0 : 1.0,
    );
    _drawWave(
      canvas,
      size,
      centerY,
      amplitude: (active ? 11.0 : 2.2) * energy,
      freq: 3.8,
      speedPhase: phase * 1.7 + 2.3,
      color: tertiary.withValues(alpha: active ? 0.48 : 0.12),
      strokeWidth: active ? 1.4 : 0.8,
    );
  }

  void _drawWave(
    Canvas canvas,
    Size size,
    double centerY, {
    required double amplitude,
    required double freq,
    required double speedPhase,
    required Color color,
    required double strokeWidth,
  }) {
    final path = Path();
    const steps = 64;
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = t * size.width;
      final envelope = math.sin(t * math.pi);
      final y = centerY +
          math.sin(t * freq * math.pi * 2 + speedPhase) * amplitude * envelope;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _AuraWavePainter oldDelegate) {
    return oldDelegate.phase != phase ||
        oldDelegate.energy != energy ||
        oldDelegate.primary != primary ||
        oldDelegate.secondary != secondary ||
        oldDelegate.tertiary != tertiary ||
        oldDelegate.active != active;
  }
}
