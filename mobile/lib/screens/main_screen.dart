import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../models/auth_user.dart';
import '../services/api_service.dart';
import '../services/connection_service.dart';
import '../services/gemini_live_service.dart';
import '../services/native_audio_bridge.dart';
import '../services/storage_service.dart';
import '../services/unified_audio_service.dart';
import '../widgets/connection_badge.dart';
import '../widgets/live_aura_wave.dart';
import 'login_screen.dart';
import 'settings_screen.dart';

class MainScreen extends StatefulWidget {
  final AuthUser user;

  const MainScreen({super.key, required this.user});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  final _audio = UnifiedAudioService();
  final _native = NativeAudioBridge();
  final _live = GeminiLiveService();
  final _conn = ConnectionService();
  final _api = ApiService();
  final _textController = TextEditingController();
  final _scrollController = ScrollController();
  final ValueNotifier<double> _micAmplitudeDb = ValueNotifier<double>(-60.0);

  late AuthUser _currentUser = widget.user;
  bool _isHandlingAuthExpiry = false;

  bool _isSessionActive = false;
  bool _isSessionTransitioning = false;
  bool _isConnecting = false;
  bool _isMuted = false;
  bool _turnComplete = true;
  bool _wakeWordEnabled = true;
  bool _showTranscriptText = true;
  bool _startedViaWakeWord = false;
  int _loudPlaybackFrames = 0;
  double _ambientNoiseDb = -52.0;
  DateTime? _chimeMuteUntil;
  Timer? _silenceReturnTimer;

  String _statusLabel = 'آماده گفتگو';
  final ValueNotifier<String> _userTranscriptNotifier = ValueNotifier<String>('');
  final ValueNotifier<String> _avaReplyNotifier = ValueNotifier<String>('');
  String? _errorMessage;
  bool _scrollScheduled = false;

  static final RegExp _leadingPunctRegex = RegExp(r'^[،.!?؟:;,\)]');

  final List<String> _inputTranscriptParts = [];
  final List<String> _outputTranscriptParts = [];

  StreamSubscription<LiveEvent>? _liveSub;
  StreamSubscription<String>? _wakeDetectedSub;
  StreamSubscription<String>? _wakeErrorSub;

  static const double _bargeInThresholdDb = -16.0;
  static const Duration _silenceAutoReturnDuration = Duration(seconds: 10);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _conn.startMonitoring();

    _native.isPlayingNotifier.addListener(_onNativePlaybackChanged);
    _native.underrunCountNotifier.addListener(_onNativeUnderrunChanged);
    _native.showTextNotifier.addListener(_onNativeShowTextChanged);
    StorageService.wakeWordEnabledNotifier.addListener(_onWakeWordSettingChanged);
    StorageService.showTranscriptTextNotifier.addListener(_onStorageShowTextChanged);

    _liveSub = _live.events.listen(_handleLiveEvent);
    _wakeDetectedSub = _native.onWakeWordDetected.listen(_onWakeWordDetected);
    _wakeErrorSub = _native.onWakeWordError.listen((msg) {
      if (!mounted) return;
      setState(() => _errorMessage = msg);
    });

