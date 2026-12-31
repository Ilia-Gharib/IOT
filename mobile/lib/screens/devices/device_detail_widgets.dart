import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../data/device_icon_map.dart';
import '../../models/smart_device.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';

/// Shared Stitch-matched building blocks for all 50 device detail screens
/// (`DeviceDetailScreen.tsx` + `deviceStitchConfig.ts`).
class DeviceDetailFrame extends StatelessWidget {
  final SmartDevice device;
  final VoidCallback? onRetryConnection;
  final List<Widget> children;

  const DeviceDetailFrame({
    super.key,
    required this.device,
    this.onRetryConnection,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AvaColors.backgroundDeep,
        body: SafeArea(
          child: Column(
            children: [
              // Sticky Header matching DeviceDetailScreen.tsx
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: AvaColors.background.withValues(alpha: 0.92),
                  border: const Border(
                    bottom: BorderSide(color: AvaColors.borderSubtle),
                  ),
                ),
                child: Row(
                  children: [
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => Navigator.of(context).maybePop(),
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: AvaColors.surface,
                            shape: BoxShape.circle,
                            border: Border.all(color: AvaColors.border),
                          ),
                          child: const Icon(
                            Icons.arrow_forward_rounded,
                            color: AvaColors.textPrimary,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            device.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              color: AvaColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            device.isDisconnected
                                ? 'قطع — بدون ارتباط'
                                : device.subtitle,
                            style: const TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: AvaColors.textSecondary,
                              fontFeatures: AvaTheme.tabularNumbers,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 40),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 36),
                  children: [
                    if (device.isDisconnected) ...[
                      DeviceDisconnectedBanner(onRetry: onRetryConnection),
                      const SizedBox(height: 16),
                    ],
                    ...children,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DeviceDisconnectedBanner extends StatelessWidget {
  final VoidCallback? onRetry;

  const DeviceDisconnectedBanner({super.key, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AvaColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.link_off_rounded,
              color: AvaColors.textSecondary,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'دستگاه قطع است',
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AvaColors.textPrimary,
                  ),
                ),
                Text(
                  'اتصال برق یا وای‌فای را بررسی کنید',
                  style: TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 11,
                    color: AvaColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (onRetry != null)
            TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: const Text('تلاش مجدد'),
              style: TextButton.styleFrom(
                foregroundColor: AvaColors.orange,
                backgroundColor: AvaColors.orangeSoft,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: AvaColors.orangeBorder),
                ),
                textStyle: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class DeviceHeroCard extends StatelessWidget {
  final SmartDevice device;
  final String heroValue;
  final String? helperText;
  final VoidCallback? onTogglePower;
  final Color? glowColor;

  const DeviceHeroCard({
    super.key,
    required this.device,
    required this.heroValue,
    this.helperText,
    this.onTogglePower,
    this.glowColor,
  });

  @override
  Widget build(BuildContext context) {
    final bool isActive = device.isOn && !device.isDisconnected;
    final Color ringColor = glowColor ?? AvaColors.orange;
    final String? asset =
        DeviceIconMap.assetPath(device.iconKey, isOn: isActive);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      decoration: BoxDecoration(
        color: AvaColors.surface,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: AvaColors.borderSubtle),
      ),
      child: Column(
        children: [
          GestureDetector(
            onTap: (device.isSwitchable && !device.isDisconnected)
                ? () {
                    HapticFeedback.lightImpact();
                    onTogglePower?.call();
                  }
                : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              width: 112,
              height: 112,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AvaColors.surface,
                border: Border.all(
                  color: device.isDisconnected
                      ? AvaColors.border
                      : (isActive ? ringColor : Colors.white.withValues(alpha: 0.14)),
                  width: 2,
                ),
                boxShadow: isActive
                    ? [
                        BoxShadow(
                          color: ringColor.withValues(alpha: 0.34),
                          blurRadius: 42,
                        ),
                      ]
                    : null,
              ),
              clipBehavior: Clip.antiAlias,
              child: Opacity(
                opacity: device.isDisconnected ? 0.55 : 1.0,
                child: asset != null
                    ? Image.asset(
                        asset,
                        fit: BoxFit.cover,
                        cacheWidth: 320,
                        cacheHeight: 320,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.low,
                        errorBuilder: (_, __, ___) => Icon(
                          DeviceIconMap.fallbackIcon(device.iconKey),
                          size: 46,
                          color: ringColor,
                        ),
                      )
                    : Icon(
                        DeviceIconMap.fallbackIcon(device.iconKey),
                        size: 46,
                        color: ringColor,
                      ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            heroValue,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: AvaColors.textPrimary,
              fontFeatures: AvaTheme.tabularNumbers,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            helperText ??
                (device.isDisconnected
                    ? 'دستگاه در دسترس نیست'
                    : (device.isAlwaysOn
                        ? 'نمایش زنده و دائم'
                        : (device.isOn
                            ? 'برای خاموش کردن لمس کنید'
                            : 'برای روشن کردن لمس کنید'))),
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 12,
              color: AvaColors.textSecondary,
            ),
          ),
          if (device.isSwitchable && !device.isDisconnected) ...[
            const SizedBox(height: 18),
            ElevatedButton.icon(
              onPressed: () {
                HapticFeedback.lightImpact();
                onTogglePower?.call();
              },
              icon: const Icon(Icons.power_settings_new_rounded, size: 18),
              label: Text(device.isOn ? 'خاموش کردن' : 'روشن کردن'),
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    device.isOn ? AvaColors.orange : AvaColors.surfaceElevated,
                foregroundColor:
                    device.isOn ? Colors.black : AvaColors.textPrimary,
                elevation: 0,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                  side: BorderSide(
                    color: device.isOn
                        ? Colors.transparent
                        : Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                textStyle: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class DeviceSectionCard extends StatelessWidget {
  final String? title;
  final Widget child;

  const DeviceSectionCard({
    super.key,
    this.title,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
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
          if (title != null) ...[
            Text(
              title!,
              style: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AvaColors.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
          ],
          child,
        ],
      ),
    );
  }
}

class StitchChipSelector extends StatelessWidget {
  final String label;
  final List<String> options;
  final String selected;
  final bool disabled;
  final ValueChanged<String> onSelected;

  const StitchChipSelector({
    super.key,
    required this.label,
    required this.options,
    required this.selected,
    this.disabled = false,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: AvaColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: options.map((opt) {
              final bool active = opt == selected;
              return GestureDetector(
                onTap: disabled
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        onSelected(opt);
                      },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: active ? AvaColors.orangeSoft : AvaColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: active ? AvaColors.orange : AvaColors.border,
                    ),
                  ),
                  child: Text(
                    opt,
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 12,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active
                          ? AvaColors.textPrimary
                          : AvaColors.textSecondary,
                      fontFeatures: AvaTheme.tabularNumbers,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class StitchToggleRow extends StatelessWidget {
  final String label;
  final String? subtitle;
  final bool value;
  final bool disabled;
  final ValueChanged<bool> onChanged;

  const StitchToggleRow({
    super.key,
    required this.label,
    this.subtitle,
    required this.value,
    this.disabled = false,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontFamily: AvaTheme.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AvaColors.textPrimary,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: const TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 11,
                      color: AvaColors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Switch(
            value: value,
            activeThumbColor: AvaColors.orange,
            activeTrackColor: AvaColors.orangeSoft,
            inactiveThumbColor: AvaColors.textSecondary,
            inactiveTrackColor: AvaColors.background,
            onChanged: disabled
                ? null
                : (v) {
                    HapticFeedback.selectionClick();
                    onChanged(v);
                  },
          ),
        ],
      ),
    );
  }
}
