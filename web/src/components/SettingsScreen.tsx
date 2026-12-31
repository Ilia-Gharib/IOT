import React, { useState } from 'react';
import {
  ArrowRight,
  BellRing,
  ChevronLeft,
  CloudCog,
  DoorOpen,
  Fingerprint,
  Info,
  KeyRound,
  LockOpen,
  LogOut,
  Mic,
  Router,
  ShieldCheck,
  ShieldAlert,
  Timer,
  Users,
} from 'lucide-react';
import { AppLockConfig, AutoLockDelay, HomeMember } from '../types/ava';
import { BottomSheet } from './ui/BottomSheet';
import { checkHealth } from '../services/avaApi';

const AUTO_LOCK_OPTIONS: { id: AutoLockDelay; label: string }[] = [
  { id: 'immediate', label: 'فوری' },
  { id: '30s', label: '۳۰ ثانیه' },
  { id: '1m', label: '۱ دقیقه' },
  { id: '5m', label: '۵ دقیقه' },
];

const DEFAULT_MEMBERS: HomeMember[] = [
  {
    id: 'm1',
    name: 'آریا ونس',
    role: 'مدیر خانه',
    email: 'aria@ava-home.local',
    active: true,
  },
  {
    id: 'm2',
    name: 'سارا ونس',
    role: 'عضو',
    email: 'sara@ava-home.local',
    active: true,
  },
];

export interface SettingsScreenProps {
  roomsCount: number;
  appLock: AppLockConfig;
  micSensitivity: number;
  voiceCalibrated: boolean;
  securityAlertsEnabled: boolean;
  backupSyncEnabled: boolean;
  onBack: () => void;
  onUpdateAppLock: (next: AppLockConfig) => void;
  onPreviewLockScreen: () => void;
  onUpdateMicSensitivity: (val: number) => void;
  onCalibrateVoice: () => void;
  onToggleSecurityAlerts: () => void;
  onToggleBackupSync: () => void;
}

/**
 * Full-screen Settings & Profile screen faithfully matching Stitch code.html
 * `renderSettingsScreen()` with 4 grouped sections + interactive sub-sheets.
 */
