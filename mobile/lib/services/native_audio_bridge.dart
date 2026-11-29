import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// پل ارتباطی نیتیو اندروید برای پخش استریم PCM 24kHz، توقف فوری Barge-in،
/// صدای تایید (Chime) و تشخیص کلمه بیدارباش سبک «ava / آوا» بدون مدل سنگین.
class NativeAudioBridge {
  static final NativeAudioBridge _instance = NativeAudioBridge._internal();
  factory NativeAudioBridge() => _instance;

  static const MethodChannel _method = MethodChannel('com.smartbuilding.ava/audio');
  static const EventChannel _events = EventChannel('com.smartbuilding.ava/audio_events');

  final ValueNotifier<bool> isPlayingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isWakeWordListeningNotifier = ValueNotifier<bool>(false);

  final StreamController<String> _wakeWordController = StreamController<String>.broadcast();
  final StreamController<String> _wakeWordErrorController = StreamController<String>.broadcast();

  StreamSubscription? _eventSub;
  bool _initialized = false;

  NativeAudioBridge._internal() {
    _ensureEventListener();
  }

  Stream<String> get onWakeWordDetected => _wakeWordController.stream;
  Stream<String> get onWakeWordError => _wakeWordErrorController.stream;

  void _ensureEventListener() {
    if (_initialized) return;
    _initialized = true;
    _eventSub = _events.receiveBroadcastStream().listen(
      (dynamic rawEvent) {
        if (rawEvent is! Map) return;
        final type = rawEvent['event']?.toString();
        switch (type) {
          case 'playback_state':
            final playing = rawEvent['playing'] == true;
            isPlayingNotifier.value = playing;
            break;
          case 'wake_word_detected':
            isWakeWordListeningNotifier.value = false;
            final kw = rawEvent['keyword']?.toString() ?? 'ava';
            _wakeWordController.add(kw);
            break;
          case 'wake_word_state':
            isWakeWordListeningNotifier.value = rawEvent['listening'] == true;
            break;
          case 'wake_word_error':
            isWakeWordListeningNotifier.value = false;
            final msg = rawEvent['message']?.toString() ?? 'خطا در سرویس بیدارباش صوتی';
            _wakeWordErrorController.add(msg);
            break;
        }
      },
      onError: (Object err) {
        debugPrint('[NativeAudioBridge] EventChannel error: $err');
      },
    );
  }

  Future<void> playPcmChunk(Uint8List pcmBytes) async {
    if (pcmBytes.isEmpty) return;
    try {
      await _method.invokeMethod('playPcmChunk', {'bytes': pcmBytes});
    } catch (e) {
      debugPrint('[NativeAudioBridge] playPcmChunk error: $e');
    }
  }

  Future<void> markTurnComplete() async {
    try {
      await _method.invokeMethod('markTurnComplete');
    } catch (e) {
      debugPrint('[NativeAudioBridge] markTurnComplete error: $e');
    }
  }

  Future<void> interruptAndFlush() async {
    isPlayingNotifier.value = false;
    try {
      await _method.invokeMethod('interruptAndFlush');
    } catch (e) {
      debugPrint('[NativeAudioBridge] interruptAndFlush error: $e');
    }
  }

  Future<void> playWakeChime() async {
    try {
      await _method.invokeMethod('playWakeChime');
    } catch (e) {
      debugPrint('[NativeAudioBridge] playWakeChime error: $e');
    }
  }

  Future<bool> isWakeWordAvailable() async {
    try {
      final res = await _method.invokeMethod<bool>('isWakeWordAvailable');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> startWakeWord() async {
    _ensureEventListener();
    try {
      await _method.invokeMethod('startWakeWord');
    } catch (e) {
      debugPrint('[NativeAudioBridge] startWakeWord error: $e');
    }
  }

  Future<void> stopWakeWord() async {
    isWakeWordListeningNotifier.value = false;
    try {
      await _method.invokeMethod('stopWakeWord');
    } catch (e) {
      debugPrint('[NativeAudioBridge] stopWakeWord error: $e');
    }
  }

  void dispose() {
    _eventSub?.cancel();
    _wakeWordController.close();
    _wakeWordErrorController.close();
  }
}
