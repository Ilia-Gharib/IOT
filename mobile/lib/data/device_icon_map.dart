import 'package:flutter/material.dart';

class DeviceIconEntry {
  final String? onAsset;
  final String? offAsset;
  final IconData fallbackIcon;

  const DeviceIconEntry({
    this.onAsset,
    this.offAsset,
    required this.fallbackIcon,
  });
}

/// Complete offline 3D icon map sourced from `AVA5945-main.zip` (`assets/aistudio/` & `assets/images/`).
/// Every path listed here has been verified to exist on disk.
class DeviceIconMap {
  const DeviceIconMap._();

  static const String cameraPreviewAsset = 'assets/images/camera_preview.jpg';
  static const String plugKettleAsset = 'assets/images/plug_kettle.jpg';

  static const Map<String, DeviceIconEntry> _entries = {
    // ── Lighting, Curtain & Power (8) ──
    'wall_switch': DeviceIconEntry(
      onAsset: 'assets/aistudio/01_wall_switch_ON_b1dc44dc.jpg',
      offAsset: 'assets/aistudio/01_wall_switch_OFF_c99a0715.jpg',
      fallbackIcon: Icons.toggle_on_rounded,
    ),
    'light': DeviceIconEntry(
      onAsset: 'assets/aistudio/06_chandelier_ON_0d67aedf.jpg',
      offAsset: 'assets/aistudio/06_chandelier_OFF_9c2ba7c1.jpg',
      fallbackIcon: Icons.lightbulb_rounded,
    ),
    'chandelier': DeviceIconEntry(
      onAsset: 'assets/aistudio/06_chandelier_ON_0d67aedf.jpg',
      offAsset: 'assets/aistudio/06_chandelier_OFF_9c2ba7c1.jpg',
      fallbackIcon: Icons.light_rounded,
    ),
    'lamp': DeviceIconEntry(
      onAsset: 'assets/aistudio/04_smart_lamp_ON_42a258c1.jpg',
      offAsset: 'assets/aistudio/04_smart_lamp_OFF_cde08024.jpg',
      fallbackIcon: Icons.lightbulb_outline_rounded,
    ),
    'table_lamp': DeviceIconEntry(
      onAsset: 'assets/aistudio/04_smart_lamp_ON_42a258c1.jpg',
      offAsset: 'assets/aistudio/04_smart_lamp_OFF_cde08024.jpg',
      fallbackIcon: Icons.lightbulb_outline_rounded,
    ),
    'led_strip': DeviceIconEntry(
      onAsset: 'assets/aistudio/07_led_strip_ON_987bdc8f.jpg',
      offAsset: 'assets/aistudio/07_led_strip_OFF_f665745d.jpg',
      fallbackIcon: Icons.auto_awesome_rounded,
    ),
    'curtain': DeviceIconEntry(
      onAsset: 'assets/aistudio/03_curtains_ON_60a85914.jpg',
      offAsset: 'assets/aistudio/03_curtains_OFF_ee209464.jpg',
      fallbackIcon: Icons.curtains_rounded,
    ),
    'curtains': DeviceIconEntry(
      onAsset: 'assets/aistudio/03_curtains_ON_60a85914.jpg',
      offAsset: 'assets/aistudio/03_curtains_OFF_ee209464.jpg',
      fallbackIcon: Icons.curtains_rounded,
    ),
    'plug': DeviceIconEntry(
      onAsset: 'assets/aistudio/02_smart_plug_ON_f0578110.jpg',
      offAsset: 'assets/aistudio/02_smart_plug_OFF_25b35362.jpg',
      fallbackIcon: Icons.power_rounded,
    ),
    'power': DeviceIconEntry(
      onAsset: 'assets/aistudio/02_smart_plug_ON_f0578110.jpg',
      offAsset: 'assets/aistudio/02_smart_plug_OFF_25b35362.jpg',
      fallbackIcon: Icons.power_rounded,
    ),
    'breaker': DeviceIconEntry(
      onAsset: 'assets/aistudio/08_breaker_ON_4c51943c.jpg',
      offAsset: 'assets/aistudio/08_breaker_OFF_e9ee0837.jpg',
      fallbackIcon: Icons.electric_bolt_rounded,
    ),
    'wireless_charger': DeviceIconEntry(
      onAsset: 'assets/aistudio/05_wireless_charger_ON_21c5a72c.jpg',
      offAsset: 'assets/aistudio/05_wireless_charger_OFF_1f5d5190.jpg',
      fallbackIcon: Icons.battery_charging_full_rounded,
    ),

    // ── Climate & HVAC (5) ──
    'climate': DeviceIconEntry(
      onAsset: 'assets/aistudio/01_ac_unit_ON_cd202d98.jpg',
      offAsset: 'assets/aistudio/01_ac_unit_OFF_249399e5.jpg',
      fallbackIcon: Icons.ac_unit_rounded,
    ),
    'ac_unit': DeviceIconEntry(
      onAsset: 'assets/aistudio/01_ac_unit_ON_cd202d98.jpg',
      offAsset: 'assets/aistudio/01_ac_unit_OFF_249399e5.jpg',
      fallbackIcon: Icons.ac_unit_rounded,
    ),
    'thermostat': DeviceIconEntry(
      onAsset: 'assets/aistudio/02_thermostat_ON_6f574976.jpg',
      offAsset: 'assets/aistudio/02_thermostat_OFF_930fb3d4.jpg',
      fallbackIcon: Icons.thermostat_rounded,
    ),
    'fan': DeviceIconEntry(
      onAsset: 'assets/aistudio/05_exhaust_fan_ON_75c6e948.jpg',
      offAsset: 'assets/aistudio/05_exhaust_fan_OFF_84b36613.jpg',
      fallbackIcon: Icons.air_rounded,
    ),
    'mode_fan': DeviceIconEntry(
      onAsset: 'assets/aistudio/05_exhaust_fan_ON_75c6e948.jpg',
      offAsset: 'assets/aistudio/05_exhaust_fan_OFF_84b36613.jpg',
      fallbackIcon: Icons.air_rounded,
    ),
    'purifier': DeviceIconEntry(
      onAsset: 'assets/aistudio/03_purifier_ON_a3c19ae0.jpg',
      offAsset: 'assets/aistudio/03_purifier_OFF_55b79e2d.jpg',
      fallbackIcon: Icons.filter_drama_rounded,
    ),
    'dehumidifier': DeviceIconEntry(
      onAsset: 'assets/aistudio/04_dehumidifier_ON_ed817d84.jpg',
      offAsset: 'assets/aistudio/04_dehumidifier_OFF_147a678b.jpg',
      fallbackIcon: Icons.water_damage_rounded,
    ),

    // ── Security & Access (7) ──
    'lock': DeviceIconEntry(
      onAsset: 'assets/aistudio/01_door_lock_ON_fd29453a.jpg',
      offAsset: 'assets/aistudio/01_door_lock_OFF_fe61c194.jpg',
      fallbackIcon: Icons.lock_rounded,
    ),
    'intercom': DeviceIconEntry(
      onAsset: 'assets/aistudio/02_intercom_ON_43c36212.jpg',
      offAsset: 'assets/aistudio/02_intercom_OFF_78d93934.jpg',
      fallbackIcon: Icons.perm_phone_msg_rounded,
    ),
    'security': DeviceIconEntry(
      onAsset: 'assets/aistudio/03_camera_ON_27941ab5.jpg',
      offAsset: 'assets/aistudio/03_camera_OFF_cd6095bd.jpg',
      fallbackIcon: Icons.videocam_rounded,
    ),
    'videocam': DeviceIconEntry(
      onAsset: 'assets/aistudio/03_camera_ON_27941ab5.jpg',
      offAsset: 'assets/aistudio/03_camera_OFF_cd6095bd.jpg',
      fallbackIcon: Icons.videocam_rounded,
    ),
    'siren': DeviceIconEntry(
      onAsset: 'assets/aistudio/04_siren_ON_deb81af1.jpg',
      offAsset: 'assets/aistudio/04_siren_OFF_255aae70.jpg',
      fallbackIcon: Icons.campaign_rounded,
    ),
    'irrigation': DeviceIconEntry(
      onAsset: 'assets/aistudio/05_irrigation_ON_9f31c363.jpg',
      offAsset: 'assets/aistudio/05_irrigation_OFF_75881fa1.jpg',
      fallbackIcon: Icons.grass_rounded,
    ),
    'garage_door': DeviceIconEntry(
      onAsset: 'assets/aistudio/06_garage_door_ON_fd797952.jpg',
      offAsset: 'assets/aistudio/06_garage_door_OFF_570f2945.jpg',
      fallbackIcon: Icons.garage_rounded,
    ),
    'shutoff_valve': DeviceIconEntry(
      onAsset: 'assets/aistudio/07_shutoff_valve_ON_8bc14775.jpg',
      offAsset: 'assets/aistudio/07_shutoff_valve_OFF_b323bbf8.jpg',
      fallbackIcon: Icons.plumbing_rounded,
    ),

    // ── Smart Sensors & System (9) ──
    'sensor': DeviceIconEntry(
      onAsset: 'assets/aistudio/05_temp_humidity_ON_ff7c78df.jpg',
      offAsset: 'assets/aistudio/05_temp_humidity_OFF_11f845f9.jpg',
      fallbackIcon: Icons.device_thermostat_rounded,
    ),
    'sensors': DeviceIconEntry(
      onAsset: 'assets/aistudio/05_temp_humidity_ON_ff7c78df.jpg',
      offAsset: 'assets/aistudio/05_temp_humidity_OFF_11f845f9.jpg',
      fallbackIcon: Icons.device_thermostat_rounded,
    ),
    'sensor_door': DeviceIconEntry(
      onAsset: 'assets/aistudio/01_door_sensor_ON_d26d8e60.jpg',
      offAsset: 'assets/aistudio/01_door_sensor_OFF_1288a8ee.jpg',
      fallbackIcon: Icons.sensor_door_rounded,
    ),
    'motion_sensor_active': DeviceIconEntry(
      onAsset: 'assets/aistudio/02_motion_sensor_ON_9efc9ad2.jpg',
      offAsset: 'assets/aistudio/02_motion_sensor_OFF_fe449cd2.jpg',
      fallbackIcon: Icons.directions_run_rounded,
    ),
    'mmwave': DeviceIconEntry(
      onAsset: 'assets/aistudio/03_mmwave_ON_c610d4c7.jpg',
      offAsset: 'assets/aistudio/03_mmwave_OFF_facb622b.jpg',
      fallbackIcon: Icons.radar_rounded,
    ),
    'water_drop': DeviceIconEntry(
      onAsset: 'assets/aistudio/04_water_leak_ON_398001f7.jpg',
      offAsset: 'assets/aistudio/04_water_leak_OFF_f5272d6d.jpg',
      fallbackIcon: Icons.water_drop_rounded,
    ),
    'air_quality': DeviceIconEntry(
      onAsset: 'assets/images/icon_air_quality_on.jpg',
      offAsset: 'assets/images/icon_air_quality_off.jpg',
      fallbackIcon: Icons.eco_rounded,
    ),
    'smoke_gas': DeviceIconEntry(
      onAsset: 'assets/images/icon_smoke_gas_on.jpg',
      offAsset: 'assets/images/icon_smoke_gas_off.jpg',
      fallbackIcon: Icons.local_fire_department_rounded,
    ),
    'smart_hub': DeviceIconEntry(
      onAsset: 'assets/images/icon_smart_hub_off.jpg',
      offAsset: 'assets/images/icon_smart_hub_off.jpg',
      fallbackIcon: Icons.hub_rounded,
    ),
    'touch_panel': DeviceIconEntry(
      onAsset: 'assets/images/icon_touch_panel_off.jpg',
      offAsset: 'assets/images/icon_touch_panel_off.jpg',
      fallbackIcon: Icons.tablet_android_rounded,
    ),

    // ── Audio & Displays (5) ──
    'tv': DeviceIconEntry(
      onAsset: 'assets/images/icon_tv_on.jpg',
      offAsset: 'assets/images/icon_tv_off.jpg',
      fallbackIcon: Icons.tv_rounded,
    ),
    'soundbar': DeviceIconEntry(
      onAsset: 'assets/images/icon_soundbar_on.jpg',
      offAsset: 'assets/images/icon_soundbar_off.jpg',
      fallbackIcon: Icons.speaker_group_rounded,
    ),
    'audio': DeviceIconEntry(
      onAsset: 'assets/images/icon_speaker_on.jpg',
      offAsset: 'assets/images/icon_speaker_off.jpg',
      fallbackIcon: Icons.speaker_rounded,
    ),
    'speaker': DeviceIconEntry(
      onAsset: 'assets/images/icon_speaker_on.jpg',
      offAsset: 'assets/images/icon_speaker_off.jpg',
      fallbackIcon: Icons.speaker_rounded,
    ),
    'projector': DeviceIconEntry(
      onAsset: 'assets/images/icon_projector_on.jpg',
      offAsset: 'assets/images/icon_projector_off.jpg',
      fallbackIcon: Icons.videocam_outlined,
    ),
    'monitor': DeviceIconEntry(
      onAsset: 'assets/images/icon_monitor_on.jpg',
      offAsset: 'assets/images/icon_monitor_off.jpg',
      fallbackIcon: Icons.desktop_windows_rounded,
    ),

    // ── Wearables (3) ──
    'wearable': DeviceIconEntry(
      onAsset: 'assets/images/icon_smart_watch_on.jpg',
      offAsset: 'assets/images/icon_smart_watch_off.jpg',
      fallbackIcon: Icons.watch_rounded,
    ),
    'smart_watch': DeviceIconEntry(
      onAsset: 'assets/images/icon_smart_watch_on.jpg',
      offAsset: 'assets/images/icon_smart_watch_off.jpg',
      fallbackIcon: Icons.watch_rounded,
    ),
    'smart_ring': DeviceIconEntry(
      onAsset: 'assets/images/icon_smart_ring_on.jpg',
      offAsset: 'assets/images/icon_smart_ring_off.jpg',
      fallbackIcon: Icons.circle_outlined,
    ),
    'tracker_tag': DeviceIconEntry(
      onAsset: 'assets/images/icon_tracker_tag_on.jpg',
      offAsset: 'assets/images/icon_tracker_tag_off.jpg',
      fallbackIcon: Icons.gps_fixed_rounded,
    ),

    // ── Home Appliances & Kitchen (13) ──
    'kitchen': DeviceIconEntry(
      onAsset: 'assets/aistudio/01_fridge_ON_3b5671d8.jpg',
      offAsset: 'assets/aistudio/01_fridge_OFF_c178de9c.jpg',
      fallbackIcon: Icons.kitchen_rounded,
    ),
    'fridge': DeviceIconEntry(
      onAsset: 'assets/aistudio/01_fridge_ON_3b5671d8.jpg',
      offAsset: 'assets/aistudio/01_fridge_OFF_c178de9c.jpg',
      fallbackIcon: Icons.kitchen_rounded,
    ),
    'washer': DeviceIconEntry(
      onAsset: 'assets/aistudio/02_washer_ON_d619ed4b.jpg',
      offAsset: 'assets/aistudio/02_washer_OFF_e9bfd0c9.jpg',
      fallbackIcon: Icons.local_laundry_service_rounded,
    ),
    'dryer': DeviceIconEntry(
      onAsset: 'assets/aistudio/03_dryer_ON_f3501e22.jpg',
      offAsset: 'assets/aistudio/03_dryer_OFF_392f4c1d.jpg',
      fallbackIcon: Icons.dry_cleaning_rounded,
    ),
    'dishwasher': DeviceIconEntry(
      onAsset: 'assets/aistudio/04_dishwasher_ON_a06c5fae.jpg',
      offAsset: 'assets/aistudio/04_dishwasher_OFF_6c63acc6.jpg',
      fallbackIcon: Icons.countertops_rounded,
    ),
    'airdresser': DeviceIconEntry(
      onAsset: 'assets/aistudio/05_airdresser_ON_80a4fdfb.jpg',
      offAsset: 'assets/aistudio/05_airdresser_OFF_564af6bb.jpg',
      fallbackIcon: Icons.checkroom_rounded,
    ),
    'microwave': DeviceIconEntry(
      onAsset: 'assets/aistudio/06_microwave_ON_ee7aaf4f.jpg',
      offAsset: 'assets/aistudio/06_microwave_OFF_281161c2.jpg',
      fallbackIcon: Icons.microwave_rounded,
    ),
    'oven': DeviceIconEntry(
      onAsset: 'assets/aistudio/07_oven_ON_df81e6c3.jpg',
      offAsset: 'assets/aistudio/07_oven_OFF_0ecc598f.jpg',
      fallbackIcon: Icons.outdoor_grill_rounded,
    ),
    'cooktop': DeviceIconEntry(
      onAsset: 'assets/aistudio/08_cooktop_ON_1bd9182a.jpg',
      offAsset: 'assets/aistudio/08_cooktop_OFF_351357d7.jpg',
      fallbackIcon: Icons.soup_kitchen_rounded,
    ),
    'range_hood': DeviceIconEntry(
      onAsset: 'assets/aistudio/09_range_hood_ON_6d2fcade.jpg',
      offAsset: 'assets/aistudio/09_range_hood_OFF_da29353a.jpg',
      fallbackIcon: Icons.air_rounded,
    ),
    'coffee_maker': DeviceIconEntry(
      onAsset: 'assets/aistudio/10_coffee_maker_ON_fceba4bf.jpg',
      offAsset: 'assets/aistudio/10_coffee_maker_OFF_b9052d6a.jpg',
      fallbackIcon: Icons.coffee_maker_rounded,
    ),
    'water_purifier': DeviceIconEntry(
      onAsset: 'assets/aistudio/11_water_purifier_ON_9f555054.jpg',
      offAsset: 'assets/aistudio/11_water_purifier_OFF_853ac731.jpg',
      fallbackIcon: Icons.water_rounded,
    ),
    'robot_vacuum': DeviceIconEntry(
      onAsset: 'assets/aistudio/12_robot_vacuum_ON_47a68967.jpg',
      offAsset: 'assets/aistudio/12_robot_vacuum_OFF_aac888c6.jpg',
      fallbackIcon: Icons.smart_toy_rounded,
    ),
    'stick_vacuum': DeviceIconEntry(
      onAsset: 'assets/aistudio/13_stick_vacuum_ON_242340ff.jpg',
      offAsset: 'assets/aistudio/13_stick_vacuum_OFF_513331a6.jpg',
      fallbackIcon: Icons.cleaning_services_rounded,
    ),
  };

  static const DeviceIconEntry _defaultEntry = DeviceIconEntry(
    fallbackIcon: Icons.memory_rounded,
  );

  static DeviceIconEntry resolve(String iconKey) {
    return _entries[iconKey] ?? _defaultEntry;
  }

  static String? assetPath(String iconKey, {required bool isOn}) {
    final entry = resolve(iconKey);
    return isOn ? (entry.onAsset ?? entry.offAsset) : (entry.offAsset ?? entry.onAsset);
  }

  static IconData fallbackIcon(String iconKey) {
    return resolve(iconKey).fallbackIcon;
  }
}
