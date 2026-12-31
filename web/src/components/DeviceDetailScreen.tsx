import React from 'react';
import {
  ArrowRight,
  Blinds,
  Bolt,
  Droplets,
  Fan,
  Flame,
  Link2Off,
  Lock,
  Minus,
  Pause,
  Plus,
  Power,
  RefreshCw,
  Snowflake,
  Sparkles,
  Timer,
  Unlock,
} from 'lucide-react';
import { DeviceItem, HvacMode, WeekdayKey } from '../types/ava';
import { getDeviceIconNode, getDeviceIconSrc } from '../data/iconRegistry';
import { DEVICE_STITCH_CONFIG } from '../data/deviceStitchConfig';
import { Tactile3DSlider } from './ui/Tactile3DSlider';

const HVAC_MODES: { id: HvacMode; label: string; Icon: React.FC<{ className?: string }> }[] = [
  { id: 'cool', label: 'سرمایش', Icon: Snowflake },
  { id: 'heat', label: 'گرمایش', Icon: Flame },
  { id: 'fan', label: 'فن', Icon: Fan },
  { id: 'auto', label: 'خودکار', Icon: Sparkles },
];

const WEEKDAYS: { id: WeekdayKey; label: string }[] = [
  { id: 'sat', label: 'ش' },
  { id: 'sun', label: 'ی' },
  { id: 'mon', label: 'د' },
  { id: 'tue', label: 'س' },
  { id: 'wed', label: 'چ' },
  { id: 'thu', label: 'پ' },
  { id: 'fri', label: 'ج' },
];

const MEDIA_INPUTS = ['HDMI 1', 'HDMI 2', 'Bluetooth', 'AirPlay'];
const APPLIANCE_MODES = ['عادی', 'سریع', 'اقتصادی'];

const COLOR_TEMP_OPTIONS: {
  id: 'warm' | 'neutral' | 'cool';
  label: string;
  swatch: string;
}[] = [
  { id: 'warm', label: 'گرم', swatch: '#FFB347' },
  { id: 'neutral', label: 'طبیعی', swatch: '#FFF1DC' },
  { id: 'cool', label: 'سفید سرد', swatch: '#CBE7FF' },
];

const RGB_SWATCHES = [
  '#FF8A00',
  '#FFB347',
  '#FF5E7E',
  '#A78BFA',
  '#38BDF8',
  '#34D399',
];

const TIMER_PRESETS = [
  { minutes: null as number | null, label: 'بدون تایمر' },
  { minutes: 15, label: '۱۵ دقیقه' },
  { minutes: 30, label: '۳۰ دقیقه' },
  { minutes: 60, label: '۱ ساعت' },
];

export interface DeviceDetailScreenProps {
  device: DeviceItem;
  onBack: () => void;
  onUpdate: (id: string, patch: Partial<DeviceItem>) => void;
}

/**
 * Interactive Device Detail Screen (Step 3: Lighting, Curtain & Power).
 * Uses AVA Tactile3DSlider and handles the universal `قطع` (disconnected) state.
 */
