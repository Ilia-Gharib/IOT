import 'package:flutter/material.dart';
import '../../models/smart_device.dart';
import '../../services/device_state_controller.dart';
import '../../theme/ava_colors.dart';
import '../../theme/ava_theme.dart';
import '../../widgets/ava/ava_bottom_sheet.dart';
import '../../widgets/ava/ava_icon_box.dart';
import 'camera_irrigation_detail_sheet.dart';
import 'climate_detail_sheet.dart';
import 'curtain_power_detail_sheet.dart';
import 'env_sensor_detail_sheet.dart';
import 'home_care_detail_sheet.dart';
import 'kitchen_cooking_detail_sheet.dart';
import 'laundry_detail_sheet.dart';
import 'lighting_detail_sheet.dart';
import 'media_detail_sheet.dart';
import 'security_access_detail_sheet.dart';
import 'system_sensor_detail_sheet.dart';
import 'wearable_detail_sheet.dart';

/// Dispatches taps on any [SmartDevice] card body to its dedicated detail screen.
/// Custom per-device detail screens plug into this router batch by batch (Phases 04–15).
class DeviceDetailRouter {
  const DeviceDetailRouter._();

  static const Set<String> _lightingKeys = {
    'wall_switch',
    'light',
    'chandelier',
    'lamp',
    'table_lamp',
    'led_strip',
  };

  static const Set<String> _curtainPowerKeys = {
    'curtain',
    'curtains',
    'plug',
    'power',
    'breaker',
    'wireless_charger',
  };

  static const Set<String> _climateKeys = {
    'climate',
    'ac_unit',
    'thermostat',
    'fan',
    'mode_fan',
    'purifier',
    'dehumidifier',
  };

  static const Set<String> _securityAccessKeys = {
    'lock',
    'garage_door',
    'siren',
    'shutoff_valve',
  };

  static const Set<String> _cameraIrrigationKeys = {
    'videocam',
    'security',
    'intercom',
    'irrigation',
  };

  static const Set<String> _envSensorKeys = {
    'sensor',
    'air_quality',
    'smoke_gas',
    'water_drop',
    'sensor_door',
  };

  static const Set<String> _systemSensorKeys = {
    'mmwave',
    'motion_sensor_active',
    'smart_hub',
    'touch_panel',
  };

  static const Set<String> _mediaKeys = {
    'tv',
    'soundbar',
    'speaker',
    'audio',
    'projector',
    'monitor',
  };

  static const Set<String> _wearableKeys = {
    'wearable',
    'smart_watch',
    'smart_ring',
    'tracker_tag',
  };

  static const Set<String> _kitchenCookingKeys = {
    'coffee_maker',
    'cooktop',
    'oven',
    'microwave',
    'range_hood',
  };

  static const Set<String> _laundryKeys = {
    'washer',
    'dryer',
    'dishwasher',
    'airdresser',
  };

  static const Set<String> _homeCareKeys = {
    'kitchen',
    'water_purifier',
    'robot_vacuum',
    'stick_vacuum',
  };

  static Future<void> open(
    BuildContext context, {
    required SmartDevice device,
    required ValueChanged<SmartDevice> onUpdate,
    DeviceStateController? controller,
  }) {
    final ValueChanged<SmartDevice> dispatchUpdate = controller != null
        ? (updated) => controller.updateDevice(updated)
        : onUpdate;

    if (_cameraIrrigationKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CameraIrrigationDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_lightingKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => LightingDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_curtainPowerKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => CurtainPowerDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_climateKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ClimateDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_securityAccessKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SecurityAccessDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_envSensorKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => EnvSensorDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_systemSensorKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SystemSensorDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_mediaKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => MediaDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_wearableKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => WearableDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_kitchenCookingKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => KitchenCookingDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_laundryKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => LaundryDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }
    if (_homeCareKeys.contains(device.iconKey)) {
      return Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => HomeCareDetailScreen(
            device: device,
            onUpdate: dispatchUpdate,
          ),
        ),
      );
    }

    return AvaBottomSheet.show<void>(
      context: context,
      title: device.name,
      subtitle: device.isDisconnected
          ? 'وضعیت: قطع (عدم اتصال)'
          : (device.isAlwaysOn ? 'حالت نمایش زنده (همیشه متصل)' : device.subtitle),
      builder: (_) => _GenericDevicePreviewBody(
        device: device,
        onUpdate: dispatchUpdate,
      ),
    );
  }
}

class _GenericDevicePreviewBody extends StatelessWidget {
  final SmartDevice device;
  final ValueChanged<SmartDevice> onUpdate;

  const _GenericDevicePreviewBody({
    required this.device,
    required this.onUpdate,
  });

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AvaColors.surfaceDim,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AvaColors.border),
            ),
            child: Row(
              children: [
                AvaIconBox(
                  iconKey: device.iconKey,
                  isOn: device.isOn && !device.isDisconnected,
                  isActiveCard: device.isOn && !device.isDisconnected,
                  size: 56,
                  borderRadius: 14,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device.isDisconnected
                            ? 'قطع'
                            : (device.isAlwaysOn
                                ? 'همیشه متصل'
                                : (device.isOn ? 'روشن' : 'خاموش')),
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: device.isDisconnected
                              ? AvaColors.red
                              : (device.isOn
                                  ? AvaColors.orange
                                  : AvaColors.textSecondary),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        device.subtitle,
                        style: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 12.5,
                          color: AvaColors.textSecondary,
                          fontFeatures: AvaTheme.tabularNumbers,
                        ),
                      ),
                    ],
                  ),
                ),
                if (device.isSwitchable && !device.isDisconnected)
                  Switch(
                    value: device.isOn,
                    activeThumbColor: AvaColors.orange,
                    activeTrackColor: AvaColors.orangeSoft,
                    onChanged: (next) {
                      onUpdate(
                        device.copyWith(
                          isOn: next,
                          subtitle: next ? 'روشن' : 'خاموش',
                        ),
                      );
                      Navigator.of(context).pop();
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AvaColors.surfaceElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AvaColors.borderSubtle),
            ),
            child: const Row(
              children: [
                Icon(
                  Icons.tune_rounded,
                  size: 18,
                  color: AvaColors.cyan,
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'کنترل‌های اختصاصی این دستگاه در فاز خودش به این صفحه اضافه می‌شود.',
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 12,
                      color: AvaColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
