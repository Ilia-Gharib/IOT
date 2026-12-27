import React from 'react';
import {
  Sofa,
  BedDouble,
  Utensils,
  Bath,
  LampCeiling,
  Briefcase,
  Trees,
  Car,
  DoorOpen,
  Tv,
  Wind,
  Shield,
} from 'lucide-react';
import { RoomIconId } from '../types/ava';

const MAP: Record<RoomIconId, React.FC<{ className?: string }>> = {
  sofa: Sofa,
  bed: BedDouble,
  utensils: Utensils,
  bath: Bath,
  lamp: LampCeiling,
  briefcase: Briefcase,
  trees: Trees,
  car: Car,
  door: DoorOpen,
  tv: Tv,
  wind: Wind,
  shield: Shield,
};

export const RoomIcon: React.FC<{
  id: RoomIconId;
  className?: string;
}> = ({ id, className = 'h-4 w-4' }) => {
  const Icon = MAP[id] ?? Sofa;
  return <Icon className={className} />;
};
