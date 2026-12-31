import 'package:flutter/material.dart';

/// Exact color tokens from `DESIGN.md` & Stitch `AVA` project (`projects/7827848123217465992`).
class AvaColors {
  const AvaColors._();

  // Surfaces
  static const Color background = Color(0xFF0D0F12);
  static const Color backgroundDeep = Color(0xFF08090B);
  static const Color surface = Color(0xFF141619);
  static const Color surfaceElevated = Color(0xFF1B1E23);
  static const Color surfaceDim = Color(0xFF0A0B0E);
  static const Color glassHeader = Color(0xE0121317);
  static const Color glassScene = Color(0xC71E1F24);
  static const Color glassSceneActive = Color(0xEB1E1F24);

  // Accents
  static const Color orange = Color(0xFFFF8A00);
  static const Color orangeAmber = Color(0xFFFF6B00);
  static const Color orangeLight = Color(0xFFFFA438);
  static const Color orangeSoft = Color(0x24FF8A00);
  static const Color orangeBorder = Color(0x59FF8A00);
  static const Color cyan = Color(0xFF38BDF8);
  static const Color green = Color(0xFF34D399);
  static const Color red = Color(0xFFF87171);

  // Typography
  static const Color textPrimary = Color(0xFFF5F5F7);
  static const Color textSecondary = Color(0xFF9A9AA6);
  static const Color textMuted = Color(0xFF646973);

  // Borders
  static const Color border = Color(0x14FFFFFF); // rgba(255,255,255,0.08)
  static const Color borderSubtle = Color(0x0FFFFFFF); // rgba(255,255,255,0.06)
  static const Color borderStrong = Color(0x24FFFFFF); // rgba(255,255,255,0.14)

  // Gradients
  static const LinearGradient activeOrangeGradient = LinearGradient(
    begin: Alignment.centerRight,
    end: Alignment.centerLeft,
    colors: [orangeAmber, orange, orangeLight],
  );

  static const LinearGradient recessedTrackGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF090A0D), Color(0xFF14171C)],
  );

  static const RadialGradient knobGradient = RadialGradient(
    center: Alignment(-0.3, -0.4),
    radius: 0.9,
    colors: [Color(0xFFFFFFFF), Color(0xFFE4E7EC), Color(0xFFB8BEC8)],
    stops: [0.0, 0.55, 1.0],
  );
}
