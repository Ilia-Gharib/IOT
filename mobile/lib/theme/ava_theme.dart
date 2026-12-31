import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'ava_colors.dart';

/// Shared AVA Smart Home theme — Persian RTL, offline `Vazirmatn`, tabular numbers.
class AvaTheme {
  const AvaTheme._();

  static const String fontFamily = 'Vazirmatn';

  /// Enforce aligned digits across temperatures, timers, watts, percentages, and wheels.
  static const List<FontFeature> tabularNumbers = [FontFeature.tabularFigures()];

  static TextStyle tabular(TextStyle base) {
    return base.copyWith(fontFeatures: tabularNumbers);
  }

  static ThemeData dark() {
    const baseText = TextTheme(
      displaySmall: TextStyle(
        fontFamily: fontFamily,
        fontSize: 36,
        fontWeight: FontWeight.w700,
        color: AvaColors.textPrimary,
        fontFeatures: tabularNumbers,
        height: 1.15,
      ),
      headlineSmall: TextStyle(
        fontFamily: fontFamily,
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: AvaColors.textPrimary,
        height: 1.25,
      ),
      titleLarge: TextStyle(
        fontFamily: fontFamily,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: AvaColors.textPrimary,
        height: 1.3,
      ),
      titleMedium: TextStyle(
        fontFamily: fontFamily,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: AvaColors.textPrimary,
        height: 1.35,
      ),
      titleSmall: TextStyle(
        fontFamily: fontFamily,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: AvaColors.textPrimary,
        height: 1.35,
      ),
      bodyMedium: TextStyle(
        fontFamily: fontFamily,
        fontSize: 13,
        fontWeight: FontWeight.w400,
        color: AvaColors.textPrimary,
        height: 1.5,
      ),
      bodySmall: TextStyle(
        fontFamily: fontFamily,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: AvaColors.textSecondary,
        height: 1.4,
      ),
      labelSmall: TextStyle(
        fontFamily: fontFamily,
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: AvaColors.textMuted,
        height: 1.3,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: AvaColors.background,
      canvasColor: AvaColors.surface,
      dividerColor: AvaColors.border,
      colorScheme: const ColorScheme.dark(
        primary: AvaColors.orange,
        onPrimary: Colors.white,
        secondary: AvaColors.cyan,
        onSecondary: AvaColors.background,
        surface: AvaColors.surface,
        onSurface: AvaColors.textPrimary,
        error: AvaColors.red,
        onError: Colors.white,
      ),
      textTheme: baseText,
      appBarTheme: const AppBarTheme(
        backgroundColor: AvaColors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: AvaColors.textPrimary,
        ),
        iconTheme: IconThemeData(color: AvaColors.textPrimary),
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: AvaColors.background,
          systemNavigationBarIconBrightness: Brightness.light,
        ),
      ),
      cardTheme: CardThemeData(
        color: AvaColors.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: AvaColors.borderSubtle),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AvaColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AvaColors.surfaceElevated,
        contentTextStyle: const TextStyle(
          fontFamily: fontFamily,
          color: AvaColors.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AvaColors.border),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      splashFactory: InkSparkle.splashFactory,
      highlightColor: Colors.transparent,
    );
  }
}
