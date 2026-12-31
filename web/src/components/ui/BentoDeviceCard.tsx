import React from 'react';
import { Link2Off } from 'lucide-react';

export type DeviceCardMode = 'switchable' | 'alwaysOn';
export type DeviceCardSize = '1x1' | '2x1' | '1x2' | '2x2';

export interface BentoDeviceCardProps {
  /** Persian device title (keep short — zero ellipsis on 2x1 cards) */
  title: string;
  /** Subtitle / status / telemetry line */
  subtitle: string;
  /** Whether the device can be toggled ON/OFF or is Always-On */
  mode?: DeviceCardMode;
  /** Bento grid span */
  size?: DeviceCardSize;
  /** Active state (for switchable devices) */
  isOn?: boolean;
  /** Universal system disconnected state (`قطع`) */
  disconnected?: boolean;
  /** Optional 3D icon image URL for ON/OFF state */
  iconSrc?: string;
  /** Optional fallback Lucide/React icon node */
  icon?: React.ReactNode;
  /** Optional right/left numeric badge (uses tabular-nums) */
  valueBadge?: string;
  /** Fired when the user taps the icon hit-zone (switchable only) */
  onToggle?: () => void;
  /** Fired when the user taps the card body / details area */
  onOpenDetails?: () => void;
  /** Extra content rendered inside larger cards (1x2 / 2x2) */
  children?: React.ReactNode;
  className?: string;
}

const spanClasses: Record<DeviceCardSize, string> = {
  '1x1': 'col-span-1 row-span-1',
  '2x1': 'col-span-2 row-span-1',
  '1x2': 'col-span-1 row-span-2',
  '2x2': 'col-span-2 row-span-2',
};

/**
 * Exact match to Stitch APP project (3774045408429098891):
 * - Flat #141619 background, 22px concentric radius, border rgba(255,255,255,0.06), ZERO outer shadows
 * - Solid #FF8A00 550ms expanding circle fill from top-right icon corner when ON
 * - Crisp #141619 12px icon container with border rgba(255,255,255,0.08), ZERO outer shadow
 */
