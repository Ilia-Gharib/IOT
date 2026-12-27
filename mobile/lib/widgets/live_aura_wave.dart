import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

enum LiveAuraMode {
  idle,
  connecting,
  listening,
  muted,
  speaking,
}

/// هاله و موج نوری زنده در پایین صفحه (الهام‌گرفته از رابط کاربری Gemini Live)
class LiveAuraWave extends StatefulWidget {
  final LiveAuraMode mode;
  final ValueListenable<double> amplitudeDbListenable;

  const LiveAuraWave({
    super.key,
    required this.mode,
    required this.amplitudeDbListenable,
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
      duration: const Duration(milliseconds: 2400),
    );
    _mergedAnimation = Listenable.merge([_controller, widget.amplitudeDbListenable]);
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
    if (!identical(oldWidget.amplitudeDbListenable, widget.amplitudeDbListenable)) {
      _mergedAnimation = Listenable.merge([_controller, widget.amplitudeDbListenable]);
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

  (Color primary, Color secondary) _colorsForMode(LiveAuraMode mode) {
    switch (mode) {
      case LiveAuraMode.speaking:
        return (const Color(0xFF38BDF8), const Color(0xFF10B981));
      case LiveAuraMode.listening:
        return (const Color(0xFF10B981), const Color(0xFF3B82F6));
      case LiveAuraMode.connecting:
        return (const Color(0xFF60A5FA), const Color(0xFFA78BFA));
      case LiveAuraMode.muted:
        return (const Color(0xFFF59E0B), const Color(0xFF64748B));
      case LiveAuraMode.idle:
        return (const Color(0xFF334155), const Color(0xFF1E293B));
    }
  }

  @override
  Widget build(BuildContext context) {
    final (primary, secondary) = _colorsForMode(widget.mode);

    return SizedBox(
      height: 76,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: _mergedAnimation,
        builder: (context, _) {
          final db = widget.amplitudeDbListenable.value;
          // Normalize -55 dB .. -10 dB -> 0.0 .. 1.0
          final normalizedAmp = ((db + 55.0) / 45.0).clamp(0.0, 1.0);
          final energy = switch (widget.mode) {
            LiveAuraMode.speaking => 0.72 + 0.25 * math.sin(_controller.value * math.pi * 2),
            LiveAuraMode.listening => 0.25 + 0.75 * normalizedAmp,
            LiveAuraMode.connecting => 0.45,
            LiveAuraMode.muted => 0.12,
            LiveAuraMode.idle => 0.08,
          };

          return CustomPaint(
            painter: _AuraWavePainter(
              phase: _controller.value * math.pi * 2,
              energy: energy,
              primary: primary,
              secondary: secondary,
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
  final bool active;

  _AuraWavePainter({
    required this.phase,
    required this.energy,
    required this.primary,
    required this.secondary,
    required this.active,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height * 0.62;

    // Soft ambient bottom glow
    final glowRect = Rect.fromLTWH(0, 0, size.width, size.height);
    final glowPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0, 0.85),
        radius: 1.05,
        colors: [
          primary.withOpacity(active ? 0.24 * (0.5 + energy * 0.5) : 0.08),
          secondary.withOpacity(active ? 0.12 : 0.03),
          Colors.transparent,
        ],
      ).createShader(glowRect);
    canvas.drawRect(glowRect, glowPaint);

    // Dual flowing sine waves
    _drawWave(
      canvas,
      size,
      centerY,
      amplitude: (active ? 18.0 : 4.0) * energy,
      freq: 2.1,
      speedPhase: phase,
      color: primary.withOpacity(active ? 0.85 : 0.3),
      strokeWidth: active ? 2.4 : 1.2,
    );
    _drawWave(
      canvas,
      size,
      centerY,
      amplitude: (active ? 13.0 : 3.0) * energy,
      freq: 3.1,
      speedPhase: -phase * 1.3 + 1.1,
      color: secondary.withOpacity(active ? 0.65 : 0.2),
      strokeWidth: active ? 1.8 : 1.0,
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
      // Taper ends smoothly toward edges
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
        oldDelegate.active != active;
  }
}
