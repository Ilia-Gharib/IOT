import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'connection_service.dart';
import 'storage_service.dart';

enum LiveEventType {
  connected,
  reconnecting,
  audioPcm,
  inputTranscription,
  outputTranscription,
  modelText,
  toolCall,
  toolResult,
  interrupt,
  turnComplete,
  error,
  disconnected,
}

class LiveEvent {
  final LiveEventType type;
  final Map<String, dynamic>? data;
  final Uint8List? audioBytes;

  const LiveEvent(this.type, {this.data, this.audioBytes});
}

/// کلاینت WebSocket دوطرفه برای اتصال زنده به هسته Gemini 3.8 Live (/ws/live)
class GeminiLiveService {
  final ConnectionService _conn = ConnectionService();

  WebSocket? _ws;
  StreamSubscription? _wsSub;
  Timer? _pingTimer;
  Completer<void>? _connectCompleter;

  bool _isConnected = false;
  bool _manualClosing = false;
  final List<Uint8List> _pendingAudioChunks = [];

  final StreamController<LiveEvent> _eventController =
      StreamController<LiveEvent>.broadcast();

  Stream<LiveEvent> get events => _eventController.stream;
  bool get isConnected => _isConnected && _ws != null && _ws!.readyState == WebSocket.open;

  Future<String> _resolveHttpBaseUrl() async {
    final mode = await StorageService.getConnectionMode();
    if (mode == StorageService.modeOffline) {
      final local = await StorageService.getLocalUrl();
      return ConnectionService.sanitizeUrl(
          local.isNotEmpty ? local : ConnectionService.defaultLocalUrl);
    }
    if (mode == StorageService.modeOnline) {
      final remote = await StorageService.getRemoteUrl();
      return ConnectionService.sanitizeUrl(
          remote.isNotEmpty ? remote : ConnectionService.defaultRemoteUrl);
    }
    return _conn.activeBaseUrl;
  }

  @visibleForTesting
  Uri buildWsUri(String httpBaseUrl) {
    final base = Uri.parse(httpBaseUrl);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final cleanPath = base.path.endsWith('/')
        ? '${base.path}ws/live'
        : '${base.path}/ws/live';
    return base.replace(
      scheme: wsScheme,
      path: cleanPath,
    );
  }

  Future<void> connect(String token) async {
    if (isConnected) return;
    if (_connectCompleter != null) {
      return _connectCompleter!.future;
    }

    _manualClosing = false;
    final completer = Completer<void>();
    _connectCompleter = completer;

    var baseUrl = await _resolveHttpBaseUrl();
    try {
      await _connectInternal(baseUrl, token, completer);
      await completer.future;
      _conn.recordSuccess();
    } catch (e) {
      final failoverUrl = await _conn.handleRequestFailure(baseUrl);
      if (failoverUrl != baseUrl && !_manualClosing) {
        debugPrint('[GeminiLiveService] تلاش مجدد WebSocket روی آدرس جایگزین: $failoverUrl');
        final retryCompleter = Completer<void>();
        _connectCompleter = retryCompleter;
        try {
          await _connectInternal(failoverUrl, token, retryCompleter);
          await retryCompleter.future;
          _conn.recordSuccess();
        } catch (e2) {
          _connectCompleter = null;
          rethrow;
        }
      } else {
        _connectCompleter = null;
        rethrow;
      }
    }
  }

