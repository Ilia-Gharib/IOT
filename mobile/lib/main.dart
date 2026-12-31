import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'models/auth_user.dart';
import 'screens/app_lock_screen.dart';
import 'screens/login_screen.dart';
import 'screens/main_screen.dart';
import 'services/connection_service.dart';
import 'services/security_lock_service.dart';
import 'services/storage_service.dart';
import 'theme/ava_theme.dart';

Future<void> main() async {
  await runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      debugPrint('[FlutterError] ${details.exceptionAsString()}');
    };

    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      debugPrint('[PlatformDispatcherError] $error\n$stack');
      return true;
    };

    try {
      // آغاز پایش وضعیت اتصال به سرور محلی و راه‌دور
      ConnectionService().startMonitoring();
    } catch (e) {
      debugPrint('[Main] ConnectionService startMonitoring warning: $e');
    }

    AuthUser? savedUser;
    String? savedToken;
    bool pinEnabled = false;
    try {
      savedUser = await StorageService.getUser();
      savedToken = await StorageService.getToken();
      pinEnabled = await SecurityLockService.instance.isPinEnabled();
    } catch (e) {
      debugPrint('[Main] Failed reading cached auth/lock state: $e');
    }

    final bool isLoggedIn =
        savedUser != null && savedToken != null && savedToken.isNotEmpty;
    runApp(
      AvaApp(
        initialUser: isLoggedIn ? savedUser : null,
        initialPinLocked: isLoggedIn && pinEnabled,
      ),
    );
  }, (Object error, StackTrace stack) {
    debugPrint('[UncaughtZoneError] $error\n$stack');
  });
}

class AvaApp extends StatelessWidget {
  final AuthUser? initialUser;
  final bool initialPinLocked;

  const AvaApp({
    super.key,
    this.initialUser,
    this.initialPinLocked = false,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'دستیار صوتی آوا',
      debugShowCheckedModeBanner: false,
      locale: const Locale('fa', 'IR'),
      supportedLocales: const [
        Locale('fa', 'IR'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AvaTheme.dark(),
      home: initialUser != null
          ? _AppLockGate(
              initiallyLocked: initialPinLocked,
              child: MainScreen(user: initialUser!),
            )
          : const LoginScreen(),
    );
  }
}

/// Shows [AppLockScreen] only when a user has enabled PIN lock in Settings,
/// and re-locks on app resume according to their configured [AutoLockDelay].
class _AppLockGate extends StatefulWidget {
  final bool initiallyLocked;
  final Widget child;

  const _AppLockGate({
    required this.initiallyLocked,
    required this.child,
  });

  @override
  State<_AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<_AppLockGate>
    with WidgetsBindingObserver {
  late bool _locked;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    _locked = widget.initiallyLocked;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _pausedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      _checkRelockOnResume();
    }
  }

  Future<void> _checkRelockOnResume() async {
    final DateTime? pausedAt = _pausedAt;
    _pausedAt = null;
    if (pausedAt == null || _locked) return;

    final lockState = await SecurityLockService.instance.loadState();
    if (!lockState.isPinEnabled) return;

    final elapsed = DateTime.now().difference(pausedAt);
    if (elapsed >= lockState.autoLockDelay.duration && mounted) {
      setState(() => _locked = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_locked)
          Positioned.fill(
            child: AppLockScreen(
              mode: AppLockMode.unlock,
              onUnlocked: () => setState(() => _locked = false),
            ),
          ),
      ],
    );
  }
}
