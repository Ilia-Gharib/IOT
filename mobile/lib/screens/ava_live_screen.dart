import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/ava_colors.dart';
import '../theme/ava_theme.dart';
import '../widgets/connection_badge.dart';
import '../widgets/live_aura_wave.dart';

/// Immutable UI pill representing an instant Home Assistant tool-call executed during AVA Live.
@immutable
class AvaToolAction {
  final String id;
  final String label;
  final bool completed;
  final bool success;

  const AvaToolAction({
    required this.id,
    required this.label,
    this.completed = false,
    this.success = true,
  });

  AvaToolAction copyWith({
    bool? completed,
    bool? success,
    String? label,
  }) {
    return AvaToolAction(
      id: id,
      label: label ?? this.label,
      completed: completed ?? this.completed,
      success: success ?? this.success,
    );
  }
}

/// Phase 17 — Full-screen AVA Live Voice Chat Screen (Ultra-Low Latency UI).
/// Receives direct listenables & callbacks from `MainScreen` which owns
/// `GeminiLiveService`, `UnifiedAudioService`, and `NativeAudioBridge` — zero extra hops.
class AvaLiveScreen extends StatelessWidget {
  final int floor;
  final bool isSessionActive;
  final bool isMuted;
  final bool isPttMode;
  final bool showTranscriptText;
  final String statusLabel;
  final String? errorMessage;

  final ValueListenable<bool> isPlayingListenable;
  final ValueListenable<double> micAmplitudeDbListenable;
  final ValueListenable<String> userTranscriptListenable;
  final ValueListenable<String> avaReplyListenable;
  final ValueListenable<List<AvaToolAction>> toolActionsListenable;

  final LiveAuraMode Function(bool isPlaying) resolveAuraMode;
  final TextEditingController textController;
  final ScrollController scrollController;

  final VoidCallback onClose;
  final VoidCallback onOpenSettings;
  final VoidCallback onToggleShowText;
  final VoidCallback onDismissError;
  final VoidCallback onOpenLocalHaControls;
  final VoidCallback onToggleMicOrMute;
  final VoidCallback onEndSession;
  final VoidCallback onSendText;
  final ValueChanged<bool> onPttModeChanged;
  final VoidCallback onPttPressStart;
  final VoidCallback onPttPressEnd;

