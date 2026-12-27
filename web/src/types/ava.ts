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
  order: number;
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
