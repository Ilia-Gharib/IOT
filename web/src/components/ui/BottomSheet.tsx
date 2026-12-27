import React, { useEffect } from 'react';
import { X } from 'lucide-react';

export interface BottomSheetProps {
  open: boolean;
  title?: string;
  subtitle?: string;
  onClose: () => void;
  children: React.ReactNode;
}

export const BottomSheet: React.FC<BottomSheetProps> = ({
  open,
  title,
  subtitle,
  onClose,
  children,
}) => {
  useEffect(() => {
    if (!open) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
    };
    document.addEventListener('keydown', onKeyDown);
    return () => document.removeEventListener('keydown', onKeyDown);
  }, [open, onClose]);

  if (!open) return null;

  return (
    <div
      className="fixed inset-0 z-50 flex items-end justify-center"
      role="dialog"
      aria-modal="true"
    >
      {/* Backdrop blur */}
      <div
        onClick={onClose}
        className="absolute inset-0 bg-black/60 backdrop-blur-md transition-opacity"
      />

      {/* Sheet container */}
      <div className="ava-sheet-enter relative z-10 w-full max-w-[480px] rounded-t-[24px] bg-[#141619] border-t border-white/[0.08] px-5 pb-7 pt-3 shadow-[0_-16px_48px_rgba(0,0,0,0.72)]">
        {/* Grab handle */}
        <div className="mx-auto mb-3 h-1 w-10 rounded-full bg-white/20" />

        {(title || subtitle) && (
          <div className="mb-4 flex items-start justify-between gap-3">
            <div>
              {title && (
                <h3 className="text-[17px] font-bold text-[#F5F5F7]">
                  {title}
                </h3>
              )}
              {subtitle && (
                <p className="mt-0.5 text-[12px] text-[#9A9AA6]">{subtitle}</p>
              )}
            </div>
            <button
              type="button"
              onClick={onClose}
              aria-label="بستن"
              className="flex h-8 w-8 items-center justify-center rounded-full border border-white/[0.08] bg-white/[0.05] text-[#9A9AA6] transition-colors hover:text-white"
            >
              <X className="h-4 w-4" />
            </button>
          </div>
        )}

        <div>{children}</div>
      </div>
    </div>
  );
};