export const SettingsScreen: React.FC<SettingsScreenProps> = ({
  roomsCount,
  appLock,
  micSensitivity,
  voiceCalibrated,
  securityAlertsEnabled,
  backupSyncEnabled,
  onBack,
  onUpdateAppLock,
  onPreviewLockScreen,
  onUpdateMicSensitivity,
  onCalibrateVoice,
  onToggleSecurityAlerts,
  onToggleBackupSync,
}) => {
  const [sheet, setSheet] = useState<
    | null
    | 'profile'
    | 'pin'
    | 'members'
    | 'hub'
    | 'voice'
    | 'logout'
  >(null);
  const [pinDraft, setPinDraft] = useState('');
  const [pinConfirm, setPinConfirm] = useState('');
  const [pinMsg, setPinMsg] = useState('');
  const [pingResult, setPingResult] = useState('۱۴ میلی‌ثانیه • محلی');
  const [pinging, setPinging] = useState(false);

  const handleSavePin = () => {
    if (!/^\d{4}$/.test(pinDraft)) {
      setPinMsg('رمز عبور باید دقیقاً ۴ رقم باشد.');
      return;
    }
    if (pinDraft !== pinConfirm) {
      setPinMsg('تکرار رمز با رمز جدید مطابقت ندارد.');
      return;
    }
    onUpdateAppLock({ ...appLock, pin: pinDraft });
    setPinDraft('');
    setPinConfirm('');
    setPinMsg('');
    setSheet(null);
  };

  const handleRunPing = () => {
    setPinging(true);
    setPingResult('در حال تست…');
    void checkHealth(2500).then((res) => {
      if (res.online) {
        setPingResult(`${res.latencyMs ?? 0} میلی‌ثانیه • متصل به سرور آوا`);
      } else {
        setPingResult('آفلاین • سرور FastAPI در دسترس نیست');
      }
      setPinging(false);
    });
  };

  return (
    <div dir="rtl" className="min-h-screen bg-[#08090B] text-[#E3E2E7] ava-page-enter">
      {/* Sticky Header */}
      <header
        className="sticky top-0 z-30 border-b border-white/[0.06] bg-[#0D0F12]/90 backdrop-blur-2xl"
        style={{ paddingTop: 'max(10px, env(safe-area-inset-top))' }}
      >
        <div className="mx-auto flex max-w-md items-center justify-between px-4 py-3.5">
          <button
            type="button"
            onClick={onBack}
            aria-label="بازگشت به خانه"
            className="flex h-10 w-10 items-center justify-center rounded-full border border-white/[0.08] bg-[#141619] text-[#F5F5F7] transition-colors hover:border-white/20 active:scale-95"
          >
            <ArrowRight className="h-5 w-5" />
          </button>
          <h1 className="text-[18px] font-bold text-[#F5F5F7]">تنظیمات</h1>
          <div className="w-10" />
        </div>
      </header>

      <main className="mx-auto w-full max-w-md space-y-6 px-4 pb-16 pt-4">
        {/* Top Profile Card */}
        <button
          type="button"
          onClick={() => setSheet('profile')}
          className="flex w-full items-center justify-between rounded-[20px] border border-white/[0.06] bg-[#141619] p-4 text-right transition-colors hover:border-white/[0.12]"
        >
          <div className="flex min-w-0 items-center gap-3.5">
            <div className="flex h-12 w-12 shrink-0 items-center justify-center rounded-full bg-gradient-to-br from-[#FFA21A] to-[#FF6A00] text-[19px] font-bold text-black shadow-[0_6px_18px_rgba(255,138,0,0.28)]">
              آ
            </div>
            <div className="min-w-0">
              <div className="flex items-center gap-2">
                <p className="truncate text-[15.5px] font-bold text-[#F5F5F7]">
                  آریا ونس
                </p>
                <span className="shrink-0 rounded-full border border-[#FF8A00]/35 bg-[#FF8A00]/15 px-2 py-0.5 text-[10.5px] font-bold text-[#FF8A00]">
                  مدیر خانه
                </span>
              </div>
              <p
                dir="ltr"
                className="mt-0.5 truncate text-right text-[12px] text-[#9A9AA6]"
              >
                aria@ava-home.local
              </p>
            </div>
          </div>
          <ChevronLeft className="h-5 w-5 shrink-0 text-[#9A9AA6]" />
        </button>

        {/* SECTION 1: امنیت و قفل برنامه */}
        <section className="space-y-2.5">
          <h2 className="px-1 text-[12.5px] font-bold text-[#9A9AA6]">
            امنیت و قفل برنامه
          </h2>

          {/* Mandatory Security Status Card */}
          <div className="flex items-center justify-between gap-3 rounded-[20px] border border-[#FF8A00]/25 bg-gradient-to-l from-[#FF8A00]/[0.08] to-[#141619] p-4">
            <div className="flex min-w-0 items-center gap-3">
              <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl border border-[#FF8A00]/30 bg-[#FF8A00]/15 text-[#FF8A00]">
                <ShieldAlert className="h-5 w-5" />
              </div>
              <div className="min-w-0">
                <p className="text-[14px] font-bold text-[#F5F5F7]">
                  قفل ورود به برنامه
                </p>
                <p className="mt-0.5 text-[11px] text-[#9A9AA6]">
                  برای امنیت خانه، قفل ورود همیشه فعال است
                </p>
              </div>
            </div>
            <span className="flex shrink-0 items-center gap-1 whitespace-nowrap rounded-full border border-[#FF8A00]/40 bg-[#FF8A00]/15 px-2.5 py-1 text-[10.5px] font-bold text-[#FF8A00]">
              <ShieldCheck className="h-3.5 w-3.5" />
              <span>اجباری • فعال</span>
            </span>
          </div>

          {/* Security Controls Grouped Card */}
          <div className="divide-y divide-white/[0.06] overflow-hidden rounded-[20px] border border-white/[0.06] bg-[#141619]">
            {/* Biometric Toggle */}
            <div className="flex items-center justify-between gap-3 px-4 py-3.5">
              <div className="flex min-w-0 items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.05] text-[#FF8A00]">
                  <Fingerprint className="h-5 w-5" />
                </div>
                <div className="min-w-0">
                  <p className="text-[13.5px] font-semibold text-[#F5F5F7]">
                    ورود با اثر انگشت / تشخیص چهره
                  </p>
                  <p className="mt-0.5 text-[11px] text-[#9A9AA6]">
                    {appLock.biometricEnabled
                      ? 'بازگشایی سریع فعال است'
                      : 'فقط ورود با رمز عبور'}
                  </p>
                </div>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={appLock.biometricEnabled}
                onClick={() =>
                  onUpdateAppLock({
                    ...appLock,
                    biometricEnabled: !appLock.biometricEnabled,
                  })
                }
                className={[
                  'h-7 w-12 shrink-0 rounded-full p-1 transition-colors',
                  appLock.biometricEnabled ? 'bg-[#FF8A00]' : 'bg-white/15',
                ].join(' ')}
              >
                <div
                  className={[
                    'h-5 w-5 rounded-full bg-white shadow-sm transition-transform',
                    appLock.biometricEnabled
                      ? '-translate-x-5'
                      : 'translate-x-0',
                  ].join(' ')}
                />
              </button>
            </div>

            {/* Change PIN */}
            <button
              type="button"
              onClick={() => {
                setPinDraft('');
                setPinConfirm('');
                setPinMsg('');
                setSheet('pin');
              }}
              className="flex w-full items-center justify-between gap-3 px-4 py-3.5 text-right transition-colors hover:bg-white/[0.02]"
            >
              <div className="flex min-w-0 items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.05] text-[#F5F5F7]">
                  <KeyRound className="h-[18px] w-[18px]" />
                </div>
                <div className="min-w-0">
                  <p className="text-[13.5px] font-semibold text-[#F5F5F7]">
                    تغییر رمز عبور (PIN)
                  </p>
                  <p className="mt-0.5 text-[11px] text-[#9A9AA6]">
                    رمز ۴ رقمی فعلی: ••••
                  </p>
                </div>
              </div>
              <ChevronLeft className="h-5 w-5 shrink-0 text-[#9A9AA6]" />
            </button>

            {/* Auto-Lock Delay */}
            <div className="space-y-2.5 px-4 py-3.5">
              <div className="flex items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.05] text-[#F5F5F7]">
                  <Timer className="h-[18px] w-[18px]" />
                </div>
                <p className="text-[13.5px] font-semibold text-[#F5F5F7]">
                  زمان قفل خودکار
                </p>
              </div>
              <div className="grid grid-cols-4 gap-1.5 pt-0.5">
                {AUTO_LOCK_OPTIONS.map((opt) => {
                  const active = appLock.autoLockDelay === opt.id;
                  return (
                    <button
                      key={opt.id}
                      type="button"
                      onClick={() =>
                        onUpdateAppLock({ ...appLock, autoLockDelay: opt.id })
                      }
                      className={[
                        'rounded-xl border px-1 py-2 text-[11.5px] font-semibold transition-all',
                        active
                          ? 'border-[#FF8A00] bg-[#FF8A00] text-black shadow-[0_2px_10px_rgba(255,138,0,0.28)]'
                          : 'border-white/[0.06] bg-[#0D0F12] text-[#9A9AA6] hover:text-white',
                      ].join(' ')}
                    >
                      {opt.label}
                    </button>
                  );
                })}
              </div>
            </div>

            {/* Preview Lock Screen */}
            <button
              type="button"
              onClick={onPreviewLockScreen}
              className="flex w-full items-center justify-between gap-3 bg-[#FF8A00]/[0.08] px-4 py-3.5 text-right transition-colors hover:bg-[#FF8A00]/[0.14]"
            >
              <div className="flex min-w-0 items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-[#FF8A00]/35 bg-[#FF8A00]/20 text-[#FF8A00]">
                  <LockOpen className="h-[18px] w-[18px]" />
                </div>
                <div className="min-w-0">
                  <p className="text-[13.5px] font-bold text-[#FF8A00]">
                    پیش‌نمایش صفحه قفل
                  </p>
                  <p className="mt-0.5 text-[11px] text-[#9A9AA6]">
                    تست زنده ورود با رمز و اثر انگشت
                  </p>
                </div>
              </div>
              <ChevronLeft className="h-5 w-5 shrink-0 text-[#FF8A00]" />
            </button>
          </div>
        </section>

        {/* SECTION 2: مدیریت خانه */}
        <section className="space-y-2.5">
          <h2 className="px-1 text-[12.5px] font-bold text-[#9A9AA6]">
            مدیریت خانه
          </h2>
          <div className="divide-y divide-white/[0.06] overflow-hidden rounded-[20px] border border-white/[0.06] bg-[#141619]">
            <button
              type="button"
              onClick={onBack}
              className="flex w-full items-center justify-between gap-3 px-4 py-3.5 text-right transition-colors hover:bg-white/[0.02]"
            >
              <div className="flex min-w-0 items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.05] text-[#38BDF8]">
                  <DoorOpen className="h-[18px] w-[18px]" />
                </div>
                <p className="text-[13.5px] font-semibold text-[#F5F5F7]">
                  اتاق‌ها و فضاها
                </p>
              </div>
              <div className="flex shrink-0 items-center gap-1.5">
                <span className="text-[12px] text-[#9A9AA6] tabular-nums">
                  {roomsCount} فضا
                </span>
                <ChevronLeft className="h-5 w-5 text-[#9A9AA6]" />
              </div>
            </button>

            <button
              type="button"
              onClick={() => setSheet('members')}
              className="flex w-full items-center justify-between gap-3 px-4 py-3.5 text-right transition-colors hover:bg-white/[0.02]"
            >
              <div className="flex min-w-0 items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.05] text-[#FF8A00]">
                  <Users className="h-[18px] w-[18px]" />
                </div>
                <p className="text-[13.5px] font-semibold text-[#F5F5F7]">
                  اعضای خانه و دسترسی‌ها
                </p>
              </div>
              <div className="flex shrink-0 items-center gap-1.5">
                <span className="text-[12px] text-[#9A9AA6] tabular-nums">
                  {DEFAULT_MEMBERS.length} عضو فعال
                </span>
                <ChevronLeft className="h-5 w-5 text-[#9A9AA6]" />
              </div>
            </button>

            <button
              type="button"
              onClick={() => setSheet('hub')}
              className="flex w-full items-center justify-between gap-3 px-4 py-3.5 text-right transition-colors hover:bg-white/[0.02]"
            >
              <div className="flex min-w-0 items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.05] text-[#34D399]">
                  <Router className="h-[18px] w-[18px]" />
                </div>
                <p className="text-[13.5px] font-semibold text-[#F5F5F7]">
                  اتصال سرور و هاب آوا
                </p>
              </div>
              <div className="flex shrink-0 items-center gap-2">
                <span className="rounded-full border border-emerald-500/35 bg-emerald-500/15 px-2.5 py-0.5 text-[11px] font-bold text-[#34D399]">
                  متصل
                </span>
                <ChevronLeft className="h-5 w-5 text-[#9A9AA6]" />
              </div>
            </button>
          </div>
        </section>

        {/* SECTION 3: اعلان‌ها و دستیار آوا */}
        <section className="space-y-2.5">
          <h2 className="px-1 text-[12.5px] font-bold text-[#9A9AA6]">
            اعلان‌ها و دستیار آوا
          </h2>
          <div className="divide-y divide-white/[0.06] overflow-hidden rounded-[20px] border border-white/[0.06] bg-[#141619]">
            <div className="flex items-center justify-between gap-3 px-4 py-3.5">
              <div className="flex min-w-0 items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.05] text-[#F87171]">
                  <BellRing className="h-[18px] w-[18px]" />
                </div>
                <div className="min-w-0">
                  <p className="text-[13.5px] font-semibold text-[#F5F5F7]">
                    هشدارهای امنیتی و اضطراری
                  </p>
                  <p className="mt-0.5 text-[11px] text-[#9A9AA6]">
                    نشت آب، دود، و هشدار ورود غیرمجاز
                  </p>
                </div>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={securityAlertsEnabled}
                onClick={onToggleSecurityAlerts}
                className={[
                  'h-7 w-12 shrink-0 rounded-full p-1 transition-colors',
                  securityAlertsEnabled ? 'bg-[#FF8A00]' : 'bg-white/15',
                ].join(' ')}
              >
                <div
                  className={[
                    'h-5 w-5 rounded-full bg-white shadow-sm transition-transform',
                    securityAlertsEnabled ? '-translate-x-5' : 'translate-x-0',
                  ].join(' ')}
                />
              </button>
            </div>

            <button
              type="button"
              onClick={() => setSheet('voice')}
              className="flex w-full items-center justify-between gap-3 px-4 py-3.5 text-right transition-colors hover:bg-white/[0.02]"
            >
              <div className="flex min-w-0 items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.05] text-[#FF8A00]">
                  <Mic className="h-[18px] w-[18px]" />
                </div>
                <div className="min-w-0">
                  <p className="text-[13.5px] font-semibold text-[#F5F5F7]">
                    تنظیمات دستیار صوتی آوا
                  </p>
                  <p className="mt-0.5 text-[11px] text-[#9A9AA6] tabular-nums">
                    حساسیت میکروفون {micSensitivity}٪
                    {voiceCalibrated ? ' • کالیبره شده' : ''}
                  </p>
                </div>
              </div>
              <ChevronLeft className="h-5 w-5 shrink-0 text-[#9A9AA6]" />
            </button>
          </div>
        </section>

        {/* SECTION 4: حساب کاربری و سیستم */}
        <section className="space-y-3">
          <h2 className="px-1 text-[12.5px] font-bold text-[#9A9AA6]">
            حساب کاربری و سیستم
          </h2>
          <div className="divide-y divide-white/[0.06] overflow-hidden rounded-[20px] border border-white/[0.06] bg-[#141619]">
            <div className="flex items-center justify-between gap-3 px-4 py-3.5">
              <div className="flex min-w-0 items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.05] text-[#38BDF8]">
                  <CloudCog className="h-[18px] w-[18px]" />
                </div>
                <div className="min-w-0">
                  <p className="text-[13.5px] font-semibold text-[#F5F5F7]">
                    پشتیبان‌گیری و همگام‌سازی
                  </p>
                  <p className="mt-0.5 text-[11px] text-[#9A9AA6]">
                    آخرین پشتیبان: امروز، ۱۴:۲۰
                  </p>
                </div>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={backupSyncEnabled}
                onClick={onToggleBackupSync}
                className={[
                  'h-7 w-12 shrink-0 rounded-full p-1 transition-colors',
                  backupSyncEnabled ? 'bg-[#FF8A00]' : 'bg-white/15',
                ].join(' ')}
              >
                <div
                  className={[
                    'h-5 w-5 rounded-full bg-white shadow-sm transition-transform',
                    backupSyncEnabled ? '-translate-x-5' : 'translate-x-0',
                  ].join(' ')}
                />
              </button>
            </div>

            <div className="flex items-center justify-between gap-3 px-4 py-3.5">
              <div className="flex min-w-0 items-center gap-3">
                <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-white/[0.06] bg-white/[0.05] text-[#9A9AA6]">
                  <Info className="h-[18px] w-[18px]" />
                </div>
                <p className="text-[13.5px] font-semibold text-[#F5F5F7]">
                  درباره آوا
                </p>
              </div>
              <span className="text-[12.5px] font-medium text-[#9A9AA6]">
                نسخه ۱.۰
              </span>
            </div>
          </div>

          <button
            type="button"
            onClick={() => setSheet('logout')}
            className="flex h-12 w-full items-center justify-center gap-2 rounded-[20px] border border-red-500/20 bg-[#141619] text-[14px] font-semibold text-[#F87171] transition-colors hover:bg-red-500/10"
          >
            <LogOut className="h-[18px] w-[18px]" />
            <span>خروج از حساب کاربری</span>
          </button>
        </section>
      </main>

      {/* Sub-sheet: Profile */}
      <BottomSheet
        open={sheet === 'profile'}
        onClose={() => setSheet(null)}
        title="پروفایل کاربری"
      >
        <div className="space-y-4">
          <div className="flex items-center gap-3 rounded-2xl border border-white/[0.06] bg-[#08090B] p-4">
            <div className="flex h-14 w-14 shrink-0 items-center justify-center rounded-full bg-gradient-to-br from-[#FFA21A] to-[#FF6A00] text-[22px] font-bold text-black">
              آ
            </div>
            <div>
              <p className="text-[16px] font-bold text-[#F5F5F7]">آریا ونس</p>
              <p className="text-[12px] text-[#FF8A00]">مدیر خانه</p>
              <p dir="ltr" className="text-[12px] text-[#9A9AA6]">
                aria@ava-home.local
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={() => setSheet(null)}
            className="h-11 w-full rounded-xl bg-[#FF8A00] text-[14px] font-bold text-black"
          >
            بستن
          </button>
        </div>
      </BottomSheet>

      {/* Sub-sheet: Change PIN */}
      <BottomSheet
        open={sheet === 'pin'}
        onClose={() => setSheet(null)}
        title="تغییر رمز عبور (PIN)"
      >
        <div className="space-y-3">
          <input
            type="password"
            inputMode="numeric"
            maxLength={4}
            value={pinDraft}
            onChange={(e) => setPinDraft(e.target.value.replace(/\D/g, ''))}
            placeholder="رمز ۴ رقمی جدید"
            dir="ltr"
            className="h-11 w-full rounded-xl border border-white/[0.08] bg-[#08090B] px-3.5 text-center text-[18px] tracking-[0.4em] text-white outline-none focus:border-[#FF8A00]"
          />
          <input
            type="password"
            inputMode="numeric"
            maxLength={4}
            value={pinConfirm}
            onChange={(e) => setPinConfirm(e.target.value.replace(/\D/g, ''))}
            placeholder="تکرار رمز جدید"
            dir="ltr"
            className="h-11 w-full rounded-xl border border-white/[0.08] bg-[#08090B] px-3.5 text-center text-[18px] tracking-[0.4em] text-white outline-none focus:border-[#FF8A00]"
          />
          {pinMsg && (
            <p className="text-center text-[12px] font-medium text-[#F87171]">
              {pinMsg}
            </p>
          )}
          <button
            type="button"
            onClick={handleSavePin}
            className="h-11 w-full rounded-xl bg-[#FF8A00] text-[14px] font-bold text-black"
          >
            ذخیره رمز جدید
          </button>
        </div>
      </BottomSheet>

      {/* Sub-sheet: Home Members */}
      <BottomSheet
        open={sheet === 'members'}
        onClose={() => setSheet(null)}
        title="اعضای خانه و دسترسی‌ها"
      >
        <div className="space-y-2.5">
          {DEFAULT_MEMBERS.map((m) => (
            <div
              key={m.id}
              className="flex items-center justify-between rounded-2xl border border-white/[0.06] bg-[#08090B] p-3.5"
            >
              <div>
                <p className="text-[14px] font-semibold text-[#F5F5F7]">
                  {m.name}
                </p>
                <p dir="ltr" className="text-[11px] text-[#9A9AA6]">
                  {m.email}
                </p>
              </div>
              <span className="rounded-full border border-[#FF8A00]/30 bg-[#FF8A00]/10 px-2.5 py-0.5 text-[11px] font-semibold text-[#FF8A00]">
                {m.role}
              </span>
            </div>
          ))}
        </div>
      </BottomSheet>

      {/* Sub-sheet: Server & Hub */}
      <BottomSheet
        open={sheet === 'hub'}
        onClose={() => setSheet(null)}
        title="اتصال سرور و هاب آوا"
      >
        <div className="space-y-3">
          <div className="flex items-center justify-between rounded-2xl border border-emerald-500/25 bg-emerald-500/10 p-3.5">
            <span className="text-[13px] font-semibold text-[#F5F5F7]">
              وضعیت اتصال
            </span>
            <span className="text-[12px] font-bold text-[#34D399]">
              {pingResult}
            </span>
          </div>
          <button
            type="button"
            disabled={pinging}
            onClick={handleRunPing}
            className="h-11 w-full rounded-xl bg-[#FF8A00] text-[14px] font-bold text-black disabled:opacity-60"
          >
            {pinging ? 'در حال بررسی…' : 'تست پینگ و اتصال'}
          </button>
        </div>
      </BottomSheet>

      {/* Sub-sheet: AVA Voice Settings */}
      <BottomSheet
        open={sheet === 'voice'}
        onClose={() => setSheet(null)}
        title="تنظیمات دستیار صوتی آوا"
      >
        <div className="space-y-4">
          <div>
            <div className="mb-2 flex items-center justify-between text-[13px]">
              <span className="text-[#9A9AA6]">حساسیت میکروفون</span>
              <span className="font-bold text-[#FF8A00] tabular-nums">
                {micSensitivity}٪
              </span>
            </div>
            <input
              type="range"
              min={20}
              max={100}
              value={micSensitivity}
              onChange={(e) => onUpdateMicSensitivity(Number(e.target.value))}
              className="h-1.5 w-full cursor-pointer appearance-none rounded-full bg-[#2A2A32] accent-[#FF8A00]"
            />
          </div>
          <button
            type="button"
            onClick={() => {
              onCalibrateVoice();
              setSheet(null);
            }}
            className="flex h-11 w-full items-center justify-center gap-2 rounded-xl border border-[#FF8A00]/45 bg-[#FF8A00]/15 text-[13.5px] font-bold text-[#FF8A00]"
          >
            <Mic className="h-4 w-4" />
            <span>
              {voiceCalibrated
                ? 'کالیبراسیون مجدد صدای «سلام آوا»'
                : 'کالیبراسیون صدای «سلام آوا»'}
            </span>
          </button>
        </div>
      </BottomSheet>

      {/* Sub-sheet: Logout */}
      <BottomSheet
        open={sheet === 'logout'}
        onClose={() => setSheet(null)}
        title="خروج از حساب کاربری"
        subtitle="برای خروج، ابتدا نشست امنیتی تایید می‌شود."
      >
        <div className="flex gap-2">
          <button
            type="button"
            onClick={() => setSheet(null)}
            className="h-11 flex-1 rounded-xl border border-white/[0.08] bg-[#08090B] text-[13px] font-semibold text-[#F5F5F7]"
          >
            انصراف
          </button>
          <button
            type="button"
            onClick={() => {
              setSheet(null);
              onPreviewLockScreen();
            }}
            className="h-11 flex-1 rounded-xl bg-[#EF4444] text-[13px] font-bold text-white"
          >
            قفل کردن نشست
          </button>
        </div>
      </BottomSheet>
    </div>
  );
};
