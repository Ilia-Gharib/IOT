import React from 'react';
import { Home, Sparkles } from 'lucide-react';

export type NavTab = 'home' | 'automation';

export interface BottomNavProps {
  activeTab: NavTab;
  onSelectTab: (tab: NavTab) => void;
  onOpenAvaLive: () => void;
}

/**
 * Exact match to Stitch APP project (3774045408429098891):
 * - Flat #0D0F12 background, border-t border-white/10, zero outer glow
 * - Center 54px circular orange gradient AVA button with exact 5-bar waveform SVG
 */
export const BottomNav: React.FC<BottomNavProps> = ({
  activeTab,
  onSelectTab,
  onOpenAvaLive,
}) => {
  return (
    <nav
      aria-label="ناوبری اصلی"
      className="fixed bottom-0 left-0 right-0 z-50 border-t border-white/10 bg-[#0D0F12]"
      style={{ paddingBottom: 'env(safe-area-inset-bottom)' }}
    >
      <div className="relative mx-auto flex h-[72px] max-w-md items-center justify-around px-6">
        {/* Home (Right / RTL start) */}
        <button
          type="button"
          onClick={() => onSelectTab('home')}
          className={[
            'flex min-w-[64px] flex-col items-center justify-center gap-1 py-1 transition-colors',
            activeTab === 'home'
              ? 'text-[#FF8A00]'
              : 'text-[#9A9AA6] hover:text-[#F5F5F7]',
          ].join(' ')}
        >
          <Home
            className="h-[22px] w-[22px]"
            fill={activeTab === 'home' ? 'currentColor' : 'none'}
          />
          <span className="text-[11px] font-semibold">خانه</span>
        </button>

        {/* Center: AVA (54px exact Stitch APP match, zero outer shadow) */}
        <button
          type="button"
          onClick={onOpenAvaLive}
          aria-label="آوا"
          className="group relative -mt-4 flex flex-col items-center justify-center"
        >
          <div className="flex h-[54px] w-[54px] items-center justify-center rounded-full border-2 border-[#0D0D0F] bg-gradient-to-br from-[#FFA21A] to-[#FF6A00] transition-transform group-active:scale-95">
            <svg
              className="h-6 w-6 text-white"
              fill="none"
              stroke="currentColor"
              strokeLinecap="round"
              strokeLinejoin="round"
              strokeWidth="2.4"
              viewBox="0 0 24 24"
            >
              <path d="M12 4v16" />
              <path d="M8 8v8" />
              <path d="M16 8v8" />
              <path d="M4 11v2" />
              <path d="M20 11v2" />
            </svg>
          </div>
          <span className="mt-0.5 text-[10px] font-semibold text-[#9A9AA6]">
            آوا
          </span>
        </button>

        {/* Automation (Left / RTL end) */}
        <button
          type="button"
          onClick={() => onSelectTab('automation')}
          className={[
            'flex min-w-[64px] flex-col items-center justify-center gap-1 py-1 transition-colors',
            activeTab === 'automation'
              ? 'text-[#FF8A00]'
              : 'text-[#9A9AA6] hover:text-[#F5F5F7]',
          ].join(' ')}
        >
          <Sparkles className="h-[22px] w-[22px]" />
          <span className="text-[11px] font-semibold">اتوماسیون</span>
        </button>
      </div>
    </nav>
  );
};
