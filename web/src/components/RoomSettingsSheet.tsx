import React, { useEffect, useState } from 'react';
import { Trash2 } from 'lucide-react';
import { BottomSheet } from './ui/BottomSheet';
import { ROOM_ICON_OPTIONS } from '../data/mockData';
import { RoomIcon } from './RoomIcon';
import { RoomIconId, RoomItem } from '../types/ava';

export interface RoomSettingsSheetProps {
  open: boolean;
  mode: 'create' | 'edit';
  room?: RoomItem | null;
  onClose: () => void;
  onSave: (data: { name: string; icon: RoomIconId }) => void;
  onDelete?: (roomId: string) => void;
}

export const RoomSettingsSheet: React.FC<RoomSettingsSheetProps> = ({
  open,
  mode,
  room,
  onClose,
  onSave,
  onDelete,
}) => {
  const [name, setName] = useState('');
  const [icon, setIcon] = useState<RoomIconId>('sofa');
  const [confirmDelete, setConfirmDelete] = useState(false);

  useEffect(() => {
    if (open) {
      setName(mode === 'edit' && room ? room.name : '');
      setIcon(mode === 'edit' && room ? room.icon : 'sofa');
      setConfirmDelete(false);
    }
  }, [open, mode, room]);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const trimmed = name.trim();
    if (!trimmed) return;
    onSave({ name: trimmed, icon });
    onClose();
  };

  return (
    <BottomSheet
      open={open}
      onClose={onClose}
      title={mode === 'create' ? 'اتاق جدید' : 'تنظیمات اتاق'}
      subtitle={
        mode === 'create'
          ? 'نام و آیکون اتاق جدید را انتخاب کنید'
          : 'ویرایش نام، آیکون یا حذف اتاق'
      }
    >
      <form onSubmit={handleSubmit} className="space-y-4">
        {/* Room name input */}
        <div className="space-y-1.5">
          <label className="block text-[12px] font-medium text-[#9A9AA6]">
            نام اتاق
          </label>
          <input
            type="text"
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder="مثلاً: اتاق کار"
            autoFocus
            className="w-full rounded-[14px] border border-white/[0.08] bg-[#0D0F12] px-3.5 py-3 text-[14px] text-[#F5F5F7] placeholder:text-[#646973] outline-none focus:border-[#FF8A00]/60 transition-colors"
          />
        </div>

        {/* 12 minimalist Lucide room icon picker */}
        <div className="space-y-2">
          <span className="block text-[12px] font-medium text-[#9A9AA6]">
            انتخاب آیکون
          </span>
          <div className="grid grid-cols-4 gap-2">
            {ROOM_ICON_OPTIONS.map((opt) => {
              const active = icon === opt.id;
              return (
                <button
                  key={opt.id}
                  type="button"
                  onClick={() => setIcon(opt.id)}
                  className={[
                    'flex flex-col items-center justify-center gap-1 rounded-[12px] border py-2.5 px-1 transition-all active:scale-95',
                    active
                      ? 'border-[#FF8A00] bg-[#FF8A00]/15 text-[#FF8A00]'
                      : 'border-white/[0.08] bg-[#0D0F12] text-[#9A9AA6] hover:border-white/20',
                  ].join(' ')}
                >
                  <RoomIcon id={opt.id} className="h-5 w-5" />
                  <span className="text-[10px] font-medium">{opt.label}</span>
                </button>
              );
            })}
          </div>
        </div>

        {/* Primary Save button */}
        <button
          type="submit"
          disabled={!name.trim()}
          className="w-full rounded-[14px] bg-[#FF8A00] py-3 text-[14px] font-bold text-black transition-all hover:brightness-105 active:scale-[0.98] disabled:opacity-40"
        >
          ذخیره تغییرات
        </button>

        {/* Destructive delete button (edit mode only) */}
        {mode === 'edit' && room && onDelete && (
          <div className="pt-1">
            {!confirmDelete ? (
              <button
                type="button"
                onClick={() => setConfirmDelete(true)}
                className="flex w-full items-center justify-center gap-1.5 rounded-[14px] border border-[#F87171]/30 bg-[#F87171]/10 py-2.5 text-[13px] font-semibold text-[#F87171] transition-colors hover:bg-[#F87171]/20"
              >
                <Trash2 className="h-4 w-4" />
                <span>حذف اتاق</span>
              </button>
            ) : (
              <div className="rounded-[14px] border border-[#F87171]/40 bg-[#F87171]/10 p-3 space-y-2.5">
                <p className="text-[12px] text-[#F5F5F7]">
                  آیا از حذف اتاق «{room.name}» مطمئن هستید؟ دستگاه‌ها حذف نمی‌شوند.
                </p>
                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    onClick={() => {
                      onDelete(room.id);
                      onClose();
                    }}
                    className="flex-1 rounded-[10px] bg-[#F87171] py-2 text-[12px] font-bold text-black"
                  >
                    بله، حذف شود
                  </button>
                  <button
                    type="button"
                    onClick={() => setConfirmDelete(false)}
                    className="flex-1 rounded-[10px] border border-white/[0.12] py-2 text-[12px] font-medium text-[#F5F5F7]"
                  >
                    انصراف
                  </button>
                </div>
              </div>
            )}
          </div>
        )}
      </form>
    </BottomSheet>
  );
};
