import React, { useEffect, useState } from 'react';
import { Delete, Fingerprint, ShieldAlert } from 'lucide-react';

const KEYPAD_DIGITS = [
  { key: '1', label: '۱' },
  { key: '2', label: '۲' },
  { key: '3', label: '۳' },
  { key: '4', label: '۴' },
  { key: '5', label: '۵' },
  { key: '6', label: '۶' },
  { key: '7', label: '۷' },
  { key: '8', label: '۸' },
  { key: '9', label: '۹' },
];

export interface AppLockOverlayProps {
  open: boolean;
  pin: string;
  biometricEnabled: boolean;
  onUnlock: () => void;
}

/**
 * Mandatory App Lock Screen Overlay (PIN + Biometrics).
 * Matches Stitch code.html (#ava-lock-screen).
 */
export const AppLockOverlay: React.FC<AppLockOverlayProps> = ({
  open,
  pin,
  biometricEnabled,
  onUnlock,
}) => {
  const [entered, setEntered] = useState('');
  const [error, setError] = useState(false);
  const [shakeKey, setShakeKey] = useState(0);

  useEffect(() => {
    if (open) {
      setEntered('');
      setError(false);
    }
  }, [open]);

  if (!open) return null;

  const handleDigit = (digit: string) => {
    if (entered.length >= 4) return;
    const next = entered + digit;
    setEntered(next);
    setError(false);

    if (next.length === 4) {
      if (next === pin) {
        window.setTimeout(() => {
          setEntered('');
          onUnlock();
        }, 120);
      } else {
        setError(true);
        setShakeKey((k) => k + 1);
        window.setTimeout(() => {
          setEntered('');
        }, 420);
      }
    }
  };

  const handleBackspace = () => {
    if (entered.length === 0) return;
    setEntered((prev) => prev.slice(0, -1));
    setError(false);
  };

  const handleBiometric = () => {
    if (!biometricEnabled) return;
    onUnlock();
  };

  return (
    <div
      dir="rtl"
      role="dialog"
      aria-modal="true"
      aria-label="قفل برنامه آوا"
      className="fixed inset-0 z-[120] flex flex-col items-center justify-between overflow-hidden bg-[#090A0D] px-6 pb-8 pt-12 select-none ava-page-enter"
      style={{
        paddingTop: 'max(48px, env(safe-area-inset-top))',
        paddingBottom: 'max(32px, env(safe-area-inset-bottom))',
      }}
    >
      {/* Subtle Top Ambient Glow */}
      <div
        className="pointer-events-none absolute -top-24 left-1/2 h-[220px] w-[320px] -translate-x-1/2 rounded-full opacity-35"
        style={{
          background:
            'radial-gradient(circle, rgba(255,138,0,0.28) 0%, rgba(9,10,13,0) 72%)',
          filter: 'blur(36px)',
        }}
      />

      {/* Top Center: AVA Logo Mark & Prompt */}
      <div className="relative z-10 mt-2 flex flex-col items-center text-center">
        <div className="flex h-16 w-16 items-center justify-center rounded-[20px] border border-white/20 bg-gradient-to-br from-[#FF9F1C] to-[#FF6A00] shadow-[0_10px_32px_rgba(255,138,0,0.36)]">
          <ShieldAlert className="h-8 w-8 text-black" strokeWidth={2.2} />
        </div>
        <h2 className="mt-5 text-[22px] font-bold tracking-tight text-[#F5F5F7]">
          ورود به آوا
        </h2>
        <p className="mt-1.5 text-[13px] text-[#9A9AA6]">
          رمز عبور یا اثر انگشت خود را وارد کنید
        </p>

        {/* 4-Digit PIN Indicator Dots */}
        <div
          key={shakeKey}
          className={[
            'mt-7 flex items-center justify-center gap-4',
            error ? 'ava-pin-shake' : '',
          ].join(' ')}
        >
          {[0, 1, 2, 3].map((idx) => {
            const filled = idx < entered.length;
            return (
              <span
                key={idx}
                className={[
                  'h-3.5 w-3.5 rounded-full border transition-all duration-150',
                  filled
                    ? 'scale-110 border-[#FF8A00] bg-[#FF8A00] shadow-[0_0_14px_rgba(255,138,0,0.75)]'
                    : 'border-white/25 bg-white/[0.04]',
                ].join(' ')}
              />
            );
          })}
        </div>

        <p
          className="mt-2.5 h-5 text-[12px] font-medium text-[#F87171] transition-opacity duration-150"
          style={{ opacity: error ? 1 : 0 }}
        >
          رمز عبور اشتباه است (پیش‌فرض: ۱۲۳۴)
        </p>
      </div>

      {/* Tactile 3x4 Numeric Keypad (LTR grid: Backspace bottom-left, Biometric bottom-right) */}
      <div
        dir="ltr"
        className="relative z-10 my-auto grid w-full max-w-[260px] grid-cols-3 place-items-center gap-x-5 gap-y-4"
      >
        {KEYPAD_DIGITS.map((d) => (
          <button
            key={d.key}
            type="button"
            onClick={() => handleDigit(d.key)}
            className="flex h-[64px] w-[64px] items-center justify-center rounded-full border border-white/[0.08] bg-white/[0.06] text-[22px] font-semibold text-[#F5F5F7] transition-all hover:bg-white/[0.11] active:scale-90 active:bg-white/[0.18]"
          >
            {d.label}
          </button>
        ))}

        {/* Bottom-Left: Backspace */}
        <button
          type="button"
          onClick={handleBackspace}
          aria-label="پاک کردن"
          className="flex h-[64px] w-[64px] items-center justify-center rounded-full border border-white/[0.06] bg-white/[0.04] text-[#9A9AA6] transition-all hover:bg-white/[0.09] hover:text-white active:scale-90"
        >
          <Delete className="h-[22px] w-[22px]" />
        </button>

        {/* Bottom-Center: Zero */}
        <button
          type="button"
          onClick={() => handleDigit('0')}
          className="flex h-[64px] w-[64px] items-center justify-center rounded-full border border-white/[0.08] bg-white/[0.06] text-[22px] font-semibold text-[#F5F5F7] transition-all hover:bg-white/[0.11] active:scale-90 active:bg-white/[0.18]"
        >
          ۰
        </button>

        {/* Bottom-Right: Biometric Unlock */}
        <button
          type="button"
          disabled={!biometricEnabled}
          onClick={handleBiometric}
          aria-label="ورود با اثر انگشت"
          className={
            biometricEnabled
              ? 'flex h-[64px] w-[64px] items-center justify-center rounded-full border border-[#FF8A00]/45 bg-[#FF8A00]/15 text-[#FF8A00] shadow-[0_0_24px_rgba(255,138,0,0.28)] transition-all hover:bg-[#FF8A00]/25 active:scale-90'
              : 'flex h-[64px] w-[64px] items-center justify-center rounded-full border border-white/[0.05] bg-white/[0.03] text-white/25'
          }
        >
          <Fingerprint className="h-7 w-7" />
        </button>
      </div>

      <p className="relative z-10 text-[11px] text-[#9A9AA6]/70">
        امنیت خانه هوشمند آوا
      </p>
    </div>
  );
};