    _initWakeWordState();
    _initShowTextState();
    unawaited(_verifySessionInBackground());
  }

  Future<void> _verifySessionInBackground() async {
    final validUser = await _api.validateOrRefreshSession(_currentUser);
    if (!mounted) return;
    if (validUser != null) {
      _currentUser = validUser;
    } else {
      await _handleAuthExpiredAndLogout();
    }
  }

  Future<bool> _tryRefreshAuthBeforeLogout() async {
    final refreshed = await _api.tryRefreshToken(_currentUser.token);
    if (refreshed != null && mounted) {
      setState(() {
        _currentUser = refreshed;
      });
      return true;
    }
    return false;
  }

  Future<void> _handleAuthExpiredAndLogout() async {
    if (_isHandlingAuthExpiry || !mounted) return;
    _isHandlingAuthExpiry = true;
    await _closeLiveSessionAndDisarm();
    await StorageService.clearAuth();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Directionality(
          textDirection: TextDirection.rtl,
          child: Text('نشست کاربری شما منقضی شده است. لطفاً دوباره وارد شوید.'),
        ),
        backgroundColor: Color(0xFFEF4444),
      ),
    );
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _native.setUiForeground(false);
      _pauseForegroundSessionKeepWake(restartWakeIfStopped: false);
    } else if (state == AppLifecycleState.detached) {
      _native.setUiForeground(false);
      _pauseForegroundSessionKeepWake(restartWakeIfStopped: false);
    } else if (state == AppLifecycleState.resumed) {
      _native.setUiForeground(true);
      unawaited(_conn.checkConnection());
      unawaited(_initShowTextState());
      if (_wakeWordEnabled && !_isSessionActive) {
        _armWakeWord();
      }
    }
  }

  Future<void> _initShowTextState() async {
    final show = await StorageService.getShowTranscriptText();
    if (mounted) {
      setState(() => _showTranscriptText = show);
    }
    await _native.syncOverlayTextVisibility(show);
  }

  void _onNativeShowTextChanged() {
    final show = _native.showTextNotifier.value;
    unawaited(StorageService.setShowTranscriptText(show));
    if (mounted && _showTranscriptText != show) {
      setState(() => _showTranscriptText = show);
    }
  }

  void _onStorageShowTextChanged() {
    final show = StorageService.showTranscriptTextNotifier.value;
    unawaited(_native.syncOverlayTextVisibility(show));
    if (mounted && _showTranscriptText != show) {
      setState(() => _showTranscriptText = show);
    }
  }

  Future<void> _toggleShowTranscriptText(bool value) async {
    setState(() => _showTranscriptText = value);
    await StorageService.setShowTranscriptText(value);
    await _native.syncOverlayTextVisibility(value);
  }

  Future<void> _pauseForegroundSessionKeepWake({bool restartWakeIfStopped = true}) async {
    _clearSilenceReturnTimer();
    await _audio.stop();
    await _native.interruptAndFlush();
    await _live.disconnect();
    if (mounted) {
      setState(() {
        _isSessionActive = false;
        _startedViaWakeWord = false;
        _isConnecting = false;
        _isMuted = false;
        _micAmplitudeDb.value = -60.0;
        _statusLabel = _wakeWordEnabled ? 'گوش‌به‌زنگ «هی آوا»...' : 'آماده گفتگو';
      });
    }
    if (_wakeWordEnabled && restartWakeIfStopped) {
      await _native.startWakeWord();
    }
  }

  Future<void> _initWakeWordState() async {
    final enabled = await StorageService.getWakeWordEnabled();
    if (!mounted) return;
    setState(() {
      _wakeWordEnabled = enabled;
    });
    if (!enabled) {
      await _native.stopWakeWord();
      return;
    }
    final hasPerm = await _audio.checkAndRequestPermission();
    if (hasPerm && mounted && !_isSessionActive) {
      await _armWakeWord();
    }
  }

  void _onWakeWordSettingChanged() {
    if (!mounted) return;
    final enabled = StorageService.wakeWordEnabledNotifier.value;
    if (_wakeWordEnabled == enabled) return;
    setState(() {
      _wakeWordEnabled = enabled;
    });
    if (enabled) {
      if (!_isSessionActive) {
        _armWakeWord();
      }
    } else {
      _native.stopWakeWord();
    }
  }

  void _onNativeUnderrunChanged() {
    final total = _native.underrunCountNotifier.value;
    if (total > 0 && _live.isConnected) {
      _live.sendJson({'type': 'telemetry', 'playback_underruns': total});
    }
  }

  void _clearSilenceReturnTimer() {
    _silenceReturnTimer?.cancel();
    _silenceReturnTimer = null;
  }

  void _scheduleSilenceAutoReturn() {
    _clearSilenceReturnTimer();
    if (!_isSessionActive || !_wakeWordEnabled || !_startedViaWakeWord) return;
    _silenceReturnTimer = Timer(_silenceAutoReturnDuration, () {
      if (mounted && _isSessionActive && _turnComplete && !_native.isPlayingNotifier.value) {
        debugPrint('[MainScreen] Silence timeout -> returning to Hey Ava wake-word standby.');
        unawaited(_endLiveSession());
      }
    });
  }

  void _onNativePlaybackChanged() {
    if (!mounted) return;
    final playing = _native.isPlayingNotifier.value;
    if (playing) {
      _clearSilenceReturnTimer();
    } else if (_isSessionActive && _turnComplete) {
      _scheduleSilenceAutoReturn();
    }
    setState(() {
      if (playing) {
        _statusLabel = 'آوا در حال صحبت...';
      } else if (_isSessionActive) {
        if (_isMuted) {
          _statusLabel = 'میکروفون بی‌صداست';
        } else if (_audio.isStreaming) {
          _statusLabel = _live.isGeminiReady ? 'در حال گوش دادن...' : 'در حال اتصال...';
        } else {
          _statusLabel = 'متصل به گفتگو';
        }
      } else {
        _statusLabel = _wakeWordEnabled ? 'گوش‌به‌زنگ «هی آوا»...' : 'آماده گفتگو';
      }
    });
  }

  Future<void> _armWakeWord() async {
    if (!_wakeWordEnabled || _isSessionActive || _isSessionTransitioning || _audio.isStreaming) return;
    final available = await _native.isWakeWordAvailable();
    if (!available) return;
    await _native.startWakeWord();
  }

  Future<void> _onWakeWordDetected(String keyword) async {
    if (!mounted || !_wakeWordEnabled || _isSessionActive || _isSessionTransitioning) return;
    await _startLiveVoiceSession(wakeKeyword: keyword);
  }

  Future<void> _startLiveVoiceSession({String? wakeKeyword}) async {
    if (_isSessionActive || _isSessionTransitioning || _audio.isStreaming) {
      return;
    }
    _isSessionTransitioning = true;
    _clearSilenceReturnTimer();
    await _native.interruptAndFlush();

    final hasPerm = await _audio.checkAndRequestPermission();
    if (!hasPerm) {
      _isSessionTransitioning = false;
      if (!mounted) return;
      setState(() {
        _isSessionActive = false;
        _isConnecting = false;
        _errorMessage = 'مجوز استفاده از میکروفون صادر نشده است.';
        _statusLabel = 'خطای مجوز میکروفون';
      });
      return;
    }

    if (!mounted) {
      _isSessionTransitioning = false;
      return;
    }
    setState(() {
      _errorMessage = null;
      _isSessionActive = true;
      _startedViaWakeWord = wakeKeyword != null;
      _isConnecting = !_live.isGeminiReady;
      _isMuted = false;
      _turnComplete = true;
      _loudPlaybackFrames = 0;
      _inputTranscriptParts.clear();
      _outputTranscriptParts.clear();
      _userTranscriptNotifier.value = '';
      _statusLabel = _live.isGeminiReady ? 'در حال گوش دادن...' : 'در حال اتصال...';
    });

    try {
      var connectFuture = _live.connect(_currentUser.token);
      if (wakeKeyword != null) {
        _chimeMuteUntil = DateTime.now().add(const Duration(milliseconds: 220));
        await _native.playWakeChime();
      }

      if (!_audio.isStreaming) {
        await _audio.startPcmStream(
          onChunk: (pcmBytes, rmsDb) => _handleMicPcmChunk(pcmBytes, rmsDb),
        );
      }

      try {
        await connectFuture;
      } on LiveAuthException {
        if (await _tryRefreshAuthBeforeLogout()) {
          connectFuture = _live.connect(_currentUser.token);
          await connectFuture;
        } else {
          await _handleAuthExpiredAndLogout();
          return;
        }
      }

      if (!mounted || !_isSessionActive) return;

      if (mounted && _isSessionActive) {
        setState(() {
          _isConnecting = !_live.isGeminiReady;
          _statusLabel = _live.isGeminiReady ? 'در حال گوش دادن...' : 'در حال اتصال...';
        });
        if (_startedViaWakeWord) {
          _scheduleSilenceAutoReturn();
        }
      }
    } catch (e) {
      try { await _audio.stop(); } catch (_) {}
      try { await _live.disconnect(); } catch (_) {}
      if (!mounted) return;
      setState(() {
        _isSessionActive = false;
        _startedViaWakeWord = false;
        _isConnecting = false;
        _isMuted = false;
        _micAmplitudeDb.value = -60.0;
        _statusLabel = _wakeWordEnabled ? 'گوش‌به‌زنگ «هی آوا»...' : 'آماده گفتگو';
        final raw = e.toString().replaceFirst('Exception: ', '');
        _errorMessage = raw.contains('صدا در دسترس نیست')
            ? raw
            : 'صدا در دسترس نیست: $raw (دکمه‌ها و کنترل محلی فعال هستند.)';
      });
      if (_wakeWordEnabled) {
        await _armWakeWord();
      }
    } finally {
      _isSessionTransitioning = false;
    }
  }

  void _handleMicPcmChunk(Uint8List pcmBytes, double rmsDb) {
    if (_isMuted) {
      _micAmplitudeDb.value = -60.0;
      _loudPlaybackFrames = 0;
      return;
    }
    if (_chimeMuteUntil != null && DateTime.now().isBefore(_chimeMuteUntil!)) {
      return;
    }
    _chimeMuteUntil = null;

    _micAmplitudeDb.value = rmsDb;

    // Echo gate & Barge-in: while Ava is speaking, suppress speaker echo below threshold
    // so Gemini does not self-interrupt mid-word; only forward loud genuine user barge-in.
    if (_native.isPlayingNotifier.value) {
      if (rmsDb > _bargeInThresholdDb) {
        _loudPlaybackFrames++;
        if (_loudPlaybackFrames >= 2) {
          _loudPlaybackFrames = 0;
          _clearSilenceReturnTimer();
          _native.interruptAndFlush();
          if (mounted) {
            setState(() {
              _statusLabel = 'در حال گوش دادن...';
            });
          }
          _live.sendPcmAudio(pcmBytes);
        }
      } else {
        _loudPlaybackFrames = 0;
      }
      return;
    }

    _loudPlaybackFrames = 0;
    final speechThresholdDb = (_ambientNoiseDb + 9.0).clamp(-36.0, -20.0);
    if (rmsDb <= speechThresholdDb) {
      final clamped = rmsDb < (_ambientNoiseDb + 5.0) ? rmsDb : (_ambientNoiseDb + 5.0);
      _ambientNoiseDb = (_ambientNoiseDb * 0.94) + (clamped * 0.06);
    } else if (_startedViaWakeWord && _turnComplete) {
      _scheduleSilenceAutoReturn();
    }
    _live.sendPcmAudio(pcmBytes);
  }

  Future<void> _toggleMicOrMute() async {
    if (!_isSessionActive) {
      await _startLiveVoiceSession();
      return;
    }

    if (!_audio.isStreaming) {
      try {
        final hasPerm = await _audio.checkAndRequestPermission();
        if (!hasPerm) {
          if (mounted) {
            setState(() => _errorMessage = 'مجوز استفاده از میکروفون صادر نشده است.');
          }
          return;
        }
        await _audio.startPcmStream(
          onChunk: (pcmBytes, rmsDb) => _handleMicPcmChunk(pcmBytes, rmsDb),
        );
        if (!mounted) return;
        setState(() {
          _isMuted = false;
          _statusLabel = 'در حال گوش دادن...';
        });
      } catch (e) {
        if (mounted) {
          setState(() => _errorMessage = 'خطا در فعال‌سازی میکروفون: ${e.toString().replaceFirst("Exception: ", "")}');
        }
      }
      return;
    }

    final nextMuted = !_isMuted;
    if (nextMuted) {
      _live.sendAudioStreamEnd();
      _micAmplitudeDb.value = -60.0;
    } else if (_native.isPlayingNotifier.value) {
      await _native.interruptAndFlush();
    }

    if (!mounted) return;
    setState(() {
      _isMuted = nextMuted;
      _statusLabel = nextMuted ? 'میکروفون بی‌صداست' : 'در حال گوش دادن...';
    });
  }

  Future<void> _endLiveSession() async {
    _clearSilenceReturnTimer();
    await _audio.stop();
    await _native.interruptAndFlush();
    if (_live.isConnected) {
      await _live.disconnect();
    }

    if (!mounted) return;
    setState(() {
      _isSessionActive = false;
      _startedViaWakeWord = false;
      _isConnecting = false;
      _isMuted = false;
      _loudPlaybackFrames = 0;
      _micAmplitudeDb.value = -60.0;
      _statusLabel = _wakeWordEnabled ? 'گوش‌به‌زنگ «هی آوا»...' : 'آماده گفتگو';
    });

    if (_wakeWordEnabled) {
      await Future.delayed(const Duration(milliseconds: 150));
      if (mounted && !_isSessionActive) {
        await _armWakeWord();
      }
    }
  }

  Future<void> _closeLiveSessionAndDisarm() async {
    _clearSilenceReturnTimer();
    await _native.stopWakeWord();
    await _audio.stop();
    await _native.interruptAndFlush();
    await _live.disconnect();
    if (mounted) {
      setState(() {
        _isSessionActive = false;
        _startedViaWakeWord = false;
        _isConnecting = false;
        _isMuted = false;
        _micAmplitudeDb.value = -60.0;
        _statusLabel = 'آماده گفتگو';
      });
    }
  }

  Future<void> _sendTextMessage() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    FocusScope.of(context).unfocus();

    await _native.stopWakeWord();
    await _native.interruptAndFlush();

    _userTranscriptNotifier.value = text;
    _avaReplyNotifier.value = '';
    setState(() {
      _errorMessage = null;
      _outputTranscriptParts.clear();
      _isSessionActive = true;
      _isConnecting = !_live.isGeminiReady;
      _statusLabel = _live.isGeminiReady ? 'در حال پردازش...' : 'در حال اتصال...';
    });
    _scrollToBottom();

    try {
      try {
        await _live.connect(_currentUser.token);
      } on LiveAuthException {
        if (await _tryRefreshAuthBeforeLogout()) {
          await _live.connect(_currentUser.token);
        } else {
          await _handleAuthExpiredAndLogout();
          return;
        }
      }
      _live.sendText(text, endOfTurn: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSessionActive = _audio.isStreaming;
        _isConnecting = false;
        _statusLabel = 'خطا در ارسال پیام';
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
      if (_wakeWordEnabled && !_audio.isStreaming) {
        unawaited(_armWakeWord());
      }
    }
  }

  void _scrollToBottom() {
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  void _handleLiveEvent(LiveEvent event) {
    if (!mounted) return;

    switch (event.type) {
      case LiveEventType.sessionReady:
        _conn.recordSuccess();
        if (_isSessionActive && !_live.isGeminiReady) {
          setState(() {
            _isConnecting = true;
            _statusLabel = 'در حال اتصال...';
          });
        }
        break;

      case LiveEventType.connected:
        _conn.recordSuccess();
        setState(() {
          _isSessionActive = true;
          _isConnecting = false;
          if (_isMuted) {
            _statusLabel = 'میکروفون بی‌صداست';
          } else if (_audio.isStreaming) {
            _statusLabel = 'در حال گوش دادن...';
          } else {
            _statusLabel = 'متصل به گفتگو';
          }
        });
        break;

      case LiveEventType.reconnecting:
        setState(() {
          _isConnecting = true;
          _statusLabel = 'در حال اتصال مجدد...';
        });
        break;

      case LiveEventType.audioPcm:
        if (event.audioBytes != null && event.audioBytes!.isNotEmpty) {
          _native.playPcmChunk(event.audioBytes!);
        }
        break;

      case LiveEventType.inputTranscription:
        _clearSilenceReturnTimer();
        final text = event.data?['text']?.toString() ?? '';
        final finished = event.data?['finished'] == true;
        if (text.isNotEmpty) {
          _inputTranscriptParts.add(text);
          _userTranscriptNotifier.value = _mergeTranscriptParts(_inputTranscriptParts);
          _scrollToBottom();
        }
        if (finished) {
          _inputTranscriptParts.clear();
        }
        break;

      case LiveEventType.outputTranscription:
        _clearSilenceReturnTimer();
        final text = event.data?['text']?.toString() ?? '';
        if (_turnComplete) {
          _turnComplete = false;
          _outputTranscriptParts.clear();
        }
        if (text.isNotEmpty) {
          _outputTranscriptParts.add(text);
          _avaReplyNotifier.value = _mergeTranscriptParts(_outputTranscriptParts);
          _scrollToBottom();
        }
        break;

      case LiveEventType.modelText:
        final text = event.data?['text']?.toString() ?? '';
        if (text.isNotEmpty && _outputTranscriptParts.isEmpty) {
          _avaReplyNotifier.value = text;
          _scrollToBottom();
        }
        break;

      case LiveEventType.toolCall:
        setState(() {
          _statusLabel = 'در حال اجرای فرمان...';
        });
        break;

      case LiveEventType.toolResult:
        if (!_native.isPlayingNotifier.value) {
          setState(() {
            _statusLabel = _audio.isStreaming && !_isMuted
                ? 'در حال گوش دادن...'
                : 'پاسخ آماده است';
          });
        }
        break;

      case LiveEventType.interrupt:
        _native.interruptAndFlush();
        _turnComplete = true;
        setState(() {
          if (_audio.isStreaming && !_isMuted) {
            _statusLabel = 'در حال گوش دادن...';
          } else {
            _statusLabel = 'متصل به گفتگو';
          }
        });
        break;

      case LiveEventType.turnComplete:
        _turnComplete = true;
        _native.markTurnComplete();
        _inputTranscriptParts.clear();
        if (!_audio.isStreaming && _wakeWordEnabled) {
          unawaited(_native.startWakeWord());
        }
        if (!_native.isPlayingNotifier.value) {
          _scheduleSilenceAutoReturn();
          setState(() {
            if (!_isSessionActive) {
              _statusLabel = _wakeWordEnabled ? 'گوش‌به‌زنگ «هی آوا»...' : 'آماده گفتگو';
            } else if (_isMuted) {
              _statusLabel = 'میکروفون بی‌صداست';
            } else if (_audio.isStreaming) {
              _statusLabel = 'در حال گوش دادن...';
            } else {
              _statusLabel = 'متصل به گفتگو';
            }
          });
        }
        break;

      case LiveEventType.error:
        final errCode = (event.data?['error_code'] ?? '').toString().toUpperCase();
        final errStage = (event.data?['error_stage'] ?? '').toString();
        final rawDetail = (event.data?['message'] ?? event.data?['detail'])?.toString() ??
            'خطا در ارتباط زنده با سرور';
        final isVoiceUnavailable = errCode == 'VOICE_UNAVAILABLE' || rawDetail.contains('صدا در دسترس نیست');
        final displayDetail = isVoiceUnavailable && !rawDetail.contains('صدا در دسترس نیست')
            ? 'صدا در دسترس نیست: $rawDetail (دکمه‌ها و کنترل محلی فعال هستند.)'
            : rawDetail;
        final nextStatus = isVoiceUnavailable
            ? 'صدا در دسترس نیست'
            : (errStage == 'client_to_server'
                ? 'خطای اتصال به سرور آوا'
                : (errStage == 'gemini_model_response'
                    ? 'خطای پاسخ مدل جمینای'
                    : (errStage == 'server_to_google' ? 'خطای اتصال سرور به گوگل' : 'خطا در اتصال')));
        _audio.stop();
        _native.interruptAndFlush();
        setState(() {
          _errorMessage = displayDetail;
          _isSessionActive = false;
          _isConnecting = false;
          _isMuted = false;
          _micAmplitudeDb.value = -60.0;
          _statusLabel = nextStatus;
        });
        if (errCode == 'AUTH_EXPIRED' || errCode == 'TOKEN_EXPIRED' || errCode == 'UNAUTHORIZED') {
          unawaited(() async {
            if (!await _tryRefreshAuthBeforeLogout()) {
              await _handleAuthExpiredAndLogout();
            }
          }());
        } else if (_wakeWordEnabled) {
          _armWakeWord();
        }
        break;

      case LiveEventType.disconnected:
        _audio.stop();
        _native.interruptAndFlush();
        if (mounted) {
          setState(() {
            _isSessionActive = false;
            _isConnecting = false;
            _isMuted = false;
            _micAmplitudeDb.value = -60.0;
            _statusLabel = 'آماده گفتگو';
          });
          if (_wakeWordEnabled) {
            _armWakeWord();
          }
        }
        break;
    }
  }

  static String _mergeTranscriptParts(List<String> parts) {
    final buf = StringBuffer();
    for (final raw in parts) {
      if (raw.isEmpty) continue;
      if (buf.isEmpty) {
        buf.write(raw.trimLeft());
      } else {
        final cur = buf.toString();
        final endsSpace = cur.endsWith(' ') || cur.endsWith('\n');
        final startsSpace = raw.startsWith(' ') || raw.startsWith('\n');
        final startsPunct = _leadingPunctRegex.hasMatch(raw);
        if (!endsSpace && !startsSpace && !startsPunct) {
          buf.write(' ');
        }
        buf.write(raw);
      }
    }
    return buf.toString().trim();
  }

  LiveAuraMode _resolveAuraMode(bool isPlaying) {
    if (isPlaying) return LiveAuraMode.speaking;
    if (!_isSessionActive) return LiveAuraMode.idle;
    if (_isConnecting) return LiveAuraMode.connecting;
    if (_isMuted) return LiveAuraMode.muted;
    if (_audio.isStreaming) return LiveAuraMode.listening;
    return LiveAuraMode.connecting;
  }

  @override
  void dispose() {
    _clearSilenceReturnTimer();
    WidgetsBinding.instance.removeObserver(this);
    _native.isPlayingNotifier.removeListener(_onNativePlaybackChanged);
    _native.underrunCountNotifier.removeListener(_onNativeUnderrunChanged);
    _native.showTextNotifier.removeListener(_onNativeShowTextChanged);
    StorageService.wakeWordEnabledNotifier.removeListener(_onWakeWordSettingChanged);
    StorageService.showTranscriptTextNotifier.removeListener(_onStorageShowTextChanged);
    _liveSub?.cancel();
    _wakeDetectedSub?.cancel();
    _wakeErrorSub?.cancel();
    _textController.dispose();
    _scrollController.dispose();
    _micAmplitudeDb.dispose();
    _userTranscriptNotifier.dispose();
    _avaReplyNotifier.dispose();
    unawaited(_native.interruptAndFlush());
    unawaited(_audio.dispose());
    _live.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B0F19),
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Column(
            children: [
              // Top Minimal Bar: Connection Badge, Title/Floor, Settings
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    const ConnectionBadge(),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF161E2E),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFF263248)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'آوا',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '· طبقه ${widget.user.floor}',
                            style: const TextStyle(
                              color: Color(0xFF94A3B8),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.settings_outlined, color: Color(0xFF94A3B8)),
                      tooltip: 'تنظیمات',
                      onPressed: () async {
                        final nav = Navigator.of(context);
                        await _native.stopWakeWord();
                        if (!mounted) return;
                        await nav.push(
                          MaterialPageRoute(builder: (_) => const SettingsScreen()),
                        );
                        if (mounted) {
                          final enabled = await StorageService.getWakeWordEnabled();
                          setState(() => _wakeWordEnabled = enabled);
                          if (enabled && !_isSessionActive) {
                            _armWakeWord();
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),

              // Live Conversation Subtitles Area
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      // Short live status pill + compact Show Text toggle
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          ValueListenableBuilder<bool>(
                            valueListenable: _native.isPlayingNotifier,
                            builder: (context, isPlaying, _) {
                              final label = isPlaying ? 'آوا در حال صحبت...' : _statusLabel;
                              return AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF131B2B),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: _isSessionActive
                                        ? const Color(0xFF38BDF8).withOpacity(0.4)
                                        : const Color(0xFF243045),
                                  ),
                                ),
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    color: _isSessionActive
                                        ? const Color(0xFF38BDF8)
                                        : const Color(0xFF94A3B8),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              );
                            },
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () => _toggleShowTranscriptText(!_showTranscriptText),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: _showTranscriptText
                                    ? const Color(0xFF1E293B)
                                    : const Color(0xFF0F172A),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: _showTranscriptText
                                      ? const Color(0xFF38BDF8).withOpacity(0.45)
                                      : const Color(0xFF334155),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _showTranscriptText
                                        ? Icons.subtitles_rounded
                                        : Icons.subtitles_off_rounded,
                                    size: 14,
                                    color: _showTranscriptText
                                        ? const Color(0xFF38BDF8)
                                        : const Color(0xFF64748B),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    _showTranscriptText ? 'نمایش متن' : 'بدون متن',
                                    style: TextStyle(
                                      color: _showTranscriptText
                                          ? const Color(0xFFBAE6FD)
                                          : const Color(0xFF64748B),
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),

                      if (_errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444).withOpacity(0.12),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.35)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline, color: Color(0xFFEF4444), size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12),
                                ),
                              ),
                              IconButton(
                                onPressed: () => setState(() => _errorMessage = null),
                                icon: const Icon(Icons.close, size: 16, color: Color(0xFFFCA5A5)),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                              ),
                            ],
                          ),
                        ),
                      ],

                      Expanded(
                        child: AnimatedBuilder(
                          animation: Listenable.merge([_userTranscriptNotifier, _avaReplyNotifier]),
                          builder: (context, _) {
                            final userTranscript = _userTranscriptNotifier.value;
                            final avaReply = _avaReplyNotifier.value;
                            if (!_showTranscriptText || (userTranscript.isEmpty && avaReply.isEmpty)) {
                              return Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.graphic_eq_rounded,
                                      size: 46,
                                      color: const Color(0xFF38BDF8).withOpacity(0.5),
                                    ),
                                    const SizedBox(height: 16),
                                    const Text(
                                      'سلام! من آوا هستم',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 22,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      _isSessionActive
                                          ? 'صحبت کنید، گوش می‌دهم...'
                                          : 'برای شروع مکالمه زنده میکروفون را لمس کنید',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Color(0xFF94A3B8),
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }
                            return SingleChildScrollView(
                              controller: _scrollController,
                              padding: const EdgeInsets.symmetric(vertical: 24),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (userTranscript.isNotEmpty) ...[
                                    Text(
                                      userTranscript,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Color(0xFF94A3B8),
                                        fontSize: 16,
                                        height: 1.5,
                                      ),
                                    ),
                                    const SizedBox(height: 20),
                                  ],
                                  if (avaReply.isNotEmpty)
                                    Text(
                                      avaReply,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 20,
                                        fontWeight: FontWeight.w500,
                                        height: 1.6,
                                      ),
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

              // Bottom Gemini-Live Aura + Mic/Mute + End (X) + Compact Text Input
              ValueListenableBuilder<bool>(
                valueListenable: _native.isPlayingNotifier,
                builder: (context, isPlaying, _) {
                  final auraMode = _resolveAuraMode(isPlaying);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LiveAuraWave(
                        mode: auraMode,
                        amplitudeDbListenable: _micAmplitudeDb,
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14, top: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            // Local HA Devices Quick Control button (works without internet/VPN/Gemini)
                            _buildCircleActionButton(
                              icon: Icons.devices_other_rounded,
                              tooltip: 'کنترل مستقیم تجهیزات (محلی)',
                              backgroundColor: const Color(0xFF151E2E),
                              borderColor: const Color(0xFF38BDF8).withOpacity(0.5),
                              iconColor: const Color(0xFF38BDF8),
                              size: 50,
                              iconSize: 23,
                              onTap: _openLocalHaControlsSheet,
                            ),
                            const SizedBox(width: 18),

                            // End Session (X) button
                            if (_isSessionActive) ...[
                              _buildCircleActionButton(
                                icon: Icons.close_rounded,
                                tooltip: 'پایان مکالمه',
                                backgroundColor: const Color(0xFF2B1B22),
                                borderColor: const Color(0xFFEF4444).withOpacity(0.55),
                                iconColor: const Color(0xFFEF4444),
                                size: 54,
                                iconSize: 26,
                                onTap: _endLiveSession,
                              ),
                              const SizedBox(width: 22),
                            ],

                            // Mic / Mute Toggle button
                            _buildCircleActionButton(
                              icon: !_isSessionActive
                                  ? Icons.mic_rounded
                                  : (_isMuted ? Icons.mic_off_rounded : Icons.mic_rounded),
                              tooltip: !_isSessionActive
                                  ? 'شروع مکالمه زنده'
                                  : (_isMuted ? 'وصل میکروفون' : 'بی‌صدا کردن میکروفون'),
                              backgroundColor: !_isSessionActive
                                  ? const Color(0xFF10B981)
                                  : (_isMuted
                                      ? const Color(0xFF27221A)
                                      : const Color(0xFF14312C)),
                              borderColor: !_isSessionActive
                                  ? const Color(0xFF34D399)
                                  : (_isMuted
                                      ? const Color(0xFFF59E0B)
                                      : const Color(0xFF10B981)),
                              iconColor: !_isSessionActive
                                  ? Colors.white
                                  : (_isMuted
                                      ? const Color(0xFFF59E0B)
                                      : const Color(0xFF34D399)),
                              size: 68,
                              iconSize: 30,
                              glowColor: !_isSessionActive
                                  ? const Color(0xFF10B981)
                                  : (_isMuted
                                      ? const Color(0xFFF59E0B)
                                      : const Color(0xFF38BDF8)),
                              onTap: _toggleMicOrMute,
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),

              // Compact Text Input Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendTextMessage(),
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: InputDecoration(
                          hintText: 'پیام متنی به آوا...',
                          hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                          filled: true,
                          fillColor: const Color(0xFF151C2C),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: const BorderSide(color: Color(0xFF243045)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: const BorderSide(color: Color(0xFF243045)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: const BorderSide(color: Color(0xFF38BDF8)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      onPressed: _sendTextMessage,
                      icon: const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 20),
                      tooltip: 'ارسال پیام',
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        minimumSize: const Size(42, 42),
                        shape: const CircleBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openLocalHaControlsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF111827),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _LocalHaDevicesSheet(
        api: _api,
        user: _currentUser,
      ),
    );
  }

  Widget _buildCircleActionButton({
    required IconData icon,
    required String tooltip,
    required Color backgroundColor,
    required Color borderColor,
    required Color iconColor,
    required double size,
    required double iconSize,
    required VoidCallback onTap,
    Color? glowColor,
  }) {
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
            border: Border.all(color: borderColor, width: 1.8),
            boxShadow: glowColor != null
                ? [
                    BoxShadow(
                      color: glowColor.withOpacity(0.28),
                      blurRadius: 18,
                      spreadRadius: 2,
                    ),
                  ]
                : null,
          ),
          child: Icon(icon, color: iconColor, size: iconSize),
        ),
      ),
    );
  }
}

class _LocalHaDevicesSheet extends StatefulWidget {
  final ApiService api;
  final AuthUser user;

  const _LocalHaDevicesSheet({
    required this.api,
    required this.user,
  });

  @override
  State<_LocalHaDevicesSheet> createState() => _LocalHaDevicesSheetState();
}

class _LocalHaDevicesSheetState extends State<_LocalHaDevicesSheet> {
  bool _loading = true;
  String? _error;
  String? _busyEntityId;
  List<Map<String, dynamic>> _devices = [];

  static const Set<String> _visibleDomains = {
    'light',
    'switch',
    'fan',
    'cover',
    'scene',
    'script',
    'climate',
    'input_boolean',
    'input_number',
    'number',
    'select',
    'sensor',
    'binary_sensor',
  };

  static const Set<String> _toggleDomains = {
    'light',
    'switch',
    'fan',
    'cover',
    'scene',
    'script',
    'climate',
    'input_boolean',
  };

  @override
  void initState() {
    super.initState();
    _loadDevices();
  }

  Future<void> _loadDevices() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.listFloorDevices(
        token: widget.user.token,
        floor: widget.user.floor,
      );
      if (!mounted) return;
      if (res['ok'] == true && res['devices'] is List) {
        final raw = (res['devices'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((d) => _visibleDomains.contains((d['domain'] ?? '').toString().toLowerCase()))
            .toList();
        setState(() {
          _devices = raw;
          _loading = false;
        });
      } else {
        setState(() {
          _loading = false;
          _error = res['detail']?.toString() ??
              res['message']?.toString() ??
              'لیست دستگاه‌های Home Assistant در دسترس نیست.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'خطا در ارتباط محلی با تجهیزات: ${e.toString().replaceFirst("Exception: ", "")}';
      });
    }
  }

  Future<void> _toggleDevice(Map<String, dynamic> device) async {
    final entityId = device['entity_id']?.toString() ?? '';
    final domain = (device['domain'] ?? '').toString().toLowerCase();
    final state = (device['state'] ?? '').toString().toLowerCase();
    if (entityId.isEmpty) return;

    setState(() {
      _busyEntityId = entityId;
      _error = null;
    });

    try {
      String toolName;
      Map<String, dynamic> args;
      if (domain == 'light' || domain == 'switch' || domain == 'fan' || domain == 'input_boolean') {
        toolName = 'control_light_or_switch';
        args = {
          'entity_id': entityId,
          'action': state == 'on' ? 'turn_off' : 'turn_on',
          'floor': widget.user.floor,
        };
      } else if (domain == 'cover') {
        toolName = 'control_cover';
        args = {
          'entity_id': entityId,
          'action': state == 'open' ? 'close_cover' : 'open_cover',
          'floor': widget.user.floor,
        };
      } else if (domain == 'scene' || domain == 'script') {
        toolName = 'activate_scene';
        args = {'entity_id': entityId, 'floor': widget.user.floor};
      } else {
        toolName = 'control_climate';
        args = {
          'entity_id': entityId,
          'action': state == 'off' ? 'turn_on' : 'turn_off',
          'floor': widget.user.floor,
        };
      }

      final res = await widget.api.executeHaTool(
        token: widget.user.token,
        name: toolName,
        args: args,
      );
      if (!mounted) return;
      if (res['ok'] == true) {
        await _loadDevices();
      } else {
        setState(() {
          _error = res['detail']?.toString() ?? res['message']?.toString() ?? 'فرمان اجرا نشد.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'خطا در ارسال فرمان محلی: ${e.toString().replaceFirst("Exception: ", "")}';
      });
    } finally {
      if (mounted) {
        setState(() => _busyEntityId = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.devices_other_rounded, color: Color(0xFF38BDF8), size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'کنترل محلی تجهیزات (طبقه ${widget.user.floor})',
                      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    onPressed: _loading ? null : _loadDevices,
                    icon: const Icon(Icons.refresh, color: Color(0xFF94A3B8), size: 20),
                    tooltip: 'بروزرسانی',
                  ),
                ],
              ),
              const Text(
                'این بخش بدون نیاز به اینترنت، VPN یا جمینای مستقیماً روی شبکه محلی کار می‌کند.',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444).withOpacity(0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.4)),
                  ),
                  child: Text(_error!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12)),
                ),
              ],
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8))),
                )
              else if (_devices.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      'تجهیز قابل کنترلی یافت نشد یا Home Assistant این طبقه آفلاین است.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 340),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _devices.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, idx) {
                      final d = _devices[idx];
                      final eid = d['entity_id']?.toString() ?? '';
                      final domain = (d['domain'] ?? '').toString().toLowerCase();
                      final fname = d['friendly_name']?.toString() ?? eid;
                      final stDisp = d['state_display']?.toString() ?? d['state']?.toString() ?? '-';
                      final isOn = (d['state'] ?? '').toString().toLowerCase() == 'on' ||
                          (d['state'] ?? '').toString().toLowerCase() == 'open';
                      final busy = _busyEntityId == eid;
                      final canToggle = _toggleDomains.contains(domain);
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isOn ? const Color(0xFF10B981).withOpacity(0.5) : const Color(0xFF334155),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              canToggle
                                  ? (isOn ? Icons.power_settings_new : Icons.power_off_outlined)
                                  : Icons.sensors_rounded,
                              color: canToggle
                                  ? (isOn ? const Color(0xFF10B981) : const Color(0xFF64748B))
                                  : const Color(0xFF38BDF8),
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(fname, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                                  Text('$eid · $stDisp', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10)),
                                ],
                              ),
                            ),
                            if (canToggle)
                              ElevatedButton(
                                onPressed: busy ? null : () => _toggleDevice(d),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: isOn ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  minimumSize: const Size(64, 34),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                child: busy
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : Text(isOn ? 'خاموش' : 'روشن', style: const TextStyle(fontSize: 12)),
                              )
                            else
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(stDisp, style: const TextStyle(color: Color(0xFFBAE6FD), fontSize: 11)),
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
    );
  }
}
