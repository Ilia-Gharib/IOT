import 'package:flutter/material.dart';
import '../models/auth_user.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../theme/ava_colors.dart';
import '../theme/ava_theme.dart';
import '../widgets/ava/ava_bottom_sheet.dart';
import '../widgets/connection_badge.dart';
import 'main_screen.dart';
import 'settings_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  // Login Controllers
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();

  // Registration Controllers
  final _fullNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _registerEmailController = TextEditingController();
  final _registerPasswordController = TextEditingController();
  final _floorCodeController = TextEditingController();

  final _api = ApiService();

  bool _isRegisterMode = false;
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _obscureRegisterPassword = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    final lastUser = await StorageService.getLastUsername();
    if (mounted) {
      _usernameController.text = lastUser;
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _fullNameController.dispose();
    _phoneController.dispose();
    _registerEmailController.dispose();
    _registerPasswordController.dispose();
    _floorCodeController.dispose();
    super.dispose();
  }

  Future<void> _handleLogin({String? overrideUser, String? overridePass}) async {
    final u = overrideUser ?? _usernameController.text.trim();
    final p = overridePass ?? _passwordController.text;

    if (u.isEmpty || p.isEmpty) {
      setState(() {
        _errorMessage = 'لطفاً نام کاربری و رمز عبور را وارد کنید.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final AuthUser user = await _api.login(u, p);
      await StorageService.saveAuth(user);

      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => MainScreen(user: user)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _handleRegister() async {
    final fullName = _fullNameController.text.trim();
    final phone = _phoneController.text.trim();
    final email = _registerEmailController.text.trim();
    final password = _registerPasswordController.text;
    final floorCode = _floorCodeController.text.trim();

    if (fullName.isEmpty) {
      setState(() => _errorMessage = 'لطفاً نام و نام خانوادگی را وارد کنید.');
      return;
    }
    if (fullName.length < 3) {
      setState(
        () => _errorMessage = 'نام و نام خانوادگی باید حداقل ۳ کاراکتر باشد.',
      );
      return;
    }
    if (phone.isEmpty) {
      setState(() => _errorMessage = 'لطفاً شماره موبایل را وارد کنید.');
      return;
    }
    if (phone.length < 10) {
      setState(
        () => _errorMessage =
            'شماره موبایل وارد شده معتبر نیست (حداقل ۱۰ رقم).',
      );
      return;
    }
    if (email.isEmpty) {
      setState(() => _errorMessage = 'لطفاً آدرس ایمیل را وارد کنید.');
      return;
    }
    if (!email.contains('@') || !email.contains('.')) {
      setState(() => _errorMessage = 'فرمت آدرس ایمیل نامعتبر است.');
      return;
    }
    if (password.isEmpty) {
      setState(() => _errorMessage = 'لطفاً رمز عبور را وارد کنید.');
      return;
    }
    if (password.length < 6) {
      setState(() => _errorMessage = 'رمز عبور باید حداقل ۶ کاراکتر باشد.');
      return;
    }
    if (floorCode.isEmpty) {
      setState(
        () => _errorMessage = 'لطفاً کد اختصاصی طبقه/واحد را وارد کنید.',
      );
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final AuthUser user = await _api.registerResident(
        fullName: fullName,
        phone: phone,
        email: email,
        password: password,
        floorCode: floorCode,
      );

      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => MainScreen(user: user)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _openServerQuickSheet() {
    AvaBottomSheet.show<void>(
      context: context,
      title: 'تنظیمات اتصال و سرور',
      subtitle: 'مدیریت آدرس گیت‌وی محلی، ابری و تست پینگ',
      builder: (sheetCtx) => _QuickServerSheet(
        onOpenFullSettings: () {
          Navigator.of(sheetCtx).pop();
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SettingsScreen()),
          );
        },
      ),
    );
  }

  InputDecoration _avaInputDecoration({
    required String label,
    String? hint,
    String? helper,
    required IconData prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      labelStyle: const TextStyle(
        fontFamily: AvaTheme.fontFamily,
        color: AvaColors.textSecondary,
        fontSize: 13,
      ),
      hintStyle: const TextStyle(
        fontFamily: AvaTheme.fontFamily,
        color: AvaColors.textMuted,
        fontSize: 12.5,
      ),
      helperStyle: const TextStyle(
        fontFamily: AvaTheme.fontFamily,
        color: AvaColors.cyan,
        fontSize: 11,
      ),
      prefixIcon: Icon(prefixIcon, color: AvaColors.textSecondary, size: 20),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: AvaColors.surfaceDim,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AvaColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AvaColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AvaColors.orange, width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AvaColors.background,
        body: Stack(
          children: [
            // Subtle ambient Obsidian + Orange glow
            Positioned(
              top: -110,
              left: 0,
              right: 0,
              child: Center(
                child: IgnorePointer(
                  child: Container(
                    width: 360,
                    height: 260,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          AvaColors.orange.withValues(alpha: 0.22),
                          const Color(0x000D0F12),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Top bar: Connection Badge + Quick Server Sheet button
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const ConnectionBadge(),
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: _openServerQuickSheet,
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: AvaColors.surface,
                                    borderRadius: BorderRadius.circular(12),
                                    border:
                                        Border.all(color: AvaColors.border),
                                  ),
                                  child: const Icon(
                                    Icons.tune_rounded,
                                    color: AvaColors.textSecondary,
                                    size: 20,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 26),

                        // AVA Brand Emblem
                        Center(
                          child: Container(
                            width: 78,
                            height: 78,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(24),
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  AvaColors.orangeLight,
                                  AvaColors.orange,
                                  AvaColors.orangeAmber,
                                ],
                              ),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.22),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color:
                                      AvaColors.orange.withValues(alpha: 0.34),
                                  blurRadius: 34,
                                  offset: const Offset(0, 12),
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.graphic_eq_rounded,
                              size: 40,
                              color: Colors.black,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'خانه هوشمند آوا',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            color: AvaColors.textPrimary,
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'کنترل هوشمند، ایمن و صوتی ساختمان شما',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            color: AvaColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),

                        const SizedBox(height: 24),

                        // Main Glass Card Container
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: AvaColors.surface,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: AvaColors.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Segmented Tabs: Login / Register
                              Container(
                                height: 46,
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: AvaColors.surfaceDim,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: AvaColors.borderSubtle,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: _ModeTabButton(
                                        label: 'ورود',
                                        icon: Icons.login_rounded,
                                        selected: !_isRegisterMode,
                                        onTap: _isLoading
                                            ? null
                                            : () {
                                                if (_isRegisterMode) {
                                                  setState(() {
                                                    _isRegisterMode = false;
                                                    _errorMessage = null;
                                                  });
                                                }
                                              },
                                      ),
                                    ),
                                    Expanded(
                                      child: _ModeTabButton(
                                        label: 'ثبت‌نام ساکن',
                                        icon: Icons.person_add_alt_1_rounded,
                                        selected: _isRegisterMode,
                                        onTap: _isLoading
                                            ? null
                                            : () {
                                                if (!_isRegisterMode) {
                                                  setState(() {
                                                    _isRegisterMode = true;
                                                    _errorMessage = null;
                                                  });
                                                }
                                              },
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              const SizedBox(height: 18),

                              // Error Banner
                              if (_errorMessage != null) ...[
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color:
                                        AvaColors.red.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: AvaColors.red
                                          .withValues(alpha: 0.35),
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
                                          _errorMessage!,
                                          style: const TextStyle(
                                            fontFamily: AvaTheme.fontFamily,
                                            color: AvaColors.red,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 14),
                              ],

                              // Animated Form Switch
                              AnimatedCrossFade(
                                duration: const Duration(milliseconds: 220),
                                crossFadeState: _isRegisterMode
                                    ? CrossFadeState.showSecond
                                    : CrossFadeState.showFirst,
                                firstChild: _buildLoginForm(),
                                secondChild: _buildRegisterForm(),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          'AVA Smart Home • نسخه اندروید',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: AvaTheme.fontFamily,
                            fontSize: 11,
                            color: AvaColors.textMuted.withValues(alpha: 0.9),
                            fontFeatures: AvaTheme.tabularNumbers,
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

  Widget _buildLoginForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _usernameController,
          style: const TextStyle(
            fontFamily: AvaTheme.fontFamily,
            color: AvaColors.textPrimary,
            fontSize: 14,
          ),
          textInputAction: TextInputAction.next,
          decoration: _avaInputDecoration(
            label: 'نام کاربری یا ایمیل',
            prefixIcon: Icons.person_outline_rounded,
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _passwordController,
          obscureText: _obscurePassword,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleLogin(),
          style: const TextStyle(
            fontFamily: AvaTheme.fontFamily,
            color: AvaColors.textPrimary,
            fontSize: 14,
          ),
          decoration: _avaInputDecoration(
            label: 'رمز عبور',
            prefixIcon: Icons.lock_outline_rounded,
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                color: AvaColors.textSecondary,
                size: 20,
              ),
              onPressed: () {
                setState(() => _obscurePassword = !_obscurePassword);
              },
            ),
          ),
        ),
        const SizedBox(height: 22),
        _PrimaryOrangeButton(
          label: 'ورود به سامانه',
          isLoading: _isLoading,
          onPressed: () => _handleLogin(),
        ),
      ],
    );
  }

  Widget _buildRegisterForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _fullNameController,
          style: const TextStyle(
            fontFamily: AvaTheme.fontFamily,
            color: AvaColors.textPrimary,
            fontSize: 14,
          ),
          textInputAction: TextInputAction.next,
          decoration: _avaInputDecoration(
            label: 'نام و نام خانوادگی',
            hint: 'مثلاً علی رضایی',
            prefixIcon: Icons.badge_outlined,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _phoneController,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          style: const TextStyle(
            fontFamily: AvaTheme.fontFamily,
            color: AvaColors.textPrimary,
            fontSize: 14,
            fontFeatures: AvaTheme.tabularNumbers,
          ),
          decoration: _avaInputDecoration(
            label: 'شماره موبایل',
            hint: '۰۹۱۲۳۴۵۶۷۸۹',
            prefixIcon: Icons.phone_android_outlined,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _registerEmailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          style: const TextStyle(
            fontFamily: AvaTheme.fontFamily,
            color: AvaColors.textPrimary,
            fontSize: 14,
          ),
          decoration: _avaInputDecoration(
            label: 'ایمیل',
            hint: 'resident@building.local',
            prefixIcon: Icons.email_outlined,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _registerPasswordController,
          obscureText: _obscureRegisterPassword,
          textInputAction: TextInputAction.next,
          style: const TextStyle(
            fontFamily: AvaTheme.fontFamily,
            color: AvaColors.textPrimary,
            fontSize: 14,
          ),
          decoration: _avaInputDecoration(
            label: 'رمز عبور',
            hint: 'حداقل ۶ کاراکتر',
            prefixIcon: Icons.lock_outline_rounded,
            suffixIcon: IconButton(
              icon: Icon(
                _obscureRegisterPassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                color: AvaColors.textSecondary,
                size: 20,
              ),
              onPressed: () {
                setState(
                  () => _obscureRegisterPassword = !_obscureRegisterPassword,
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _floorCodeController,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleRegister(),
          style: const TextStyle(
            fontFamily: AvaTheme.fontFamily,
            color: AvaColors.textPrimary,
            fontSize: 14,
            letterSpacing: 0.8,
            fontFeatures: AvaTheme.tabularNumbers,
          ),
          decoration: _avaInputDecoration(
            label: 'کد اختصاصی طبقه',
            hint: 'مثلاً FL1-402',
            helper: 'کد اختصاصی واحد خود را وارد کنید',
            prefixIcon: Icons.vpn_key_outlined,
          ),
        ),
        const SizedBox(height: 20),
        _PrimaryOrangeButton(
          label: 'ثبت‌نام و ورود به سامانه',
          isLoading: _isLoading,
          onPressed: _handleRegister,
        ),
      ],
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  const _ModeTabButton({
    required this.label,
    required this.icon,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected ? AvaColors.orange : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected ? Colors.black : AvaColors.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.black : AvaColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PrimaryOrangeButton extends StatelessWidget {
  final String label;
  final bool isLoading;
  final VoidCallback onPressed;

  const _PrimaryOrangeButton({
    required this.label,
    required this.isLoading,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 50,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: isLoading ? null : AvaColors.activeOrangeGradient,
        color: isLoading ? AvaColors.surfaceElevated : null,
        boxShadow: isLoading
            ? null
            : [
                BoxShadow(
                  color: AvaColors.orange.withValues(alpha: 0.3),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: isLoading ? null : onPressed,
          borderRadius: BorderRadius.circular(14),
          child: Center(
            child: isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: AvaColors.orange,
                    ),
                  )
                : Text(
                    label,
                    style: const TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.black,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _QuickServerSheet extends StatefulWidget {
  final VoidCallback onOpenFullSettings;

  const _QuickServerSheet({required this.onOpenFullSettings});

  @override
  State<_QuickServerSheet> createState() => _QuickServerSheetState();
}

class _QuickServerSheetState extends State<_QuickServerSheet> {
  final _localCtrl = TextEditingController();
  final _remoteCtrl = TextEditingController();
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final local = await StorageService.getLocalUrl();
    final remote = await StorageService.getRemoteUrl();
    if (!mounted) return;
    _localCtrl.text = local;
    _remoteCtrl.text = remote;
    setState(() => _loading = false);
  }

  @override
  void dispose() {
    _localCtrl.dispose();
    _remoteCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await StorageService.setLocalUrl(_localCtrl.text);
      await StorageService.setRemoteUrl(_remoteCtrl.text);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('آدرس‌های سرور ذخیره شدند.')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: CircularProgressIndicator(color: AvaColors.orange),
        ),
      );
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _localCtrl,
            textDirection: TextDirection.ltr,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              color: AvaColors.textPrimary,
              fontSize: 13,
              fontFeatures: AvaTheme.tabularNumbers,
            ),
            decoration: InputDecoration(
              labelText: 'آدرس سرور محلی (LAN)',
              labelStyle: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                color: AvaColors.textSecondary,
                fontSize: 12.5,
              ),
              prefixIcon: const Icon(
                Icons.wifi_rounded,
                color: AvaColors.textSecondary,
                size: 18,
              ),
              filled: true,
              fillColor: AvaColors.surfaceDim,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AvaColors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AvaColors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide:
                    const BorderSide(color: AvaColors.orange, width: 1.4),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _remoteCtrl,
            textDirection: TextDirection.ltr,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              color: AvaColors.textPrimary,
              fontSize: 13,
              fontFeatures: AvaTheme.tabularNumbers,
            ),
            decoration: InputDecoration(
              labelText: 'آدرس تانل ابری (Remote)',
              labelStyle: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                color: AvaColors.textSecondary,
                fontSize: 12.5,
              ),
              prefixIcon: const Icon(
                Icons.cloud_outlined,
                color: AvaColors.textSecondary,
                size: 18,
              ),
              filled: true,
              fillColor: AvaColors.surfaceDim,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AvaColors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AvaColors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide:
                    const BorderSide(color: AvaColors.orange, width: 1.4),
              ),
            ),
          ),
          const SizedBox(height: 18),
          _PrimaryOrangeButton(
            label: 'ذخیره آدرس‌ها',
            isLoading: _saving,
            onPressed: _save,
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: widget.onOpenFullSettings,
            icon: const Icon(Icons.settings_outlined, size: 18),
            label: const Text('تنظیمات کامل و تست پینگ'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AvaColors.textPrimary,
              side: const BorderSide(color: AvaColors.border),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
