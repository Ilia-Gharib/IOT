import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
    test('maps http -> ws and https -> wss for /ws/live', () {
      final live = GeminiLiveService();
      expect(
        live.buildWsUri('http://192.168.137.1:8000').toString(),
        'ws://192.168.137.1:8000/ws/live',
      );
      expect(
        live.buildWsUri('https://demo.trycloudflare.com/').toString(),
        'wss://demo.trycloudflare.com/ws/live',
      );
    });
  });

  group('StorageService wake-word preference', () {
    test('defaults to true and persists toggle updates', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await StorageService.getWakeWordEnabled(), isTrue);

      await StorageService.setWakeWordEnabled(false);
      expect(await StorageService.getWakeWordEnabled(), isFalse);
      expect(StorageService.wakeWordEnabledNotifier.value, isFalse);

      await StorageService.setWakeWordEnabled(true);
      expect(await StorageService.getWakeWordEnabled(), isTrue);
      expect(StorageService.wakeWordEnabledNotifier.value, isTrue);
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
}
