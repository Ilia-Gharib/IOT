import React, { useState } from 'react';
import {
  Leaf,
  Lightbulb,
  Moon,
  Shield,
  Sparkles,
  Sunrise,
  Sunset,
  Thermometer,
  Trash2,
} from 'lucide-react';
import {
  AutomationIconId,
  AutomationItem,
  AutomationTriggerType,
  DeviceItem,
  SleepSyncConfig,
} from '../types/ava';
import { BottomSheet } from './ui/BottomSheet';

const pad2 = (n: number) => String(n).padStart(2, '0');

const formatAutomationSummary = (a: AutomationItem) => {
  const triggerText =
    a.triggerType === 'sun'
      ? a.sunEvent === 'sunset'
        ? 'هنگام غروب آفتاب'
        : 'هنگام طلوع آفتاب'
      : a.triggerType === 'presence'
        ? a.geofenceMode === 'last_leave'
          ? 'هنگام خروج آخرین نفر'
          : 'هنگام ورود اولین نفر'
        : `ساعت ${pad2(a.hour)}:${pad2(a.minute)}`;
  return a.summaryHint ? `${triggerText} · ${a.summaryHint}` : triggerText;
};

const AutomationIcon: React.FC<{ id: AutomationIconId; className?: string }> = ({
  id,
  className = 'h-[22px] w-[22px]',
}) => {
  switch (id) {
    case 'thermometer':
      return <Thermometer className={className} />;
    case 'sunset':
      return <Sunset className={className} />;
    case 'shield':
      return <Shield className={className} />;
    case 'leaf':
      return <Leaf className={className} />;
    case 'lightbulb':
      return <Lightbulb className={className} />;
    case 'sparkles':
      return <Sparkles className={className} />;
  }
};

const TRIGGER_OPTIONS: {
  id: AutomationTriggerType;
  label: string;
}[] = [
  { id: 'time', label: 'زمان‌بندی' },
  { id: 'sun', label: 'طلوع / غروب' },
  { id: 'presence', label: 'حضور' },
];

export interface AutomationScreenProps {
  automations: AutomationItem[];
  sleepSync: SleepSyncConfig;
  devices: DeviceItem[];
  onToggleAutomation: (id: string) => void;
  onSaveAutomation: (item: AutomationItem) => void;
  onDeleteAutomation: (id: string) => void;
  onUpdateSleepSync: (next: SleepSyncConfig) => void;
  editorOpen: boolean;
  editingId: string | null;
  onOpenEditor: (id: string | null) => void;
  onCloseEditor: () => void;
}

/**
 * Matches Stitch code.html `renderAutomationScreen()` including Sleep Sync card
 * and interactive BottomSheet builder/editor.
 */