  const AvaLiveScreen({
    super.key,
    required this.floor,
    required this.isSessionActive,
    required this.isMuted,
    required this.isPttMode,
    required this.showTranscriptText,
    required this.statusLabel,
    required this.errorMessage,
    required this.isPlayingListenable,
    required this.micAmplitudeDbListenable,
    required this.userTranscriptListenable,
    required this.avaReplyListenable,
    required this.toolActionsListenable,
    required this.resolveAuraMode,
    required this.textController,
    required this.scrollController,
    required this.onClose,
    required this.onOpenSettings,
    required this.onToggleShowText,
    required this.onDismissError,
    required this.onOpenLocalHaControls,
    required this.onToggleMicOrMute,
    required this.onEndSession,
    required this.onSendText,
    required this.onPttModeChanged,
    required this.onPttPressStart,
    required this.onPttPressEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AvaColors.backgroundDeep,
      body: Stack(
        children: [
          // Subtle Obsidian ambient glow behind top bar
          Positioned(
            top: -120,
            left: -60,
            right: -60,
            height: 260,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      AvaColors.orange.withValues(alpha: 0.14),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                // ── Top Minimal Bar ──
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: AvaColors.textPrimary,
                          size: 28,
                        ),
                        tooltip: 'بازگشت به داشبورد',
                        onPressed: onClose,
                      ),
                      const SizedBox(width: 2),
                      const ConnectionBadge(),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AvaColors.surface,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AvaColors.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isSessionActive
                                    ? AvaColors.orange
                                    : AvaColors.textMuted,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'آوا لایو',
                              style: TextStyle(
                                fontFamily: AvaTheme.fontFamily,
                                color: AvaColors.textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '· طبقه $floor',
                              style: const TextStyle(
                                fontFamily: AvaTheme.fontFamily,
                                color: AvaColors.textSecondary,
                                fontSize: 11,
                                fontFeatures: AvaTheme.tabularNumbers,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(
                          Icons.settings_outlined,
                          color: AvaColors.textSecondary,
                        ),
                        tooltip: 'تنظیمات',
                        onPressed: onOpenSettings,
                      ),
                    ],
                  ),
                ),

                // ── Status Pill + Subtitle Toggle + Continuous/PTT Switch ──
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    children: [
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          ValueListenableBuilder<bool>(
                            valueListenable: isPlayingListenable,
                            builder: (context, isPlaying, _) {
                              final label = isPlaying
                                  ? 'آوا در حال صحبت...'
                                  : statusLabel;
                              final Color accent = isPlaying
                                  ? AvaColors.cyan
                                  : (isSessionActive
                                      ? AvaColors.orange
                                      : AvaColors.textSecondary);
                              return AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: AvaColors.surface,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: isSessionActive
                                        ? accent.withValues(alpha: 0.5)
                                        : AvaColors.border,
                                  ),
                                ),
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    fontFamily: AvaTheme.fontFamily,
                                    color: accent,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              );
                            },
                          ),
                          _SmallModeChip(
                            icon: showTranscriptText
                                ? Icons.subtitles_rounded
                                : Icons.subtitles_off_rounded,
                            label: showTranscriptText ? 'نمایش متن' : 'بدون متن',
                            active: showTranscriptText,
                            activeColor: AvaColors.cyan,
                            onTap: onToggleShowText,
                          ),
                          _SmallModeChip(
                            icon: isPttMode
                                ? Icons.touch_app_rounded
                                : Icons.hearing_rounded,
                            label: isPttMode ? 'فشار برای صحبت' : 'پیوسته',
                            active: isPttMode,
                            activeColor: AvaColors.orange,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              onPttModeChanged(!isPttMode);
                            },
                          ),
                        ],
                      ),

                      // ── Instant Tool-Call Action Pills ──
                      ValueListenableBuilder<List<AvaToolAction>>(
                        valueListenable: toolActionsListenable,
                        builder: (context, actions, _) {
                          if (actions.isEmpty) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              alignment: WrapAlignment.center,
                              children: actions.map((action) {
                                final Color color = !action.completed
                                    ? AvaColors.orange
                                    : (action.success
                                        ? AvaColors.green
                                        : AvaColors.red);
                                return Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: color.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: color.withValues(alpha: 0.45),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (!action.completed)
                                        SizedBox(
                                          width: 12,
                                          height: 12,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 1.7,
                                            color: color,
                                          ),
                                        )
                                      else
                                        Icon(
                                          action.success
                                              ? Icons.check_circle_rounded
                                              : Icons.error_outline_rounded,
                                          size: 13,
                                          color: color,
                                        ),
                                      const SizedBox(width: 6),
                                      Text(
                                        action.label,
                                        style: TextStyle(
                                          fontFamily: AvaTheme.fontFamily,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: color,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                          );
                        },
                      ),

                      if (errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: AvaColors.red.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AvaColors.red.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                color: AvaColors.red,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  errorMessage!,
                                  style: const TextStyle(
                                    fontFamily: AvaTheme.fontFamily,
                                    color: AvaColors.red,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: onDismissError,
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                  color: AvaColors.red,
                                ),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // ── Live Transcript / Greeting Area ──
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: AnimatedBuilder(
                      animation: Listenable.merge([
                        userTranscriptListenable,
                        avaReplyListenable,
                      ]),
                      builder: (context, _) {
                        final userTranscript = userTranscriptListenable.value;
                        final avaReply = avaReplyListenable.value;

                        if (!showTranscriptText ||
                            (userTranscript.isEmpty && avaReply.isEmpty)) {
                          return Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 78,
                                  height: 78,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: AvaColors.surface,
                                    border: Border.all(
                                      color: isSessionActive
                                          ? AvaColors.orangeBorder
                                          : AvaColors.border,
                                    ),
                                    boxShadow: isSessionActive
                                        ? [
                                            BoxShadow(
                                              color: AvaColors.orange
                                                  .withValues(alpha: 0.25),
                                              blurRadius: 32,
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: Icon(
                                    Icons.graphic_eq_rounded,
                                    size: 36,
                                    color: isSessionActive
                                        ? AvaColors.orange
                                        : AvaColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 18),
                                const Text(
                                  'سلام! من آوا هستم',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontFamily: AvaTheme.fontFamily,
                                    color: AvaColors.textPrimary,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  isPttMode
                                      ? 'برای صحبت کردن دکمه میکروفون را نگه دارید'
                                      : (isSessionActive
                                          ? 'صحبت کنید، گوش می‌دهم...'
                                          : 'برای شروع مکالمه زنده میکروفون را لمس کنید'),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontFamily: AvaTheme.fontFamily,
                                    color: AvaColors.textSecondary,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        return SingleChildScrollView(
                          controller: scrollController,
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (userTranscript.isNotEmpty) ...[
                                Text(
                                  userTranscript,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontFamily: AvaTheme.fontFamily,
                                    color: AvaColors.textSecondary,
                                    fontSize: 16,
                                    height: 1.55,
                                  ),
                                ),
                                const SizedBox(height: 20),
                              ],
                              if (avaReply.isNotEmpty)
                                Text(
                                  avaReply,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontFamily: AvaTheme.fontFamily,
                                    color: AvaColors.textPrimary,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w600,
                                    height: 1.65,
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),

                // ── Aura Wave + Voice Control Cluster ──
                ValueListenableBuilder<bool>(
                  valueListenable: isPlayingListenable,
                  builder: (context, isPlaying, _) {
                    final auraMode = resolveAuraMode(isPlaying);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LiveAuraWave(
                          mode: auraMode,
                          amplitudeDbListenable: micAmplitudeDbListenable,
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 14, top: 2),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _CircleOrbButton(
                                icon: Icons.devices_other_rounded,
                                tooltip: 'کنترل مستقیم تجهیزات (محلی)',
                                backgroundColor: AvaColors.surface,
                                borderColor: AvaColors.cyan.withValues(alpha: 0.45),
                                iconColor: AvaColors.cyan,
                                size: 50,
                                iconSize: 22,
                                onTap: onOpenLocalHaControls,
                              ),
                              const SizedBox(width: 20),
                              if (isSessionActive) ...[
                                _CircleOrbButton(
                                  icon: Icons.close_rounded,
                                  tooltip: 'پایان مکالمه',
                                  backgroundColor:
                                      AvaColors.red.withValues(alpha: 0.14),
                                  borderColor:
                                      AvaColors.red.withValues(alpha: 0.55),
                                  iconColor: AvaColors.red,
                                  size: 54,
                                  iconSize: 25,
                                  onTap: onEndSession,
                                ),
                                const SizedBox(width: 20),
                              ],
                              GestureDetector(
                                onTap: isPttMode ? null : onToggleMicOrMute,
                                onLongPressStart: isPttMode
                                    ? (_) {
                                        HapticFeedback.mediumImpact();
                                        onPttPressStart();
                                      }
                                    : null,
                                onLongPressEnd: isPttMode
                                    ? (_) => onPttPressEnd()
                                    : null,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 220),
                                  width: 72,
                                  height: 72,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: (!isSessionActive || !isMuted)
                                        ? const LinearGradient(
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                            colors: [
                                              AvaColors.orangeLight,
                                              AvaColors.orangeAmber,
                                            ],
                                          )
                                        : null,
                                    color: (isSessionActive && isMuted)
                                        ? AvaColors.surfaceElevated
                                        : null,
                                    border: Border.all(
                                      color: (isSessionActive && isMuted)
                                          ? AvaColors.orange
                                              .withValues(alpha: 0.55)
                                          : Colors.white.withValues(alpha: 0.3),
                                      width: 2,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: (isSessionActive && isMuted)
                                            ? Colors.transparent
                                            : AvaColors.orange
                                                .withValues(alpha: 0.42),
                                        blurRadius: 24,
                                        spreadRadius: 2,
                                      ),
                                    ],
                                  ),
                                  child: Icon(
                                    !isSessionActive
                                        ? (isPttMode
                                            ? Icons.touch_app_rounded
                                            : Icons.mic_rounded)
                                        : (isMuted
                                            ? Icons.mic_off_rounded
                                            : Icons.mic_rounded),
                                    size: 32,
                                    color: (isSessionActive && isMuted)
                                        ? AvaColors.orange
                                        : Colors.black,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),

                // ── Compact Text Fallback Input Bar ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: textController,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => onSendText(),
                          style: const TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            color: AvaColors.textPrimary,
                            fontSize: 13,
                          ),
                          decoration: InputDecoration(
                            hintText: 'پیام متنی به آوا...',
                            hintStyle: const TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              color: AvaColors.textMuted,
                              fontSize: 12,
                            ),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            filled: true,
                            fillColor: AvaColors.surface,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide:
                                  const BorderSide(color: AvaColors.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide:
                                  const BorderSide(color: AvaColors.border),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide:
                                  const BorderSide(color: AvaColors.orange),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        onPressed: onSendText,
                        icon: const Icon(
                          Icons.arrow_upward_rounded,
                          color: Colors.black,
                          size: 20,
                        ),
                        tooltip: 'ارسال پیام',
                        style: IconButton.styleFrom(
                          backgroundColor: AvaColors.orange,
                          minimumSize: const Size(44, 44),
                          shape: const CircleBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SmallModeChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;

  const _SmallModeChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.activeColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AvaColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: active
                ? activeColor.withValues(alpha: 0.5)
                : AvaColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: active ? activeColor : AvaColors.textMuted,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontFamily: AvaTheme.fontFamily,
                color: active ? AvaColors.textPrimary : AvaColors.textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleOrbButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color backgroundColor;
  final Color borderColor;
  final Color iconColor;
  final double size;
  final double iconSize;
  final VoidCallback onTap;

  const _CircleOrbButton({
    required this.icon,
    required this.tooltip,
    required this.backgroundColor,
    required this.borderColor,
    required this.iconColor,
    required this.size,
    required this.iconSize,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: backgroundColor,
            border: Border.all(color: borderColor, width: 1.5),
          ),
          child: Icon(icon, color: iconColor, size: iconSize),
        ),
      ),
    );
  }
}
