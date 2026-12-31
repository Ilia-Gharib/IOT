import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/security_lock_service.dart';
import '../theme/ava_colors.dart';
import '../theme/ava_theme.dart';

enum AppLockMode {
  unlock,
  setup,
}

/// Mandatory AVA App Lock Screen (PIN + Biometrics).
/// Matches Stitch `#ava-lock-screen`:
/// - Deep obsidian `#090A0D` background with subtle top `#FF8A00` glow
/// - AVA orange shield emblem + 4 animated PIN dots + shake feedback
/// - Tactile 3×4 circular numpad (Persian digits `۱–۹`/`۰`, Backspace left, Biometric right)
class AppLockScreen extends StatefulWidget {
  final AppLockMode mode;
  final VoidCallback onUnlocked;
  final String? titleOverride;
  final String? subtitleOverride;
  final bool canCancel;

  const AppLockScreen({
    super.key,
    required this.mode,
    required this.onUnlocked,
    this.titleOverride,
    this.subtitleOverride,
    this.canCancel = false,
  });

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen>
    with SingleTickerProviderStateMixin {
  static const List<({String digit, String label})> _digits = [
    (digit: '1', label: '۱'),
    (digit: '2', label: '۲'),
    (digit: '3', label: '۳'),
    (digit: '4', label: '۴'),
    (digit: '5', label: '۵'),
    (digit: '6', label: '۶'),
    (digit: '7', label: '۷'),
    (digit: '8', label: '۸'),
    (digit: '9', label: '۹'),
  ];

  final SecurityLockService _lock = SecurityLockService.instance;
  late final AnimationController _shakeCtrl;

  String _entered = '';
  String? _firstSetupPin;
  String? _errorText;
  bool _biometricAvailable = false;
  bool _biometricEnabled = false;
  bool _busy = false;
  int _cooldownSeconds = 0;
  Timer? _cooldownTimer;

  bool get _isSetup => widget.mode == AppLockMode.setup;
  bool get _isConfirmStep => _isSetup && _firstSetupPin != null;

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    if (_isSetup) return;
    final state = await _lock.loadState();
    final canBio = await _lock.canUseBiometrics();
    final remaining = await _lock.getRemainingCooldown();
    if (!mounted) return;
    setState(() {
      _biometricEnabled = state.biometricEnabled;
      _biometricAvailable = canBio;
    });
    if (remaining > Duration.zero) {
      _startCooldown(remaining.inSeconds);
    } else if (_biometricEnabled && _biometricAvailable) {
      _triggerBiometric();
    }
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _shakeCtrl.dispose();
    super.dispose();
  }

