export type DeviceCategory =
  | 'all'
  | 'lighting'
  | 'climate'
  | 'security'
  | 'sensors'
  | 'audio'
  | 'kitchen'
  | 'wearables';

export type DeviceCardMode = 'switchable' | 'alwaysOn';

export type CardSpan = '2x1' | '3x1' | '4x1' | '2x2';

export type DeviceDetailType =
  | 'light'
  | 'rgb_light'
  | 'curtain'
  | 'switch'
  | 'plug'
  | 'climate'
  | 'thermostat'
  | 'lock'
  | 'irrigation'
  | 'sensor'
  | 'media'
  | 'appliance'
  | 'audio'
  | 'security'
  | 'generic';

export type HvacMode = 'cool' | 'heat' | 'fan' | 'auto';

export interface ClimatePreset {
  id: string;
  label: string;
  tempC: number;
  mode: HvacMode;
}

export interface DeviceItem {
  id: string;
  name: string;
  roomId: string;
  category: Exclude<DeviceCategory, 'all'>;
  mode: DeviceCardMode;
  isOn: boolean;
  disconnected?: boolean;
  subtitle: string;
  valueBadge?: string;
  iconKey: string;
  span: CardSpan;
  /** Exact 6-column Stitch grid width (2 = 1/3, 3 = 1/2, 4 = 2/3, 6 = full) */
  gridCols?: 2 | 3 | 4 | 6;
  order: number;
  deviceType?: DeviceDetailType;
  /** Optional inline gang states for 4-gang wall switch */
  gangs?: boolean[];
  /** Optional inline breaker telemetry */
  currentAmps?: number;
  temperatureC?: number;
  /** Optional inline curtain action state */
  curtainState?: 'open' | 'stop' | 'closed';
  brightness?: number;
  colorTemp?: 'warm' | 'neutral' | 'cool';
  colorHex?: string;
  curtainPosition?: number;
  powerWatts?: number;
  voltage?: number;
  timerMinutes?: number | null;
  currentTempC?: number;
  targetTempC?: number;
  hvacMode?: HvacMode;
  fanSpeed?: 'low' | 'mid' | 'high';
  presets?: ClimatePreset[];
  isLocked?: boolean;
  scheduleDays?: WeekdayKey[];
  durationMinutes?: number;
  sensorHistory?: number[];
  sensorUnit?: string;
  volume?: number;
  inputSource?: string;
  applianceMode?: string;
  remainingMinutes?: number;
}

export type RoomIconId =
  | 'sofa'
  | 'bed'
  | 'utensils'
  | 'bath'
  | 'lamp'
  | 'briefcase'
  | 'trees'
  | 'car'
  | 'door'
  | 'tv'
  | 'wind'
  | 'shield';

export interface RoomItem {
  id: string;
  name: string;
  icon: RoomIconId;
  order: number;
}

export type CategoryIconId =
  | 'grid'
  | 'lightbulb'
  | 'thermometer'
  | 'shield'
  | 'activity'
  | 'music'
  | 'utensils'
  | 'watch';

export interface CategoryChip {
  id: DeviceCategory;
  label: string;
  icon: CategoryIconId;
}

export type SceneIconId =
  | 'sun'
  | 'film'
  | 'door'
  | 'moon'
  | 'sparkles'
  | 'briefcase';

export interface SceneItem {
  id: string;
  name: string;
  subtitle: string;
  icon: SceneIconId;
  isOn: boolean;
}

export type AutomationIconId =
  | 'thermometer'
  | 'sunset'
  | 'shield'
  | 'leaf'
  | 'lightbulb'
  | 'sparkles';

export type AutomationTriggerType = 'time' | 'sun' | 'presence';

export type WeekdayKey = 'sat' | 'sun' | 'mon' | 'tue' | 'wed' | 'thu' | 'fri';

export interface AutomationItem {
  id: string;
  name: string;
  icon: AutomationIconId;
  enabled: boolean;
  triggerType: AutomationTriggerType;
  hour: number;
  minute: number;
  days: WeekdayKey[];
  sunEvent: 'sunrise' | 'sunset';
  geofenceMode: 'first_arrive' | 'last_leave';
  summaryHint?: string;
}

export interface SleepSyncConfig {
  enabled: boolean;
  targetDeviceId: string;
  startTime: string;
  endTime: string;
  guestGuard: boolean;
}

export type AutoLockDelay = 'immediate' | '30s' | '1m' | '5m';

export interface AppLockConfig {
  isLocked: boolean;
  pin: string;
  biometricEnabled: boolean;
  autoLockDelay: AutoLockDelay;
}

export interface HomeMember {
  id: string;
  name: string;
  role: string;
  email: string;
  active: boolean;
}
