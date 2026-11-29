import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../models/auth_user.dart';
import '../models/process_audio_response.dart';
import '../services/connection_service.dart';
import '../services/gemini_live_service.dart';
import '../services/native_audio_bridge.dart';
import '../services/storage_service.dart';
import '../services/unified_audio_service.dart';
import '../widgets/connection_badge.dart';
import '../widgets/metrics_card.dart';
import '../widgets/mic_button.dart';
import '../widgets/ping_test_panel.dart';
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
  final _textController = TextEditingController();

  MicState _micState = MicState.idle;
  String _statusLabel = 'آماده دریافت فرمان صوتی';
  String _userTranscript = '';
  String _avaReply = '';
  ProcessAudioResponse? _lastResponse;
  String? _errorMessage;

  bool _wakeWordEnabled = true;
  bool _isWakeWordListening = false;
  bool _turnComplete = true;
  bool _userSpokeInTurn = false;
  int _loudPlaybackFrames = 0;

  final List<String> _inputTranscriptParts = [];
  final List<String> _outputTranscriptParts = [];
  Map<String, dynamic>? _activeToolCallArgs;
  String? _activeToolName;

  StreamSubscription<LiveEvent>? _liveSub;
  StreamSubscription<String>? _wakeDetectedSub;
  StreamSubscription<String>? _wakeErrorSub;
  Timer? _silenceSendTimer;
  Timer? _idleSessionCloseTimer;
  Timer? _noSpeechTimeoutTimer;

  static const double _speechThresholdDb = -34.0;
  static const double _bargeInThresholdDb = -14.0;
  static const Duration _speechEndSilence = Duration(milliseconds: 1600);
  static const Duration _idleSessionTimeout = Duration(seconds: 5);
  static const Duration _noSpeechGuardTimeout = Duration(seconds: 8);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _conn.startMonitoring();

    _native.isPlayingNotifier.addListener(_onNativePlaybackChanged);
    _native.isWakeWordListeningNotifier.addListener(_onWakeWordListeningChanged);
    StorageService.wakeWordEnabledNotifier.addListener(_onWakeWordSettingChanged);

    _liveSub = _live.events.listen(_handleLiveEvent);
    _wakeDetectedSub = _native.onWakeWordDetected.listen(_onWakeWordDetected);
    _wakeErrorSub = _native.onWakeWordError.listen((msg) {
      if (!mounted) return;
      setState(() {
        _errorMessage = msg;
      });
    });

    _initWakeWordState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _closeLiveSessionAndDisarm();
    } else if (state == AppLifecycleState.resumed) {
      if (_wakeWordEnabled && _micState == MicState.idle) {
        _armWakeWord();
      }
    }
  }

  Future<void> _initWakeWordState() async {
    final enabled = await StorageService.getWakeWordEnabled();
    if (!mounted) return;
    setState(() {
      _wakeWordEnabled = enabled;
    });
    if (enabled) {
      final hasPerm = await _audio.checkAndRequestPermission();
      if (hasPerm && mounted && _micState == MicState.idle) {
        await _armWakeWord();
      }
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
      if (_micState == MicState.idle) {
        _armWakeWord();
      }
    } else {
      _native.stopWakeWord();
      if (_micState == MicState.idle) {
        setState(() {
          _statusLabel = 'آماده دریافت فرمان صوتی';
        });
      }
    }
  }

  void _onWakeWordListeningChanged() {
    if (!mounted) return;
    setState(() {
      _isWakeWordListening = _native.isWakeWordListeningNotifier.value;
      if (_micState == MicState.idle && _wakeWordEnabled) {
        _statusLabel = _isWakeWordListening
            ? 'آماده شنیدن کلمه بیدارباش «ava / آوا»...'
            : 'در حال آماده‌سازی بیدارباش صوتی...';
      }
    });
  }

  void _onNativePlaybackChanged() {
    if (!mounted) return;
    final playing = _native.isPlayingNotifier.value;
    if (playing) {
      _idleSessionCloseTimer?.cancel();
      if (_micState != MicState.recording) {
        setState(() {
          _micState = MicState.playing;
          _statusLabel = 'در حال پخش صدای آوا (Zephyr)...';
        });
      }
    } else {
      if (_micState == MicState.playing && _turnComplete) {
        setState(() {
          _micState = MicState.idle;
          _statusLabel = _wakeWordEnabled
              ? 'پاسخ کامل شد (آماده فرمان بعدی یا بازگشت به بیدارباش...)'
              : 'آماده دریافت فرمان صوتی';
        });
        _scheduleIdleSessionClose();
      }
    }
  }

  Future<void> _armWakeWord() async {
    if (!_wakeWordEnabled || _micState != MicState.idle || _audio.isStreaming) {
      return;
    }
    final available = await _native.isWakeWordAvailable();
    if (!available) {
      if (mounted) {
        setState(() {
          _statusLabel = 'تشخیص گفتار بومی در دستگاه یافت نشد (از دکمه میکروفون استفاده کنید)';
        });
      }
      return;
    }
    await _native.startWakeWord();
    if (mounted && _micState == MicState.idle) {
      setState(() {
        _statusLabel = 'آماده شنیدن کلمه بیدارباش «ava / آوا»...';
      });
    }
  }

  Future<void> _onWakeWordDetected(String keyword) async {
    if (!mounted || !_wakeWordEnabled) return;
    await _startLiveVoiceSession(wakeKeyword: keyword);
  }

  Future<void> _startLiveVoiceSession({String? wakeKeyword}) async {
    _idleSessionCloseTimer?.cancel();
    _silenceSendTimer?.cancel();
    _noSpeechTimeoutTimer?.cancel();

    await _native.stopWakeWord();
    await _native.interruptAndFlush();

    final hasPerm = await _audio.checkAndRequestPermission();
    if (!hasPerm) {
      if (mounted) {
        setState(() {
          _micState = MicState.idle;
          _errorMessage = 'مجوز استفاده از میکروفون صادر نشده است.';
          _statusLabel = 'خطا در دسترسی به میکروفون';
        });
      }
      return;
    }

    if (!mounted) return;
    setState(() {
      _errorMessage = null;
      _micState = MicState.recording;
      _userSpokeInTurn = false;
      _turnComplete = true;
      _inputTranscriptParts.clear();
      _outputTranscriptParts.clear();
      _userTranscript = '';
      _statusLabel = wakeKeyword != null
          ? 'بیدارباش «$wakeKeyword» دریافت شد! در حال گوش دادن...'
          : 'در حال شنیدن صدای شما (Gemini Live)...';
    });

    try {
      // شروع موازی پخش صدای کوتاه تایید (Chime) و برقراری اتصال WebSocket /ws/live
      final connectFuture = _live.connect(widget.user.token);
      if (wakeKeyword != null) {
        await _native.playWakeChime();
        await Future.delayed(const Duration(milliseconds: 260));
      }
      await connectFuture;

      if (!mounted || _micState != MicState.recording) return;

      await _audio.startPcmStream(
        onChunk: (pcmBytes, rmsDb) {
          _handleMicPcmChunk(pcmBytes, rmsDb);
        },
      );

      // اگر کاربر پس از بیدارباش هیچ صحبتی نکرد، نشست را ببند تا توکن مصرف نشود
      _noSpeechTimeoutTimer?.cancel();
      _noSpeechTimeoutTimer = Timer(_noSpeechGuardTimeout, () {
        if (mounted &&
            !_userSpokeInTurn &&
            _micState == MicState.recording &&
            !_native.isPlayingNotifier.value) {
          _closeLiveStreamAndRearm();
        }
      });
    } catch (e) {
      await _audio.stop();
      if (!mounted) return;
      setState(() {
        _micState = MicState.idle;
        _statusLabel = 'خطا در اتصال زنده به سرور';
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
      if (_wakeWordEnabled) {
        _armWakeWord();
      }
    }
  }

  void _handleMicPcmChunk(Uint8List pcmBytes, double rmsDb) {
    // محافظت Barge-in محلی هنگام پخش صدای دستیار
    if (_native.isPlayingNotifier.value) {
      if (rmsDb > _bargeInThresholdDb) {
        _loudPlaybackFrames++;
        if (_loudPlaybackFrames >= 2) {
          _loudPlaybackFrames = 0;
          _native.interruptAndFlush();
          if (mounted) {
            setState(() {
              _micState = MicState.recording;
              _statusLabel = 'قطع پاسخ (Barge-in)... در حال شنیدن';
            });
          }
        }
      } else {
        _loudPlaybackFrames = 0;
      }
    } else {
      _loudPlaybackFrames = 0;
    }

    _live.sendPcmAudio(pcmBytes);

    if (rmsDb > _speechThresholdDb) {
      _userSpokeInTurn = true;
      _noSpeechTimeoutTimer?.cancel();
      _idleSessionCloseTimer?.cancel();
      _silenceSendTimer?.cancel();
      _silenceSendTimer = Timer(_speechEndSilence, () {
        if (mounted && _userSpokeInTurn && _micState == MicState.recording) {
          _finishUserSpeechTurn();
        }
      });
    }
  }

  Future<void> _finishUserSpeechTurn() async {
    _silenceSendTimer?.cancel();
    _noSpeechTimeoutTimer?.cancel();
    await _audio.stop();
    _live.sendAudioStreamEnd();
    if (mounted && _micState == MicState.recording) {
      setState(() {
        _micState = MicState.processing;
        _statusLabel = 'در حال تحلیل و دریافت پاسخ زنده...';
      });
    }
  }

  void _scheduleIdleSessionClose() {
    _idleSessionCloseTimer?.cancel();
    _idleSessionCloseTimer = Timer(_idleSessionTimeout, () {
      if (!mounted) return;
      if (_native.isPlayingNotifier.value || _micState == MicState.processing) {
        return;
      }
      _closeLiveStreamAndRearm();
    });
  }

  Future<void> _closeLiveStreamAndRearm() async {
    _silenceSendTimer?.cancel();
    _noSpeechTimeoutTimer?.cancel();
    _idleSessionCloseTimer?.cancel();

    await _audio.stop();
    if (_live.isConnected) {
      _live.sendAudioStreamEnd();
      await _live.disconnect();
    }

    if (!mounted) return;
    setState(() {
      _micState = MicState.idle;
      _userSpokeInTurn = false;
      _statusLabel = _wakeWordEnabled
          ? 'آماده شنیدن کلمه بیدارباش «ava / آوا»...'
          : 'آماده دریافت فرمان صوتی';
    });

    if (_wakeWordEnabled) {
      await Future.delayed(const Duration(milliseconds: 150));
      if (mounted && _micState == MicState.idle) {
        await _armWakeWord();
      }
    }
  }

  Future<void> _closeLiveSessionAndDisarm() async {
    _silenceSendTimer?.cancel();
    _noSpeechTimeoutTimer?.cancel();
    _idleSessionCloseTimer?.cancel();
    await _native.stopWakeWord();
    await _audio.stop();
    await _native.interruptAndFlush();
    await _live.disconnect();
  }

  void _handleLiveEvent(LiveEvent event) {
    if (!mounted) return;

    switch (event.type) {
      case LiveEventType.connected:
        _conn.recordSuccess();
        break;

      case LiveEventType.reconnecting:
        setState(() {
          _statusLabel = 'در حال اتصال مجدد به Gemini Live...';
        });
        break;

      case LiveEventType.audioPcm:
        if (event.audioBytes != null && event.audioBytes!.isNotEmpty) {
          _native.playPcmChunk(event.audioBytes!);
        }
        break;

      case LiveEventType.inputTranscription:
        final text = event.data?['text']?.toString() ?? '';
        final finished = event.data?['finished'] == true;
        if (text.isNotEmpty) {
          _inputTranscriptParts.add(text);
          setState(() {
            _userTranscript = _mergeTranscriptParts(_inputTranscriptParts);
          });
        }
        if (finished) {
          _inputTranscriptParts.clear();
        }
        break;

      case LiveEventType.outputTranscription:
        final text = event.data?['text']?.toString() ?? '';
        if (_turnComplete) {
          _turnComplete = false;
          _outputTranscriptParts.clear();
        }
        if (text.isNotEmpty) {
          _outputTranscriptParts.add(text);
          setState(() {
            _avaReply = _mergeTranscriptParts(_outputTranscriptParts);
          });
        }
        break;

      case LiveEventType.modelText:
        final text = event.data?['text']?.toString() ?? '';
        if (text.isNotEmpty && _outputTranscriptParts.isEmpty) {
          setState(() {
            _avaReply = text;
          });
        }
        break;

      case LiveEventType.toolCall:
        final name = event.data?['name']?.toString() ?? 'tool';
        final args = event.data?['args'] is Map
            ? Map<String, dynamic>.from(event.data!['args'] as Map)
            : <String, dynamic>{};
        _activeToolName = name;
        _activeToolCallArgs = args;
        setState(() {
          _statusLabel = 'در حال اجرای فرمان در Home Assistant...';
          _lastResponse = ProcessAudioResponse(
            status: 'success',
            intent: 'iot_action',
            transcript: _userTranscript,
            reply: _avaReply,
            parsedCommand: {
              'floor': args['floor'] ?? widget.user.floor,
              'domain': _domainFromTool(name, args),
              'service': args['action'] ?? args['service'] ?? name,
              'entity_id': args['entity_id'] ?? '—',
            },
            haExecution: const {'status': 'pending'},
          );
        });
        break;

      case LiveEventType.toolResult:
        final name = event.data?['name']?.toString() ?? _activeToolName ?? 'tool';
        final res = event.data?['result'] is Map
            ? Map<String, dynamic>.from(event.data!['result'] as Map)
            : <String, dynamic>{};
        final ok = res['ok'] == true;
        final floor = res['floor'] ?? _activeToolCallArgs?['floor'] ?? widget.user.floor;
        final domain = res['domain'] ?? _domainFromTool(name, _activeToolCallArgs ?? {});
        final service = res['service'] ?? _activeToolCallArgs?['action'] ?? name;
        final entityId = res['entity_id'] ?? _activeToolCallArgs?['entity_id'] ?? '—';
        setState(() {
          _lastResponse = ProcessAudioResponse(
            status: ok ? 'success' : 'error',
            intent: 'iot_action',
            transcript: _userTranscript,
            reply: _avaReply,
            parsedCommand: {
              'floor': floor,
              'domain': domain,
              'service': service,
              'entity_id': entityId,
            },
            haExecution: {
              'ok': ok,
              'status_code': ok ? 200 : (res['error_code'] == 'FLOOR_FORBIDDEN' ? 403 : 500),
            },
            errorCode: res['error_code']?.toString(),
            detail: res['detail']?.toString(),
          );
        });
        break;

      case LiveEventType.interrupt:
        // Barge-in از سمت سرور: تخلیه فوری بافر صدا
        _native.interruptAndFlush();
        _turnComplete = true;
        setState(() {
          if (_audio.isStreaming) {
            _micState = MicState.recording;
            _statusLabel = 'توقف پاسخ (Barge-in)... در حال شنیدن';
          } else {
            _micState = MicState.idle;
            _statusLabel = 'پاسخ متوقف شد';
          }
        });
        break;

      case LiveEventType.turnComplete:
        _turnComplete = true;
        _native.markTurnComplete();
        _inputTranscriptParts.clear();
        if (!_native.isPlayingNotifier.value && _micState != MicState.recording) {
          setState(() {
            _micState = MicState.idle;
            _statusLabel = _wakeWordEnabled
                ? 'آماده فرمان بعدی (بازگشت خودکار به بیدارباش...)'
                : 'آماده دریافت فرمان صوتی';
          });
          _scheduleIdleSessionClose();
        }
        break;

      case LiveEventType.error:
        final errCode = event.data?['error_code']?.toString() ?? '';
        final detail = event.data?['detail']?.toString() ?? 'خطا در نشست زنده Gemini Live';
        _silenceSendTimer?.cancel();
        _noSpeechTimeoutTimer?.cancel();
        _idleSessionCloseTimer?.cancel();
        _audio.stop();
        _native.interruptAndFlush();
        setState(() {
          _errorMessage = detail;
          _micState = MicState.idle;
          _statusLabel = 'خطا در ارتباط زنده';
        });
        if (errCode != 'AUTH_EXPIRED' && _wakeWordEnabled) {
          _armWakeWord();
        }
        break;

      case LiveEventType.disconnected:
        _audio.stop();
        _native.interruptAndFlush();
        if (mounted) {
          setState(() {
            _micState = MicState.idle;
            _statusLabel = _wakeWordEnabled
                ? 'آماده شنیدن کلمه بیدارباش «ava / آوا»...'
                : 'آماده دریافت فرمان صوتی';
          });
          if (_wakeWordEnabled) {
            _armWakeWord();
          }
        }
        break;
    }
  }

  String _domainFromTool(String toolName, Map<String, dynamic> args) {
    final eid = args['entity_id']?.toString() ?? '';
    if (eid.contains('.')) return eid.split('.').first;
    if (toolName == 'control_climate') return 'climate';
    if (toolName == 'control_cover') return 'cover';
    if (toolName == 'activate_scene') return 'scene';
    if (toolName == 'list_floor_devices') return 'homeassistant';
    return args['domain']?.toString() ?? 'light';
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
        final startsPunct = RegExp(r'^[،.!?؟:;,\)]').hasMatch(raw);
        if (!endsSpace && !startsSpace && !startsPunct) {
          buf.write(' ');
        }
        buf.write(raw);
      }
    }
    return buf.toString().trim();
  }

  Future<void> _toggleManualRecording() async {
    if (_micState == MicState.recording) {
      _silenceSendTimer?.cancel();
      _noSpeechTimeoutTimer?.cancel();
      await _audio.stop();
      _live.sendAudioStreamEnd();
      setState(() {
        _micState = MicState.processing;
        _statusLabel = 'در حال دریافت پاسخ زنده...';
      });
    } else if (_micState == MicState.playing) {
      // Barge-in لمسی کاربر حین پخش صدا
      await _native.interruptAndFlush();
      await _startLiveVoiceSession();
    } else if (_micState == MicState.idle) {
      await _startLiveVoiceSession();
    }
  }

  Future<void> _sendTextMessage() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    FocusScope.of(context).unfocus();

    _idleSessionCloseTimer?.cancel();
    _silenceSendTimer?.cancel();
    _noSpeechTimeoutTimer?.cancel();

    await _native.stopWakeWord();
    await _native.interruptAndFlush();

    setState(() {
      _errorMessage = null;
      _userTranscript = text;
      _avaReply = '';
      _outputTranscriptParts.clear();
      _micState = MicState.processing;
      _statusLabel = 'در حال ارسال پیام متنی به Gemini Live...';
    });

    try {
      await _live.connect(widget.user.token);
      _live.sendText(text, endOfTurn: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _micState = MicState.idle;
        _statusLabel = 'خطا در ارسال پیام';
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
      if (_wakeWordEnabled) {
        _armWakeWord();
      }
    }
  }

  String _getMicHintText(MicState state) {
    switch (state) {
      case MicState.idle:
        return _wakeWordEnabled
            ? 'بگویید «آوا» یا دکمه میکروفون را لمس کنید'
            : 'برای صحبت دکمه میکروفون را لمس کنید';
      case MicState.recording:
        return 'در حال استریم زنده... (با ۱.۶ ثانیه سکوت خودکار ارسال می‌شود)';
      case MicState.processing:
        return 'در حال پردازش در هسته ابری Gemini 3.8 Live...';
      case MicState.playing:
        return 'در حال پخش صدای آوا (برای قطع و صحبت لمس کنید)';
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _native.isPlayingNotifier.removeListener(_onNativePlaybackChanged);
    _native.isWakeWordListeningNotifier.removeListener(_onWakeWordListeningChanged);
    StorageService.wakeWordEnabledNotifier.removeListener(_onWakeWordSettingChanged);
    _liveSub?.cancel();
    _wakeDetectedSub?.cancel();
    _wakeErrorSub?.cancel();
    _silenceSendTimer?.cancel();
    _idleSessionCloseTimer?.cancel();
    _noSpeechTimeoutTimer?.cancel();
    _textController.dispose();
    _closeLiveSessionAndDisarm();
    _audio.dispose();
    _live.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'طبقه ${widget.user.floor}',
                style: const TextStyle(
                  color: Color(0xFF10B981),
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Text(
              'AVA 10',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined, color: Color(0xFF94A3B8)),
            tooltip: 'تنظیمات',
            onPressed: () async {
              // Capture navigator before any async gap.
              final nav = Navigator.of(context);
              await _native.stopWakeWord();
              if (!mounted) return;
              await nav.push(
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              );
              if (mounted) {
                final enabled = await StorageService.getWakeWordEnabled();
                setState(() {
                  _wakeWordEnabled = enabled;
                });
                if (enabled && _micState == MicState.idle) {
                  _armWakeWord();
                } else if (!enabled && _micState == MicState.idle) {
                  setState(() {
                    _statusLabel = 'آماده دریافت فرمان صوتی';
                  });
                }
              }
            },
          ),
        ],
      ),
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Column(
            children: [
              // Connection badge header
              Container(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
                color: const Color(0xFF0F172A),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ConnectionBadge(),
                  ],
                ),
              ),

              // تنها کارت پینگ مجاز در بالای صفحه
              const PingTestPanel(),

              // Scrollable feedback area
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Status Pill
                      Center(
                        child: ValueListenableBuilder<bool>(
                          valueListenable: _native.isPlayingNotifier,
                          builder: (context, isPlaying, _) {
                            final label = isPlaying
                                ? 'در حال پخش صدای آوا (Zephyr)...'
                                : _statusLabel;
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: const Color(0xFF334155)),
                              ),
                              child: Text(
                                label,
                                style: const TextStyle(
                                  color: Color(0xFF38BDF8),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Error message banner
                      if (_errorMessage != null) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444).withOpacity(0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.4)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline, color: Color(0xFFEF4444), size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: const TextStyle(color: Color(0xFFEF4444), fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // User transcript card
                      if (_userTranscript.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFF334155)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.record_voice_over_outlined,
                                      size: 16, color: Color(0xFF94A3B8)),
                                  SizedBox(width: 6),
                                  Text(
                                    'گفتار شما',
                                    style: TextStyle(
                                      color: Color(0xFF94A3B8),
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _userTranscript,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // Ava reply card
                      if (_avaReply.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFF064E3B).withOpacity(0.3),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFF10B981).withOpacity(0.4)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.smart_toy_outlined,
                                      size: 16, color: Color(0xFF10B981)),
                                  SizedBox(width: 6),
                                  Text(
                                    'پاسخ دستیار آوا',
                                    style: TextStyle(
                                      color: Color(0xFF10B981),
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _avaReply,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // IoT Metrics Card
                      MetricsCard(response: _lastResponse),
                    ],
                  ),
                ),
              ),

              // Bottom microphone + text input control area
              Container(
                padding: const EdgeInsets.only(top: 6, bottom: 14, left: 16, right: 16),
                child: Column(
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: _native.isPlayingNotifier,
                      builder: (context, isPlaying, _) {
                        MicState effectiveState = _micState;
                        if (isPlaying && _micState == MicState.idle) {
                          effectiveState = MicState.playing;
                        }

                        return Column(
                          children: [
                            MicButton(
                              state: effectiveState,
                              onTap: _toggleManualRecording,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _getMicHintText(effectiveState),
                              style: const TextStyle(
                                color: Color(0xFF64748B),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _textController,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _sendTextMessage(),
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              hintText: 'یا پیام متنی خود را به آوا بنویسید...',
                              hintStyle: const TextStyle(
                                color: Color(0xFF64748B),
                                fontSize: 12,
                              ),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              filled: true,
                              fillColor: const Color(0xFF1E293B),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: Color(0xFF334155)),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: Color(0xFF334155)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: Color(0xFF10B981)),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: _sendTextMessage,
                          icon: const Icon(Icons.send_rounded, color: Color(0xFF10B981)),
                          tooltip: 'ارسال پیام متنی',
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFF1E293B),
                            side: const BorderSide(color: Color(0xFF334155)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ],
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
}
