import React, { useRef, useState } from 'react';
import { GripVertical, Link2Off, Maximize2 } from 'lucide-react';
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
  onPatchDevice?: (id: string, patch: Partial<DeviceItem>) => void;
}

const SPAN_CLASSES_6COL: Record<CardSpan, string> = {
  '2x1': 'col-span-2 row-span-1',
  '3x1': 'col-span-4 row-span-1',
  '4x1': 'col-span-6 row-span-1',
  '2x2': 'col-span-3 row-span-2',
};

const GRID_COL_CLASSES: Record<2 | 3 | 4 | 6, string> = {
  2: 'col-span-2 row-span-1',
  3: 'col-span-3 row-span-1',
  4: 'col-span-4 row-span-1',
  6: 'col-span-6 row-span-1',
};

const FA_DIGITS = ['۱', '۲', '۳', '۴'];

/**
 * Exact 6-column Stitch Bento Grid matching the reference screenshots:
 * - Row spans: col-span-2 (1/3), col-span-4 (2/3), col-span-6 (full)
 * - Inline controls on 4-gang switch (`۱/۲/۳/۴`), breaker (`ولتاژ/جریان/دما`),
 *   and curtain (`باز کردن/توقف/بستن`)
 * - 1:1 Pointer-Events drag-to-reorder + long-press jiggle + corner drag-resize
 */
