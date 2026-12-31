import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../data/device_catalog.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';

/// Horizontal RTL category filter chips matching Stitch `AVA`.
class CategoryFilterBar extends StatelessWidget {
  final DeviceCategory selected;
  final ValueChanged<DeviceCategory> onSelect;

  const CategoryFilterBar({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: DeviceCatalog.categoryChips.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final chip = DeviceCatalog.categoryChips[index];
          final bool active = chip.id == selected;
          return GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              onSelect(chip.id);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                color: active ? AvaColors.orange : AvaColors.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: active ? AvaColors.orange : AvaColors.border,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    chip.icon,
                    size: 15,
                    color: active ? Colors.black : AvaColors.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    chip.label,
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 12,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? Colors.black : AvaColors.textPrimary,
                      fontFeatures: AvaTheme.tabularNumbers,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
