import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';

enum AvaNavTab { home, automation }

/// Fixed glass footer matching Stitch `AVA` (`BottomNav.tsx`):
/// - `#0D0F12` glass base, top border `rgba(255,255,255,0.1)`
/// - Home (right / RTL start) | 54px circular orange AVA Live orb | Automation (left / RTL end)
class AvaBottomNav extends StatelessWidget {
  final AvaNavTab activeTab;
  final ValueChanged<AvaNavTab> onSelectTab;
  final VoidCallback onOpenAvaLive;
  final bool isVoiceActive;

  const AvaBottomNav({
    super.key,
    required this.activeTab,
    required this.onSelectTab,
    required this.onOpenAvaLive,
    this.isVoiceActive = false,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          decoration: BoxDecoration(
            color: AvaColors.background.withValues(alpha: 0.92),
            border: Border(
              top: BorderSide(
                color: Colors.white.withValues(alpha: 0.1),
                width: 1,
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 70,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _NavButton(
                    icon: activeTab == AvaNavTab.home
                        ? Icons.home_rounded
                        : Icons.home_outlined,
                    label: 'خانه',
                    active: activeTab == AvaNavTab.home,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onSelectTab(AvaNavTab.home);
                    },
                  ),
                  // Center 54px AVA Live Orb
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      onOpenAvaLive();
                    },
                    child: Transform.translate(
                      offset: const Offset(0, -10),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            width: 54,
                            height: 54,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFFFFA21A), Color(0xFFFF6A00)],
                              ),
                              border: Border.all(
                                color: isVoiceActive
                                    ? Colors.white.withValues(alpha: 0.65)
                                    : const Color(0xFF0D0D0F),
                                width: 2,
                              ),
                              boxShadow: isVoiceActive
                                  ? [
                                      BoxShadow(
                                        color: AvaColors.orange
                                            .withValues(alpha: 0.55),
                                        blurRadius: 20,
                                        spreadRadius: 2,
                                      ),
                                    ]
                                  : null,
                            ),
                            child: const _AvaWaveIcon(),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'آوا',
                            style: TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: isVoiceActive
                                  ? AvaColors.orange
                                  : AvaColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _NavButton(
                    icon: activeTab == AvaNavTab.automation
                        ? Icons.auto_awesome_rounded
                        : Icons.auto_awesome_outlined,
                    label: 'اتوماسیون',
                    active: activeTab == AvaNavTab.automation,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onSelectTab(AvaNavTab.automation);
                    },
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
}

class _NavButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _NavButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color color = active ? AvaColors.orange : AvaColors.textSecondary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 72,
          height: 56,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 23, color: color),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Exact 5-bar waveform icon matching Stitch `BottomNav.tsx`.
class _AvaWaveIcon extends StatelessWidget {
  const _AvaWaveIcon();

  @override
  Widget build(BuildContext context) {
    const heights = [6.0, 14.0, 22.0, 14.0, 6.0];
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: heights
            .map(
              (h) => Container(
                width: 2.5,
                height: h,
                margin: const EdgeInsets.symmetric(horizontal: 1.5),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            )
            .toList(),
      ),
    );
  }
}
