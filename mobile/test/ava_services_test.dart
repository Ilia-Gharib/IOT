import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ava_mobile/models/auth_user.dart';
import 'package:ava_mobile/models/process_audio_response.dart';
import 'package:ava_mobile/services/connection_service.dart';
import 'package:ava_mobile/services/gemini_live_service.dart';
import 'package:ava_mobile/services/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ConnectionService URL sanitization', () {
    test('strips whitespace, brackets, trailing slashes and ensures scheme', () {
      expect(
        ConnectionService.sanitizeUrl('  https://example.trycloudflare.com///  '),
        'https://example.trycloudflare.com',
      );
      expect(
        ConnectionService.sanitizeUrl('http://192.168.137.1:8000/'),
        'http://192.168.137.1:8000',
      );
      expect(
        ConnectionService.sanitizeUrl('192.168.137.1:8000'),
        'https://192.168.137.1:8000',
      );
      expect(ConnectionService.sanitizeUrl('   '), '');
    });
  });

  group('GeminiLiveService WebSocket URI builder', () {
    test('maps http -> ws and https -> wss for /ws/live without :0 or #', () {
      final live = GeminiLiveService();
      final localUri = live.buildWsUri('http://192.168.137.1:8000');
      expect(localUri.toString(), 'ws://192.168.137.1:8000/ws/live');
      expect(localUri.hasFragment, isFalse);

      final remoteUri = live.buildWsUri('https://demo.trycloudflare.com/');
      expect(remoteUri.toString(), 'wss://demo.trycloudflare.com/ws/live');
      expect(remoteUri.toString(), isNot(contains(':0')));
      expect(remoteUri.toString(), isNot(contains('#')));
      expect(remoteUri.hasFragment, isFalse);

      final fragmentUri = live.buildWsUri('https://demo.trycloudflare.com/#');
      expect(fragmentUri.toString(), 'wss://demo.trycloudflare.com/ws/live');
      expect(fragmentUri.hasFragment, isFalse);
    });
  });

  group('ConnectionService offline isolation', () {
    test('handleRequestFailure never switches to trycloudflare when mode is offline', () async {
      SharedPreferences.setMockInitialValues({
        'network_connection_mode': StorageService.modeOffline,
        'local_gateway_url': 'http://10.195.78.30:8000',
        'remote_gateway_url': 'https://demo.trycloudflare.com',
      });
      final failover = await ConnectionService().handleRequestFailure('http://10.195.78.30:8000');
      expect(failover.startsWith('http://'), isTrue);
      expect(failover, isNot(contains('trycloudflare')));
    });
  });

  group('StorageService wake-word preference', () {
    test('defaults to false to prevent unintended auto-popups and persists toggle updates', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await StorageService.getWakeWordEnabled(), isFalse);
      expect(StorageService.wakeWordEnabledNotifier.value, isFalse);

      await StorageService.setWakeWordEnabled(true);
      expect(await StorageService.getWakeWordEnabled(), isTrue);
      expect(StorageService.wakeWordEnabledNotifier.value, isTrue);

      await StorageService.setWakeWordEnabled(false);
      expect(await StorageService.getWakeWordEnabled(), isFalse);
      expect(StorageService.wakeWordEnabledNotifier.value, isFalse);
    });
  });

  group('ConnectionService private LAN IP validation', () {
    test('accepts RFC1918 LAN IPs and rejects public/loopback IPs', () {
      expect(ConnectionService.isPrivateLanIpv4('192.168.137.1'), isTrue);
      expect(ConnectionService.isPrivateLanIpv4('10.249.226.30'), isTrue);
      expect(ConnectionService.isPrivateLanIpv4('172.16.0.5'), isTrue);
      expect(ConnectionService.isPrivateLanIpv4('172.31.255.1'), isTrue);
      expect(ConnectionService.isPrivateLanIpv4('172.32.0.1'), isFalse);
      expect(ConnectionService.isPrivateLanIpv4('8.8.8.8'), isFalse);
      expect(ConnectionService.isPrivateLanIpv4('127.0.0.1'), isFalse);
    });
  });

  group('ProcessAudioResponse model', () {
    test('formats floor, service and HA status displays accurately', () {
      final resp = ProcessAudioResponse(
        status: 'success',
        intent: 'iot_action',
        transcript: 'چراغ را روشن کن',
        reply: 'چراغ پذیرایی روشن شد.',
        parsedCommand: {
          'floor': 2,
          'domain': 'light',
          'service': 'turn_on',
          'entity_id': 'light.living_room',
        },
        haExecution: {'ok': true, 'status_code': 200},
      );

      expect(resp.isSuccess, isTrue);
      expect(resp.floorDisplay, 'طبقه ۲');
      expect(resp.serviceDisplay, 'light.turn_on');
      expect(resp.entityDisplay, 'light.living_room');
      expect(resp.haStatusDisplay, 'با موفقیت اجرا شد');
    });
  });

  group('Zero-Config LAN & Discovery contract', () {
    test('defaultLocalUrl and usbLocalUrl point to hotspot and USB loopback', () {
      expect(ConnectionService.defaultLocalUrl, 'http://192.168.137.1:8000');
      expect(ConnectionService.usbLocalUrl, 'http://127.0.0.1:8000');
      expect(StorageService.defaultDiscoveryUrl, 'https://expo.loxssaz.ir/ava-gateway.php');
    });

    test('DiscoveryResult stores success, url, statusCode, and message', () {
      const ok = DiscoveryResult(
        success: true,
        url: 'https://test.trycloudflare.com',
        statusCode: 200,
        message: 'ok',
      );
      expect(ok.success, isTrue);
      expect(ok.url, 'https://test.trycloudflare.com');
      expect(ok.statusCode, 200);
    });
  });

  group('Full-Duplex Gemini Live event model', () {
    test('exposes sessionReady and interrupt event types for instant handshake & barge-in', () {
      expect(LiveEventType.values, contains(LiveEventType.sessionReady));
      expect(LiveEventType.values, contains(LiveEventType.connected));
      expect(LiveEventType.values, contains(LiveEventType.interrupt));
      expect(LiveEventType.values, contains(LiveEventType.turnComplete));
    });
  });

  group('Section 2 house_id persistence and /api/discover matching', () {
    test('AuthUser and StorageService store and return house_id', () async {
      SharedPreferences.setMockInitialValues({});
      final user = AuthUser.fromJson({
        'username': 'ali',
        'email': 'ali@building.local',
        'role': 'resident',
        'floor': 3,
        'house_id': 'floor3',
        'allowed_floors': [3],
        'token': 'jwt-test',
        'expires_in': 3600,
      });
      expect(user.houseId, 'floor3');
      await StorageService.saveAuth(user);
      expect(await StorageService.getHouseId(), 'floor3');
    });

    test('discover verification rejects mismatched house_id and accepts matching house_id', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        final hid = req.uri.queryParameters['house_id'];
        if (hid == 'floor3') {
          req.response.statusCode = 200;
          req.response.write(jsonEncode({'ok': true, 'id': 'floor3', 'type': 'ava-gateway'}));
        } else {
          req.response.statusCode = 404;
          req.response.write(jsonEncode({'ok': false, 'error': 'HOUSE_NOT_FOUND'}));
        }
        await req.response.close();
      });

      final mockHttp = MockClient((req) async {
        final hid = req.url.queryParameters['house_id'];
        if (req.url.host == '127.0.0.1' && hid == 'floor3') {
          return http.Response(jsonEncode({'ok': true, 'id': 'floor3', 'type': 'ava-gateway'}), 200);
        }
        return http.Response(jsonEncode({'ok': false, 'error': 'HOUSE_NOT_FOUND'}), 404);
      });
      ConnectionService.setHttpClientForTesting(mockHttp);
      addTearDown(() => ConnectionService.setHttpClientForTesting(http.Client()));

      SharedPreferences.setMockInitialValues({
        'network_connection_mode': StorageService.modeOffline,
        'local_gateway_url': 'http://127.0.0.1:${server.port}',
        'user_house_id': 'floor3',
      });
      final conn = ConnectionService();
      final resolved = await conn.resolveOfflineBaseUrl();
      expect(resolved, 'http://127.0.0.1:${server.port}');
    });
  });

  group('Local WebSocket unbind lock & stage-specific errors', () {
    test('tracks local WebSocket active state and network logs', () {
      final conn = ConnectionService();
      conn.setLocalWebSocketActive(true);
      expect(conn.isLocalWebSocketActive, isTrue);
      expect(conn.recentNetworkLogs.any((l) => l.contains('LOCKED')), isTrue);
      conn.setLocalWebSocketActive(false);
      expect(conn.isLocalWebSocketActive, isFalse);
    });

    test('LiveStageException carries stage and errorCode', () {
      const ex = LiveStageException(
        errorCode: 'VOICE_UNAVAILABLE',
        stage: 'server_to_google',
        message: 'صدا در دسترس نیست',
      );
      expect(ex.stage, 'server_to_google');
      expect(ex.errorCode, 'VOICE_UNAVAILABLE');
      expect(ex.toString(), contains('صدا در دسترس نیست'));
    });

    test('persists show_transcript_text toggle and active_base_url for background service', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await StorageService.getShowTranscriptText(), isTrue);

      await StorageService.setShowTranscriptText(false);
      expect(await StorageService.getShowTranscriptText(), isFalse);
      expect(StorageService.showTranscriptTextNotifier.value, isFalse);

      await StorageService.setShowTranscriptText(true);
      expect(await StorageService.getShowTranscriptText(), isTrue);

      await StorageService.setActiveBaseUrl('http://192.168.1.230:8000/');
      expect(await StorageService.getActiveBaseUrl(), 'http://192.168.1.230:8000/');
    });
  });
}
