import React, { useRef, useState } from 'react';
import { ChevronLeft } from 'lucide-react';

export interface Tactile3DSliderProps {
  value: number;
  min?: number;
  max?: number;
  step?: number;
  unit?: string;
  label?: string;
  disabled?: boolean;
  onChange: (value: number) => void;
  className?: string;
}

/**
 * AVA Signature Tactile 3D Recessed Slider:
 * - 38px concave pill track
 * - Embedded 30px tactile circular knob
 * - Sequential open chevron shimmer pointing toward the increase direction (RTL left)
 */
export const Tactile3DSlider: React.FC<Tactile3DSliderProps> = ({
  value,
  min = 0,
  max = 100,
  step = 1,
  unit = '%',
  label,
  disabled = false,
  onChange,
  className = '',
}) => {
  const trackRef = useRef<HTMLDivElement>(null);
  const [dragging, setDragging] = useState(false);

  const clamped = Math.min(max, Math.max(min, value));
  const percent = max === min ? 0 : ((clamped - min) / (max - min)) * 100;

  const updateFromClientX = (clientX: number) => {
    const el = trackRef.current;
    if (!el || disabled) return;
    const rect = el.getBoundingClientRect();
    // RTL: right edge = min, left edge = max
    const raw = (rect.right - clientX) / rect.width;
    const ratio = Math.min(1, Math.max(0, raw));
    const nextRaw = min + ratio * (max - min);
    const stepped = Math.round(nextRaw / step) * step;
    onChange(Math.min(max, Math.max(min, stepped)));
  };

  const handlePointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (disabled) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    setDragging(true);
    updateFromClientX(e.clientX);
  };

  const handlePointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!dragging || disabled) return;
    updateFromClientX(e.clientX);
  };

  const handlePointerUp = () => {
    setDragging(false);
  };

  return (
    <div className={['w-full select-none', className].join(' ')}>
      {(label || unit) && (
        <div className="mb-2 flex items-center justify-between text-[12px] font-medium">
          <span className="text-[#9A9AA6]">{label}</span>
          <span className="tabular-nums font-semibold text-[#F5F5F7]">
            {clamped}
            {unit}
          </span>
        </div>
      )}

      <div
        ref={trackRef}
        role="slider"
        tabIndex={disabled ? -1 : 0}
        aria-valuemin={min}
        aria-valuemax={max}
        aria-valuenow={clamped}
        aria-disabled={disabled}
        onPointerDown={handlePointerDown}
        onPointerMove={handlePointerMove}
        onPointerUp={handlePointerUp}
        onPointerCancel={handlePointerUp}
        className={[
          'ava-slider-track relative h-[38px] w-full rounded-full overflow-hidden touch-none',
          disabled ? 'opacity-45 cursor-not-allowed' : 'cursor-pointer',
        ].join(' ')}
      >
        {/* Active orange fill from right (RTL start) */}
        <div
          className="absolute inset-y-0 right-0 rounded-full transition-[width] duration-75"
          style={{
            width: `max(38px, ${percent}%)`,
            background: disabled
              ? '#2A2D33'
              : 'linear-gradient(270deg, #FF6B00 0%, #FF8A00 65%, #FFA438 100%)',
            boxShadow: disabled
              ? 'none'
              : '0 0 18px rgba(255, 138, 0, 0.35), inset 0 1px 0 rgba(255, 255, 255, 0.28)',
          }}
        />

        {/* Sequential open chevron shimmer pointing left (increase direction in RTL) */}
        {!disabled && percent < 82 && (
          <div
            aria-hidden="true"
            className="pointer-events-none absolute inset-y-0 left-3 flex items-center gap-0.5 text-white/45"
          >
            <ChevronLeft className="h-3.5 w-3.5 ava-chevron-3" />
            <ChevronLeft className="h-3.5 w-3.5 ava-chevron-2" />
            <ChevronLeft className="h-3.5 w-3.5 ava-chevron-1" />
          </div>
        )}

        {/* Embedded 30px tactile circular knob */}
        <div
          className={[
            'ava-slider-knob pointer-events-none absolute top-1/2 h-[30px] w-[30px] -translate-y-1/2 rounded-full transition-transform duration-150',
            dragging ? 'scale-105' : 'scale-100',
          ].join(' ')}
          style={{
            right: `calc(${percent}% - ${percent * 0.34}px + 4px)`,
          }}
        />
      </div>
    </div>
  );
};
