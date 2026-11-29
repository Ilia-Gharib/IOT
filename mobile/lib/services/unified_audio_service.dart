import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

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
  bool _isStreaming = false;
  DateTime? _streamStartTime;

  bool get isStreaming => _isStreaming;
  bool get isRecording => _isStreaming;

  Future<bool> checkAndRequestPermission() async {
    final status = await Permission.microphone.status;
    if (status.isGranted) return true;
    final res = await Permission.microphone.request();
    return res.isGranted;
  }

  Future<void> startPcmStream({
    required OnPcmAudioChunk onChunk,
  }) async {
    await stop();

    final hasPerm = await checkAndRequestPermission();
    if (!hasPerm) {
      throw Exception('مجوز استفاده از میکروفون صادر نشده است.');
    }

    _recorder = AudioRecorder();
    _streamStartTime = DateTime.now();

    final stream = await _recorder!.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
      ),
    );

    _isStreaming = true;
    _streamSub = stream.listen(
      (Uint8List chunk) {
        if (!_isStreaming || chunk.isEmpty) return;
        final rmsDb = _computeRmsDb(chunk);
        onChunk(chunk, rmsDb);
      },
      onError: (Object err) {
        debugPrint('[UnifiedAudioService] PCM stream error: $err');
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
    await _streamSub?.cancel();
    _streamSub = null;

    if (_recorder != null) {
      try {
        if (await _recorder!.isRecording()) {
          await _recorder!.stop();
        }
      } catch (_) {}
      try {
        await _recorder!.dispose();
      } catch (_) {}
      _recorder = null;
    }
  }

  Future<void> dispose() async {
    await stop();
  }
}
