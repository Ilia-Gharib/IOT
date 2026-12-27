import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'connection_service.dart';
import 'storage_service.dart';

class LiveAuthException implements Exception {
  final String message;
  const LiveAuthException(this.message);

  @override
  String toString() => message;
}

class LiveStageException implements Exception {
  final String errorCode;
  final String stage; // 'client_to_server' | 'server_to_google' | 'gemini_model_response'
  final String message;

  const LiveStageException({
    required this.errorCode,
    required this.stage,
    required this.message,
  });

  @override
  String toString() => message;
}

enum LiveEventType {
  sessionReady,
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

/// کلاینت WebSocket دوطرفه برای اتصال زنده به هسته Gemini 4 Live (/ws/live)
class GeminiLiveService {
  final ConnectionService _conn = ConnectionService();

  WebSocket? _ws;
  HttpClient? _wsHttpClient;
  StreamSubscription? _wsSub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  Completer<void>? _connectCompleter;

  bool _isConnected = false;
  bool _isGeminiReady = false;
  bool _manualClosing = false;
  bool _sessionDesired = false;
  String? _lastToken;
  String? _serverSessionId;
  int _reconnectAttempt = 0;
  int _totalReconnects = 0;
  DateTime _lastTrafficAt = DateTime.now();
  DateTime? _lastOutboundAudioAt;
  DateTime? _quotaCooldownUntil;
  final List<Uint8List> _pendingAudioChunks = [];
  final List<Map<String, dynamic>> _pendingJsonMessages = [];

  static const int _maxAutoReconnectAttempts = 5;

  final StreamController<LiveEvent> _eventController =
      StreamController<LiveEvent>.broadcast();

  Stream<LiveEvent> get events => _eventController.stream;
  bool get isConnected => _isConnected && _ws != null && _ws!.readyState == WebSocket.open;
  bool get isGeminiReady => isConnected && _isGeminiReady;

  void _emitEvent(LiveEvent event) {
    if (!_eventController.isClosed) {
      _eventController.add(event);
    }
  }

  void _completeConnectError(Completer<void> completer, Object error) {
    if (!completer.isCompleted) {
      completer.completeError(error);
    }
    if (identical(_connectCompleter, completer)) {
      _connectCompleter = null;
    }
  }

  Future<String> _resolveHttpBaseUrl() async {
    return _conn.resolveBaseUrlForRequest();
  }

  @visibleForTesting
  Uri buildWsUri(String httpBaseUrl) {
    final sanitized = ConnectionService.sanitizeUrl(httpBaseUrl);
    final raw = sanitized.isNotEmpty ? sanitized : httpBaseUrl.trim();
    final noFragment = raw.split('#').first.trim();
    final base = Uri.parse(noFragment);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final trimmedPath = base.path.endsWith('/') && base.path.length > 1
        ? base.path.substring(0, base.path.length - 1)
        : (base.path == '/' ? '' : base.path);
    final cleanPath = '$trimmedPath/ws/live';
    final explicitPort = (base.hasPort && base.port > 0) ? base.port : null;
    return Uri(
      scheme: wsScheme,
      userInfo: base.userInfo.isNotEmpty ? base.userInfo : null,
      host: base.host,
      port: explicitPort,
      path: cleanPath,
    );
  }

  /// آدرس نهایی اتصال برای dart:io WebSocket.connect (جلوگیری از باگ port=0 در wss بدون پورت)
  Uri _buildConnectUri(String httpBaseUrl, String token, {String? resumeSessionId}) {
    final wsUri = buildWsUri(httpBaseUrl);
    final resolvedPort = (wsUri.hasPort && wsUri.port > 0)
        ? wsUri.port
        : (wsUri.scheme == 'wss' ? 443 : 80);
    final query = <String, String>{};
    if (resumeSessionId != null && resumeSessionId.isNotEmpty) {
      query['resume_session'] = resumeSessionId;
    }
    return Uri(
      scheme: wsUri.scheme,
      userInfo: wsUri.userInfo.isNotEmpty ? wsUri.userInfo : null,
      host: wsUri.host,
      port: resolvedPort,
      path: wsUri.path,
      queryParameters: query.isNotEmpty ? query : null,
    );
  }

