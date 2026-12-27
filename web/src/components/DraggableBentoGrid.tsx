import React, { useRef, useState } from 'react';
import { GripVertical, Maximize2 } from 'lucide-react';
import { BentoDeviceCard } from './ui/BentoDeviceCard';
import { getDeviceIconNode, getDeviceIconSrc } from '../data/iconRegistry';
import { CardSpan, DeviceItem } from '../types/ava';

export interface DraggableBentoGridProps {
  devices: DeviceItem[];
  editMode: boolean;
  onToggleDevice: (id: string) => void;
  onOpenDevice: (device: DeviceItem) => void;
  onReorder: (orderedIds: string[]) => void;
  onCycleSpan: (id: string) => void;
}

const SPAN_CLASSES_4COL: Record<CardSpan, string> = {
  '2x1': 'col-span-2 row-span-1',
  '3x1': 'col-span-3 row-span-1',
  '4x1': 'col-span-4 row-span-1',
  '2x2': 'col-span-2 row-span-2',
};

/**
 * 1:1 Pointer-Events Drag-to-Reorder Bento Grid:
 * - Uses setPointerCapture + touch-action: none + translate3d(dx, dy, 0) scale(1.04)
 * - transition: none during active drag (zero jumping / snap-back)
 * - NO HTML5 Drag & Drop API
 */
export const DraggableBentoGrid: React.FC<DraggableBentoGridProps> = ({
  devices,
  editMode,
  onToggleDevice,
  onOpenDevice,
  onReorder,
  onCycleSpan,
}) => {
  const [dragId, setDragId] = useState<string | null>(null);
  const [offset, setOffset] = useState<{ x: number; y: number }>({ x: 0, y: 0 });
  const originRef = useRef<{ x: number; y: number }>({ x: 0, y: 0 });
  const itemRefs = useRef<Record<string, HTMLDivElement | null>>({});

  const handlePointerDown = (
    e: React.PointerEvent<HTMLDivElement>,
    id: string
  ) => {
    if (!editMode) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    originRef.current = { x: e.clientX, y: e.clientY };
    setOffset({ x: 0, y: 0 });
    setDragId(id);
  };

  const handlePointerMove = (
    e: React.PointerEvent<HTMLDivElement>,
    id: string
  ) => {
    if (!editMode || dragId !== id) return;
    const dx = e.clientX - originRef.current.x;
    const dy = e.clientY - originRef.current.y;
    setOffset({ x: dx, y: dy });

    // Live hit-test against sibling centers to swap cleanly
    for (const candidate of devices) {
      if (candidate.id === id) continue;
      const el = itemRefs.current[candidate.id];
      if (!el) continue;
      const rect = el.getBoundingClientRect();
      if (
        e.clientX >= rect.left &&
        e.clientX <= rect.right &&
        e.clientY >= rect.top &&
        e.clientY <= rect.bottom
      ) {
        const ids = devices.map((d) => d.id);
        const fromIdx = ids.indexOf(id);
        const toIdx = ids.indexOf(candidate.id);
        if (fromIdx !== -1 && toIdx !== -1 && fromIdx !== toIdx) {
          ids.splice(fromIdx, 1);
          ids.splice(toIdx, 0, id);
          onReorder(ids);
        }
        break;
      }
    }
  };

  const handlePointerUp = () => {
    if (!dragId) return;
    setDragId(null);
    setOffset({ x: 0, y: 0 });
  };

  return (
    <div
      className="grid grid-cols-4 gap-3"
      style={{
        gridAutoRows: '128px',
        gridAutoFlow: 'dense',
      }}
    >
      {devices.map((device) => {
        const isDragging = dragId === device.id;
        return (
          <div
            key={device.id}
            ref={(el) => {
              itemRefs.current[device.id] = el;
            }}
            onPointerDown={(e) => handlePointerDown(e, device.id)}
            onPointerMove={(e) => handlePointerMove(e, device.id)}
            onPointerUp={handlePointerUp}
            onPointerCancel={handlePointerUp}
            className={[
              SPAN_CLASSES_4COL[device.span],
              'relative h-full',
              editMode ? 'touch-none select-none cursor-grab active:cursor-grabbing' : '',
            ].join(' ')}
            style={
              isDragging
                ? {
                    transform: `translate3d(${offset.x}px, ${offset.y}px, 0) scale(1.04)`,
                    transition: 'none',
                    zIndex: 40,
                    opacity: 0.96,
                  }
                : {
                    transition: editMode ? 'transform 180ms ease' : undefined,
                  }
            }
          >
            <BentoDeviceCard
              title={device.name}
              subtitle={device.subtitle}
              mode={device.mode}
              size={device.span === '4x1' ? '2x1' : '1x1'}
              isOn={device.isOn}
              disconnected={device.disconnected}
              valueBadge={device.valueBadge}
              iconSrc={getDeviceIconSrc(
                device.iconKey,
                device.isOn && !device.disconnected
              )}
              icon={getDeviceIconNode(device.iconKey)}
              onToggle={() => {
                if (!editMode) onToggleDevice(device.id);
              }}
              onOpenDetails={() => {
                if (!editMode) onOpenDevice(device);
              }}
              className={[
                'h-full w-full',
                editMode ? 'ring-1 ring-[#FF8A00]/35' : '',
              ].join(' ')}
            />

            {/* Edit Mode controls: drag grip + span toggle */}
            {editMode && (
              <div className="pointer-events-auto absolute top-2 left-2 z-20 flex items-center gap-1">
                <button
                  type="button"
                  onPointerDown={(e) => e.stopPropagation()}
                  onClick={(e) => {
                    e.stopPropagation();
                    onCycleSpan(device.id);
                  }}
                  title={`تغییر اندازه (${device.span})`}
                  className="inline-flex h-6 items-center gap-1 rounded-full bg-black/75 border border-white/15 px-2 text-[10px] font-semibold text-[#FF8A00] backdrop-blur-sm tabular-nums"
                >
                  <Maximize2 className="h-2.5 w-2.5" />
                  <span>{device.span}</span>
                </button>
                <span className="flex h-6 w-6 items-center justify-center rounded-full bg-black/75 border border-white/15 text-white/75 backdrop-blur-sm">
                  <GripVertical className="h-3.5 w-3.5" />
                </span>
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
};
