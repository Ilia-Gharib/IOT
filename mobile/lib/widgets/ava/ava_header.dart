import 'dart:ui';
import 'package:flutter/material.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../connection_badge.dart';

/// Glass sticky top header matching Stitch `AVA` (`ava-glass-header`).
class AvaHeader extends StatelessWidget {
  final String houseTitle;
  final int floor;
  final VoidCallback onOpenProfile;
  final VoidCallback? onAddTap;
  final bool isEditMode;
  final VoidCallback? onToggleEditMode;

  const AvaHeader({
    super.key,
    required this.houseTitle,
    required this.floor,
    required this.onOpenProfile,
    this.onAddTap,
    this.isEditMode = false,
    this.onToggleEditMode,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                AvaColors.glassHeader,
                AvaColors.glassHeader.withValues(alpha: 0.65),
                Colors.transparent,
              ],
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            houseTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: AvaColors.textPrimary,
                              height: 1.2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AvaColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AvaColors.border),
                          ),
                          child: Text(
                            'طبقه $floor',
                            style: const TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: AvaColors.textSecondary,
                              fontFeatures: AvaTheme.tabularNumbers,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const ConnectionBadge(),
                  ],
                ),
              ),
              if (onToggleEditMode != null) ...[
                _HeaderIconButton(
                  icon: isEditMode ? Icons.check_rounded : Icons.drag_indicator_rounded,
                  tooltip: isEditMode ? 'پایان چیدمان' : 'چیدمان کارت‌ها',
                  highlighted: isEditMode,
                  onTap: onToggleEditMode!,
                ),
                const SizedBox(width: 8),
              ],
              if (onAddTap != null) ...[
                _HeaderIconButton(
                  icon: Icons.add_rounded,
                  tooltip: 'اتاق جدید',
                  onTap: onAddTap!,
                ),
                const SizedBox(width: 8),
              ],
              _HeaderIconButton(
                icon: Icons.person_outline_rounded,
                tooltip: 'پروفایل و تنظیمات',
                onTap: onOpenProfile,
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool highlighted;
  final VoidCallback onTap;

  const _HeaderIconButton({
    required this.icon,
    required this.tooltip,
    this.highlighted = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: highlighted ? AvaColors.orangeSoft : AvaColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: highlighted ? AvaColors.orangeBorder : AvaColors.border,
              ),
            ),
            child: Icon(
              icon,
              size: 19,
              color: highlighted ? AvaColors.orange : AvaColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