  Future<void> connect(String token) async {
    if (isConnected) return;
    if (_connectCompleter != null) {
      return _connectCompleter!.future;
    }

    if (_quotaCooldownUntil != null && DateTime.now().isBefore(_quotaCooldownUntil!)) {
      final rem = _quotaCooldownUntil!.difference(DateTime.now()).inSeconds + 1;
      throw LiveStageException(
        errorCode: 'GEMINI_QUOTA_EXCEEDED',
        stage: 'gemini_model_response',
        message: 'محدودیت سهمیه/نرخ جمینای (429): لطفاً $rem ثانیه دیگر دوباره تلاش کنید.',
      );
    }

    _manualClosing = false;
    _sessionDesired = true;
    _lastToken = token;
    _reconnectAttempt = 0;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final completer = Completer<void>();
    completer.future.catchError((_) {}); // Prevent unhandled error if onError fires before await
    _connectCompleter = completer;

    var baseUrl = await _resolveHttpBaseUrl();
    try {
      await _connectInternal(baseUrl, token, completer);
      await completer.future.timeout(
        const Duration(seconds: 25),
        onTimeout: () {
          throw const LiveStageException(
            errorCode: 'CLIENT_TO_SERVER_TIMEOUT',
            stage: 'client_to_server',
            message: 'مرحله «اتصال گوشی به سرور آوا» (دست‌دهی /ws/live) با تایم‌اوت مواجه شد.',
          );
        },
      );
      _conn.recordSuccess();
    } on LiveAuthException {
      await _cleanupSocket(emitDisconnect: false, completePendingConnect: false);
      _connectCompleter = null;
      rethrow;
    } catch (e) {
      await _cleanupSocket(emitDisconnect: false, completePendingConnect: false);
      final connMode = await StorageService.getConnectionMode();
      final failoverUrl = await _conn.handleRequestFailure(baseUrl);
      final isForbiddenFailover =
          connMode == StorageService.modeOffline && failoverUrl.startsWith('https://');
      if (failoverUrl != baseUrl && !isForbiddenFailover && !_manualClosing) {
        debugPrint('[GeminiLiveService] تلاش مجدد WebSocket روی آدرس جایگزین: $failoverUrl');
        final retryCompleter = Completer<void>();
        retryCompleter.future.catchError((_) {});
        _connectCompleter = retryCompleter;
        try {
          await _connectInternal(failoverUrl, token, retryCompleter);
          await retryCompleter.future.timeout(
            const Duration(seconds: 25),
            onTimeout: () {
              throw const LiveStageException(
                errorCode: 'CLIENT_TO_SERVER_TIMEOUT',
                stage: 'client_to_server',
                message: 'مرحله «اتصال مجدد گوشی به سرور آوا» با تایم‌اوت مواجه شد.',
              );
            },
          );
          _conn.recordSuccess();
        } on LiveAuthException {
          await _cleanupSocket(emitDisconnect: false, completePendingConnect: false);
          _connectCompleter = null;
          rethrow;
        } catch (e2) {
          await _cleanupSocket(emitDisconnect: false, completePendingConnect: false);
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
    final displayWsUri = buildWsUri(baseUrl);
    final connectUri = _buildConnectUri(baseUrl, token, resumeSessionId: _serverSessionId);
    final isLocalWs = connectUri.scheme == 'ws';
    debugPrint('[GeminiLiveService] Connecting to $displayWsUri (local=$isLocalWs, resume=$_serverSessionId)');

    final connectTimeout = connectUri.scheme == 'wss'
        ? const Duration(seconds: 15)
        : const Duration(seconds: 7);

    HttpClient? boundClient;
    if (isLocalWs) {
      _conn.setLocalWebSocketActive(true);
      boundClient = await _conn.createBoundLocalHttpClient(connectionTimeout: connectTimeout);
      _wsHttpClient = boundClient;
    }

    final WebSocket socket;
    try {
      socket = await WebSocket.connect(
        connectUri.toString(),
        headers: token.isNotEmpty ? {'Authorization': 'Bearer $token'} : null,
        customClient: boundClient,
      ).timeout(connectTimeout, onTimeout: () {
        throw TimeoutException('WebSocket handshake timeout');
      });
    } on WebSocketException catch (wsErr) {
      try { boundClient?.close(force: true); } catch (_) {}
      final msg = wsErr.message;
      if (msg.contains('HTTP status code: 401') || msg.contains('HTTP status code: 403')) {
        const authErr = LiveAuthException(
          'نشست کاربری شما نامعتبر یا منقضی شده است. لطفاً دوباره وارد شوید.',
        );
        _emitEvent(LiveEvent(LiveEventType.error, data: {
          'error_code': 'AUTH_EXPIRED',
          'error_stage': 'client_to_server',
          'message': authErr.message,
          'detail': authErr.message,
        }));
        throw authErr;
      }
      unawaited(_conn.recordNetworkFailure(
        stage: 'ws_live_client_to_server',
        targetUrl: baseUrl,
        errorDetail: 'WebSocketException: $msg',
      ));
      throw LiveStageException(
        errorCode: 'CLIENT_TO_SERVER_WS_ERROR',
        stage: 'client_to_server',
        message: 'مرحله «اتصال گوشی به سرور آوا» شکست خورد ($displayWsUri): $msg',
      );
    } on TimeoutException {
      try { boundClient?.close(force: true); } catch (_) {}
      unawaited(_conn.recordNetworkFailure(
        stage: 'ws_live_client_to_server',
        targetUrl: baseUrl,
        errorDetail: 'TimeoutException connecting to $displayWsUri',
      ));
      throw LiveStageException(
        errorCode: 'CLIENT_TO_SERVER_TIMEOUT',
        stage: 'client_to_server',
        message: 'مرحله «اتصال گوشی به سرور آوا» با تایم‌اوت مواجه شد ($displayWsUri). شبکه/وای‌فای را بررسی کنید.',
      );
    } on SocketException catch (sockErr) {
      try { boundClient?.close(force: true); } catch (_) {}
      final errDetail = 'SocketException: ${sockErr.message} (errno=${sockErr.osError?.errorCode}, addr=${sockErr.address?.address}:${sockErr.port})';
      unawaited(_conn.recordNetworkFailure(
        stage: 'ws_live_client_to_server',
        targetUrl: baseUrl,
        errorDetail: errDetail,
      ));
      throw LiveStageException(
        errorCode: 'CLIENT_TO_SERVER_SOCKET_ERROR',
        stage: 'client_to_server',
        message: 'مرحله «اتصال گوشی به سرور آوا» برقرار نشد ($displayWsUri): ${sockErr.message}',
      );
    } catch (e) {
      try { boundClient?.close(force: true); } catch (_) {}
      throw LiveStageException(
        errorCode: 'CLIENT_TO_SERVER_ERROR',
        stage: 'client_to_server',
        message: 'خطا در برقراری اتصال WebSocket ($displayWsUri): $e',
      );
    }

    _ws = socket;
    socket.pingInterval = const Duration(seconds: 20);

    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      final silenceSec = DateTime.now().difference(_lastTrafficAt).inSeconds;
      if (silenceSec >= 32) {
        debugPrint('[GeminiLiveService] WebSocket heartbeat timeout (${silenceSec}s) -> resetting socket');
        try {
          _ws?.close(1001, 'heartbeat_timeout').catchError((_) {});
        } catch (_) {}
        return;
      }
      sendJson({'type': 'ping'});
    });

    _lastTrafficAt = DateTime.now();
    _wsSub = socket.listen(
      (dynamic message) {
        _lastTrafficAt = DateTime.now();
        if (message is List<int>) {
          final bytes = message is Uint8List ? message : Uint8List.fromList(message);
          if (bytes.isNotEmpty) {
            _emitEvent(LiveEvent(LiveEventType.audioPcm, audioBytes: bytes));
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
            case 'ping':
              sendJson({'type': 'pong', 'ts': payload['ts']});
              break;
            case 'status':
              final sid = payload['session_id']?.toString();
              if (sid != null && sid.isNotEmpty) {
                _serverSessionId = sid;
              }
              final st = (payload['status'] ?? '').toString().toLowerCase();
              if (st == 'session_ready') {
                _isConnected = true;
                if (!readyCompleter.isCompleted) {
                  readyCompleter.complete();
                }
                _connectCompleter = null;
                _emitEvent(LiveEvent(LiveEventType.sessionReady, data: payload));
              } else if (st == 'connected') {
                _isConnected = true;
                _isGeminiReady = true;
                _reconnectAttempt = 0;
                _flushPendingAudio();
                if (!readyCompleter.isCompleted) {
                  readyCompleter.complete();
                }
                _connectCompleter = null;
                _emitEvent(LiveEvent(LiveEventType.connected, data: payload));
              } else if (st == 'superseded') {
                _sessionDesired = false;
              } else if (st == 'reconnecting') {
                _isGeminiReady = false;
                _emitEvent(LiveEvent(LiveEventType.reconnecting, data: payload));
              }
              break;
            case 'input_transcription':
              _emitEvent(LiveEvent(LiveEventType.inputTranscription, data: payload));
              break;
            case 'output_transcription':
              _emitEvent(LiveEvent(LiveEventType.outputTranscription, data: payload));
              break;
            case 'model_text':
              _emitEvent(LiveEvent(LiveEventType.modelText, data: payload));
              break;
            case 'tool_call':
              _emitEvent(LiveEvent(LiveEventType.toolCall, data: payload));
              break;
            case 'tool_result':
              _emitEvent(LiveEvent(LiveEventType.toolResult, data: payload));
              break;
            case 'interrupt':
              _emitEvent(LiveEvent(LiveEventType.interrupt, data: payload));
              break;
            case 'turn_complete':
              _emitEvent(LiveEvent(LiveEventType.turnComplete, data: payload));
              break;
            case 'error':
              final errCode = (payload['error_code'] ?? '').toString().toUpperCase();
              final errStage = (payload['error_stage'] ?? 'server_to_google').toString();
              final errDetail =
                  (payload['message'] ?? payload['detail'])?.toString() ?? 'خطا در اتصال به Gemini Live';
              final lowErr = '$errCode $errDetail'.toLowerCase();
              if (errCode == 'GEMINI_QUOTA_EXCEEDED' ||
                  lowErr.contains('429') ||
                  lowErr.contains('quota') ||
                  lowErr.contains('resource_exhausted')) {
                final retrySec = (payload['retry_after_seconds'] as num?)?.toInt() ?? 60;
                _quotaCooldownUntil = DateTime.now().add(Duration(seconds: retrySec >= 60 ? retrySec : 60));
                _sessionDesired = false;
                _reconnectTimer?.cancel();
              }
              final normalizedPayload = <String, dynamic>{
                ...payload,
                'error_code': errCode,
                'error_stage': errStage,
                'message': errDetail,
                'detail': errDetail,
              };
              _emitEvent(LiveEvent(LiveEventType.error, data: normalizedPayload));
              if (!readyCompleter.isCompleted) {
                if (errCode == 'AUTH_EXPIRED' || errCode == 'TOKEN_EXPIRED' || errCode == 'UNAUTHORIZED') {
                  _completeConnectError(readyCompleter, LiveAuthException(errDetail));
                } else {
                  _completeConnectError(
                    readyCompleter,
                    LiveStageException(errorCode: errCode, stage: errStage, message: errDetail),
                  );
                }
              }
              break;
          }
        }
      },
      onError: (Object err) {
        debugPrint('[GeminiLiveService] WebSocket error: $err');
        _isConnected = false;
        _isGeminiReady = false;
        _conn.setLocalWebSocketActive(false);
        _completeConnectError(readyCompleter, err);
        _emitEvent(LiveEvent(LiveEventType.error, data: {
          'error_code': 'WS_NETWORK_ERROR',
          'error_stage': 'client_to_server',
          'message': 'مرحله «ارتباط گوشی با سرور آوا» دچار خطای شبکه شد: $err',
          'detail': 'مرحله «ارتباط گوشی با سرور آوا» دچار خطای شبکه شد: $err',
        }));
      },
      onDone: () {
        final closeCode = socket.closeCode;
        debugPrint('[GeminiLiveService] WebSocket closed (code=$closeCode)');
        _isConnected = false;
        _isGeminiReady = false;
        _conn.setLocalWebSocketActive(false);
        _pingTimer?.cancel();
        _pingTimer = null;
        if (!readyCompleter.isCompleted) {
          if (closeCode == 1008) {
            _completeConnectError(
              readyCompleter,
              const LiveAuthException(
                'نشست کاربری شما منقضی یا نامعتبر است. لطفاً دوباره وارد شوید.',
              ),
            );
          } else {
            _completeConnectError(
              readyCompleter,
              LiveStageException(
                errorCode: 'WS_CLOSED',
                stage: 'client_to_server',
                message: 'اتصال WebSocket با سرور آوا بسته شد (کد $closeCode).',
              ),
            );
          }
        }
        if (!_manualClosing) {
          if (closeCode == 1000 || closeCode == 1013) {
            _sessionDesired = false;
            _emitEvent(LiveEvent(LiveEventType.disconnected, data: {
              'close_code': closeCode,
            }));
          } else if (closeCode == 1008) {
            _sessionDesired = false;
            _emitEvent(const LiveEvent(LiveEventType.error, data: {
              'error_code': 'AUTH_EXPIRED',
              'error_stage': 'client_to_server',
              'detail': 'نشست کاربری شما منقضی یا نامعتبر است. لطفاً دوباره وارد شوید.',
            }));
            _emitEvent(LiveEvent(LiveEventType.disconnected, data: {
              'close_code': closeCode,
            }));
          } else if (_sessionDesired &&
              _lastToken != null &&
              _reconnectAttempt < _maxAutoReconnectAttempts &&
              (_quotaCooldownUntil == null || !DateTime.now().isBefore(_quotaCooldownUntil!))) {
            _scheduleAutoReconnect();
          } else {
            _emitEvent(LiveEvent(LiveEventType.disconnected, data: {
              'close_code': closeCode,
            }));
          }
        }
      },
      cancelOnError: false,
    );
  }

  void _flushPendingAudio() {
    if (!isConnected) return;
    while (_pendingJsonMessages.isNotEmpty) {
      final msg = _pendingJsonMessages.removeAt(0);
      sendJson(msg);
    }
    while (_pendingAudioChunks.isNotEmpty) {
      final chunk = _pendingAudioChunks.removeAt(0);
      try {
        if (_ws != null && _ws!.readyState == WebSocket.open) {
          _ws!.add(chunk);
        } else {
          break;
        }
      } catch (e) {
        debugPrint('[GeminiLiveService] _flushPendingAudio error: $e');
        break;
      }
    }
  }

  void sendPcmAudio(Uint8List pcmBytes) {
    if (pcmBytes.isEmpty) return;
    final now = DateTime.now();
    if (_lastOutboundAudioAt != null) {
      final gapMs = now.difference(_lastOutboundAudioAt!).inMilliseconds;
      if (gapMs > 120) {
        debugPrint('[GeminiLiveService] Outbound mic chunk gap=${gapMs}ms');
      }
    }
    _lastOutboundAudioAt = now;
    if (isGeminiReady && _ws != null && _ws!.readyState == WebSocket.open) {
      try {
        _ws!.add(pcmBytes);
      } catch (e) {
        debugPrint('[GeminiLiveService] sendPcmAudio socket error: $e');
      }
    } else if (_isConnected || _connectCompleter != null) {
      if (_pendingAudioChunks.length >= 120) {
        _pendingAudioChunks.removeAt(0);
      }
      _pendingAudioChunks.add(pcmBytes);
    }
  }

  void sendJson(Map<String, dynamic> payload) {
    try {
      if (_ws != null && _ws!.readyState == WebSocket.open) {
        _ws!.add(jsonEncode(payload));
      }
    } catch (e) {
      debugPrint('[GeminiLiveService] sendJson socket error: $e');
    }
  }

  void sendAudioStreamEnd() {
    sendJson({'type': 'audio_stream_end'});
  }

  void sendText(String text, {bool endOfTurn = true}) {
    final clean = text.trim();
    if (clean.isEmpty) return;
    final payload = {
      'type': 'text',
      'text': clean,
      'end_of_turn': endOfTurn,
    };
    if (isGeminiReady) {
      sendJson(payload);
    } else if (_isConnected || _connectCompleter != null) {
      _pendingJsonMessages.add(payload);
    }
  }

  void _scheduleAutoReconnect() {
    if (_manualClosing || !_sessionDesired || _lastToken == null) return;
    if (_quotaCooldownUntil != null && DateTime.now().isBefore(_quotaCooldownUntil!)) {
      _sessionDesired = false;
      return;
    }
    _reconnectAttempt++;
    _totalReconnects++;
    final backoffSec = (2 * (1 << (_reconnectAttempt - 1))).clamp(2, 30);
    debugPrint('[GeminiLiveService] Auto-reconnect attempt $_reconnectAttempt/$_maxAutoReconnectAttempts (total=$_totalReconnects) in ${backoffSec}s');
    _emitEvent(LiveEvent(LiveEventType.reconnecting, data: {
      'attempt': _reconnectAttempt,
      'delay_seconds': backoffSec,
    }));
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: backoffSec), () async {
      if (_manualClosing || !_sessionDesired || _lastToken == null) return;
      try {
        await connect(_lastToken!);
      } on LiveAuthException {
        _sessionDesired = false;
      } catch (e) {
        if (_sessionDesired && !_manualClosing && _reconnectAttempt < _maxAutoReconnectAttempts) {
          _scheduleAutoReconnect();
        } else {
          _emitEvent(LiveEvent(LiveEventType.disconnected, data: {
            'reason': e.toString(),
          }));
        }
      }
    });
  }