export const DeviceDetailScreen: React.FC<DeviceDetailScreenProps> = ({
  device,
  onBack,
  onUpdate,
}) => {
  const isSwitchable = device.mode === 'switchable';
  const isDisconnected = Boolean(device.disconnected);
  const type = device.deviceType ?? (device.category === 'lighting' ? 'light' : 'generic');
  const brightness = device.brightness ?? 75;
  const curtainPos = device.curtainPosition ?? (device.isOn ? 100 : 0);
  const watts = device.isOn ? device.powerWatts ?? 85 : 0;
  const voltage = device.voltage ?? 220;
  const targetTemp = device.targetTempC ?? 22;
  const hvacMode = device.hvacMode ?? 'cool';
  const scheduleDays = device.scheduleDays ?? ['sat', 'mon', 'wed'];
  const durationMin = device.durationMinutes ?? 20;
  const isLocked = device.isLocked ?? device.isOn;
  const sensorHistory = device.sensorHistory ?? [18, 19, 17, 21, 20, 19, 22, 20];
  const sensorUnit = device.sensorUnit ?? '';
  const volume = device.volume ?? 45;
  const inputSource = device.inputSource ?? 'HDMI 1';
  const applianceMode = device.applianceMode ?? 'عادی';
  const remainingMin = device.remainingMinutes ?? 25;
  const [heroImgFailed, setHeroImgFailed] = React.useState(false);
  const [addingPreset, setAddingPreset] = React.useState(false);
  const [newPresetLabel, setNewPresetLabel] = React.useState('');
  const stitchMeta = DEVICE_STITCH_CONFIG[device.iconKey];
  const [stitchValues, setStitchValues] = React.useState<
    Record<string, string | boolean>
  >({});

  React.useEffect(() => {
    setStitchValues({});
  }, [device.id]);

  React.useEffect(() => {
    setHeroImgFailed(false);
  }, [device.iconKey, device.isOn, isDisconnected]);

  const handleTogglePower = () => {
    if (!isSwitchable || isDisconnected) return;
    const nextOn = !device.isOn;
    if (type === 'curtain') {
      const pos = nextOn ? (curtainPos > 0 ? curtainPos : 100) : 0;
      onUpdate(device.id, {
        isOn: nextOn,
        curtainPosition: pos,
        valueBadge: `${pos}%`,
        subtitle: nextOn ? `باز · ${pos}٪` : 'بسته · ۰٪',
      });
      return;
    }
    if (type === 'plug') {
      const nextWatts = nextOn ? device.powerWatts ?? 124 : 0;
      onUpdate(device.id, {
        isOn: nextOn,
        valueBadge: `${nextWatts}W`,
        subtitle: nextOn ? `فعال · ${nextWatts}W` : 'خاموش · 0W',
      });
      return;
    }
    if (type === 'lock') {
      onUpdate(device.id, {
        isOn: nextOn,
        isLocked: nextOn,
        subtitle: nextOn ? 'قفل شده' : 'باز شده',
      });
      return;
    }
    if (type === 'climate' || type === 'thermostat') {
      const modeLabel = HVAC_MODES.find((m) => m.id === hvacMode)?.label ?? 'سرمایش';
      onUpdate(device.id, {
        isOn: nextOn,
        valueBadge: `${targetTemp}°`,
        subtitle: nextOn ? `${modeLabel} · ${targetTemp}°C` : `خاموش · ${targetTemp}°C`,
      });
      return;
    }
    if (type === 'irrigation') {
      onUpdate(device.id, {
        isOn: nextOn,
        valueBadge: `${durationMin}m`,
        subtitle: nextOn
          ? `در حال آبیاری · ${durationMin} دقیقه`
          : `زمان‌بندی: ${durationMin} دقیقه`,
      });
      return;
    }
    if (type === 'light' || type === 'rgb_light') {
      onUpdate(device.id, {
        isOn: nextOn,
        valueBadge: `${brightness}%`,
        subtitle: nextOn ? `روشن · ${brightness}٪` : `خاموش · ${brightness}٪`,
      });
      return;
    }
    onUpdate(device.id, {
      isOn: nextOn,
      subtitle: nextOn ? 'روشن' : 'خاموش',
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
            aria-label="بازگشت"
            className="flex h-10 w-10 items-center justify-center rounded-full border border-white/[0.08] bg-[#141619] text-[#F5F5F7] active:scale-95"
          >
            <ArrowRight className="h-5 w-5" />
          </button>
          <div className="text-center">
            <h1 className="text-[17px] font-bold text-[#F5F5F7]">
              {device.name}
            </h1>
            <p className="text-[11px] font-medium text-[#9A9AA6] tabular-nums">
              {isDisconnected ? 'قطع — بدون ارتباط' : device.subtitle}
            </p>
          </div>
          <div className="w-10" />
        </div>
      </header>

      <main className="mx-auto w-full max-w-md space-y-5 px-4 pb-16 pt-6">
        {/* Universal Disconnected Banner */}
        {isDisconnected && (
          <div className="flex items-center justify-between gap-3 rounded-[20px] border border-white/[0.12] bg-[#141619] p-4">
            <div className="flex items-center gap-3">
              <div className="flex h-10 w-10 items-center justify-center rounded-xl bg-white/[0.06] text-[#9A9AA6]">
                <Link2Off className="h-5 w-5" />
              </div>
              <div>
                <p className="text-[13.5px] font-bold text-[#F5F5F7]">
                  دستگاه قطع است
                </p>
                <p className="text-[11px] text-[#9A9AA6]">
                  اتصال برق یا وای‌فای را بررسی کنید
                </p>
              </div>
            </div>
            <button
              type="button"
              onClick={() =>
                onUpdate(device.id, {
                  disconnected: false,
                  subtitle: device.isOn ? 'روشن' : 'خاموش',
                })
              }
              className="flex h-9 items-center gap-1.5 rounded-xl border border-[#FF8A00]/40 bg-[#FF8A00]/15 px-3 text-[12px] font-bold text-[#FF8A00]"
            >
              <RefreshCw className="h-3.5 w-3.5" />
              <span>تلاش مجدد</span>
            </button>
          </div>
        )}

        {/* Hero Status + Main Power Toggle */}
        <section className="flex flex-col items-center rounded-[26px] border border-white/[0.06] bg-[#141619] px-5 py-7">
          <button
            type="button"
            disabled={!isSwitchable || isDisconnected}
            onClick={handleTogglePower}
            className={[
              'relative flex h-28 w-28 items-center justify-center overflow-hidden rounded-full border-2 bg-[#141619] transition-all duration-300 active:scale-95',
              isDisconnected
                ? 'cursor-not-allowed border-white/[0.08] opacity-60'
                : device.isOn
                  ? 'border-[#FF8A00] shadow-[0_0_48px_rgba(255,138,0,0.32)]'
                  : 'border-white/[0.12]',
            ].join(' ')}
          >
            {getDeviceIconSrc(device.iconKey, device.isOn && !isDisconnected) &&
            !heroImgFailed ? (
              <img
                src={getDeviceIconSrc(
                  device.iconKey,
                  device.isOn && !isDisconnected
                )}
                alt=""
                onError={() => setHeroImgFailed(true)}
                className="h-full w-full object-cover pointer-events-none"
                draggable={false}
              />
            ) : (
              <div className="scale-[1.7] text-[#FF8A00]">
                {getDeviceIconNode(device.iconKey, 'h-6 w-6')}
              </div>
            )}
          </button>

          <p className="mt-5 text-[22px] font-extrabold text-[#F5F5F7] tabular-nums">
            {type === 'curtain'
              ? `${curtainPos}٪`
              : type === 'plug'
                ? `${watts}W`
                : type === 'light' || type === 'rgb_light'
                  ? device.isOn
                    ? `${brightness}٪`
                    : 'خاموش'
                  : device.isOn
                    ? 'روشن'
                    : 'خاموش'}
          </p>
          <p className="mt-1 text-[12px] text-[#9A9AA6]">
            {isDisconnected
              ? 'دستگاه در دسترس نیست'
              : device.isOn
                ? 'برای خاموش کردن لمس کنید'
                : 'برای روشن کردن لمس کنید'}
          </p>

          {isSwitchable && !isDisconnected && (
            <button
              type="button"
              onClick={handleTogglePower}
              className={[
                'mt-5 flex h-11 items-center gap-2 rounded-full px-6 text-[13.5px] font-bold transition-colors active:scale-95',
                device.isOn
                  ? 'bg-[#FF8A00] text-black'
                  : 'border border-white/[0.12] bg-[#1D2025] text-[#F5F5F7]',
              ].join(' ')}
            >
              <Power className="h-4 w-4" />
              <span>{device.isOn ? 'خاموش کردن' : 'روشن کردن'}</span>
            </button>
          )}
        </section>

        {/* Lighting Controls (Dimmer + Color Temp + RGB) */}
        {(type === 'light' || type === 'rgb_light') && (
          <section className="space-y-5 rounded-[22px] border border-white/[0.06] bg-[#141619] p-5">
            <Tactile3DSlider
              label="شدت روشنایی"
              value={brightness}
              min={5}
              max={100}
              unit="٪"
              disabled={isDisconnected}
              onChange={(val) =>
                onUpdate(device.id, {
                  isOn: true,
                  brightness: val,
                  valueBadge: `${val}%`,
                  subtitle: `روشن · ${val}٪`,
                })
              }
            />

            <div className="space-y-2">
              <span className="text-[12px] font-medium text-[#9A9AA6]">
                دمای رنگ نور
              </span>
              <div className="grid grid-cols-3 gap-2">
                {COLOR_TEMP_OPTIONS.map((opt) => {
                  const active = (device.colorTemp ?? 'warm') === opt.id;
                  return (
                    <button
                      key={opt.id}
                      type="button"
                      disabled={isDisconnected}
                      onClick={() =>
                        onUpdate(device.id, { colorTemp: opt.id, isOn: true })
                      }
                      className={[
                        'flex h-11 items-center justify-center gap-2 rounded-xl border text-[12px] font-semibold transition-colors disabled:opacity-40',
                        active
                          ? 'border-[#FF8A00] bg-[#FF8A00]/15 text-[#F5F5F7]'
                          : 'border-white/[0.08] bg-[#0D0F12] text-[#9A9AA6]',
                      ].join(' ')}
                    >
                      <span
                        className="h-3.5 w-3.5 rounded-full border border-white/20"
                        style={{ backgroundColor: opt.swatch }}
                      />
                      <span>{opt.label}</span>
                    </button>
                  );
                })}
              </div>
            </div>

            {type === 'rgb_light' && (
              <div className="space-y-2">
                <span className="text-[12px] font-medium text-[#9A9AA6]">
                  طیف رنگ RGB
                </span>
                <div className="flex items-center justify-between gap-2">
                  {RGB_SWATCHES.map((hex) => {
                    const active = (device.colorHex ?? '#FF8A00') === hex;
                    return (
                      <button
                        key={hex}
                        type="button"
                        disabled={isDisconnected}
                        onClick={() =>
                          onUpdate(device.id, { colorHex: hex, isOn: true })
                        }
                        aria-label={`رنگ ${hex}`}
                        className={[
                          'h-10 w-10 rounded-full border-2 transition-transform active:scale-90 disabled:opacity-40',
                          active
                            ? 'scale-110 border-white shadow-[0_0_16px_rgba(255,255,255,0.28)]'
                            : 'border-white/10',
                        ].join(' ')}
                        style={{ backgroundColor: hex }}
                      />
                    );
                  })}
                </div>
              </div>
            )}
          </section>
        )}

        {/* Curtain Controls */}
        {type === 'curtain' && (
          <section className="space-y-5 rounded-[22px] border border-white/[0.06] bg-[#141619] p-5">
            {/* Visual Curtain Preview */}
            <div className="relative h-28 overflow-hidden rounded-2xl border border-white/[0.08] bg-[#08090B]">
              <div
                className="absolute inset-y-0 right-0 bg-gradient-to-l from-[#FF8A00]/35 to-[#FF8A00]/10 transition-all duration-300"
                style={{ width: `${(100 - curtainPos) / 2}%` }}
              />
              <div
                className="absolute inset-y-0 left-0 bg-gradient-to-r from-[#FF8A00]/35 to-[#FF8A00]/10 transition-all duration-300"
                style={{ width: `${(100 - curtainPos) / 2}%` }}
              />
              <div className="absolute inset-0 flex items-center justify-center text-[#FF8A00]/80">
                <Blinds className="h-8 w-8" />
              </div>
            </div>

            <Tactile3DSlider
              label="میزان باز شدن پرده"
              value={curtainPos}
              min={0}
              max={100}
              unit="٪"
              disabled={isDisconnected}
              onChange={(val) =>
                onUpdate(device.id, {
                  isOn: val > 0,
                  curtainPosition: val,
                  valueBadge: `${val}%`,
                  subtitle: val > 0 ? `باز · ${val}٪` : 'بسته · ۰٪',
                })
              }
            />

            <div className="grid grid-cols-3 gap-2">
              <button
                type="button"
                disabled={isDisconnected}
                onClick={() =>
                  onUpdate(device.id, {
                    isOn: true,
                    curtainPosition: 100,
                    valueBadge: '100%',
                    subtitle: 'باز · ۱۰۰٪',
                  })
                }
                className="h-11 rounded-xl border border-[#FF8A00]/40 bg-[#FF8A00]/15 text-[13px] font-bold text-[#FF8A00] disabled:opacity-40"
              >
                باز کامل
              </button>
              <button
                type="button"
                disabled={isDisconnected}
                onClick={() =>
                  onUpdate(device.id, {
                    subtitle: `متوقف · ${curtainPos}٪`,
                  })
                }
                className="flex h-11 items-center justify-center gap-1 rounded-xl border border-white/[0.08] bg-[#0D0F12] text-[13px] font-semibold text-[#F5F5F7] disabled:opacity-40"
              >
                <Pause className="h-3.5 w-3.5" />
                <span>توقف</span>
              </button>
              <button
                type="button"
                disabled={isDisconnected}
                onClick={() =>
                  onUpdate(device.id, {
                    isOn: false,
                    curtainPosition: 0,
                    valueBadge: '0%',
                    subtitle: 'بسته · ۰٪',
                  })
                }
                className="h-11 rounded-xl border border-white/[0.08] bg-[#0D0F12] text-[13px] font-semibold text-[#9A9AA6] disabled:opacity-40"
              >
                بستن
              </button>
            </div>
          </section>
        )}

        {/* Smart Plug Energy Metrics */}
        {type === 'plug' && (
          <section className="grid grid-cols-2 gap-3">
            <div className="rounded-[20px] border border-white/[0.06] bg-[#141619] p-4">
              <div className="flex items-center gap-1.5 text-[11px] text-[#9A9AA6]">
                <Bolt className="h-3.5 w-3.5 text-[#FF8A00]" />
                <span>توان لحظه‌ای</span>
              </div>
              <p className="mt-2 text-[22px] font-extrabold text-[#F5F5F7] tabular-nums">
                {watts} W
              </p>
            </div>
            <div className="rounded-[20px] border border-white/[0.06] bg-[#141619] p-4">
              <span className="text-[11px] text-[#9A9AA6]">ولتاژ خط</span>
              <p className="mt-2 text-[22px] font-extrabold text-[#F5F5F7] tabular-nums">
                {voltage} V
              </p>
            </div>
          </section>
        )}

        {/* Climate & Thermostat Controls (Step 4) */}
        {(type === 'climate' || type === 'thermostat') && (
          <section className="space-y-5 rounded-[22px] border border-white/[0.06] bg-[#141619] p-5">
            <div className="flex items-center justify-between">
              <button
                type="button"
                disabled={isDisconnected}
                onClick={() => {
                  const nextTemp = Math.max(16, targetTemp - 1);
                  const modeLabel =
                    HVAC_MODES.find((m) => m.id === hvacMode)?.label ?? 'سرمایش';
                  onUpdate(device.id, {
                    isOn: true,
                    targetTempC: nextTemp,
                    valueBadge: `${nextTemp}°`,
                    subtitle: `${modeLabel} · ${nextTemp}°C`,
                  });
                }}
                aria-label="کاهش دما"
                className="flex h-12 w-12 items-center justify-center rounded-full border border-white/[0.1] bg-[#0D0F12] text-[#F5F5F7] active:scale-90 disabled:opacity-40"
              >
                <Minus className="h-5 w-5" />
              </button>

              <div className="text-center">
                <p className="text-[38px] font-extrabold leading-none text-[#F5F5F7] tabular-nums">
                  {targetTemp}°
                </p>
                <p className="mt-1 text-[11px] text-[#9A9AA6] tabular-nums">
                  دمای محیط: {device.currentTempC ?? 24}°C
                </p>
              </div>

              <button
                type="button"
                disabled={isDisconnected}
                onClick={() => {
                  const nextTemp = Math.min(30, targetTemp + 1);
                  const modeLabel =
                    HVAC_MODES.find((m) => m.id === hvacMode)?.label ?? 'سرمایش';
                  onUpdate(device.id, {
                    isOn: true,
                    targetTempC: nextTemp,
                    valueBadge: `${nextTemp}°`,
                    subtitle: `${modeLabel} · ${nextTemp}°C`,
                  });
                }}
                aria-label="افزایش دما"
                className="flex h-12 w-12 items-center justify-center rounded-full border border-[#FF8A00]/40 bg-[#FF8A00]/15 text-[#FF8A00] active:scale-90 disabled:opacity-40"
              >
                <Plus className="h-5 w-5" />
              </button>
            </div>

            {/* HVAC Mode Pills */}
            <div className="grid grid-cols-4 gap-1.5">
              {HVAC_MODES.map(({ id, label, Icon }) => {
                const active = hvacMode === id;
                return (
                  <button
                    key={id}
                    type="button"
                    disabled={isDisconnected}
                    onClick={() =>
                      onUpdate(device.id, {
                        isOn: true,
                        hvacMode: id,
                        subtitle: `${label} · ${targetTemp}°C`,
                      })
                    }
                    className={[
                      'flex h-12 flex-col items-center justify-center gap-0.5 rounded-xl border text-[11px] font-semibold transition-colors disabled:opacity-40',
                      active
                        ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                        : 'border-white/[0.08] bg-[#0D0F12] text-[#9A9AA6]',
                    ].join(' ')}
                  >
                    <Icon className="h-4 w-4" />
                    <span>{label}</span>
                  </button>
                );
              })}
            </div>

            {/* Persistent Thermostat Presets + Add New Preset */}
            <div className="space-y-2 border-t border-white/[0.06] pt-3">
              <div className="flex items-center justify-between">
                <span className="text-[12px] font-medium text-[#9A9AA6]">
                  حالت‌های ذخیره‌شده
                </span>
                <button
                  type="button"
                  onClick={() => setAddingPreset((v) => !v)}
                  className="text-[11.5px] font-bold text-[#FF8A00]"
                >
                  {addingPreset ? 'بستن' : '+ حالت جدید'}
                </button>
              </div>

              <div className="flex flex-wrap gap-2">
                {(device.presets ?? []).map((p) => (
                  <button
                    key={p.id}
                    type="button"
                    disabled={isDisconnected}
                    onClick={() => {
                      const modeLabel =
                        HVAC_MODES.find((m) => m.id === p.mode)?.label ?? 'سرمایش';
                      onUpdate(device.id, {
                        isOn: true,
                        targetTempC: p.tempC,
                        hvacMode: p.mode,
                        valueBadge: `${p.tempC}°`,
                        subtitle: `${modeLabel} · ${p.tempC}°C`,
                      });
                    }}
                    className="rounded-xl border border-white/[0.08] bg-[#0D0F12] px-3 py-2 text-[12px] font-semibold text-[#F5F5F7] hover:border-[#FF8A00]/60 disabled:opacity-40"
                  >
                    {p.label} ({p.tempC}°)
                  </button>
                ))}
              </div>

              {addingPreset && (
                <div className="flex items-center gap-2 pt-1">
                  <input
                    type="text"
                    value={newPresetLabel}
                    onChange={(e) => setNewPresetLabel(e.target.value)}
                    placeholder="نام حالت (مثلاً مهمان)"
                    className="h-9 flex-1 rounded-xl border border-white/[0.08] bg-[#08090B] px-3 text-[12px] text-white outline-none focus:border-[#FF8A00]"
                  />
                  <button
                    type="button"
                    onClick={() => {
                      const trimmed = newPresetLabel.trim();
                      if (!trimmed) return;
                      const nextPresets = [
                        ...(device.presets ?? []),
                        {
                          id: `pr-${Date.now()}`,
                          label: trimmed,
                          tempC: targetTemp,
                          mode: hvacMode,
                        },
                      ];
                      onUpdate(device.id, { presets: nextPresets });
                      setNewPresetLabel('');
                      setAddingPreset(false);
                    }}
                    className="h-9 rounded-xl bg-[#FF8A00] px-3.5 text-[12px] font-bold text-black"
                  >
                    ذخیره
                  </button>
                </div>
              )}
            </div>
          </section>
        )}

        {/* Smart Lock Control (Step 4) */}
        {type === 'lock' && (
          <section className="space-y-3 rounded-[22px] border border-white/[0.06] bg-[#141619] p-5">
            <div className="flex items-center justify-between">
              <div className="flex items-center gap-3">
                <div
                  className={[
                    'flex h-11 w-11 items-center justify-center rounded-xl border',
                    isLocked
                      ? 'border-emerald-500/35 bg-emerald-500/15 text-[#34D399]'
                      : 'border-[#FF8A00]/35 bg-[#FF8A00]/15 text-[#FF8A00]',
                  ].join(' ')}
                >
                  {isLocked ? (
                    <Lock className="h-5 w-5" />
                  ) : (
                    <Unlock className="h-5 w-5" />
                  )}
                </div>
                <div>
                  <p className="text-[14px] font-bold text-[#F5F5F7]">
                    {isLocked ? 'قفل ایمن است' : 'قفل باز است'}
                  </p>
                  <p className="text-[11px] text-[#9A9AA6]">
                    قفل مجدد خودکار پس از ۳۰ ثانیه
                  </p>
                </div>
              </div>
              <button
                type="button"
                disabled={isDisconnected}
                onClick={handleTogglePower}
                className={[
                  'h-10 rounded-xl px-4 text-[12.5px] font-bold disabled:opacity-40',
                  isLocked
                    ? 'border border-white/[0.1] bg-[#0D0F12] text-[#F5F5F7]'
                    : 'bg-[#FF8A00] text-black',
                ].join(' ')}
              >
                {isLocked ? 'باز کردن' : 'قفل کردن'}
              </button>
            </div>
          </section>
        )}

        {/* Weekly Irrigation Scheduler (Step 4) */}
        {type === 'irrigation' && (
          <section className="space-y-4 rounded-[22px] border border-white/[0.06] bg-[#141619] p-5">
            <div className="flex items-center gap-2 text-[13px] font-bold text-[#F5F5F7]">
              <Droplets className="h-4 w-4 text-[#38BDF8]" />
              <span>زمان‌بندی هفتگی آبیاری</span>
            </div>

            <div className="grid grid-cols-7 gap-1.5">
              {WEEKDAYS.map((day) => {
                const active = scheduleDays.includes(day.id);
                return (
                  <button
                    key={day.id}
                    type="button"
                    disabled={isDisconnected}
                    onClick={() => {
                      const next = active
                        ? scheduleDays.filter((d) => d !== day.id)
                        : [...scheduleDays, day.id];
                      onUpdate(device.id, { scheduleDays: next });
                    }}
                    className={[
                      'flex h-10 items-center justify-center rounded-xl border text-[12px] font-bold transition-colors disabled:opacity-40',
                      active
                        ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                        : 'border-white/[0.08] bg-[#0D0F12] text-[#9A9AA6]',
                    ].join(' ')}
                  >
                    {day.label}
                  </button>
                );
              })}
            </div>

            <Tactile3DSlider
              label="مدت زمان آبیاری"
              value={durationMin}
              min={5}
              max={60}
              step={5}
              unit=" دقیقه"
              disabled={isDisconnected}
              onChange={(val) =>
                onUpdate(device.id, {
                  durationMinutes: val,
                  valueBadge: `${val}m`,
                  subtitle: device.isOn
                    ? `در حال آبیاری · ${val} دقیقه`
                    : `زمان‌بندی: ${val} دقیقه`,
                })
              }
            />
          </section>
        )}

        {/* Always-On Sensor Contained 24h Sparkline Chart (Step 5) */}
        {type === 'sensor' && (() => {
          const minV = Math.min(...sensorHistory);
          const maxV = Math.max(...sensorHistory);
          const avgV = Math.round(
            sensorHistory.reduce((acc, v) => acc + v, 0) / sensorHistory.length
          );
          const span = Math.max(1, maxV - minV);
          const pts = sensorHistory
            .map((v, i) => {
              const x = (i / Math.max(1, sensorHistory.length - 1)) * 280;
              const y = 76 - ((v - minV) / span) * 60;
              return `${x.toFixed(1)},${y.toFixed(1)}`;
            })
            .join(' ');
          return (
            <section className="space-y-4 rounded-[22px] border border-white/[0.06] bg-[#141619] p-5">
              <div className="flex items-center justify-between text-[12px]">
                <span className="font-semibold text-[#F5F5F7]">
                  نمودار ۲۴ ساعت گذشته
                </span>
                <span className="text-[#9A9AA6]">{sensorUnit}</span>
              </div>
              <div className="overflow-hidden rounded-xl border border-white/[0.06] bg-[#08090B] p-3">
                <svg viewBox="0 0 280 86" className="h-24 w-full">
                  <polyline
                    fill="none"
                    stroke="#FF8A00"
                    strokeWidth="2.5"
                    strokeLinecap="round"
                    strokeLinejoin="round"
                    points={pts}
                  />
                </svg>
              </div>
              <div className="grid grid-cols-3 gap-2 text-center">
                <div className="rounded-xl border border-white/[0.06] bg-[#0D0F12] py-2.5">
                  <p className="text-[10.5px] text-[#9A9AA6]">کمینه</p>
                  <p className="mt-0.5 text-[15px] font-bold text-[#F5F5F7] tabular-nums">
                    {minV}
                  </p>
                </div>
                <div className="rounded-xl border border-white/[0.06] bg-[#0D0F12] py-2.5">
                  <p className="text-[10.5px] text-[#9A9AA6]">میانگین</p>
                  <p className="mt-0.5 text-[15px] font-bold text-[#FF8A00] tabular-nums">
                    {avgV}
                  </p>
                </div>
                <div className="rounded-xl border border-white/[0.06] bg-[#0D0F12] py-2.5">
                  <p className="text-[10.5px] text-[#9A9AA6]">بیشینه</p>
                  <p className="mt-0.5 text-[15px] font-bold text-[#F5F5F7] tabular-nums">
                    {maxV}
                  </p>
                </div>
              </div>
            </section>
          );
        })()}

        {/* Media & Audio Controls (Step 5) */}
        {type === 'media' && (
          <section className="space-y-5 rounded-[22px] border border-white/[0.06] bg-[#141619] p-5">
            <Tactile3DSlider
              label="میزان صدا"
              value={volume}
              min={0}
              max={100}
              unit="٪"
              disabled={isDisconnected}
              onChange={(val) =>
                onUpdate(device.id, {
                  isOn: val > 0,
                  volume: val,
                  valueBadge: `${val}%`,
                  subtitle: `${inputSource} · ${val}٪`,
                })
              }
            />
            <div className="space-y-2">
              <span className="text-[12px] font-medium text-[#9A9AA6]">
                ورودی صدا / تصویر
              </span>
              <div className="grid grid-cols-4 gap-1.5">
                {MEDIA_INPUTS.map((src) => {
                  const active = inputSource === src;
                  return (
                    <button
                      key={src}
                      type="button"
                      disabled={isDisconnected}
                      onClick={() =>
                        onUpdate(device.id, {
                          isOn: true,
                          inputSource: src,
                          subtitle: `${src} · ${volume}٪`,
                        })
                      }
                      className={[
                        'h-10 rounded-xl border text-[11px] font-semibold transition-colors disabled:opacity-40',
                        active
                          ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                          : 'border-white/[0.08] bg-[#0D0F12] text-[#9A9AA6]',
                      ].join(' ')}
                    >
                      {src}
                    </button>
                  );
                })}
              </div>
            </div>
          </section>
        )}

        {/* Home Appliance Controls (Step 5) */}
        {type === 'appliance' && (
          <section className="space-y-4 rounded-[22px] border border-white/[0.06] bg-[#141619] p-5">
            <div className="flex items-center justify-between text-[13px]">
              <span className="font-semibold text-[#F5F5F7]">زمان باقی‌مانده</span>
              <span className="font-extrabold text-[#FF8A00] tabular-nums">
                {device.isOn ? `${remainingMin} دقیقه` : 'آماده‌باش'}
              </span>
            </div>
            <div className="space-y-2">
              <span className="text-[12px] font-medium text-[#9A9AA6]">
                برنامه عملکرد
              </span>
              <div className="grid grid-cols-3 gap-2">
                {APPLIANCE_MODES.map((m) => {
                  const active = applianceMode === m;
                  return (
                    <button
                      key={m}
                      type="button"
                      disabled={isDisconnected}
                      onClick={() =>
                        onUpdate(device.id, {
                          applianceMode: m,
                          subtitle: device.isOn ? `در حال کار · ${m}` : `آماده‌باش · ${m}`,
                        })
                      }
                      className={[
                        'h-10 rounded-xl border text-[12px] font-semibold transition-colors disabled:opacity-40',
                        active
                          ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                          : 'border-white/[0.08] bg-[#0D0F12] text-[#9A9AA6]',
                      ].join(' ')}
                    >
                      {m}
                    </button>
                  );
                })}
              </div>
            </div>
          </section>
        )}

        {/* Stitch Subtype-Specific Options & Presets (Batches 1-5) */}
        {stitchMeta && (
          <section className="space-y-3 rounded-[22px] border border-white/[0.06] bg-[#141619] p-4">
            <div className="flex items-center justify-between">
              <div className="flex items-center gap-2 text-[13px] font-semibold text-[#F5F5F7]">
                <Sparkles className="h-4 w-4 text-[#FF8A00]" />
                <span>تنظیمات اختصاصی دستگاه</span>
              </div>
              <span className="rounded-full border border-[#FF8A00]/30 bg-[#FF8A00]/10 px-2.5 py-0.5 text-[10.5px] font-semibold text-[#FF8A00]">
                {stitchMeta.subtype}
              </span>
            </div>
            <div className="space-y-3">
              {stitchMeta.options.map((opt) => {
                const currentVal =
                  stitchValues[opt.id] ?? opt.defaultValue;
                if (opt.type === 'toggle') {
                  const checked = Boolean(currentVal);
                  return (
                    <div
                      key={opt.id}
                      className="flex items-center justify-between rounded-xl border border-white/[0.06] bg-[#0D0F12] px-3 py-2.5"
                    >
                      <span className="text-[12.5px] font-medium text-[#E3E2E7]">
                        {opt.label}
                      </span>
                      <button
                        type="button"
                        disabled={isDisconnected}
                        onClick={() =>
                          setStitchValues((prev) => ({
                            ...prev,
                            [opt.id]: !checked,
                          }))
                        }
                        aria-pressed={checked}
                        className={[
                          'relative h-6 w-11 rounded-full transition-colors disabled:opacity-40',
                          checked ? 'bg-[#FF8A00]' : 'bg-white/[0.14]',
                        ].join(' ')}
                      >
                        <span
                          className={[
                            'absolute top-0.5 h-5 w-5 rounded-full bg-white transition-transform',
                            checked ? 'left-0.5' : 'right-0.5',
                          ].join(' ')}
                        />
                      </button>
                    </div>
                  );
                }
                return (
                  <div key={opt.id} className="space-y-1.5">
                    <span className="text-[12px] font-medium text-[#9A9AA6]">
                      {opt.label}
                    </span>
                    <div className="flex flex-wrap gap-1.5">
                      {(opt.options ?? []).map((choice) => {
                        const active = currentVal === choice;
                        return (
                          <button
                            key={choice}
                            type="button"
                            disabled={isDisconnected}
                            onClick={() => {
                              setStitchValues((prev) => ({
                                ...prev,
                                [opt.id]: choice,
                              }));
                              if (
                                stitchMeta.subtype === 'curtain' &&
                                opt.id === 'presetPos'
                              ) {
                                const pctMatch = choice.match(/(\d+)/);
                                if (pctMatch) {
                                  const pos = Number(pctMatch[1]);
                                  onUpdate(device.id, {
                                    isOn: pos > 0,
                                    curtainPosition: pos,
                                    valueBadge: `${pos}%`,
                                    subtitle:
                                      pos > 0 ? `باز · ${pos}٪` : 'بسته · ۰٪',
                                  });
                                }
                              }
                            }}
                            className={[
                              'rounded-xl border px-3 py-1.5 text-[11.5px] font-semibold transition-colors disabled:opacity-40',
                              active
                                ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                                : 'border-white/[0.08] bg-[#0D0F12] text-[#9A9AA6]',
                            ].join(' ')}
                          >
                            {choice}
                          </button>
                        );
                      })}
                    </div>
                  </div>
                );
              })}
            </div>
          </section>
        )}

        {/* Auto-Off Timer (for switch & plug & lights) */}
        {(type === 'switch' ||
          type === 'plug' ||
          type === 'light' ||
          type === 'rgb_light') && (
          <section className="space-y-2.5 rounded-[22px] border border-white/[0.06] bg-[#141619] p-4">
            <div className="flex items-center gap-2 text-[13px] font-semibold text-[#F5F5F7]">
              <Timer className="h-4 w-4 text-[#FF8A00]" />
              <span>تایمر خاموشی خودکار</span>
            </div>
            <div className="grid grid-cols-4 gap-1.5">
              {TIMER_PRESETS.map((p) => {
                const active = (device.timerMinutes ?? null) === p.minutes;
                return (
                  <button
                    key={String(p.minutes)}
                    type="button"
                    disabled={isDisconnected}
                    onClick={() =>
                      onUpdate(device.id, { timerMinutes: p.minutes })
                    }
                    className={[
                      'rounded-xl border px-1 py-2 text-[11px] font-semibold transition-colors disabled:opacity-40',
                      active
                        ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                        : 'border-white/[0.08] bg-[#0D0F12] text-[#9A9AA6]',
                    ].join(' ')}
                  >
                    {p.label}
                  </button>
                );
              })}
            </div>
          </section>
        )}
      </main>
    </div>
  );
};
