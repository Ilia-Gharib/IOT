import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class NativePcmFrame {
  final Uint8List pcmBytes;
  final double rmsDb;
  const NativePcmFrame({required this.pcmBytes, required this.rmsDb});
}

/// پل ارتباطی نیتیو اندروید برای پخش استریم PCM 24kHz، توقف فوری Barge-in،
/// صدای تایید (Chime) و تشخیص کلمه بیدارباش سبک «ava / آوا» بدون مدل سنگین.
class NativeAudioBridge {
  static final NativeAudioBridge _instance = NativeAudioBridge._internal();
  factory NativeAudioBridge() => _instance;

  static const MethodChannel _method = MethodChannel('com.smartbuilding.ava/audio');
  static const EventChannel _events = EventChannel('com.smartbuilding.ava/audio_events');

  final ValueNotifier<bool> isPlayingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isWakeWordListeningNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<int> underrunCountNotifier = ValueNotifier<int>(0);
  final ValueNotifier<bool> showTextNotifier = ValueNotifier<bool>(true);

  final StreamController<String> _wakeWordController = StreamController<String>.broadcast();
  final StreamController<String> _wakeWordErrorController = StreamController<String>.broadcast();
  final StreamController<NativePcmFrame> _pcmFrameController = StreamController<NativePcmFrame>.broadcast();

  StreamSubscription? _eventSub;
  bool _initialized = false;

  NativeAudioBridge._internal() {
    _ensureEventListener();
  }

  Stream<String> get onWakeWordDetected => _wakeWordController.stream;
  Stream<String> get onWakeWordError => _wakeWordErrorController.stream;
  Stream<NativePcmFrame> get onPcmFrame => _pcmFrameController.stream;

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
          case 'playback_underrun':
            final count = (rawEvent['underruns'] as num?)?.toInt() ?? 0;
            if (count > underrunCountNotifier.value) {
              underrunCountNotifier.value = count;
            }
            break;
          case 'wake_word_detected':
            isWakeWordListeningNotifier.value = false;
            final kw = rawEvent['keyword']?.toString() ?? 'ava';
            if (!_wakeWordController.isClosed) {
              _wakeWordController.add(kw);
            }
            break;
          case 'wake_word_state':
            isWakeWordListeningNotifier.value = rawEvent['listening'] == true;
            break;
          case 'wake_word_error':
            isWakeWordListeningNotifier.value = false;
            final msg = rawEvent['message']?.toString() ?? 'خطا در سرویس بیدارباش صوتی';
            if (!_wakeWordErrorController.isClosed) {
              _wakeWordErrorController.add(msg);
            }
            break;
          case 'pcm_frame':
            final rawBytes = rawEvent['bytes'];
            if (rawBytes is Uint8List && rawBytes.isNotEmpty) {
              final rms = (rawEvent['rms_db'] as num?)?.toDouble() ?? -60.0;
              if (!_pcmFrameController.isClosed) {
                _pcmFrameController.add(NativePcmFrame(pcmBytes: rawBytes, rmsDb: rms));
              }
            }
            break;
          case 'show_text_changed':
            showTextNotifier.value = rawEvent['show_text'] != false;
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

  Future<void> startActiveStream() async {
    _ensureEventListener();
    try {
      await _method.invokeMethod('startActiveStream');
    } catch (e) {
      debugPrint('[NativeAudioBridge] startActiveStream error: $e');
    }
  }

  Future<void> stopActiveStream() async {
    try {
      await _method.invokeMethod('stopActiveStream');
    } catch (e) {
      debugPrint('[NativeAudioBridge] stopActiveStream error: $e');
    }
  }

  Future<bool> hasOverlayPermission() async {
    try {
      final res = await _method.invokeMethod<bool>('hasOverlayPermission');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestOverlayPermission() async {
    try {
      await _method.invokeMethod('requestOverlayPermission');
    } catch (e) {
      debugPrint('[NativeAudioBridge] requestOverlayPermission error: $e');
    }
  }

  Future<bool> isIgnoringBatteryOptimizations() async {
    try {
      final res = await _method.invokeMethod<bool>('isIgnoringBatteryOptimizations');
      return res ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> requestIgnoreBatteryOptimizations() async {
    try {
      await _method.invokeMethod('requestIgnoreBatteryOptimizations');
    } catch (e) {
      debugPrint('[NativeAudioBridge] requestIgnoreBatteryOptimizations error: $e');
    }
  }

  Future<void> syncOverlayTextVisibility(bool show) async {
    showTextNotifier.value = show;
    try {
      await _method.invokeMethod('syncOverlayTextVisibility', {'show': show});
    } catch (e) {
      debugPrint('[NativeAudioBridge] syncOverlayTextVisibility error: $e');
    }
  }

  Future<void> setUiForeground(bool foreground) async {
    try {
      await _method.invokeMethod('setUiForeground', {'foreground': foreground});
    } catch (_) {}
  }

  void dispose() {
    _eventSub?.cancel();
    _wakeWordController.close();
    _wakeWordErrorController.close();
    _pcmFrameController.close();
  }
}
