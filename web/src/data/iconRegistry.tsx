import React from 'react';
import {
  LampCeiling,
  LampDesk,
  Thermometer,
  Wind,
  Volume2,
  Shield,
  Watch,
  Blinds,
  Refrigerator,
  Cpu,
  Lightbulb,
  Tv,
  Lock,
  Plug,
  Fan,
} from 'lucide-react';

export interface IconEntry {
  id: string;
  /** Exact Stitch 3D JPEG paths extracted locally into /public/icons/ */
  onSrc?: string;
  offSrc?: string;
  /** Fallback Lucide icon only if an asset file is genuinely missing */
  Fallback: React.FC<{ className?: string }>;
}

/**
 * Complete icon registry mapped to the exact 3D JPEG assets extracted from
 * Stitch code.html into web/public/icons/.
 */
export const ICON_REGISTRY: Record<string, IconEntry> = {
  // Core aliases used in existing mockData & steps
  light: {
    id: 'light',
    onSrc: '/icons/light_on.jpg',
    offSrc: '/icons/light_off.jpg',
    Fallback: LampCeiling,
  },
  lamp: {
    id: 'lamp',
    onSrc: '/icons/table_lamp_on.jpg',
    offSrc: '/icons/table_lamp_off.jpg',
    Fallback: LampDesk,
  },
  table_lamp: {
    id: 'table_lamp',
    onSrc: '/icons/table_lamp_on.jpg',
    offSrc: '/icons/table_lamp_off.jpg',
    Fallback: LampDesk,
  },
  led_strip: {
    id: 'led_strip',
    onSrc: '/icons/led_strip_on.jpg',
    offSrc: '/icons/led_strip_off.jpg',
    Fallback: Lightbulb,
  },
  curtain: {
    id: 'curtain',
    onSrc: '/icons/curtains_on.jpg',
    offSrc: '/icons/curtains_off.jpg',
    Fallback: Blinds,
  },
  curtains: {
    id: 'curtains',
    onSrc: '/icons/curtains_on.jpg',
    offSrc: '/icons/curtains_off.jpg',
    Fallback: Blinds,
  },
  plug: {
    id: 'plug',
    onSrc: '/icons/power_on.jpg',
    offSrc: '/icons/power_off.jpg',
    Fallback: Plug,
  },
  power: {
    id: 'power',
    onSrc: '/icons/power_on.jpg',
    offSrc: '/icons/power_off.jpg',
    Fallback: Plug,
  },
  wall_switch: {
    id: 'wall_switch',
    onSrc: '/icons/wall_switch_on.jpg',
    offSrc: '/icons/wall_switch_off.jpg',
    Fallback: Plug,
  },
  breaker: {
    id: 'breaker',
    onSrc: '/icons/breaker_on.jpg',
    offSrc: '/icons/breaker_off.jpg',
    Fallback: Plug,
  },
  wireless_charger: {
    id: 'wireless_charger',
    onSrc: '/icons/wireless_charger_on.jpg',
    offSrc: '/icons/wireless_charger_off.jpg',
    Fallback: Plug,
  },
  sensor: {
    id: 'sensor',
    onSrc: '/icons/sensors_on.jpg',
    offSrc: '/icons/sensors_off.jpg',
    Fallback: Thermometer,
  },
  sensors: {
    id: 'sensors',
    onSrc: '/icons/sensors_on.jpg',
    offSrc: '/icons/sensors_off.jpg',
    Fallback: Thermometer,
  },
  climate: {
    id: 'climate',
    onSrc: '/icons/ac_unit_on.jpg',
    offSrc: '/icons/ac_unit_off.jpg',
    Fallback: Wind,
  },
  ac_unit: {
    id: 'ac_unit',
    onSrc: '/icons/ac_unit_on.jpg',
    offSrc: '/icons/ac_unit_off.jpg',
    Fallback: Wind,
  },
  thermostat: {
    id: 'thermostat',
    onSrc: '/icons/thermostat_on.jpg',
    offSrc: '/icons/thermostat_off.jpg',
    Fallback: Thermometer,
  },
  fan: {
    id: 'fan',
    onSrc: '/icons/mode_fan_on.jpg',
    offSrc: '/icons/mode_fan_off.jpg',
    Fallback: Fan,
  },
  mode_fan: {
    id: 'mode_fan',
    onSrc: '/icons/mode_fan_on.jpg',
    offSrc: '/icons/mode_fan_off.jpg',
    Fallback: Fan,
  },
  purifier: {
    id: 'purifier',
    onSrc: '/icons/purifier_on.jpg',
    offSrc: '/icons/purifier_off.jpg',
    Fallback: Wind,
  },
  dehumidifier: {
    id: 'dehumidifier',
    onSrc: '/icons/dehumidifier_on.jpg',
    offSrc: '/icons/dehumidifier_off.jpg',
    Fallback: Wind,
  },
  security: {
    id: 'security',
    onSrc: '/icons/videocam_on.jpg',
    offSrc: '/icons/videocam_off.jpg',
    Fallback: Shield,
  },
  videocam: {
    id: 'videocam',
    onSrc: '/icons/videocam_on.jpg',
    offSrc: '/icons/videocam_off.jpg',
    Fallback: Shield,
  },
  lock: {
    id: 'lock',
    onSrc: '/icons/lock_on.jpg',
    offSrc: '/icons/lock_off.jpg',
    Fallback: Lock,
  },
  intercom: {
    id: 'intercom',
    onSrc: '/icons/intercom_on.jpg',
    offSrc: '/icons/intercom_off.jpg',
    Fallback: Shield,
  },
  siren: {
    id: 'siren',
    onSrc: '/icons/siren_on.jpg',
    offSrc: '/icons/siren_off.jpg',
    Fallback: Shield,
  },
  shutoff_valve: {
    id: 'shutoff_valve',
    onSrc: '/icons/shutoff_valve_on.jpg',
    offSrc: '/icons/shutoff_valve_off.jpg',
    Fallback: Shield,
  },
  garage_door: {
    id: 'garage_door',
    onSrc: '/icons/garage_door_on.jpg',
    offSrc: '/icons/garage_door_off.jpg',
    Fallback: Shield,
  },
  irrigation: {
    id: 'irrigation',
    onSrc: '/icons/irrigation_on.jpg',
    offSrc: '/icons/irrigation_off.jpg',
    Fallback: Shield,
  },
  sensor_door: {
    id: 'sensor_door',
    onSrc: '/icons/sensor_door_on.jpg',
    offSrc: '/icons/sensor_door_off.jpg',
    Fallback: Shield,
  },
  motion_sensor_active: {
    id: 'motion_sensor_active',
    onSrc: '/icons/motion_sensor_active_on.jpg',
    offSrc: '/icons/motion_sensor_active_off.jpg',
    Fallback: Shield,
  },
  mmwave: {
    id: 'mmwave',
    onSrc: '/icons/mmwave_on.jpg',
    offSrc: '/icons/mmwave_off.jpg',
    Fallback: Thermometer,
  },
  smoke_gas: {
    id: 'smoke_gas',
    onSrc: '/icons/smoke_gas_on.jpg',
    offSrc: '/icons/smoke_gas_off.jpg',
    Fallback: Shield,
  },
  air_quality: {
    id: 'air_quality',
    onSrc: '/icons/air_quality_on.jpg',
    offSrc: '/icons/air_quality_off.jpg',
    Fallback: Thermometer,
  },
  water_drop: {
    id: 'water_drop',
    onSrc: '/icons/water_drop_on.jpg',
    offSrc: '/icons/water_drop_off.jpg',
    Fallback: Thermometer,
  },
  audio: {
    id: 'audio',
    onSrc: '/icons/speaker_on.jpg',
    offSrc: '/icons/speaker_off.jpg',
    Fallback: Volume2,
  },
  speaker: {
    id: 'speaker',
    onSrc: '/icons/speaker_on.jpg',
    offSrc: '/icons/speaker_off.jpg',
    Fallback: Volume2,
  },
  soundbar: {
    id: 'soundbar',
    onSrc: '/icons/soundbar_on.jpg',
    offSrc: '/icons/soundbar_off.jpg',
    Fallback: Volume2,
  },
  tv: {
    id: 'tv',
    onSrc: '/icons/tv_on.jpg',
    offSrc: '/icons/tv_off.jpg',
    Fallback: Tv,
  },
  projector: {
    id: 'projector',
    onSrc: '/icons/projector_on.jpg',
    offSrc: '/icons/projector_off.jpg',
    Fallback: Tv,
  },
  monitor: {
    id: 'monitor',
    onSrc: '/icons/monitor_on.jpg',
    offSrc: '/icons/monitor_off.jpg',
    Fallback: Tv,
  },
  wearable: {
    id: 'wearable',
    onSrc: '/icons/smart_watch_on.jpg',
    offSrc: '/icons/smart_watch_off.jpg',
    Fallback: Watch,
  },
  smart_watch: {
    id: 'smart_watch',
    onSrc: '/icons/smart_watch_on.jpg',
    offSrc: '/icons/smart_watch_off.jpg',
    Fallback: Watch,
  },
  smart_ring: {
    id: 'smart_ring',
    onSrc: '/icons/smart_ring_on.jpg',
    offSrc: '/icons/smart_ring_off.jpg',
    Fallback: Watch,
  },
  tracker_tag: {
    id: 'tracker_tag',
    onSrc: '/icons/tracker_tag_on.jpg',
    offSrc: '/icons/tracker_tag_off.jpg',
    Fallback: Watch,
  },
  smart_hub: {
    id: 'smart_hub',
    onSrc: '/icons/smart_hub_on.jpg',
    offSrc: '/icons/smart_hub_off.jpg',
    Fallback: Cpu,
  },
  touch_panel: {
    id: 'touch_panel',
    onSrc: '/icons/touch_panel_on.jpg',
    offSrc: '/icons/touch_panel_off.jpg',
    Fallback: Cpu,
  },
  kitchen: {
    id: 'kitchen',
    onSrc: '/icons/fridge_on.jpg',
    offSrc: '/icons/fridge_off.jpg',
    Fallback: Refrigerator,
  },
  fridge: {
    id: 'fridge',
    onSrc: '/icons/fridge_on.jpg',
    offSrc: '/icons/fridge_off.jpg',
    Fallback: Refrigerator,
  },
  dishwasher: {
    id: 'dishwasher',
    onSrc: '/icons/dishwasher_on.jpg',
    offSrc: '/icons/dishwasher_off.jpg',
    Fallback: Refrigerator,
  },
  washer: {
    id: 'washer',
    onSrc: '/icons/washer_on.jpg',
    offSrc: '/icons/washer_off.jpg',
    Fallback: Refrigerator,
  },
  dryer: {
    id: 'dryer',
    onSrc: '/icons/dryer_on.jpg',
    offSrc: '/icons/dryer_off.jpg',
    Fallback: Refrigerator,
  },
  airdresser: {
    id: 'airdresser',
    onSrc: '/icons/airdresser_on.jpg',
    offSrc: '/icons/airdresser_off.jpg',
    Fallback: Refrigerator,
  },
  cooktop: {
    id: 'cooktop',
    onSrc: '/icons/cooktop_on.jpg',
    offSrc: '/icons/cooktop_off.jpg',
    Fallback: Refrigerator,
  },
  oven: {
    id: 'oven',
    onSrc: '/icons/oven_on.jpg',
    offSrc: '/icons/oven_off.jpg',
    Fallback: Refrigerator,
  },
  microwave: {
    id: 'microwave',
    onSrc: '/icons/microwave_on.jpg',
    offSrc: '/icons/microwave_off.jpg',
    Fallback: Refrigerator,
  },
  range_hood: {
    id: 'range_hood',
    onSrc: '/icons/range_hood_on.jpg',
    offSrc: '/icons/range_hood_off.jpg',
    Fallback: Refrigerator,
  },
  coffee_maker: {
    id: 'coffee_maker',
    onSrc: '/icons/coffee_maker_on.jpg',
    offSrc: '/icons/coffee_maker_off.jpg',
    Fallback: Refrigerator,
  },
  water_purifier: {
    id: 'water_purifier',
    onSrc: '/icons/water_purifier_on.jpg',
    offSrc: '/icons/water_purifier_off.jpg',
    Fallback: Refrigerator,
  },
  robot_vacuum: {
    id: 'robot_vacuum',
    onSrc: '/icons/robot_vacuum_on.jpg',
    offSrc: '/icons/robot_vacuum_off.jpg',
    Fallback: Cpu,
  },
  stick_vacuum: {
    id: 'stick_vacuum',
    onSrc: '/icons/stick_vacuum_on.jpg',
    offSrc: '/icons/stick_vacuum_off.jpg',
    Fallback: Cpu,
  },
  default: {
    id: 'default',
    Fallback: Cpu,
  },
};

export const getDeviceIconSrc = (
  iconKey: string,
  isOn: boolean
): string | undefined => {
  const entry = ICON_REGISTRY[iconKey] ?? ICON_REGISTRY.default;
  return isOn ? entry.onSrc : entry.offSrc;
};

export const getDeviceIconNode = (
  iconKey: string,
  className = 'h-5 w-5'
): React.ReactNode => {
  const entry = ICON_REGISTRY[iconKey] ?? ICON_REGISTRY.default;
  const Icon = entry.Fallback;
  return <Icon className={className} />;
};
