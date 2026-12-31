import 'package:flutter/foundation.dart';

/// Strict 2-group device state machine enforced across all AVA devices.
enum DeviceMode {
  /// Has a Power ON/OFF toggle + Apple Split Hit-Zone + 550ms radial orange fill.
  switchable,

  /// Continuously reporting (sensors, wearables, fridge, purifier, etc.). NO OFF toggle.
  alwaysOn,
}

/// Real connection state — `disconnected` renders universal `قطع` badge.
enum DeviceConnection {
  connected,
  disconnected,
}

enum DeviceCategory {
  all,
  lighting,
  climate,
  security,
  sensors,
  audio,
  kitchen,
  wearables,
}

/// Bento card size variants matching `DESIGN.md` & Stitch 6-column layout.
enum DeviceSpan {
  oneByOne, // 1x1 standard square/portrait tile
  twoByOne, // 2x1 compact wide tile (strict max 2 lines, zero ellipsis)
  oneByTwo, // 1x2 tall tile
  twoByTwo, // 2x2 hero tile
}

@immutable
class SmartDevice {
  final String id;
  final String name;
  final String roomId;
  final DeviceCategory category;
  final DeviceMode mode;
  final DeviceConnection connection;
  final bool isOn;
  final String subtitle;
  final String? valueBadge;
  final String iconKey;
  final DeviceSpan span;
  /// Exact 6-column Stitch grid width (2 = 1/3, 3 = 1/2, 4 = 2/3, 6 = full).
  final int gridCols;
  final int order;
  final String? deviceType;
  final Map<String, dynamic> state;

  const SmartDevice({
    required this.id,
    required this.name,
    required this.roomId,
    required this.category,
    required this.mode,
    this.connection = DeviceConnection.connected,
    this.isOn = false,
    required this.subtitle,
    this.valueBadge,
    required this.iconKey,
    this.span = DeviceSpan.oneByOne,
    this.gridCols = 3,
    this.order = 0,
    this.deviceType,
    this.state = const {},
  });

  bool get isDisconnected => connection == DeviceConnection.disconnected;
  bool get isSwitchable => mode == DeviceMode.switchable;
  bool get isAlwaysOn => mode == DeviceMode.alwaysOn;

  SmartDevice copyWith({
    String? id,
    String? name,
    String? roomId,
    DeviceCategory? category,
    DeviceMode? mode,
    DeviceConnection? connection,
    bool? isOn,
    String? subtitle,
    String? valueBadge,
    bool clearValueBadge = false,
    String? iconKey,
    DeviceSpan? span,
    int? gridCols,
    int? order,
    String? deviceType,
    Map<String, dynamic>? state,
  }) {
    return SmartDevice(
      id: id ?? this.id,
      name: name ?? this.name,
      roomId: roomId ?? this.roomId,
      category: category ?? this.category,
      mode: mode ?? this.mode,
      connection: connection ?? this.connection,
      isOn: isOn ?? this.isOn,
      subtitle: subtitle ?? this.subtitle,
      valueBadge: clearValueBadge ? null : (valueBadge ?? this.valueBadge),
      iconKey: iconKey ?? this.iconKey,
      span: span ?? this.span,
      gridCols: gridCols ?? this.gridCols,
      order: order ?? this.order,
      deviceType: deviceType ?? this.deviceType,
      state: state ?? this.state,
    );
  }
}

@immutable
class SmartRoom {
  final String id;
  final String name;
  final String iconId;
  final int order;

  const SmartRoom({
    required this.id,
    required this.name,
    required this.iconId,
    required this.order,
  });

  SmartRoom copyWith({
    String? id,
    String? name,
    String? iconId,
    int? order,
  }) {
    return SmartRoom(
      id: id ?? this.id,
      name: name ?? this.name,
      iconId: iconId ?? this.iconId,
      order: order ?? this.order,
    );
  }
}

@immutable
class SceneItem {
  final String id;
  final String name;
  final String subtitle;
  final String iconId;
  final bool isOn;

  const SceneItem({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.iconId,
    this.isOn = false,
  });

  SceneItem copyWith({
    String? id,
    String? name,
    String? subtitle,
    String? iconId,
    bool? isOn,
  }) {
    return SceneItem(
      id: id ?? this.id,
      name: name ?? this.name,
      subtitle: subtitle ?? this.subtitle,
      iconId: iconId ?? this.iconId,
      isOn: isOn ?? this.isOn,
    );
  }
}

enum AutomationTriggerType { time, sun, presence }

@immutable
class AutomationRule {
  final String id;
  final String name;
  final String iconId;
  final bool enabled;
  final AutomationTriggerType triggerType;
  final int hour;
  final int minute;
  final List<String> days;
  final String sunEvent; // 'sunrise' | 'sunset'
  final String geofenceMode; // 'first_arrive' | 'last_leave'
  final String? summaryHint;

  const AutomationRule({
    required this.id,
    required this.name,
    required this.iconId,
    this.enabled = true,
    this.triggerType = AutomationTriggerType.time,
    this.hour = 7,
    this.minute = 0,
    this.days = const ['sat', 'sun', 'mon', 'tue', 'wed', 'thu', 'fri'],
    this.sunEvent = 'sunset',
    this.geofenceMode = 'first_arrive',
    this.summaryHint,
  });

  AutomationRule copyWith({
    String? id,
    String? name,
    String? iconId,
    bool? enabled,
    AutomationTriggerType? triggerType,
    int? hour,
    int? minute,
    List<String>? days,
    String? sunEvent,
    String? geofenceMode,
    String? summaryHint,
  }) {
    return AutomationRule(
      id: id ?? this.id,
      name: name ?? this.name,
      iconId: iconId ?? this.iconId,
      enabled: enabled ?? this.enabled,
      triggerType: triggerType ?? this.triggerType,
      hour: hour ?? this.hour,
      minute: minute ?? this.minute,
      days: days ?? this.days,
      sunEvent: sunEvent ?? this.sunEvent,
      geofenceMode: geofenceMode ?? this.geofenceMode,
      summaryHint: summaryHint ?? this.summaryHint,
    );
  }
}
