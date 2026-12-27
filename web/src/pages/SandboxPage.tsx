import React, { useState } from 'react';
import {
  LampCeiling,
  Thermometer,
  WifiOff,
  SlidersHorizontal,
  Clock,
  Layers,
} from 'lucide-react';
import {
  BentoDeviceCard,
  Tactile3DSlider,
  WheelTimePicker,
  BottomSheet,
} from '../components/ui';

export const SandboxPage: React.FC = () => {
  const [lampOn, setLampOn] = useState(true);
  const [wideLightOn, setWideLightOn] = useState(false);
  const [brightness, setBrightness] = useState(68);
  const [hour, setHour] = useState(0);
  const [minute, setMinute] = useState(30);
  const [sheetOpen, setSheetOpen] = useState(false);
  const [sheetDevice, setSheetDevice] = useState('چراغ سقفی نشیمن');

  const openDetails = (name: string) => {
    setSheetDevice(name);
    setSheetOpen(true);
  };

  return (
    <div
      dir="rtl"
      className="min-h-screen bg-[#0D0F12] text-[#F5F5F7] px-4 py-6 pb-16"
    >
      <div className="mx-auto max-w-[440px] space-y-7">
        {/* Header */}
        <header className="flex items-center justify-between border-b border-white/[0.08] pb-4">
          <div>
            <span className="text-[11px] font-semibold text-[#FF8A00]">
              فاز ۰ — پیش‌نمایش هسته رابط کاربری
            </span>
            <h1 className="mt-0.5 text-[22px] font-bold">آوا — Sandbox</h1>
          </div>
          <button
            type="button"
            onClick={() => openDetails('آزمایش مودال شیشه‌ای')}
            className="inline-flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-[#141619] px-3 py-1.5 text-[12px] font-medium text-[#F5F5F7] hover:border-[#FF8A00]/40"
          >
            <Layers className="h-3.5 w-3.5 text-[#FF8A00]" />
            <span>باز کردن Sheet</span>
          </button>
        </header>

        {/* 1. BentoDeviceCard states */}
        <section className="space-y-3">
          <div className="flex items-center justify-between">
            <h2 className="text-[15px] font-semibold">
              ۱. BentoDeviceCard (روشن / خاموش / همیشه روشن / قطع)
            </h2>
          </div>

          <div className="ava-bento-grid">
            {/* Switchable ON */}
            <BentoDeviceCard
              title="چراغ سقفی"
              subtitle={lampOn ? `روشن · ${brightness}%` : 'خاموش'}
              mode="switchable"
              size="1x1"
              isOn={lampOn}
              valueBadge={lampOn ? `${brightness}%` : undefined}
              icon={<LampCeiling className="h-5 w-5" />}
              onToggle={() => setLampOn((v) => !v)}
              onOpenDetails={() => openDetails('چراغ سقفی نشیمن')}
            />

            {/* Always-On Sensor */}
            <BentoDeviceCard
              title="دمای پذیرایی"
              subtitle="همیشه روشن"
              mode="alwaysOn"
              size="1x1"
              valueBadge="23.5°"
              icon={<Thermometer className="h-5 w-5 text-[#38BDF8]" />}
              onOpenDetails={() => openDetails('سنسور دما و رطوبت')}
            />

            {/* Compact 2x1 Switchable OFF/ON */}
            <BentoDeviceCard
              title="نورپردازی خطی آشپزخانه"
              subtitle={wideLightOn ? 'روشن · گرم' : 'خاموش · لمس آیکون'}
              mode="switchable"
              size="2x1"
              isOn={wideLightOn}
              valueBadge={wideLightOn ? 'روشن' : 'خاموش'}
              icon={<LampCeiling className="h-5 w-5" />}
              onToggle={() => setWideLightOn((v) => !v)}
              onOpenDetails={() => openDetails('نورپردازی خطی آشپزخانه')}
            />

            {/* Universal Disconnected State (`قطع`) */}
            <BentoDeviceCard
              title="کلید هوشمند اتاق خواب"
              subtitle="عدم اتصال"
              mode="switchable"
              size="2x1"
              disconnected
              icon={<WifiOff className="h-5 w-5 text-[#F87171]" />}
              onOpenDetails={() => openDetails('کلید هوشمند اتاق خواب')}
            />
          </div>
        </section>

        {/* 2. Tactile3DSlider */}
        <section className="space-y-3 rounded-[20px] bg-[#141619] border border-white/[0.08] p-4">
          <div className="flex items-center gap-2 text-[14px] font-semibold">
            <SlidersHorizontal className="h-4 w-4 text-[#FF8A00]" />
            <span>۲. Tactile3DSlider</span>
          </div>
          <Tactile3DSlider
            label="شدت روشنایی"
            value={brightness}
            min={0}
            max={100}
            unit="%"
            onChange={setBrightness}
          />
          <Tactile3DSlider
            label="حالت قطع (غیرفعال)"
            value={40}
            min={0}
            max={100}
            unit="%"
            disabled
            onChange={() => {}}
          />
        </section>

        {/* 3. WheelTimePicker */}
        <section className="space-y-3">
          <div className="flex items-center justify-between text-[14px] font-semibold">
            <span className="inline-flex items-center gap-2">
              <Clock className="h-4 w-4 text-[#FF8A00]" />
              ۳. WheelTimePicker
            </span>
            <span className="tabular-nums text-[13px] text-[#FF8A00]">
              {String(hour).padStart(2, '0')}:{String(minute).padStart(2, '0')}
            </span>
          </div>
          <WheelTimePicker
            hour={hour}
            minute={minute}
            onChange={(h, m) => {
              setHour(h);
              setMinute(m);
            }}
          />
        </section>

        {/* 4. BottomSheet */}
        <BottomSheet
          open={sheetOpen}
          title={sheetDevice}
          subtitle="نمونه مودال BottomSheet با پس‌زمینه بلور"
          onClose={() => setSheetOpen(false)}
        >
          <div className="space-y-4">
            <Tactile3DSlider
              label="تنظیم شدت داخل مودال"
              value={brightness}
              onChange={setBrightness}
            />
            <WheelTimePicker
              hour={hour}
              minute={minute}
              onChange={(h, m) => {
                setHour(h);
                setMinute(m);
              }}
            />
            <button
              type="button"
              onClick={() => setSheetOpen(false)}
              className="w-full rounded-[14px] bg-[#FF8A00] py-3 text-[14px] font-bold text-black transition-transform active:scale-[0.98]"
            >
              تأیید و بستن
            </button>
          </div>
        </BottomSheet>
      </div>
    </div>
  );
};