export const AutomationScreen: React.FC<AutomationScreenProps> = ({
  automations,
  sleepSync,
  devices,
  onToggleAutomation,
  onSaveAutomation,
  onDeleteAutomation,
  onUpdateSleepSync,
  editorOpen,
  editingId,
  onOpenEditor,
  onCloseEditor,
}) => {
  const existing = editingId
    ? automations.find((a) => a.id === editingId) ?? null
    : null;

  const [draftName, setDraftName] = useState(existing?.name ?? 'راحتی عصرگاهی');
  const [draftIcon, setDraftIcon] = useState<AutomationIconId>(
    existing?.icon ?? 'lightbulb'
  );
  const [draftTrigger, setDraftTrigger] = useState<AutomationTriggerType>(
    existing?.triggerType ?? 'time'
  );
  const [draftTime, setDraftTime] = useState(
    `${pad2(existing?.hour ?? 20)}:${pad2(existing?.minute ?? 0)}`
  );
  const [draftSunEvent, setDraftSunEvent] = useState<'sunrise' | 'sunset'>(
    existing?.sunEvent ?? 'sunset'
  );
  const [draftGeoMode, setDraftGeoMode] = useState<
    'first_arrive' | 'last_leave'
  >(existing?.geofenceMode ?? 'first_arrive');

  // Sync draft state whenever sheet opens for a different item
  React.useEffect(() => {
    if (!editorOpen) return;
    const item = editingId
      ? automations.find((a) => a.id === editingId) ?? null
      : null;
    setDraftName(item?.name ?? 'راحتی عصرگاهی');
    setDraftIcon(item?.icon ?? 'lightbulb');
    setDraftTrigger(item?.triggerType ?? 'time');
    setDraftTime(`${pad2(item?.hour ?? 20)}:${pad2(item?.minute ?? 0)}`);
    setDraftSunEvent(item?.sunEvent ?? 'sunset');
    setDraftGeoMode(item?.geofenceMode ?? 'first_arrive');
  }, [editorOpen, editingId, automations]);

  const targetLightDevices = devices
    .filter((d) => d.category === 'lighting' && d.mode === 'switchable')
    .slice(0, 6);

  const handleSave = () => {
    const [hStr, mStr] = draftTime.split(':');
    const hour = Math.max(0, Math.min(23, Number(hStr) || 0));
    const minute = Math.max(0, Math.min(59, Number(mStr) || 0));
    const nextItem: AutomationItem = {
      id: existing?.id ?? `au-${Date.now()}`,
      name: draftName.trim() || 'اتوماسیون جدید',
      icon: draftIcon,
      enabled: existing?.enabled ?? true,
      triggerType: draftTrigger,
      hour,
      minute,
      days: existing?.days ?? ['sat', 'sun', 'mon', 'tue', 'wed', 'thu', 'fri'],
      sunEvent: draftSunEvent,
      geofenceMode: draftGeoMode,
      summaryHint: existing?.summaryHint,
    };
    onSaveAutomation(nextItem);
    onCloseEditor();
  };

  return (
    <div className="space-y-3 ava-page-enter">
      {/* Automation Cards */}
      {automations.map((a) => (
        <div
          key={a.id}
          onClick={() => onOpenEditor(a.id)}
          className={[
            'flex cursor-pointer items-center justify-between gap-3 rounded-2xl border bg-[#141619] p-4 transition-colors hover:border-[#FF8A00]/60',
            a.enabled ? 'border-[#FF8A00]/45' : 'border-white/[0.08]',
          ].join(' ')}
        >
          <div className="flex min-w-0 items-center gap-3">
            <div
              className={[
                'flex h-11 w-11 shrink-0 items-center justify-center rounded-xl border',
                a.enabled
                  ? 'border-[#FF8A00]/40 bg-[#FF8A00]/20 text-[#FF8A00]'
                  : 'border-white/[0.08] bg-[#08090B] text-[#9A9AA6]',
              ].join(' ')}
            >
              <AutomationIcon id={a.icon} />
            </div>
            <div className="min-w-0">
              <p className="truncate text-[14px] font-semibold text-[#F5F5F7]">
                {a.name}
              </p>
              <p className="truncate text-[12px] text-[#9A9AA6] tabular-nums">
                {formatAutomationSummary(a)}
              </p>
            </div>
          </div>

          <button
            type="button"
            role="switch"
            aria-checked={a.enabled}
            aria-label={`تغییر وضعیت ${a.name}`}
            onClick={(e) => {
              e.stopPropagation();
              onToggleAutomation(a.id);
            }}
            className={[
              'h-7 w-12 shrink-0 rounded-full p-1 transition-colors',
              a.enabled ? 'bg-[#FF8A00]' : 'bg-[#2A2A32]',
            ].join(' ')}
          >
            <div
              className={[
                'h-5 w-5 rounded-full bg-white transition-transform',
                a.enabled ? '-translate-x-5' : 'translate-x-0',
              ].join(' ')}
            />
          </button>
        </div>
      ))}

      {/* Sleep Sync Card (Exact Stitch Match) */}
      <div
        className={[
          'space-y-3 rounded-2xl border bg-[#141619] p-4',
          sleepSync.enabled ? 'border-[#FF8A00]/45' : 'border-white/[0.08]',
        ].join(' ')}
      >
        <div className="flex items-center justify-between gap-3">
          <div className="flex min-w-0 items-center gap-3">
            <div
              className={[
                'flex h-11 w-11 shrink-0 items-center justify-center rounded-xl border',
                sleepSync.enabled
                  ? 'border-[#FF8A00]/40 bg-[#FF8A00]/20 text-[#FF8A00]'
                  : 'border-white/[0.08] bg-[#08090B] text-[#9A9AA6]',
              ].join(' ')}
            >
              <Moon className="h-[22px] w-[22px]" />
            </div>
            <div className="min-w-0">
              <p className="truncate text-[14px] font-semibold text-[#F5F5F7]">
                همگام‌سازی با خواب
              </p>
              <p className="truncate text-[11px] text-[#9A9AA6]">
                خاموشی خودکار چراغ هنگام خواب و بیداری
              </p>
            </div>
          </div>

          <button
            type="button"
            role="switch"
            aria-checked={sleepSync.enabled}
            aria-label="همگام‌سازی با خواب"
            onClick={() =>
              onUpdateSleepSync({ ...sleepSync, enabled: !sleepSync.enabled })
            }
            className={[
              'h-7 w-12 shrink-0 rounded-full p-1 transition-colors',
              sleepSync.enabled ? 'bg-[#FF8A00]' : 'bg-[#2A2A32]',
            ].join(' ')}
          >
            <div
              className={[
                'h-5 w-5 rounded-full bg-white transition-transform',
                sleepSync.enabled ? '-translate-x-5' : 'translate-x-0',
              ].join(' ')}
            />
          </button>
        </div>

        <div className="space-y-2.5 border-t border-white/[0.06] pt-2.5">
          <div>
            <span className="mb-1.5 block text-[11px] text-[#9A9AA6]">
              چراغ یا کلید هدف در اتاق
            </span>
            <div className="no-scrollbar flex items-center gap-1.5 overflow-x-auto pb-0.5">
              {targetLightDevices.map((ld) => {
                const active = sleepSync.targetDeviceId === ld.id;
                return (
                  <button
                    key={ld.id}
                    type="button"
                    onClick={() =>
                      onUpdateSleepSync({
                        ...sleepSync,
                        targetDeviceId: ld.id,
                      })
                    }
                    className={[
                      'shrink-0 rounded-xl border px-2.5 py-1.5 text-[11px] font-semibold transition-colors',
                      active
                        ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                        : 'border-white/[0.08] bg-[#08090B] text-[#9A9AA6]',
                    ].join(' ')}
                  >
                    {ld.name}
                  </button>
                );
              })}
            </div>
          </div>

          <div className="grid grid-cols-2 gap-2">
            <label className="flex flex-col items-start gap-1 rounded-xl border border-white/[0.08] bg-[#08090B] px-3 py-2 text-[11px]">
              <span className="text-[#9A9AA6]">شروع خواب</span>
              <input
                type="time"
                dir="ltr"
                value={sleepSync.startTime}
                onChange={(e) =>
                  onUpdateSleepSync({
                    ...sleepSync,
                    startTime: e.target.value,
                  })
                }
                className="w-full bg-transparent text-[13px] font-bold text-white outline-none tabular-nums"
              />
            </label>
            <label className="flex flex-col items-start gap-1 rounded-xl border border-white/[0.08] bg-[#08090B] px-3 py-2 text-[11px]">
              <span className="text-[#9A9AA6]">بیداری</span>
              <input
                type="time"
                dir="ltr"
                value={sleepSync.endTime}
                onChange={(e) =>
                  onUpdateSleepSync({
                    ...sleepSync,
                    endTime: e.target.value,
                  })
                }
                className="w-full bg-transparent text-[13px] font-bold text-white outline-none tabular-nums"
              />
            </label>
          </div>

          <div className="flex items-center justify-between pt-0.5 text-[12px]">
            <span className="text-[#9A9AA6]">محافظت حضور مهمان / نفر دوم</span>
            <button
              type="button"
              role="switch"
              aria-checked={sleepSync.guestGuard}
              onClick={() =>
                onUpdateSleepSync({
                  ...sleepSync,
                  guestGuard: !sleepSync.guestGuard,
                })
              }
              className={[
                'h-6 w-11 rounded-full p-0.5 transition-colors',
                sleepSync.guestGuard ? 'bg-[#FF8A00]' : 'bg-[#2A2A32]',
              ].join(' ')}
            >
              <div
                className={[
                  'h-5 w-5 rounded-full bg-white transition-transform',
                  sleepSync.guestGuard ? '-translate-x-5' : 'translate-x-0',
                ].join(' ')}
              />
            </button>
          </div>
        </div>
      </div>

      {/* Automation Create / Edit Sheet */}
      <BottomSheet
        open={editorOpen}
        onClose={onCloseEditor}
        title={existing ? 'ویرایش اتوماسیون' : 'اتوماسیون جدید'}
      >
        <div className="space-y-4">
          <div className="space-y-1.5">
            <label className="text-[12px] font-medium text-[#9A9AA6]">
              نام اتوماسیون
            </label>
            <input
              type="text"
              value={draftName}
              onChange={(e) => setDraftName(e.target.value)}
              placeholder="مثلاً راحتی عصرگاهی"
              className="h-11 w-full rounded-xl border border-white/[0.08] bg-[#08090B] px-3.5 text-[14px] text-[#F5F5F7] outline-none focus:border-[#FF8A00]"
            />
          </div>

          <div className="space-y-1.5">
            <span className="text-[12px] font-medium text-[#9A9AA6]">آیکون</span>
            <div className="grid grid-cols-6 gap-2">
              {(
                [
                  'lightbulb',
                  'thermometer',
                  'sunset',
                  'shield',
                  'leaf',
                  'sparkles',
                ] as AutomationIconId[]
              ).map((ic) => (
                <button
                  key={ic}
                  type="button"
                  onClick={() => setDraftIcon(ic)}
                  className={[
                    'flex h-11 items-center justify-center rounded-xl border transition-colors',
                    draftIcon === ic
                      ? 'border-[#FF8A00] bg-[#FF8A00]/20 text-[#FF8A00]'
                      : 'border-white/[0.08] bg-[#08090B] text-[#9A9AA6]',
                  ].join(' ')}
                >
                  <AutomationIcon id={ic} className="h-5 w-5" />
                </button>
              ))}
            </div>
          </div>

          <div className="space-y-1.5">
            <span className="text-[12px] font-medium text-[#9A9AA6]">
              شرط اجرا
            </span>
            <div className="grid grid-cols-3 gap-2">
              {TRIGGER_OPTIONS.map((opt) => (
                <button
                  key={opt.id}
                  type="button"
                  onClick={() => setDraftTrigger(opt.id)}
                  className={[
                    'h-10 rounded-xl border text-[12px] font-semibold transition-colors',
                    draftTrigger === opt.id
                      ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                      : 'border-white/[0.08] bg-[#08090B] text-[#9A9AA6]',
                  ].join(' ')}
                >
                  {opt.label}
                </button>
              ))}
            </div>
          </div>

          {draftTrigger === 'time' && (
            <label className="flex items-center justify-between rounded-xl border border-white/[0.08] bg-[#08090B] px-3.5 py-3 text-[13px]">
              <span className="text-[#9A9AA6]">ساعت اجرا</span>
              <input
                type="time"
                dir="ltr"
                value={draftTime}
                onChange={(e) => setDraftTime(e.target.value)}
                className="bg-transparent text-[15px] font-bold text-white outline-none tabular-nums"
              />
            </label>
          )}

          {draftTrigger === 'sun' && (
            <div className="grid grid-cols-2 gap-2">
              <button
                type="button"
                onClick={() => setDraftSunEvent('sunrise')}
                className={[
                  'flex h-11 items-center justify-center gap-1.5 rounded-xl border text-[13px] font-semibold',
                  draftSunEvent === 'sunrise'
                    ? 'border-[#FF8A00] bg-[#FF8A00]/20 text-[#FF8A00]'
                    : 'border-white/[0.08] bg-[#08090B] text-[#9A9AA6]',
                ].join(' ')}
              >
                <Sunrise className="h-4 w-4" />
                <span>طلوع آفتاب</span>
              </button>
              <button
                type="button"
                onClick={() => setDraftSunEvent('sunset')}
                className={[
                  'flex h-11 items-center justify-center gap-1.5 rounded-xl border text-[13px] font-semibold',
                  draftSunEvent === 'sunset'
                    ? 'border-[#FF8A00] bg-[#FF8A00]/20 text-[#FF8A00]'
                    : 'border-white/[0.08] bg-[#08090B] text-[#9A9AA6]',
                ].join(' ')}
              >
                <Sunset className="h-4 w-4" />
                <span>غروب آفتاب</span>
              </button>
            </div>
          )}

          {draftTrigger === 'presence' && (
            <div className="grid grid-cols-2 gap-2">
              <button
                type="button"
                onClick={() => setDraftGeoMode('first_arrive')}
                className={[
                  'h-11 rounded-xl border text-[12px] font-semibold',
                  draftGeoMode === 'first_arrive'
                    ? 'border-[#FF8A00] bg-[#FF8A00]/20 text-[#FF8A00]'
                    : 'border-white/[0.08] bg-[#08090B] text-[#9A9AA6]',
                ].join(' ')}
              >
                ورود اولین نفر
              </button>
              <button
                type="button"
                onClick={() => setDraftGeoMode('last_leave')}
                className={[
                  'h-11 rounded-xl border text-[12px] font-semibold',
                  draftGeoMode === 'last_leave'
                    ? 'border-[#FF8A00] bg-[#FF8A00]/20 text-[#FF8A00]'
                    : 'border-white/[0.08] bg-[#08090B] text-[#9A9AA6]',
                ].join(' ')}
              >
                خروج آخرین نفر
              </button>
            </div>
          )}

          <div className="flex items-center gap-2 pt-2">
            {existing && (
              <button
                type="button"
                onClick={() => {
                  onDeleteAutomation(existing.id);
                  onCloseEditor();
                }}
                aria-label="حذف اتوماسیون"
                className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl border border-[#EF4444]/40 bg-[#EF4444]/10 text-[#EF4444]"
              >
                <Trash2 className="h-4 w-4" />
              </button>
            )}
            <button
              type="button"
              onClick={handleSave}
              className="h-11 flex-1 rounded-xl bg-[#FF8A00] text-[14px] font-bold text-black active:scale-[0.98]"
            >
              ذخیره
            </button>
          </div>
        </div>
      </BottomSheet>
    </div>
  );
};