  void _startCooldown(int seconds) {
    _cooldownTimer?.cancel();
    setState(() {
      _cooldownSeconds = seconds;
      _errorText = 'تلاش بیش از حد؛ $seconds ثانیه صبر کنید';
    });
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() {
          _cooldownSeconds = 0;
          _errorText = null;
        });
      } else {
        setState(() {
          _cooldownSeconds -= 1;
          _errorText = 'تلاش بیش از حد؛ $_cooldownSeconds ثانیه صبر کنید';
        });
      }
    });
  }

  void _playError(String message) {
    HapticFeedback.heavyImpact();
    setState(() {
      _errorText = message;
    });
    _shakeCtrl.forward(from: 0.0);
    Future<void>.delayed(const Duration(milliseconds: 420), () {
      if (mounted) {
        setState(() => _entered = '');
      }
    });
  }

  Future<void> _onDigitTap(String digit) async {
    if (_busy || _cooldownSeconds > 0 || _entered.length >= 4) return;
    HapticFeedback.selectionClick();
    final next = _entered + digit;
    setState(() {
      _entered = next;
      if (_cooldownSeconds == 0) _errorText = null;
    });

    if (next.length < 4) return;

    if (_isSetup) {
      await _handleSetupPin(next);
    } else {
      await _handleUnlockPin(next);
    }
  }

  Future<void> _handleSetupPin(String pin) async {
    if (!_isConfirmStep) {
      await Future<void>.delayed(const Duration(milliseconds: 140));
      if (!mounted) return;
      setState(() {
        _firstSetupPin = pin;
        _entered = '';
        _errorText = null;
      });
      return;
    }

    if (pin != _firstSetupPin) {
      _firstSetupPin = null;
      _playError('رمزهای وارد شده مطابقت ندارند؛ دوباره تلاش کنید');
      return;
    }

    setState(() => _busy = true);
    try {
      await _lock.setPin(pin);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      widget.onUnlocked();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleUnlockPin(String pin) async {
    setState(() => _busy = true);
    try {
      final result = await _lock.verifyPin(pin);
      if (!mounted) return;
      if (result.success) {
        HapticFeedback.mediumImpact();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (!mounted) return;
        widget.onUnlocked();
      } else if (result.cooldown > Duration.zero) {
        _startCooldown(result.cooldown.inSeconds);
        _shakeCtrl.forward(from: 0.0);
        setState(() => _entered = '');
      } else {
        _playError('رمز عبور اشتباه است');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _onBackspace() {
    if (_busy || _entered.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _entered = _entered.substring(0, _entered.length - 1);
      if (_cooldownSeconds == 0) _errorText = null;
    });
  }

  Future<void> _triggerBiometric() async {
    if (_busy || _isSetup || !_biometricEnabled || !_biometricAvailable) return;
    final ok = await _lock.authenticateWithBiometrics(
      reason: widget.subtitleOverride ??
          'برای ورود به خانه هوشمند آوا، اثر انگشت خود را لمس کنید.',
    );
    if (!mounted) return;
    if (ok) {
      HapticFeedback.mediumImpact();
      widget.onUnlocked();
    }
  }

  @override
  Widget build(BuildContext context) {
    final String heading = widget.titleOverride ??
        (_isSetup
            ? (_isConfirmStep ? 'تأیید رمز عبور' : 'تنظیم رمز عبور جدید')
            : 'ورود به آوا');

    final String subtitle = widget.subtitleOverride ??
        (_isSetup
            ? (_isConfirmStep
                ? 'رمز ۴ رقمی را دوباره وارد کنید'
                : 'یک رمز ۴ رقمی برای قفل برنامه انتخاب کنید')
            : 'رمز عبور یا اثر انگشت خود را وارد کنید');

    final bool bioActive =
        !_isSetup && _biometricEnabled && _biometricAvailable;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF090A0D),
        body: Stack(
          children: [
            // Subtle top ambient orange glow
            Positioned(
              top: -96,
              left: 0,
              right: 0,
              child: Center(
                child: IgnorePointer(
                  child: Container(
                    width: 320,
                    height: 240,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          AvaColors.orange.withValues(alpha: 0.24),
                          const Color(0x00090A0D),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            SafeArea(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                child: Column(
                  children: [
                    // Optional cancel button for sensitive action gates / setup
                    Align(
                      alignment: Alignment.centerRight,
                      child: widget.canCancel
                          ? IconButton(
                              onPressed: () =>
                                  Navigator.of(context).maybePop(false),
                              icon: const Icon(
                                Icons.close_rounded,
                                color: AvaColors.textSecondary,
                              ),
                              tooltip: 'انصراف',
                            )
                          : const SizedBox(height: 40),
                    ),

                    const SizedBox(height: 8),

                    // Top Emblem & Prompt
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFFFF9F1C), Color(0xFFFF6A00)],
                        ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.22),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: AvaColors.orange.withValues(alpha: 0.36),
                            blurRadius: 30,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Icon(
                        _isSetup
                            ? Icons.pin_rounded
                            : Icons.shield_outlined,
                        color: Colors.black,
                        size: 34,
                      ),
                    ),

                    const SizedBox(height: 20),

                    Text(
                      heading,
                      style: const TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AvaColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: AvaColors.textSecondary,
                      ),
                    ),

                    const SizedBox(height: 28),

                    // 4-Digit Animated PIN Dots with Shake
                    AnimatedBuilder(
                      animation: _shakeCtrl,
                      builder: (context, child) {
                        final double t = _shakeCtrl.value;
                        final double dx = t == 0 || t == 1
                            ? 0
                            : (t < 0.25
                                ? -10 * (t / 0.25)
                                : t < 0.5
                                    ? -10 + 20 * ((t - 0.25) / 0.25)
                                    : t < 0.75
                                        ? 10 - 16 * ((t - 0.5) / 0.25)
                                        : -6 + 6 * ((t - 0.75) / 0.25));
                        return Transform.translate(
                          offset: Offset(dx, 0),
                          child: child,
                        );
                      },
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(4, (idx) {
                          final bool filled = idx < _entered.length;
                          final bool isErr = _errorText != null &&
                              _cooldownSeconds == 0 &&
                              _entered.length == 4;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            margin: const EdgeInsets.symmetric(horizontal: 9),
                            width: filled ? 15 : 14,
                            height: filled ? 15 : 14,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isErr
                                  ? AvaColors.red
                                  : filled
                                      ? AvaColors.orange
                                      : Colors.white.withValues(alpha: 0.04),
                              border: Border.all(
                                color: isErr
                                    ? AvaColors.red
                                    : filled
                                        ? AvaColors.orange
                                        : Colors.white.withValues(alpha: 0.25),
                                width: 1.5,
                              ),
                              boxShadow: filled
                                  ? [
                                      BoxShadow(
                                        color: (isErr
                                                ? AvaColors.red
                                                : AvaColors.orange)
                                            .withValues(alpha: 0.7),
                                        blurRadius: 14,
                                      ),
                                    ]
                                  : null,
                            ),
                          );
                        }),
                      ),
                    ),

                    const SizedBox(height: 12),

                    SizedBox(
                      height: 22,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 150),
                        opacity: _errorText != null ? 1 : 0,
                        child: Text(
                          _errorText ?? '',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: AvaColors.red,
                            fontFeatures: AvaTheme.tabularNumbers,
                          ),
                        ),
                      ),
                    ),

                    const Spacer(),

                    // Tactile 3x4 Numeric Keypad (LTR layout)
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 272),
                        child: Column(
                          children: [
                            for (int row = 0; row < 3; row++) ...[
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  for (int col = 0; col < 3; col++)
                                    _KeypadCircle(
                                      label: _digits[row * 3 + col].label,
                                      disabled: _cooldownSeconds > 0,
                                      onTap: () => _onDigitTap(
                                        _digits[row * 3 + col].digit,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 16),
                            ],
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _ActionCircle(
                                  icon: Icons.backspace_outlined,
                                  tooltip: 'پاک کردن',
                                  onTap: _onBackspace,
                                ),
                                _KeypadCircle(
                                  label: '۰',
                                  disabled: _cooldownSeconds > 0,
                                  onTap: () => _onDigitTap('0'),
                                ),
                                _ActionCircle(
                                  icon: Icons.fingerprint_rounded,
                                  tooltip: 'ورود با اثر انگشت',
                                  highlighted: bioActive,
                                  disabled: !bioActive,
                                  onTap: _triggerBiometric,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),

                    const Spacer(),

                    Text(
                      'امنیت خانه هوشمند آوا',
                      style: TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 11,
                        color: AvaColors.textSecondary.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KeypadCircle extends StatelessWidget {
  final String label;
  final bool disabled;
  final VoidCallback onTap;

  const _KeypadCircle({
    required this.label,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(999),
        splashColor: AvaColors.orange.withValues(alpha: 0.2),
        highlightColor: Colors.white.withValues(alpha: 0.1),
        child: Container(
          width: 68,
          height: 68,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: disabled ? 0.03 : 0.06),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 24,
              fontWeight: FontWeight.w600,
              color: disabled
                  ? AvaColors.textMuted
                  : AvaColors.textPrimary,
              fontFeatures: AvaTheme.tabularNumbers,
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionCircle extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool highlighted;
  final bool disabled;
  final VoidCallback onTap;

  const _ActionCircle({
    required this.icon,
    required this.tooltip,
    this.highlighted = false,
    this.disabled = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: disabled ? null : onTap,
          borderRadius: BorderRadius.circular(999),
          splashColor: AvaColors.orange.withValues(alpha: 0.2),
          child: Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: highlighted
                  ? AvaColors.orange.withValues(alpha: 0.15)
                  : Colors.white.withValues(alpha: 0.04),
              border: Border.all(
                color: highlighted
                    ? AvaColors.orange.withValues(alpha: 0.48)
                    : Colors.white.withValues(alpha: 0.06),
              ),
              boxShadow: highlighted
                  ? [
                      BoxShadow(
                        color: AvaColors.orange.withValues(alpha: 0.26),
                        blurRadius: 22,
                      ),
                    ]
                  : null,
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: highlighted ? 28 : 22,
              color: highlighted
                  ? AvaColors.orange
                  : (disabled
                      ? Colors.white.withValues(alpha: 0.22)
                      : AvaColors.textSecondary),
            ),
          ),
        ),
      ),
    );
  }
}
