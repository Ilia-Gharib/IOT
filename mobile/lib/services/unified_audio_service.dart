import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'native_audio_bridge.dart';

typedef OnPcmAudioChunk = void Function(Uint8List pcmBytes, double rmsDb);
typedef OnSpeechActivity = void Function();

/// سرویس استریم زنده میکروفون با فرمت استاندارد Gemini Live:
/// PCM 16-bit, Mono, 16000Hz با کالیبراسیون نویز محیط و حذف اکو (AEC).
class UnifiedAudioService {
  static final UnifiedAudioService _instance = UnifiedAudioService._internal();
  factory UnifiedAudioService() => _instance;
  UnifiedAudioService._internal();

  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _streamSub;
  StreamSubscription<NativePcmFrame>? _nativePcmSub;
  bool _isStreaming = false;
  DateTime? _streamStartTime;
  final List<int> _pcmStagingBuffer = [];
  static const int _targetFrameBytes = 1024; // 512 samples = 32ms @ 16kHz 16-bit mono

  bool get isStreaming => _isStreaming;
  bool get isRecording => _isStreaming;

  bool get _useContinuousNativeService => !kIsWeb && Platform.isAndroid;

  Future<bool> checkAndRequestPermission() async {
    final status = await Permission.microphone.status;
    bool granted = status.isGranted;
    if (!granted) {
      final res = await Permission.microphone.request();
      granted = res.isGranted;
    }
    if (granted && _useContinuousNativeService) {
      try {
        final notif = await Permission.notification.status;
        if (!notif.isGranted) {
          await Permission.notification.request();
        }
      } catch (_) {}
    }
    return granted;
  }

  Future<void> startPcmStream({
    required OnPcmAudioChunk onChunk,
  }) async {
    await stop();

    final hasPerm = await checkAndRequestPermission();
    if (!hasPerm) {
      throw Exception('مجوز استفاده از میکروفون صادر نشده است.');
    }

    _streamStartTime = DateTime.now();
    _pcmStagingBuffer.clear();

    if (_useContinuousNativeService) {
      final bridge = NativeAudioBridge();
      _isStreaming = true;
      _nativePcmSub = bridge.onPcmFrame.listen(
        (frame) {
          if (!_isStreaming || frame.pcmBytes.isEmpty) return;
          try {
            onChunk(frame.pcmBytes, frame.rmsDb);
          } catch (e) {
            debugPrint('[UnifiedAudioService] onChunk callback error: $e');
          }
        },
        onError: (Object err) {
          debugPrint('[UnifiedAudioService] Native PCM stream error: $err');
        },
      );
      try {
        await bridge.startActiveStream();
      } catch (e) {
        _isStreaming = false;
        await _nativePcmSub?.cancel();
        _nativePcmSub = null;
        rethrow;
      }
      return;
    }

    final recorder = AudioRecorder();
    _recorder = recorder;

    final Stream<Uint8List> stream;
    try {
      stream = await recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          echoCancel: true,
          noiseSuppress: true,
          autoGain: true,
        ),
      );
    } catch (e) {
      try {
        await recorder.dispose();
      } catch (_) {}
      if (identical(_recorder, recorder)) {
        _recorder = null;
      }
      rethrow;
    }

    _isStreaming = true;
    _streamSub = stream.listen(
      (Uint8List chunk) {
        if (!_isStreaming || chunk.isEmpty) return;
        try {
          _pcmStagingBuffer.addAll(chunk);
          while (_pcmStagingBuffer.length >= _targetFrameBytes) {
            final frame = Uint8List.fromList(_pcmStagingBuffer.sublist(0, _targetFrameBytes));
            _pcmStagingBuffer.removeRange(0, _targetFrameBytes);
            final rmsDb = _computeRmsDb(frame);
            onChunk(frame, rmsDb);
          }
        } catch (e) {
          debugPrint('[UnifiedAudioService] PCM frame processing error: $e');
        }
      },
      onError: (Object err) {
        debugPrint('[UnifiedAudioService] PCM stream error: $err');
        _isStreaming = false;
      },
      onDone: () {
        _isStreaming = false;
      },
    );
  }

  DateTime? get streamStartTime => _streamStartTime;

  /// محاسبه سطح انرژی (dBFS) چانک PCM 16-bit little-endian
  static double _computeRmsDb(Uint8List pcmBytes) {
    final sampleCount = pcmBytes.length ~/ 2;
    if (sampleCount == 0) return -90.0;
    final bd = ByteData.sublistView(pcmBytes);
    double sumSq = 0.0;
    for (int i = 0; i < sampleCount; i++) {
      final s = bd.getInt16(i * 2, Endian.little).toDouble();
      sumSq += s * s;
    }
    final rms = math.sqrt(sumSq / sampleCount) / 32768.0;
    if (rms <= 1e-6) return -90.0;
    return 20.0 * (math.log(rms) / math.ln10);
  }

  Future<void> stop({bool discard = true}) async {
    _isStreaming = false;
    _pcmStagingBuffer.clear();
    final nativeSub = _nativePcmSub;
    _nativePcmSub = null;
    try {
      await nativeSub?.cancel();
    } catch (_) {}

    if (_useContinuousNativeService) {
      try {
        await NativeAudioBridge().stopActiveStream();
      } catch (_) {}
    }

    final sub = _streamSub;
    _streamSub = null;
    try {
      await sub?.cancel();
    } catch (_) {}

    final rec = _recorder;
    _recorder = null;
    if (rec != null) {
      try {
        if (await rec.isRecording()) {
          await rec.stop();
        }
      } catch (_) {}
      try {
        await rec.dispose();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    await stop();
  }
}
