import React, { useMemo, useRef } from 'react';

export interface WheelTimePickerProps {
  hour: number;
  minute: number;
  onChange: (hour: number, minute: number) => void;
  className?: string;
}

const ITEM_HEIGHT = 40;
const QUICK_PRESETS = [
  { label: '۱۵ دقیقه', totalMinutes: 15 },
  { label: '۳۰ دقیقه', totalMinutes: 30 },
  { label: '۱ ساعت', totalMinutes: 60 },
  { label: '۲ ساعت', totalMinutes: 120 },
];

const pad2 = (n: number) => String(n).padStart(2, '0');

const WheelColumn: React.FC<{
  values: number[];
  selected: number;
  label: string;
  onSelect: (val: number) => void;
}> = ({ values, selected, label, onSelect }) => {
  const scrollRef = useRef<HTMLDivElement>(null);

  const handleScroll = () => {
    const el = scrollRef.current;
    if (!el) return;
    const idx = Math.round(el.scrollTop / ITEM_HEIGHT);
    const next = values[Math.min(values.length - 1, Math.max(0, idx))];
    if (next !== selected) {
      onSelect(next);
    }
  };

  const scrollToValue = (val: number) => {
    const el = scrollRef.current;
    const idx = values.indexOf(val);
    if (el && idx >= 0) {
      el.scrollTo({ top: idx * ITEM_HEIGHT, behavior: 'smooth' });
    }
    onSelect(val);
  };

  return (
    <div className="flex flex-1 flex-col items-center">
      <span className="mb-1.5 text-[11px] font-medium text-[#9A9AA6]">
        {label}
      </span>
      <div className="relative h-[120px] w-full overflow-hidden rounded-[14px] bg-[#0A0B0E] border border-white/[0.06]">
        {/* Top & bottom fade masks */}
        <div className="pointer-events-none absolute inset-x-0 top-0 z-10 h-10 bg-gradient-to-b from-[#0A0B0E] to-transparent" />
        <div className="pointer-events-none absolute inset-x-0 bottom-0 z-10 h-10 bg-gradient-to-t from-[#0A0B0E] to-transparent" />

        {/* Center selection highlight band */}
        <div className="pointer-events-none absolute inset-x-2 top-1/2 z-10 h-[40px] -translate-y-1/2 rounded-[10px] border border-[#FF8A00]/35 bg-[#FF8A00]/10" />

        <div
          ref={scrollRef}
          onScroll={handleScroll}
          className="no-scrollbar h-full overflow-y-auto snap-y snap-mandatory py-[40px]"
        >
          {values.map((val) => {
            const active = val === selected;
            return (
              <button
                key={val}
                type="button"
                onClick={() => scrollToValue(val)}
                className={[
                  'flex h-[40px] w-full snap-center items-center justify-center tabular-nums transition-all duration-150',
                  active
                    ? 'text-[20px] font-bold text-[#FF8A00]'
                    : 'text-[15px] font-medium text-[#646973]',
                ].join(' ')}
              >
                {pad2(val)}
              </button>
            );
          })}
        </div>
      </div>
    </div>
  );
};

export const WheelTimePicker: React.FC<WheelTimePickerProps> = ({
  hour,
  minute,
  onChange,
  className = '',
}) => {
  const hours = useMemo(() => Array.from({ length: 24 }, (_, i) => i), []);
  const minutes = useMemo(() => Array.from({ length: 60 }, (_, i) => i), []);

  const applyPreset = (totalMinutes: number) => {
    const h = Math.floor(totalMinutes / 60) % 24;
    const m = totalMinutes % 60;
    onChange(h, m);
  };

  return (
    <div
      className={[
        'rounded-[18px] bg-[#141619] border border-white/[0.08] p-3.5',
        className,
      ].join(' ')}
    >
      {/* 2-Column Scrollable Wheel */}
      <div className="flex items-center gap-3" dir="ltr">
        <WheelColumn
          label="ساعت"
          values={hours}
          selected={hour}
          onSelect={(h) => onChange(h, minute)}
        />
        <span className="mt-5 text-[22px] font-bold text-[#FF8A00] tabular-nums">
          :
        </span>
        <WheelColumn
          label="دقیقه"
          values={minutes}
          selected={minute}
          onSelect={(m) => onChange(hour, m)}
        />
      </div>

      {/* Quick preset chips */}
      <div className="mt-3 flex flex-wrap items-center justify-between gap-2">
        {QUICK_PRESETS.map((preset) => (
          <button
            key={preset.totalMinutes}
            type="button"
            onClick={() => applyPreset(preset.totalMinutes)}
            className="flex-1 whitespace-nowrap rounded-full border border-white/[0.08] bg-white/[0.04] px-2.5 py-1.5 text-[11px] font-medium text-[#F5F5F7] transition-colors hover:border-[#FF8A00]/40 hover:bg-[#FF8A00]/15 active:scale-95"
          >
            {preset.label}
          </button>
        ))}
      </div>
    </div>
  );
};