export const DraggableBentoGrid: React.FC<DraggableBentoGridProps> = ({
  devices,
  editMode,
  onToggleDevice,
  onOpenDevice,
  onReorder,
  onCycleSpan,
  onPatchDevice,
}) => {
  const [dragId, setDragId] = useState<string | null>(null);
  const [localEditId, setLocalEditId] = useState<string | null>(null);
  const [offset, setOffset] = useState<{ x: number; y: number }>({ x: 0, y: 0 });
  const originRef = useRef<{ x: number; y: number }>({ x: 0, y: 0 });
  const longPressRef = useRef<number | null>(null);
  const resizeStartRef = useRef<{ x: number; y: number; cycled: boolean } | null>(
    null
  );
  const itemRefs = useRef<Record<string, HTMLDivElement | null>>({});

  const clearLongPress = () => {
    if (longPressRef.current !== null) {
      window.clearTimeout(longPressRef.current);
      longPressRef.current = null;
    }
  };

  const handlePointerDown = (
    e: React.PointerEvent<HTMLDivElement>,
    id: string
  ) => {
    const isCardEditable = editMode || localEditId === id;
    if (!isCardEditable) {
      clearLongPress();
      longPressRef.current = window.setTimeout(() => {
        setLocalEditId(id);
      }, 420);
      return;
    }
    e.currentTarget.setPointerCapture(e.pointerId);
    originRef.current = { x: e.clientX, y: e.clientY };
    setOffset({ x: 0, y: 0 });
    setDragId(id);
  };

  const handlePointerMove = (
    e: React.PointerEvent<HTMLDivElement>,
    id: string
  ) => {
    const isCardEditable = editMode || localEditId === id;
    if (!isCardEditable || dragId !== id) return;
    const dx = e.clientX - originRef.current.x;
    const dy = e.clientY - originRef.current.y;
    setOffset({ x: dx, y: dy });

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
    clearLongPress();
    if (!dragId) return;
    setDragId(null);
    setOffset({ x: 0, y: 0 });
  };

  const handleResizePointerDown = (
    e: React.PointerEvent<HTMLButtonElement>
  ) => {
    e.stopPropagation();
    e.currentTarget.setPointerCapture(e.pointerId);
    resizeStartRef.current = { x: e.clientX, y: e.clientY, cycled: false };
  };

  const handleResizePointerMove = (
    e: React.PointerEvent<HTMLButtonElement>,
    id: string
  ) => {
    const start = resizeStartRef.current;
    if (!start || start.cycled) return;
    if (Math.hypot(e.clientX - start.x, e.clientY - start.y) >= 28) {
      start.cycled = true;
      onCycleSpan(id);
    }
  };

  const handleResizePointerUp = (
    e: React.PointerEvent<HTMLButtonElement>,
    id: string
  ) => {
    e.stopPropagation();
    const start = resizeStartRef.current;
    resizeStartRef.current = null;
    if (start && !start.cycled) {
      onCycleSpan(id);
    }
  };

  const renderSpecialCard = (device: DeviceItem, isCardEditable: boolean) => {
    const showActive =
      device.mode === 'switchable' && device.isOn && !device.disconnected;
    const iconSrc = getDeviceIconSrc(
      device.iconKey,
      device.isOn && !device.disconnected
    );

    const openDetails = () => {
      if (isCardEditable) {
        setLocalEditId(null);
        return;
      }
      onOpenDevice(device);
    };

    const togglePower = (e: React.MouseEvent) => {
      e.stopPropagation();
      if (!isCardEditable && !device.disconnected) onToggleDevice(device.id);
    };

    const headerRow = (
      <div className="flex items-center gap-3">
        <button
          type="button"
          onClick={togglePower}
          className="flex h-12 w-12 shrink-0 items-center justify-center overflow-hidden rounded-[12px] border border-white/[0.08] bg-[#141619] transition-transform active:scale-95"
        >
          {iconSrc ? (
            <img
              src={iconSrc}
              alt=""
              className="h-full w-full object-cover pointer-events-none"
              draggable={false}
            />
          ) : (
            <span className={showActive ? 'text-[#FF8A00]' : 'text-[#9A9AA6]'}>
              {getDeviceIconNode(device.iconKey)}
            </span>
          )}
        </button>
        <div className="min-w-0 flex-1 text-right">
          <div className="text-[14.5px] font-bold leading-5 text-white">
            {device.name}
          </div>
          <div
            className={[
              'text-[11.5px] font-semibold leading-4 tabular-nums',
              showActive
                ? 'text-white/95'
                : device.disconnected
                  ? 'text-[#9A9AA6]'
                  : 'text-[#FF9800]',
            ].join(' ')}
          >
            {device.disconnected ? (
              <span className="inline-flex items-center gap-1">
                <Link2Off className="h-3 w-3" />
                <span>قطع</span>
              </span>
            ) : (
              device.subtitle
            )}
          </div>
        </div>
      </div>
    );

    const cardShellClass = [
      'relative flex h-full w-full flex-col justify-between overflow-hidden rounded-[22px] p-3.5 text-right select-none cursor-pointer border transition-colors duration-300',
      showActive
        ? 'bg-[#FF8A00] border-transparent'
        : 'bg-[#141619] border-white/[0.06]',
      isCardEditable ? 'ring-2 ring-[#FF8A00]/60' : '',
    ].join(' ');

    // 1. 4-Gang Wall Switch (`کلید ۴ پل`)
    if (device.gangs) {
      return (
        <div role="button" tabIndex={0} onClick={openDetails} className={cardShellClass}>
          {headerRow}
          <div className="mt-3 grid grid-cols-4 gap-2">
            {device.gangs.map((gOn, idx) => {
              const active = showActive && gOn;
              return (
                <button
                  key={idx}
                  type="button"
                  onClick={(e) => {
                    e.stopPropagation();
                    if (isCardEditable || device.disconnected || !onPatchDevice) return;
                    const nextGangs = [...device.gangs!];
                    nextGangs[idx] = !nextGangs[idx];
                    const onCount = nextGangs.filter(Boolean).length;
                    onPatchDevice(device.id, {
                      gangs: nextGangs,
                      isOn: onCount > 0,
                      subtitle:
                        onCount > 0
                          ? `${FA_DIGITS[onCount - 1]} از ۴ پل روشن`
                          : 'خاموش',
                    });
                  }}
                  className={[
                    'flex h-10 items-center justify-center rounded-[12px] text-[13px] font-bold transition-all active:scale-95',
                    active
                      ? 'bg-white text-[#141619]'
                      : showActive
                        ? 'bg-black/25 text-white/90'
                        : 'bg-[#25282E] text-white/80',
                  ].join(' ')}
                >
                  {FA_DIGITS[idx]}
                </button>
              );
            })}
          </div>
        </div>
      );
    }

    // 2. Smart Breaker (`فیوز هوشمند`)
    if (device.currentAmps !== undefined) {
      const amps = showActive ? device.currentAmps : 0;
      return (
        <div role="button" tabIndex={0} onClick={openDetails} className={cardShellClass}>
          {headerRow}
          <div className="mt-3 grid grid-cols-3 gap-2 text-center tabular-nums">
            <div>
              <div className="text-[14px] font-bold text-white">
                {device.voltage ?? 229}V
              </div>
              <div
                className={[
                  'text-[10.5px] font-medium',
                  showActive ? 'text-white/85' : 'text-[#9A9AA6]',
                ].join(' ')}
              >
                ولتاژ
              </div>
            </div>
            <div>
              <div
                className={[
                  'text-[14px] font-bold',
                  showActive ? 'text-white' : 'text-[#38BDF8]',
                ].join(' ')}
              >
                {amps.toFixed(1)}A
              </div>
              <div
                className={[
                  'text-[10.5px] font-medium',
                  showActive ? 'text-white/85' : 'text-[#9A9AA6]',
                ].join(' ')}
              >
                جریان
              </div>
            </div>
            <div>
              <div className="text-[14px] font-bold text-white">
                {device.temperatureC ?? 34}°C
              </div>
              <div
                className={[
                  'text-[10.5px] font-medium',
                  showActive ? 'text-white/85' : 'text-[#9A9AA6]',
                ].join(' ')}
              >
                دما
              </div>
            </div>
          </div>
        </div>
      );
    }

    // 3. Electric Curtain (`پرده برقی`)
    if (device.curtainState !== undefined) {
      const actions: { id: 'open' | 'stop' | 'closed'; label: string }[] = [
        { id: 'open', label: 'باز کردن' },
        { id: 'stop', label: 'توقف' },
        { id: 'closed', label: 'بستن' },
      ];
      return (
        <div role="button" tabIndex={0} onClick={openDetails} className={cardShellClass}>
          {headerRow}
          <div className="mt-3 grid grid-cols-3 gap-2">
            {actions.map((act) => {
              const selected =
                (showActive && act.id === device.curtainState) ||
                (!showActive && act.id === 'closed');
              return (
                <button
                  key={act.id}
                  type="button"
                  onClick={(e) => {
                    e.stopPropagation();
                    if (isCardEditable || device.disconnected || !onPatchDevice) return;
                    const isOpen = act.id !== 'closed';
                    onPatchDevice(device.id, {
                      curtainState: act.id,
                      isOn: isOpen,
                      curtainPosition: act.id === 'open' ? 100 : act.id === 'stop' ? 50 : 0,
                      subtitle:
                        act.id === 'open'
                          ? 'باز'
                          : act.id === 'stop'
                            ? 'متوقف · ۵۰٪'
                            : 'بسته',
                    });
                  }}
                  className={[
                    'flex h-10 items-center justify-center rounded-[12px] text-[12px] font-bold transition-all active:scale-95',
                    selected
                      ? showActive
                        ? 'bg-white text-[#141619]'
                        : 'bg-[#2C3038] text-white'
                      : showActive
                        ? 'bg-black/25 text-white/90'
                        : 'bg-[#202328] text-white/75',
                  ].join(' ')}
                >
                  {act.label}
                </button>
              );
            })}
          </div>
        </div>
      );
    }

    return null;
  };

  return (
    <div
      className="grid grid-cols-6 gap-2.5"
      style={{
        gridAutoRows: 'minmax(132px, auto)',
        gridAutoFlow: 'dense',
      }}
    >
      {devices.map((device) => {
        const isDragging = dragId === device.id;
        const isCardEditable = editMode || localEditId === device.id;
        const colClass = device.gridCols
          ? GRID_COL_CLASSES[device.gridCols]
          : SPAN_CLASSES_6COL[device.span];
        const hasSpecial =
          Boolean(device.gangs) ||
          device.currentAmps !== undefined ||
          device.curtainState !== undefined;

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
            onPointerLeave={clearLongPress}
            className={[
              colClass,
              'relative h-full',
              isCardEditable
                ? 'touch-none select-none cursor-grab active:cursor-grabbing'
                : '',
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
                    transition: isCardEditable ? 'transform 180ms ease' : undefined,
                  }
            }
          >
            {hasSpecial ? (
              renderSpecialCard(device, isCardEditable)
            ) : (
              <BentoDeviceCard
                title={device.name}
                subtitle={device.subtitle}
                mode={device.mode}
                size="1x1"
                isOn={device.isOn}
                disconnected={device.disconnected}
                iconSrc={getDeviceIconSrc(
                  device.iconKey,
                  device.isOn && !device.disconnected
                )}
                icon={getDeviceIconNode(device.iconKey)}
                onToggle={() => {
                  if (!isCardEditable) onToggleDevice(device.id);
                }}
                onOpenDetails={() => {
                  if (isCardEditable) {
                    setLocalEditId(null);
                    return;
                  }
                  onOpenDevice(device);
                }}
                className={[
                  'h-full w-full',
                  isCardEditable ? 'ring-2 ring-[#FF8A00]/60' : '',
                ].join(' ')}
              />
            )}

            {isCardEditable && (
              <>
                <div className="pointer-events-auto absolute top-2 left-2 z-20 flex items-center gap-1">
                  <button
                    type="button"
                    onPointerDown={handleResizePointerDown}
                    onPointerMove={(e) => handleResizePointerMove(e, device.id)}
                    onPointerUp={(e) => handleResizePointerUp(e, device.id)}
                    title={`تغییر اندازه (${device.span})`}
                    className="inline-flex h-6 items-center gap-1 rounded-full bg-black/80 border border-[#FF8A00]/40 px-2 text-[10px] font-semibold text-[#FF8A00] backdrop-blur-sm tabular-nums touch-none"
                  >
                    <Maximize2 className="h-2.5 w-2.5" />
                    <span>{device.gridCols ?? device.span}</span>
                  </button>
                  <span className="flex h-6 w-6 items-center justify-center rounded-full bg-black/80 border border-white/15 text-white/80 backdrop-blur-sm">
                    <GripVertical className="h-3.5 w-3.5" />
                  </span>
                </div>
                <button
                  type="button"
                  aria-label="تغییر اندازه کارت"
                  onPointerDown={handleResizePointerDown}
                  onPointerMove={(e) => handleResizePointerMove(e, device.id)}
                  onPointerUp={(e) => handleResizePointerUp(e, device.id)}
                  className="pointer-events-auto absolute bottom-1.5 left-1.5 z-20 h-5 w-5 rounded-bl-[10px] border-b-2 border-l-2 border-[#FF8A00] touch-none"
                />
              </>
            )}
          </div>
        );
      })}
    </div>
  );
};
