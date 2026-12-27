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
  /** Local exported 3D asset paths under /public/icons/ */
  onSrc?: string;
  offSrc?: string;
  /** Fallback Lucide icon if an asset is missing */
  Fallback: React.FC<{ className?: string }>;
}

/**
 * Predictable device icon registry mapping device iconKey -> Stitch 3D JPGs + fallback.
 * All Stitch 3D assets are opaque JPEGs with a dark charcoal (#141619-#1C1C1E) studio background
 * baked into the pixels, so containers render them full-bleed with object-cover.
 */
export const ICON_REGISTRY: Record<string, IconEntry> = {
  light: {
    id: 'light',
    onSrc: '/icons/icon_pendant_lamp_on.jpg',
    offSrc: '/icons/icon_pendant_lamp.jpg',
    Fallback: LampCeiling,
  },
  lamp: {
    id: 'lamp',
    onSrc: '/icons/icon_smart_lamp.jpg',
    offSrc: '/icons/icon_smart_lamp_off.jpg',
    Fallback: LampDesk,
  },
  led_strip: {
    id: 'led_strip',
    onSrc: '/icons/icon_led_strip.jpg',
    offSrc: '/icons/icon_led_strip_off.jpg',
    Fallback: Lightbulb,
  },
  sensor: {
    id: 'sensor',
    onSrc: '/icons/icon_air_sensor_on.jpg',
    offSrc: '/icons/icon_air_sensor.jpg',
    Fallback: Thermometer,
  },
  climate: {
    id: 'climate',
    onSrc: '/icons/icon_split_ac_on.jpg',
    offSrc: '/icons/icon_split_ac.jpg',
    Fallback: Wind,
  },
  audio: {
    id: 'audio',
    onSrc: '/icons/icon_speaker_on_music.jpg',
    offSrc: '/icons/icon_speaker_off.jpg',
    Fallback: Volume2,
  },
  security: {
    id: 'security',
    onSrc: '/icons/icon_security_cam_on.jpg',
    offSrc: '/icons/icon_security_cam.jpg',
    Fallback: Shield,
  },
  wearable: {
    id: 'wearable',
    onSrc: '/icons/icon_smart_watch.jpg',
    offSrc: '/icons/icon_smart_watch_off.jpg',
    Fallback: Watch,
  },
  curtain: {
    id: 'curtain',
    onSrc: '/icons/icon_curtains_open.jpg',
    offSrc: '/icons/icon_curtains_closed.jpg',
    Fallback: Blinds,
  },
  kitchen: {
    id: 'kitchen',
    onSrc: '/icons/icon_fridge.jpg',
    offSrc: '/icons/icon_fridge.jpg',
    Fallback: Refrigerator,
  },
  tv: {
    id: 'tv',
    onSrc: '/icons/icon_tv_on.jpg',
    offSrc: '/icons/icon_tv_off.jpg',
    Fallback: Tv,
  },
  lock: {
    id: 'lock',
    onSrc: '/icons/icon_smart_lock_on.jpg',
    offSrc: '/icons/icon_smart_lock.jpg',
    Fallback: Lock,
  },
  plug: {
    id: 'plug',
    onSrc: '/icons/icon_smart_plug_on.jpg',
    offSrc: '/icons/icon_smart_plug.jpg',
    Fallback: Plug,
  },
  fan: {
    id: 'fan',
    onSrc: '/icons/icon_exhaust_fan_on.jpg',
    offSrc: '/icons/icon_exhaust_fan.jpg',
    Fallback: Fan,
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
