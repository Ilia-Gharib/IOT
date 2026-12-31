import 'package:ava_mobile/models/connection_mode.dart';
import 'package:ava_mobile/models/smart_device.dart';
import 'package:ava_mobile/services/device_state_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DeviceStateController', () {
    test('optimistic toggle succeeds and flips switchable device state',
        () async {
      final mode = ValueNotifier<ConnectionMode>(ConnectionMode.local);
      bool called = false;

      final controller = DeviceStateController(
        connectionModeListenable: mode,
        persistLocally: false,
        commandExecutor: (next, prev) async {
          called = true;
          expect(next.isOn, isNot(prev.isOn));
          return true;
        },
      );

      final target = controller.devices.firstWhere((d) => d.isSwitchable);
      final initialOn = target.isOn;

      final ok = await controller.toggleDevice(target);
      expect(ok, isTrue);
      expect(called, isTrue);
      expect(
        controller.devices.firstWhere((d) => d.id == target.id).isOn,
        equals(!initialOn),
      );
      expect(controller.lastError, isNull);

      controller.dispose();
      mode.dispose();
    });

    test('rolls back state and sets Persian error when backend command fails',
        () async {
      final mode = ValueNotifier<ConnectionMode>(ConnectionMode.local);

      final controller = DeviceStateController(
        connectionModeListenable: mode,
        persistLocally: false,
        commandExecutor: (_, __) async => false,
      );

      final target = controller.devices.firstWhere((d) => d.isSwitchable);
      final initialOn = target.isOn;

      final ok = await controller.toggleDevice(target);
      expect(ok, isFalse);
      expect(
        controller.devices.firstWhere((d) => d.id == target.id).isOn,
        equals(initialOn),
      );
      expect(controller.lastError, isNotNull);
      expect(controller.lastError, contains('ناموفق'));

      controller.dispose();
      mode.dispose();
    });

    test('never toggles alwaysOn devices OFF', () async {
      final controller = DeviceStateController(persistLocally: false);
      final sensor = controller.devices.firstWhere((d) => d.isAlwaysOn);

      final ok = await controller.toggleDevice(sensor);
      expect(ok, isFalse);
      expect(
        controller.devices.firstWhere((d) => d.id == sensor.id).isOn,
        isTrue,
      );

      controller.dispose();
    });

    test('connection disconnect marks all devices قطع and recovers on reconnect',
        () async {
      final mode = ValueNotifier<ConnectionMode>(ConnectionMode.local);
      final controller = DeviceStateController(
        connectionModeListenable: mode,
        persistLocally: false,
      );

      // Observe online first
      mode.value = ConnectionMode.remote;
      expect(controller.isBackendDisconnected, isFalse);
      expect(
        controller.devices.every((d) => !d.isDisconnected),
        isTrue,
      );

      // Real disconnect -> universal قطع
      mode.value = ConnectionMode.disconnected;
      expect(controller.isBackendDisconnected, isTrue);
      expect(
        controller.devices.every((d) => d.isDisconnected),
        isTrue,
      );

      // Toggle while disconnected is rejected with Persian error
      final target = controller.devices.firstWhere((d) => d.isSwitchable);
      final ok = await controller.toggleDevice(target);
      expect(ok, isFalse);
      expect(controller.lastError, contains('قطع'));

      // Reconnect -> recovers cleanly
      mode.value = ConnectionMode.local;
      expect(controller.isBackendDisconnected, isFalse);
      expect(
        controller.devices.every((d) => !d.isDisconnected),
        isTrue,
      );

      controller.dispose();
      mode.dispose();
    });

    test('scene toggle activates selected scene exclusively', () async {
      final controller = DeviceStateController(persistLocally: false);
      final second = controller.scenes[1];

      final ok = await controller.toggleScene(second);
      expect(ok, isTrue);
      expect(
        controller.scenes.where((s) => s.isOn).map((s) => s.id).toList(),
        equals([second.id]),
      );

      controller.dispose();
    });

    test('room and automation CRUD update centralized state', () {
      final controller = DeviceStateController(persistLocally: false);
      final initialRoomCount = controller.rooms.length;
      final added = controller.addRoom('اتاق تست', 'sofa');
      expect(controller.rooms.length, equals(initialRoomCount + 1));

      controller.renameRoom(added.id, 'اتاق کار جدید', 'briefcase');
      expect(
        controller.rooms.firstWhere((r) => r.id == added.id).name,
        equals('اتاق کار جدید'),
      );

      controller.deleteRoom(added.id);
      expect(controller.rooms.length, equals(initialRoomCount));

      const rule = AutomationRule(
        id: 'test-au',
        name: 'قانون تست',
        iconId: 'clock',
        hour: 9,
        minute: 30,
      );
      controller.upsertAutomation(rule);
      expect(controller.automations.any((r) => r.id == 'test-au'), isTrue);

      controller.toggleAutomation('test-au', false);
      expect(
        controller.automations.firstWhere((r) => r.id == 'test-au').enabled,
        isFalse,
      );

      controller.deleteAutomation('test-au');
      expect(controller.automations.any((r) => r.id == 'test-au'), isFalse);

      controller.dispose();
    });
  });
}
