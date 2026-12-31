import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/ava_colors.dart';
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

/// Hey-Google-style floating bottom popup overlay for AVA Live Voice Chat.
/// Receives direct listenables & callbacks from `MainScreen` which owns
/// `GeminiLiveService`, `UnifiedAudioService`, and `NativeAudioBridge`.
class AvaLiveScreen extends StatefulWidget {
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
  State<AvaLiveScreen> createState() => _AvaLiveScreenState();
}

class _AvaLiveScreenState extends State<AvaLiveScreen>
    with SingleTickerProviderStateMixin {
  bool _showKeyboardInput = false;
  late final AnimationController _glowController;

  @override
  void initState() {
    super.initState();
    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();
  }

  @override
  void dispose() {
    _glowController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: Colors.transparent,
        child: Stack(
          children: [
            // Tap anywhere outside the popup sheet to dismiss immediately (Hey Google behavior)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onClose,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  color: Colors.black.withValues(alpha: 0.45),
                ),
              ),
            ),

            // Bottom Floating Hey-Google-Style Overlay Sheet
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: Container(
                  width: double.infinity,
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.56,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131419).withValues(alpha: 0.97),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                    border: Border(
                      top: BorderSide(
                        color: Colors.white.withValues(alpha: 0.12),
                        width: 1,
                      ),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF4285F4).withValues(alpha: 0.22),
                        blurRadius: 36,
                        spreadRadius: 2,
                        offset: const Offset(0, -6),
                      ),
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.65),
                        blurRadius: 24,
                        offset: const Offset(0, -2),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Top Drag Handle
                        GestureDetector(
                          onVerticalDragEnd: (details) {
                            if ((details.primaryVelocity ?? 0) > 180) {
                              widget.onClose();
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.only(top: 10, bottom: 4),
                            child: Center(
                              child: Container(
                                width: 38,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.26),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),

                        // Compact Header
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                          child: Row(
                            children: [
                              // Gemini / Hey Google Sparkle Badge
                              Container(
                                width: 30,
                                height: 30,
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: LinearGradient(
                                    colors: [
                                      Color(0xFF4285F4),
                                      Color(0xFF9B72CB),
                                      Color(0xFFD96570),
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.auto_awesome_rounded,
                                  color: Colors.white,
                                  size: 16,
                                ),
                              ),
                              const SizedBox(width: 10),
                              const Text(
                                'آوا',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 8),
                              const ConnectionBadge(),
                              const Spacer(),
                              IconButton(
                                icon: Icon(
                                  widget.showTranscriptText
                                      ? Icons.subtitles_rounded
                                      : Icons.subtitles_off_rounded,
                                  color: Colors.white70,
                                  size: 20,
                                ),
                                tooltip: 'نمایش/مخفی کردن متن',
                                onPressed: widget.onToggleShowText,
                                visualDensity: VisualDensity.compact,
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.settings_rounded,
                                  color: Colors.white70,
                                  size: 20,
                                ),
                                tooltip: 'تنظیمات',
                                onPressed: widget.onOpenSettings,
                                visualDensity: VisualDensity.compact,
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                                tooltip: 'بستن',
                                onPressed: widget.onClose,
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ),

                        // Status label + reactive live dot
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Row(
                            children: [
                              ValueListenableBuilder<bool>(
                                valueListenable: widget.isPlayingListenable,
                                builder: (context, isPlaying, _) {
                                  final color = isPlaying
                                      ? const Color(0xFF34A853)
                                      : widget.isMuted
                                          ? const Color(0xFFEA4335)
                                          : widget.isSessionActive
                                              ? const Color(0xFF4285F4)
                                              : Colors.white54;
                                  return Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          color: color,
                                          shape: BoxShape.circle,
                                          boxShadow: [
                                            BoxShadow(
                                              color: color.withValues(alpha: 0.6),
                                              blurRadius: 8,
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        widget.statusLabel,
                                        style: TextStyle(
                                          color: Colors.white.withValues(alpha: 0.9),
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                        ),

                        // Error Banner (if any)
                        if (widget.errorMessage != null &&
                            widget.errorMessage!.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: AvaColors.red.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: AvaColors.red.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.error_outline_rounded,
                                    color: Color(0xFFFCA5A5),
                                    size: 16,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      widget.errorMessage!,
                                      style: const TextStyle(
                                        color: Color(0xFFFECACA),
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ),
                                  GestureDetector(
                                    onTap: widget.onDismissError,
                                    child: const Icon(
                                      Icons.close_rounded,
                                      color: Color(0xFFFCA5A5),
                                      size: 16,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                        // Tool Action Pills
                        ValueListenableBuilder<List<AvaToolAction>>(
                          valueListenable: widget.toolActionsListenable,
                          builder: (context, actions, _) {
                            if (actions.isEmpty) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: actions.map((a) {
                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: a.completed
                                          ? (a.success
                                              ? const Color(0xFF34A853)
                                                  .withValues(alpha: 0.18)
                                              : AvaColors.red
                                                  .withValues(alpha: 0.18))
                                          : const Color(0xFF4285F4)
                                              .withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: Colors.white.withValues(alpha: 0.12),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          a.completed
                                              ? (a.success
                                                  ? Icons.check_circle_rounded
                                                  : Icons.error_rounded)
                                              : Icons.bolt_rounded,
                                          size: 13,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          a.label,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11.5,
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

                        // Live Transcript Area (Hey Google style minimal text)
                        if (widget.showTranscriptText)
                          Flexible(
                            child: SingleChildScrollView(
                              controller: widget.scrollController,
                              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  ValueListenableBuilder<String>(
                                    valueListenable:
                                        widget.userTranscriptListenable,
                                    builder: (context, text, _) {
                                      if (text.isEmpty) {
                                        return const SizedBox.shrink();
                                      }
                                      return Padding(
                                        padding: const EdgeInsets.only(bottom: 8),
                                        child: Text(
                                          text,
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.65),
                                            fontSize: 14,
                                            height: 1.45,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                  ValueListenableBuilder<String>(
                                    valueListenable: widget.avaReplyListenable,
                                    builder: (context, text, _) {
                                      if (text.isEmpty) {
                                        return Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 6,
                                          ),
                                          child: Text(
                                            widget.isSessionActive
                                                ? 'دارم گوش می‌دم...'
                                                : 'بگو «چراغ پذیرایی رو روشن کن» یا روی میکروفون بزن',
                                            style: TextStyle(
                                              color: Colors.white
                                                  .withValues(alpha: 0.5),
                                              fontSize: 15,
                                              fontWeight: FontWeight.w400,
                                            ),
                                          ),
                                        );
                                      }
                                      return Text(
                                        text,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w500,
                                          height: 1.5,
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),

                        // Optional Collapsible Text Input
                        if (_showKeyboardInput)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: widget.textController,
                                    autofocus: true,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                    ),
                                    textInputAction: TextInputAction.send,
                                    onSubmitted: (_) => widget.onSendText(),
                                    decoration: InputDecoration(
                                      hintText: 'پیام به آوا...',
                                      hintStyle: TextStyle(
                                        color: Colors.white
                                            .withValues(alpha: 0.45),
                                      ),
                                      filled: true,
                                      fillColor:
                                          Colors.white.withValues(alpha: 0.08),
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(22),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton.filled(
                                  onPressed: widget.onSendText,
                                  style: IconButton.styleFrom(
                                    backgroundColor: const Color(0xFF4285F4),
                                  ),
                                  icon: const Icon(
                                    Icons.send_rounded,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                ),
                              ],
                            ),
                          ),

                        // Bottom Control Row (Hey Google minimalist bar)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              // Keyboard toggle
                              IconButton(
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _showKeyboardInput =
                                      !_showKeyboardInput);
                                },
                                icon: Icon(
                                  _showKeyboardInput
                                      ? Icons.keyboard_hide_rounded
                                      : Icons.keyboard_rounded,
                                  color: Colors.white70,
                                ),
                                tooltip: 'نوشتن پیام',
                              ),

                              // Local HA Controls
                              IconButton(
                                onPressed: widget.onOpenLocalHaControls,
                                icon: const Icon(
                                  Icons.tune_rounded,
                                  color: Colors.white70,
                                ),
                                tooltip: 'کنترل محلی دستگاه‌ها',
                              ),

                              // Primary Mic / Mute Glowing Button
                              GestureDetector(
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  widget.onToggleMicOrMute();
                                },
                                child: ValueListenableBuilder<bool>(
                                  valueListenable: widget.isPlayingListenable,
                                  builder: (context, isPlaying, _) {
                                    final active = widget.isSessionActive &&
                                        !widget.isMuted;
                                    return Container(
                                      width: 58,
                                      height: 58,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: LinearGradient(
                                          colors: widget.isMuted
                                              ? const [
                                                  Color(0xFFEA4335),
                                                  Color(0xFFC5221F),
                                                ]
                                              : isPlaying
                                                  ? const [
                                                      Color(0xFF34A853),
                                                      Color(0xFF4285F4),
                                                    ]
                                                  : const [
                                                      Color(0xFF4285F4),
                                                      Color(0xFF9B72CB),
                                                    ],
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: (widget.isMuted
                                                    ? const Color(0xFFEA4335)
                                                    : const Color(0xFF4285F4))
                                                .withValues(
                                                    alpha: active ? 0.55 : 0.28),
                                            blurRadius: active ? 20 : 10,
                                          ),
                                        ],
                                      ),
                                      child: Icon(
                                        widget.isMuted
                                            ? Icons.mic_off_rounded
                                            : Icons.mic_rounded,
                                        color: Colors.white,
                                        size: 28,
                                      ),
                                    );
                                  },
                                ),
                              ),

                              // End Session
                              IconButton(
                                onPressed: widget.isSessionActive
                                    ? widget.onEndSession
                                    : widget.onClose,
                                icon: Icon(
                                  widget.isSessionActive
                                      ? Icons.call_end_rounded
                                      : Icons.close_rounded,
                                  color: widget.isSessionActive
                                      ? const Color(0xFFEA4335)
                                      : Colors.white70,
                                ),
                                tooltip: 'پایان گفتگو',
                              ),
                            ],
                          ),
                        ),

                        // Iconic Hey-Google 4-color glowing bar along bottom edge
                        RepaintBoundary(
                          child: AnimatedBuilder(
                            animation: _glowController,
                            builder: (context, _) {
                              final shift = _glowController.value;
                              return Container(
                                height: 5,
                                margin: EdgeInsets.only(bottom: bottomPadding),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: const [
                                      Color(0xFF4285F4),
                                      Color(0xFFEA4335),
                                      Color(0xFFFBBC05),
                                      Color(0xFF34A853),
                                      Color(0xFF4285F4),
                                    ],
                                    begin: Alignment(-1.0 + shift * 2, 0),
                                    end: Alignment(1.0 + shift * 2, 0),
                                    tileMode: TileMode.repeated,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFF4285F4)
                                          .withValues(alpha: 0.55),
                                      blurRadius: 14,
                                      spreadRadius: 1,
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
