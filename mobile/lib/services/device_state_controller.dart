import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/device_catalog.dart';
import '../models/auth_user.dart';
import '../models/connection_mode.dart';
import '../models/smart_device.dart';
import 'api_service.dart';
import 'connection_service.dart';

typedef DeviceCommandExecutor = Future<bool> Function(
  SmartDevice next,
  SmartDevice previous,
);

typedef SceneCommandExecutor = Future<bool> Function(SceneItem scene);

/// Phase 18 — Centralized reactive state controller for all 50 AVA devices,
/// 7 rooms, 6 scenes, and automation rules.
///
/// Features:
/// - Optimistic updates (instant 550ms radial `#FF8A00` fill) with automatic rollback + Persian error message
/// - Real `ConnectionService.modeNotifier` disconnect → universal `قطع` badges
/// - Local persistence via `SharedPreferences` (offline-first rooms, order, layout, presets, scenes, automations)
/// - Optional Home Assistant bridge via `ApiService.executeHaTool` when `entity_id` is mapped
class DeviceStateController extends ChangeNotifier {
  static const String _prefRoomsKey = 'ava_home_rooms_v1';
  static const String _prefDeviceOrderKey = 'ava_home_device_order_v1';
  static const String _prefDeviceStateKey = 'ava_home_device_state_v2';
  static const String _prefScenesKey = 'ava_home_scenes_v1';
  static const String _prefAutomationsKey = 'ava_home_automations_v1';

  final ValueListenable<ConnectionMode>? _connectionModeListenable;
  final DeviceCommandExecutor? _commandExecutor;
  final SceneCommandExecutor? _sceneExecutor;
  final bool _persistLocally;

  ApiService? _api;
  AuthUser? _user;

  List<SmartRoom> _rooms = List.of(DeviceCatalog.initialRooms);
  List<SmartDevice> _devices = List.of(DeviceCatalog.initialDevices);
  List<SceneItem> _scenes = List.of(DeviceCatalog.initialScenes);
  List<AutomationRule> _automations = List.of(DeviceCatalog.initialAutomations);

  bool _hasObservedOnline = false;
  bool _isBackendDisconnected = false;
  bool _disposed = false;
  String? _lastError;
  Timer? _persistStatesTimer;

  final ValueNotifier<String?> errorNotifier = ValueNotifier<String?>(null);

  DeviceStateController({
    ValueListenable<ConnectionMode>? connectionModeListenable,
    DeviceCommandExecutor? commandExecutor,
    SceneCommandExecutor? sceneExecutor,
    bool persistLocally = true,
  })  : _connectionModeListenable = connectionModeListenable,
        _commandExecutor = commandExecutor,
        _sceneExecutor = sceneExecutor,
        _persistLocally = persistLocally {
    final source = _connectionModeListenable;
    if (source != null) {
      source.addListener(_onConnectionModeChanged);
    }
  }

  List<SmartRoom> get rooms => List.unmodifiable(_rooms);
  List<SmartDevice> get devices => List.unmodifiable(_devices);
  List<SceneItem> get scenes => List.unmodifiable(_scenes);
  List<AutomationRule> get automations => List.unmodifiable(_automations);
  bool get isBackendDisconnected => _isBackendDisconnected;
  String? get lastError => _lastError;

  /// Attach live backend session (called from `MainScreen`).
  void attachSession({
    required AuthUser user,
    required ApiService api,
    bool listenToConnectionService = true,
  }) {
    _user = user;
    _api = api;
    if (listenToConnectionService && _connectionModeListenable == null) {
      final notifier = ConnectionService().modeNotifier;
      notifier.removeListener(_onConnectionModeChanged);
      notifier.addListener(_onConnectionModeChanged);
      _applyConnectionMode(notifier.value);
    }
  }

  void _onConnectionModeChanged() {
    final mode = _connectionModeListenable?.value ??
        ConnectionService().modeNotifier.value;
    _applyConnectionMode(mode);
  }

  void _applyConnectionMode(ConnectionMode mode) {
    if (mode == ConnectionMode.local || mode == ConnectionMode.remote) {
      _hasObservedOnline = true;
      if (_isBackendDisconnected) {
        setBackendDisconnected(false);
      }
      return;
    }

    // Only flip cards to universal `قطع` once we have actually observed a live
    // connection drop (so cold-start offline browsing stays responsive until connected).
    if (_hasObservedOnline && !_isBackendDisconnected) {
      setBackendDisconnected(true);
    }
  }