export const BentoDeviceCard: React.FC<BentoDeviceCardProps> = ({
  title,
  subtitle,
  mode = 'switchable',
  size = '1x1',
  isOn = false,
  disconnected = false,
  iconSrc,
  icon,
  valueBadge,
  onToggle,
  onOpenDetails,
  children,
  className = '',
}) => {
  const isSwitchable = mode === 'switchable';
  const showActive = isSwitchable && isOn && !disconnected;
  const isWideCompact = size === '2x1';
  const [imgFailed, setImgFailed] = React.useState(false);

  React.useEffect(() => {
    setImgFailed(false);
  }, [iconSrc]);

  const handleCardClick = () => {
    onOpenDetails?.();
  };

  const handleToggleClick = (e: React.MouseEvent<HTMLButtonElement>) => {
    e.stopPropagation();
    if (disconnected || !isSwitchable) {
      onOpenDetails?.();
      return;
    }
    onToggle?.();
  };

  return (
    <div
      role="button"
      tabIndex={0}
      onClick={handleCardClick}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          handleCardClick();
        }
      }}
      className={[
        'group relative overflow-hidden rounded-[22px] p-3.5 text-right select-none cursor-pointer',
        'transition-[border-color,transform] duration-200 active:scale-[0.985]',
        'bg-[#141619] border shadow-none',
        disconnected
          ? 'border-white/[0.06] opacity-[0.72]'
          : showActive
            ? 'border-transparent'
            : 'border-white/[0.06]',
        spanClasses[size],
        className,
      ].join(' ')}
    >
      {/* Crisp instant radial #FF8A00 fill from top-right (RTL start) icon corner */}
      {isSwitchable && (
        <div
          aria-hidden="true"
          className="pointer-events-none absolute inset-0 rounded-[22px] bg-[#FF8A00]"
          style={{
            willChange: 'clip-path',
            clipPath: showActive
              ? 'circle(135% at calc(100% - 38px) 38px)'
              : 'circle(0% at calc(100% - 38px) 38px)',
            transition: showActive
              ? 'clip-path 320ms cubic-bezier(0.22, 1, 0.36, 1)'
              : 'clip-path 240ms cubic-bezier(0.4, 0, 1, 1)',
          }}
        />
      )}

      {/* Card content */}
      <div
        className={[
          'relative z-10 flex h-full',
          isWideCompact
            ? 'flex-row items-center justify-between gap-3'
            : 'flex-col justify-between',
        ].join(' ')}
      >
        {/* Header / Icon Hit-Zone */}
        <div
          className={[
            'flex items-center',
            isWideCompact ? 'gap-3 min-w-0' : 'w-full justify-between',
          ].join(' ')}
        >
          <button
            type="button"
            onClick={handleToggleClick}
            aria-label={
              disconnected
                ? `${title} قطع است`
                : isSwitchable
                  ? isOn
                    ? `خاموش کردن ${title}`
                    : `روشن کردن ${title}`
                  : `جزئیات ${title}`
            }
            className={[
              'flex shrink-0 items-center justify-center overflow-hidden rounded-[12px] border border-white/[0.08] bg-[#141619] transition-transform duration-200 shadow-none',
              isWideCompact ? 'h-12 w-12' : 'h-11 w-11',
              isSwitchable && !disconnected
                ? 'hover:scale-105 active:scale-95 cursor-pointer'
                : 'cursor-default',
            ].join(' ')}
          >
            {iconSrc && !imgFailed ? (
              <img
                src={iconSrc}
                alt=""
                onError={() => setImgFailed(true)}
                className="h-full w-full object-cover pointer-events-none"
                draggable={false}
              />
            ) : (
              <span className={showActive ? 'text-[#FF8A00]' : 'text-[#9A9AA6]'}>
                {icon}
              </span>
            )}
          </button>

          {/* Compact 2x1 text block (strict max 2 lines, zero ellipsis) */}
          {isWideCompact && (
            <div className="flex flex-col justify-center leading-tight">
              <span
                className={[
                  'text-[14px] font-bold leading-5',
                  'text-white',
                ].join(' ')}
              >
                {title}
              </span>
              <span
                className={[
                  'mt-0.5 text-[11.5px] font-semibold leading-4 tabular-nums',
                  showActive
                    ? 'text-white'
                    : disconnected
                      ? 'text-[#9A9AA6]'
                      : 'text-[#FF9800]',
                ].join(' ')}
              >
                {disconnected ? (
                  <span className="inline-flex items-center gap-1">
                    <Link2Off className="h-3 w-3" />
                    <span>قطع</span>
                  </span>
                ) : (
                  subtitle
                )}
              </span>
            </div>
          )}

          {/* Disconnected badge or numeric badge on non-2x1 cards */}
          {!isWideCompact && (
            <div className="flex items-center gap-1.5">
              {disconnected ? (
                <span className="inline-flex items-center gap-1 rounded-full bg-white/[0.06] border border-white/[0.08] px-2 py-0.5 text-[10.5px] font-semibold text-[#9A9AA6]">
                  <Link2Off className="h-3 w-3" />
                  <span>قطع</span>
                </span>
              ) : valueBadge ? (
                <span
                  className={[
                    'text-[12px] font-bold tabular-nums',
                    showActive ? 'text-white' : 'text-[#FF8A00]',
                  ].join(' ')}
                >
                  {valueBadge}
                </span>
              ) : null}
            </div>
          )}
        </div>

        {/* Badge for 2x1 compact wide cards */}
        {isWideCompact && (
          <div className="flex shrink-0 items-center gap-2">
            {disconnected ? null : valueBadge ? (
              <span
                className={[
                  'rounded-full border px-2.5 py-1 text-[12px] font-bold tabular-nums',
                  showActive
                    ? 'border-white/10 bg-black/20 text-white'
                    : 'border-white/10 bg-[#1D2025] text-[#9A9AA6]',
                ].join(' ')}
              >
                {valueBadge}
              </span>
            ) : null}
          </div>
        )}

        {/* Standard footer text block for 1x1 / 1x2 / 2x2 cards */}
        {!isWideCompact && (
          <div className="flex flex-col gap-0.5">
            {children && <div className="mb-2">{children}</div>}
            <span className="text-[14px] font-bold leading-5 text-white">
              {title}
            </span>
            <span
              className={[
                'text-[11.5px] font-semibold leading-4 tabular-nums',
                showActive
                  ? 'text-white'
                  : disconnected
                    ? 'text-[#9A9AA6]'
                    : 'text-[#FF9800]',
              ].join(' ')}
            >
              {disconnected ? 'عدم اتصال' : subtitle}
            </span>
          </div>
        )}
      </div>
    </div>
  );
};
