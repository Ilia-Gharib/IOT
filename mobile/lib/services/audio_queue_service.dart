import 'package:flutter/foundation.dart';
import 'native_audio_bridge.dart';

/// صف پخش استریم صوتی زنده PCM 24kHz با پشتیبانی از قطع فوری (Barge-in)
class AudioQueueService {
  static final AudioQueueService _instance = AudioQueueService._internal();
  factory AudioQueueService() => _instance;

  final NativeAudioBridge _native = NativeAudioBridge();

  AudioQueueService._internal();

  ValueNotifier<bool> get isPlayingNotifier => _native.isPlayingNotifier;
  final ValueNotifier<String?> errorNotifier = ValueNotifier<String?>(null);

  bool get isBusy => _native.isPlayingNotifier.value;

  Future<void> playChime() => _native.playWakeChime();

  Future<void> enqueuePcmChunk(Uint8List pcmBytes) => _native.playPcmChunk(pcmBytes);

  Future<void> markTurnComplete() => _native.markTurnComplete();

  Future<void> stopAndClear() => _native.interruptAndFlush();

  void dispose() {}
}