  /// Explicitly marks all devices connected or disconnected (`قطع`).
  void setBackendDisconnected(bool disconnected) {
    if (_isBackendDisconnected == disconnected) return;
    _isBackendDisconnected = disconnected;
    final nextConn = disconnected
        ? DeviceConnection.disconnected
        : DeviceConnection.connected;
    _devices = _devices.map((d) => d.copyWith(connection: nextConn)).toList();
    _safeNotify();
  }

  void _emitError(String message) {
    _lastError = message;
    if (!_disposed) {
      errorNotifier.value = message;
    }
    _safeNotify();
  }

  void clearError() {
    _lastError = null;
    if (!_disposed) {
      errorNotifier.value = null;
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Load persisted rooms, device order, presets/states, scenes, and automations.
  Future<void> loadPersisted() async {
    if (!_persistLocally) return;
    try {
      final prefs = await SharedPreferences.getInstance();

      final roomsRaw = prefs.getString(_prefRoomsKey);
      if (roomsRaw != null && roomsRaw.isNotEmpty) {
        final decoded = jsonDecode(roomsRaw);
        if (decoded is List && decoded.isNotEmpty) {
          _rooms = decoded.whereType<Map>().map((m) {
            return SmartRoom(
              id: m['id'].toString(),
              name: m['name'].toString(),
              iconId: m['iconId'].toString(),
              order: (m['order'] as num?)?.toInt() ?? 0,
            );
          }).toList()
            ..sort((a, b) => a.order.compareTo(b.order));
        }
      }

      final orderRaw = prefs.getString(_prefDeviceOrderKey);
      Map<String, int>? orderMap;
      if (orderRaw != null && orderRaw.isNotEmpty) {
        final decoded = jsonDecode(orderRaw);
        if (decoded is Map) {
          orderMap = decoded.map(
            (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0),
          );
        }
      }

      final stateRaw = prefs.getString(_prefDeviceStateKey);
      Map<String, dynamic>? savedStates;
      if (stateRaw != null && stateRaw.isNotEmpty) {
        final decoded = jsonDecode(stateRaw);
        if (decoded is Map<String, dynamic>) {
          savedStates = decoded;
        }
      }

      if (orderMap != null || savedStates != null) {
        _devices = _devices.map((d) {
          var next = d;
          final ord = orderMap?[d.id];
          if (ord != null) next = next.copyWith(order: ord);
          final saved = savedStates?[d.id];
          if (saved is Map) {
            final savedGridCols = (saved['gridCols'] as num?)?.toInt();
            final savedSubtitle = saved['subtitle']?.toString();
            final savedBadge = saved['valueBadge']?.toString();
            final savedIsOn = saved['isOn'] as bool?;
            final extraState = saved['state'];
            next = next.copyWith(
              isOn: next.isAlwaysOn ? true : (savedIsOn ?? next.isOn),
              subtitle: savedSubtitle ?? next.subtitle,
              valueBadge: savedBadge ?? next.valueBadge,
              gridCols: savedGridCols ?? next.gridCols,
              span: savedGridCols != null
                  ? (savedGridCols >= 4
                      ? DeviceSpan.twoByOne
                      : DeviceSpan.oneByOne)
                  : next.span,
              state: extraState is Map
                  ? {...next.state, ...Map<String, dynamic>.from(extraState)}
                  : next.state,
            );
          }
          return next;
        }).toList();
      }

      final scenesRaw = prefs.getString(_prefScenesKey);
      if (scenesRaw != null && scenesRaw.isNotEmpty) {
        final decoded = jsonDecode(scenesRaw);
        if (decoded is Map) {
          _scenes = _scenes.map((s) {
            final active = decoded[s.id];
            return active is bool ? s.copyWith(isOn: active) : s;
          }).toList();
        }
      }

      final autoRaw = prefs.getString(_prefAutomationsKey);
      if (autoRaw != null && autoRaw.isNotEmpty) {
        final decoded = jsonDecode(autoRaw);
        if (decoded is List && decoded.isNotEmpty) {
          _automations = decoded.whereType<Map>().map((m) {
            final triggerName = m['triggerType']?.toString() ?? 'time';
            final triggerType = AutomationTriggerType.values.firstWhere(
              (t) => t.name == triggerName,
              orElse: () => AutomationTriggerType.time,
            );
            final rawDays = m['days'];
            return AutomationRule(
              id: m['id'].toString(),
              name: m['name'].toString(),
              iconId: m['iconId']?.toString() ?? 'clock',
              enabled: m['enabled'] != false,
              triggerType: triggerType,
              hour: (m['hour'] as num?)?.toInt() ?? 7,
              minute: (m['minute'] as num?)?.toInt() ?? 0,
              days: rawDays is List
                  ? rawDays.map((e) => e.toString()).toList()
                  : const ['sat', 'sun', 'mon', 'tue', 'wed', 'thu', 'fri'],
              sunEvent: m['sunEvent']?.toString() ?? 'sunset',
              geofenceMode: m['geofenceMode']?.toString() ?? 'first_arrive',
              summaryHint: m['summaryHint']?.toString(),
            );
          }).toList();
        }
      }

      _safeNotify();
    } catch (_) {
      // Keep default catalog silently on corrupted local storage
    }
  }

  Future<void> _persistRooms() async {
    if (!_persistLocally) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = _rooms
          .asMap()
          .entries
          .map(
            (e) => {
              'id': e.value.id,
              'name': e.value.name,
              'iconId': e.value.iconId,
              'order': e.key,
            },
          )
          .toList();
      await prefs.setString(_prefRoomsKey, jsonEncode(encoded));
    } catch (_) {}
  }

  Future<void> _persistDeviceOrder() async {
    if (!_persistLocally) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = <String, int>{for (final d in _devices) d.id: d.order};
      await prefs.setString(_prefDeviceOrderKey, jsonEncode(map));
    } catch (_) {}
  }

