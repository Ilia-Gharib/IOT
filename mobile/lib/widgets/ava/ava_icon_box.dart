import 'package:flutter/material.dart';
import '../../data/device_icon_map.dart';
import '../../theme/ava_colors.dart';

/// Standard 3D icon container from `DESIGN.md`:
/// - `#141619` background (never pitch-black dimmed when OFF)
/// - `1px` border `rgba(255,255,255,0.08)`
/// - `12px` radius
class AvaIconBox extends StatelessWidget {
  final String iconKey;
  final bool isOn;
  final bool isActiveCard;
  final double size;
  final double borderRadius;
  final VoidCallback? onTap;
  final String? semanticLabel;

  const AvaIconBox({
    super.key,
    required this.iconKey,
    this.isOn = false,
    this.isActiveCard = false,
    this.size = 44,
    this.borderRadius = 12,
    this.onTap,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final String? asset = DeviceIconMap.assetPath(iconKey, isOn: isOn);
    final IconData fallback = DeviceIconMap.fallbackIcon(iconKey);
    final int cachePx =
        (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 256);

    final Widget inner = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AvaColors.surface,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: AvaColors.border,
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: asset != null
          ? Image.asset(
              asset,
              fit: BoxFit.cover,
              width: size,
              height: size,
              cacheWidth: cachePx,
              cacheHeight: cachePx,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
              errorBuilder: (_, __, ___) => _FallbackGlyph(
                icon: fallback,
                highlighted: isActiveCard || isOn,
                size: size * 0.5,
              ),
            )
          : _FallbackGlyph(
              icon: fallback,
              highlighted: isActiveCard || isOn,
              size: size * 0.5,
            ),
    );

    if (onTap == null) return inner;

    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: inner,
      ),
    );
  }
}

class _FallbackGlyph extends StatelessWidget {
  final IconData icon;
  final bool highlighted;
  final double size;

  const _FallbackGlyph({
    required this.icon,
    required this.highlighted,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Icon(
        icon,
        size: size,
        color: highlighted ? AvaColors.orange : AvaColors.textSecondary,
      ),
    );
  }
}