  Future<void> disconnect() async {
    _manualClosing = true;
    _sessionDesired = false;
    _serverSessionId = null;
    _lastOutboundAudioAt = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _cleanupSocket(emitDisconnect: false);
  }

  Future<void> _cleanupSocket({
    required bool emitDisconnect,
    bool completePendingConnect = true,
  }) async {
    _pingTimer?.cancel();
    _pingTimer = null;
    _pendingAudioChunks.clear();
    _pendingJsonMessages.clear();
    _isConnected = false;
    _isGeminiReady = false;
    _conn.setLocalWebSocketActive(false);
    if (completePendingConnect &&
        _connectCompleter != null &&
        !_connectCompleter!.isCompleted) {
      _connectCompleter!.completeError(Exception('اتصال WebSocket لغو شد.'));
      _connectCompleter = null;
    }
    try {
      await _wsSub?.cancel();
    } catch (_) {}
    _wsSub = null;
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
    try {
      _wsHttpClient?.close(force: true);
    } catch (_) {}
    _wsHttpClient = null;
    if (emitDisconnect) {
      _emitEvent(const LiveEvent(LiveEventType.disconnected));
    }
  }

  void dispose() {
    _manualClosing = true;
    _sessionDesired = false;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    _conn.setLocalWebSocketActive(false);
    if (_connectCompleter != null && !_connectCompleter!.isCompleted) {
      _connectCompleter!.completeError(Exception('سرویس WebSocket بسته شد.'));
      _connectCompleter = null;
    }
    try { _wsSub?.cancel(); } catch (_) {}
    try { _ws?.close().catchError((_) {}); } catch (_) {}
    try { _wsHttpClient?.close(force: true); } catch (_) {}
    if (!_eventController.isClosed) {
      _eventController.close();
    }
  }
}