  Future<void> _persistDeviceStates() async {
    if (!_persistLocally) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = <String, dynamic>{
        for (final d in _devices)
          d.id: {
            'isOn': d.isOn,
            'subtitle': d.subtitle,
            'valueBadge': d.valueBadge,
            'gridCols': d.gridCols,
            'state': d.state,
          },
      };
      await prefs.setString(_prefDeviceStateKey, jsonEncode(map));
    } catch (_) {}
  }

  Future<void> _persistScenes() async {
    if (!_persistLocally) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = <String, bool>{for (final s in _scenes) s.id: s.isOn};
      await prefs.setString(_prefScenesKey, jsonEncode(map));
    } catch (_) {}
  }

  Future<void> _persistAutomations() async {
    if (!_persistLocally) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = _automations
          .map(
            (r) => {
              'id': r.id,
              'name': r.name,
              'iconId': r.iconId,
              'enabled': r.enabled,
              'triggerType': r.triggerType.name,
              'hour': r.hour,
              'minute': r.minute,
              'days': r.days,
              'sunEvent': r.sunEvent,
              'geofenceMode': r.geofenceMode,
              'summaryHint': r.summaryHint,
            },
          )
          .toList();
      await prefs.setString(_prefAutomationsKey, jsonEncode(encoded));
    } catch (_) {}
  }

  String _activeSubtitleFallback(SmartDevice d) {
    final orig = DeviceCatalog.initialDevices.firstWhere(
      (e) => e.id == d.id,
      orElse: () => d,
    );
    return orig.subtitle == 'خاموش' ? 'روشن' : orig.subtitle;
  }

  /// Optimistically toggles a switchable device; rolls back on backend failure.
  Future<bool> toggleDevice(SmartDevice device) async {
    if (device.isAlwaysOn) return false;
    if (device.isDisconnected) {
      _emitError('دستگاه «${device.name}» قطع است و در دسترس نیست.');
      return false;
    }

    final previous = _devices.firstWhere(
      (d) => d.id == device.id,
      orElse: () => device,
    );
    final nextOn = !previous.isOn;
    final optimistic = previous.copyWith(
      isOn: nextOn,
      subtitle: nextOn ? _activeSubtitleFallback(previous) : 'خاموش',
    );

    return _applyOptimisticDeviceUpdate(previous, optimistic);
  }

  /// Optimistically updates device properties/state from detail screens; rolls back on failure.
  Future<bool> updateDevice(SmartDevice updated) async {
    final previous = _devices.firstWhere(
      (d) => d.id == updated.id,
      orElse: () => updated,
    );
    return _applyOptimisticDeviceUpdate(previous, updated);
  }

  void _schedulePersistDeviceStates() {
    if (!_persistLocally || _disposed) return;
    _persistStatesTimer?.cancel();
    _persistStatesTimer = Timer(const Duration(milliseconds: 400), () {
      _persistStatesTimer = null;
      if (!_disposed) {
        unawaited(_persistDeviceStates());
      }
    });
  }

  Future<bool> _applyOptimisticDeviceUpdate(
    SmartDevice previous,
    SmartDevice optimistic,
  ) async {
    clearError();
    // 1. Instant optimistic UI update (O(n) single-slot replace, zero blocking I/O).
    final int idx = _devices.indexWhere((d) => d.id == optimistic.id);
    if (idx >= 0) {
      final nextList = List<SmartDevice>.of(_devices);
      nextList[idx] = optimistic;
      _devices = nextList;
    } else {
      _devices = [..._devices, optimistic];
    }
    _safeNotify();

    // 2. Dispatch to injected executor or live Home Assistant API when mapped.
    bool ok = true;
    try {
      if (_commandExecutor != null) {
        ok = await _commandExecutor!(optimistic, previous);
      } else {
        ok = await _dispatchDeviceToBackend(optimistic);
      }
    } catch (_) {
      ok = false;
    }

    if (!ok) {
      // 3. Rollback + Persian error message.
      final int rollbackIdx = _devices.indexWhere((d) => d.id == previous.id);
      if (rollbackIdx >= 0) {
        final nextList = List<SmartDevice>.of(_devices);
        nextList[rollbackIdx] = previous;
        _devices = nextList;
      }
      _emitError('اجرای فرمان روی «${previous.name}» ناموفق بود؛ وضعیت بازگردانده شد.');
      return false;
    }

    _schedulePersistDeviceStates();
    return true;
  }

  Future<bool> _dispatchDeviceToBackend(SmartDevice next) async {
    final api = _api;
    final user = _user;
    if (api == null || user == null || user.token.isEmpty) return true;

    final entityId = next.state['entity_id']?.toString();
    if (entityId == null || entityId.isEmpty) return true;

    final String domain = entityId.split('.').first.toLowerCase();
    final String toolName;
    final Map<String, dynamic> args;
    if (domain == 'cover') {
      toolName = 'control_cover';
      args = {
        'entity_id': entityId,
        'action': next.isOn ? 'open_cover' : 'close_cover',
        'floor': user.floor,
      };
    } else if (domain == 'climate') {
      toolName = 'control_climate';
      args = {
        'entity_id': entityId,
        'action': next.isOn ? 'turn_on' : 'turn_off',
        'floor': user.floor,
      };
    } else {
      toolName = 'control_light_or_switch';
      args = {
        'entity_id': entityId,
        'action': next.isOn ? 'turn_on' : 'turn_off',
        'floor': user.floor,
      };
    }

    final res = await api.executeHaTool(
      token: user.token,
      name: toolName,
      args: args,
    );
    return res['ok'] == true;
  }

  /// Sync live device states returned by Home Assistant if entity_ids match.
  Future<void> refreshFromBackend() async {
    final api = _api;
    final user = _user;
    if (api == null || user == null || user.token.isEmpty) return;
    try {
      final res = await api.listFloorDevices(
        token: user.token,
        floor: user.floor,
      );
      if (res['ok'] != true || res['devices'] is! List) return;
      _hasObservedOnline = true;
      _isBackendDisconnected = false;

      final liveByEntity = <String, Map<String, dynamic>>{};
      for (final raw in (res['devices'] as List).whereType<Map>()) {
        final eid = raw['entity_id']?.toString();
        if (eid != null && eid.isNotEmpty) {
          liveByEntity[eid] = Map<String, dynamic>.from(raw);
        }
      }

      bool changed = false;
      _devices = _devices.map((d) {
        final eid = d.state['entity_id']?.toString();
        final match = eid != null ? liveByEntity[eid] : null;
        if (match == null) {
          if (d.isDisconnected) {
            changed = true;
            return d.copyWith(connection: DeviceConnection.connected);
          }
          return d;
        }
        final st = (match['state'] ?? '').toString().toLowerCase();
        final unavailable = st == 'unavailable' || st == 'unknown';
        final liveOn = st == 'on' || st == 'open';
        changed = true;
        return d.copyWith(
          connection: unavailable
              ? DeviceConnection.disconnected
              : DeviceConnection.connected,
          isOn: d.isAlwaysOn ? true : liveOn,
        );
      }).toList();

      if (changed) {
        _safeNotify();
      }
    } catch (_) {
      if (_hasObservedOnline) {
        setBackendDisconnected(true);
      }
    }
  }

  /// Activates or toggles a quick scene (exclusive active highlight).
  Future<bool> toggleScene(SceneItem scene) async {
    clearError();
    final previousScenes = _scenes;
    final nextOn = !scene.isOn;
    _scenes = _scenes.map((s) {
      if (s.id == scene.id) return s.copyWith(isOn: nextOn);
      return s.copyWith(isOn: false);
    }).toList();
    _safeNotify();

    bool ok = true;
    try {
      if (_sceneExecutor != null) {
        ok = await _sceneExecutor!(scene.copyWith(isOn: nextOn));
      }
    } catch (_) {
      ok = false;
    }

    if (!ok) {
      _scenes = previousScenes;
      _emitError('اجرای سناریو «${scene.name}» ناموفق بود.');
      return false;
    }

    await _persistScenes();
    return true;
  }

  // ── Room CRUD ──
  SmartRoom addRoom(String name, String iconId) {
    final room = SmartRoom(
      id: 'room-${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      iconId: iconId,
      order: _rooms.length,
    );
    _rooms = [..._rooms, room];
    _safeNotify();
    _persistRooms();
    return room;
  }

  void renameRoom(String id, String name, String iconId) {
    _rooms = _rooms
        .map((r) => r.id == id ? r.copyWith(name: name, iconId: iconId) : r)
        .toList();
    _safeNotify();
    _persistRooms();
  }

  void deleteRoom(String id) {
    if (_rooms.length <= 1) return;
    _rooms = _rooms.where((r) => r.id != id).toList();
    _safeNotify();
    _persistRooms();
  }

  void reorderRooms(int oldIdx, int newIdx) {
    final next = List<SmartRoom>.from(_rooms);
    final item = next.removeAt(oldIdx);
    next.insert(newIdx > oldIdx ? newIdx - 1 : newIdx, item);
    _rooms = next;
    _safeNotify();
    _persistRooms();
  }

  void reorderRoomDevices(List<SmartDevice> orderedVisible) {
    final orderUpdates = <String, int>{
      for (int i = 0; i < orderedVisible.length; i++) orderedVisible[i].id: i,
    };
    _devices = _devices.map((d) {
      final nextOrd = orderUpdates[d.id];
      return nextOrd == null ? d : d.copyWith(order: nextOrd);
    }).toList();
    _safeNotify();
    _persistDeviceOrder();
  }

  // ── Automation CRUD ──
  void upsertAutomation(AutomationRule rule) {
    final exists = _automations.any((r) => r.id == rule.id);
    if (exists) {
      _automations =
          _automations.map((r) => r.id == rule.id ? rule : r).toList();
    } else {
      _automations = [rule, ..._automations];
    }
    _safeNotify();
    _persistAutomations();
  }

  void toggleAutomation(String id, bool enabled) {
    _automations = _automations
        .map((r) => r.id == id ? r.copyWith(enabled: enabled) : r)
        .toList();
    _safeNotify();
    _persistAutomations();
  }

  void deleteAutomation(String id) {
    _automations = _automations.where((r) => r.id != id).toList();
    _safeNotify();
    _persistAutomations();
  }

  @override
  void dispose() {
    _disposed = true;
    _persistStatesTimer?.cancel();
    _persistStatesTimer = null;
    _connectionModeListenable?.removeListener(_onConnectionModeChanged);
    ConnectionService().modeNotifier.removeListener(_onConnectionModeChanged);
    errorNotifier.dispose();
    super.dispose();
  }
}