  Future<void> _connectInternal(
    String baseUrl,
    String token,
    Completer<void> readyCompleter,
  ) async {
    await _cleanupSocket(emitDisconnect: false, completePendingConnect: false);
    final wsUri = buildWsUri(baseUrl);
    debugPrint('[GeminiLiveService] Connecting to $wsUri');

    final socket = await WebSocket.connect(
      wsUri.toString(),
      headers: {'Authorization': 'Bearer $token'},
    ).timeout(const Duration(seconds: 10));

    _ws = socket;
    socket.pingInterval = const Duration(seconds: 20);

    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      sendJson({'type': 'ping'});
    });

    _wsSub = socket.listen(
      (dynamic message) {
        if (message is List<int>) {
          final bytes = message is Uint8List ? message : Uint8List.fromList(message);
          if (bytes.isNotEmpty) {
            _eventController.add(LiveEvent(LiveEventType.audioPcm, audioBytes: bytes));
          }
          return;
        }

        if (message is String) {
          Map<String, dynamic>? payload;
          try {
            final decoded = jsonDecode(message);
            if (decoded is Map<String, dynamic>) {
              payload = decoded;
            }
          } catch (_) {}
          if (payload == null) return;

          final type = (payload['type'] ?? '').toString().toLowerCase();
          switch (type) {
            case 'pong':
              break;
            case 'status':
              final st = (payload['status'] ?? '').toString().toLowerCase();
              if (st == 'connected') {
                _isConnected = true;
                _flushPendingAudio();
                if (!readyCompleter.isCompleted) {
                  readyCompleter.complete();
                }
                _connectCompleter = null;
                _eventController.add(LiveEvent(LiveEventType.connected, data: payload));
              } else if (st == 'reconnecting') {
                _eventController.add(LiveEvent(LiveEventType.reconnecting, data: payload));
              }
              break;
            case 'input_transcription':
              _eventController.add(LiveEvent(LiveEventType.inputTranscription, data: payload));
              break;
            case 'output_transcription':
              _eventController.add(LiveEvent(LiveEventType.outputTranscription, data: payload));
              break;
            case 'model_text':
              _eventController.add(LiveEvent(LiveEventType.modelText, data: payload));
              break;
            case 'tool_call':
              _eventController.add(LiveEvent(LiveEventType.toolCall, data: payload));
              break;
            case 'tool_result':
              _eventController.add(LiveEvent(LiveEventType.toolResult, data: payload));
              break;
            case 'interrupt':
              _eventController.add(LiveEvent(LiveEventType.interrupt, data: payload));
              break;
            case 'turn_complete':
              _eventController.add(LiveEvent(LiveEventType.turnComplete, data: payload));
              break;
            case 'error':
              _eventController.add(LiveEvent(LiveEventType.error, data: payload));
              if (!readyCompleter.isCompleted) {
                readyCompleter.completeError(
                  Exception(payload['detail']?.toString() ?? 'Gemini Live error'),
                );
                _connectCompleter = null;
              }
              break;
          }
        }
      },
      onError: (Object err) {
        debugPrint('[GeminiLiveService] WebSocket error: $err');
        _isConnected = false;
        if (!readyCompleter.isCompleted) {
          readyCompleter.completeError(err);
          _connectCompleter = null;
        }
        _eventController.add(LiveEvent(LiveEventType.error, data: {
          'error_code': 'WS_NETWORK_ERROR',
          'detail': 'خطا در ارتباط زنده با سرور: $err',
        }));
      },
      onDone: () {
        final closeCode = socket.closeCode;
        debugPrint('[GeminiLiveService] WebSocket closed (code=$closeCode)');
        _isConnected = false;
        _pingTimer?.cancel();
        _pingTimer = null;
        if (!readyCompleter.isCompleted) {
          readyCompleter.completeError(
            Exception('اتصال WebSocket بسته شد (کد $closeCode)'),
          );
          _connectCompleter = null;
        }
        if (!_manualClosing) {
          if (closeCode == 1008) {
            _eventController.add(const LiveEvent(LiveEventType.error, data: {
              'error_code': 'AUTH_EXPIRED',
              'detail': 'نشست کاربری شما منقضی یا نامعتبر است. لطفاً دوباره وارد شوید.',
            }));
          }
          _eventController.add(LiveEvent(LiveEventType.disconnected, data: {
            'close_code': closeCode,
          }));
        }
      },
      cancelOnError: false,
    );
  }

  void _flushPendingAudio() {
    if (!isConnected) return;
    while (_pendingAudioChunks.isNotEmpty) {
      final chunk = _pendingAudioChunks.removeAt(0);
      _ws?.add(chunk);
    }
  }

  void sendPcmAudio(Uint8List pcmBytes) {
    if (pcmBytes.isEmpty) return;
    if (isConnected) {
      _ws!.add(pcmBytes);
    } else if (_connectCompleter != null && _pendingAudioChunks.length < 60) {
      _pendingAudioChunks.add(pcmBytes);
    }
  }

  void sendJson(Map<String, dynamic> payload) {
    if (_ws != null && _ws!.readyState == WebSocket.open) {
      _ws!.add(jsonEncode(payload));
    }
  }

  void sendAudioStreamEnd() {
    sendJson({'type': 'audio_stream_end'});
  }

  void sendText(String text, {bool endOfTurn = true}) {
    final clean = text.trim();
    if (clean.isEmpty) return;
    sendJson({
      'type': 'text',
      'text': clean,
      'end_of_turn': endOfTurn,
    });
  }

  Future<void> disconnect() async {
    _manualClosing = true;
    await _cleanupSocket(emitDisconnect: false);
  }

  Future<void> _cleanupSocket({
    required bool emitDisconnect,
    bool completePendingConnect = true,
  }) async {
    _pingTimer?.cancel();
    _pingTimer = null;
    _pendingAudioChunks.clear();
    _isConnected = false;
    if (completePendingConnect &&
        _connectCompleter != null &&
        !_connectCompleter!.isCompleted) {
      _connectCompleter!.completeError(Exception('اتصال WebSocket لغو شد.'));
      _connectCompleter = null;
    }
    await _wsSub?.cancel();
    _wsSub = null;
    if (_ws != null) {
      try {
        await _ws!.close(1000, 'client_closed');
      } catch (_) {}
      _ws = null;
    }
    if (emitDisconnect) {
      _eventController.add(const LiveEvent(LiveEventType.disconnected));
    }
  }

  Future<void> dispose() async {
    await disconnect();
    await _eventController.close();
  }
}
