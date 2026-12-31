export interface StitchDeviceOption {
  id: string;
  label: string;
  type: 'chip' | 'toggle';
  options?: string[];
  defaultValue: string | boolean;
}

export interface StitchDeviceMeta {
  subtype: string;
  primaryBadgeLabel: string;
  options: StitchDeviceOption[];
}

/**
 * Per-device Stitch control options extracted from `renderDeviceControlScreen`
 * in docs/stitch_app_ref/AvaPrototype.html.
 * Built in 5 clean batches of 10 devices (Batch 1..5).
 */
export const DEVICE_STITCH_CONFIG: Record<string, StitchDeviceMeta> = {
  // === Batch 1 (Devices 1–8 EXACT from c:\Users\Ilia\Downloads\app (1).html) ===
  wall_switch: {
    subtype: 'wall_switch',
    primaryBadgeLabel: 'حالت: آخرین وضعیت',
    options: [
      {
        id: 'powerLossMode',
        label: 'پس از قطع برق',
        type: 'chip',
        options: ['آخرین وضعیت', 'روشن', 'خاموش'],
        defaultValue: 'آخرین وضعیت',
      },
      {
        id: 'countdownMin',
        label: 'تایمر خاموشی',
        type: 'chip',
        options: ['غیرفعال', '۱۵ دقیقه', '۳۰ دقیقه', '۶۰ دقیقه'],
        defaultValue: '۱۵ دقیقه',
      },
      {
        id: 'nightLed',
        label: 'چراغ نشانگر شبانه (Night LED)',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'childLock',
        label: 'قفل کودک لمسی',
        type: 'toggle',
        defaultValue: false,
      },
    ],
  },
  light: {
    subtype: 'ceiling_light',
    primaryBadgeLabel: 'صحنه: مطالعه',
    options: [
      {
        id: 'scenePreset',
        label: 'صحنه‌های آماده (با دمای رنگ K)',
        type: 'chip',
        options: ['مطالعه', 'شب', 'سینما', 'طلوع'],
        defaultValue: 'مطالعه',
      },
      {
        id: 'powerLossMode',
        label: 'پس از قطع برق',
        type: 'chip',
        options: ['آخرین وضعیت', 'روشن', 'خاموش'],
        defaultValue: 'آخرین وضعیت',
      },
      {
        id: 'autoOffMin',
        label: 'خاموشی خودکار',
        type: 'chip',
        options: ['غیرفعال', '۱۵ دقیقه', '۳۰ دقیقه', '۶۰ دقیقه'],
        defaultValue: 'غیرفعال',
      },
    ],
  },
  lamp: {
    subtype: 'smart_lamp',
    primaryBadgeLabel: 'افکت: ثابت',
    options: [
      {
        id: 'effect',
        label: 'افکت نوری',
        type: 'chip',
        options: ['ثابت', 'شمع', 'تنفس', 'غروب'],
        defaultValue: 'ثابت',
      },
      {
        id: 'nightMode',
        label: 'حالت شب (Night Mode)',
        type: 'toggle',
        defaultValue: false,
      },
      {
        id: 'powerLossMode',
        label: 'پس از قطع برق',
        type: 'chip',
        options: ['آخرین وضعیت', 'روشن', 'خاموش'],
        defaultValue: 'آخرین وضعیت',
      },
    ],
  },
  led_strip: {
    subtype: 'led_strip',
    primaryBadgeLabel: 'افکت: رنگین‌کمان',
    options: [
      {
        id: 'effect',
        label: 'افکت پویا RGBWW',
        type: 'chip',
        options: ['رنگین‌کمان', 'ثابت', 'موج', 'تنفس'],
        defaultValue: 'رنگین‌کمان',
      },
      {
        id: 'effectSpeed',
        label: 'سرعت افکت',
        type: 'chip',
        options: ['۳۰٪', '۶۰٪', '۱۰۰٪'],
        defaultValue: '۶۰٪',
      },
      {
        id: 'musicSync',
        label: 'هماهنگی با موزیک (Music Sync)',
        type: 'toggle',
        defaultValue: false,
      },
      {
        id: 'powerLossMode',
        label: 'پس از قطع برق',
        type: 'chip',
        options: ['آخرین وضعیت', 'روشن', 'خاموش'],
        defaultValue: 'آخرین وضعیت',
      },
    ],
  },
  plug: {
    subtype: 'smart_plug',
    primaryBadgeLabel: 'حالت: آخرین وضعیت',
    options: [
      {
        id: 'powerLossMode',
        label: 'پس از قطع برق',
        type: 'chip',
        options: ['آخرین وضعیت', 'روشن', 'خاموش'],
        defaultValue: 'آخرین وضعیت',
      },
      {
        id: 'maxWatts',
        label: 'حد ایمنی توان (Overload)',
        type: 'chip',
        options: ['1500W', '2000W', '2500W'],
        defaultValue: '2500W',
      },
      {
        id: 'overloadProtect',
        label: 'محافظت اضافه‌بار خودکار',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'chargeGuard',
        label: 'محافظ شارژ باتری (Charge Guard)',
        type: 'toggle',
        defaultValue: false,
      },
    ],
  },
  breaker: {
    subtype: 'breaker',
    primaryBadgeLabel: 'حفاظت ولتاژ فعال',
    options: [
      {
        id: 'minVoltLimit',
        label: 'حداقل ولتاژ مجاز',
        type: 'chip',
        options: ['180V', '190V', '200V'],
        defaultValue: '190V',
      },
      {
        id: 'maxVoltLimit',
        label: 'حداکثر ولتاژ مجاز',
        type: 'chip',
        options: ['240V', '245V', '250V'],
        defaultValue: '245V',
      },
      {
        id: 'maxAmpLimit',
        label: 'حداکثر جریان مجاز',
        type: 'chip',
        options: ['16A', '25A', '32A'],
        defaultValue: '25A',
      },
      {
        id: 'autoReconnect',
        label: 'وصل مجدد خودکار پس از رفع خطا',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'accidentalLock',
        label: 'قفل جلوگیری از قطع تصادفی',
        type: 'toggle',
        defaultValue: false,
      },
    ],
  },
  curtain: {
    subtype: 'curtain',
    primaryBadgeLabel: 'موتور بی‌صدا · باز',
    options: [
      {
        id: 'presetPos',
        label: 'موقعیت‌های سریع پرده',
        type: 'chip',
        options: ['بسته ۰٪', 'نیمه‌باز ۵۰٪', 'آفتاب‌گیر ۷۵٪', 'باز ۱۰۰٪'],
        defaultValue: 'باز ۱۰۰٪',
      },
      {
        id: 'slatTilt',
        label: 'زاویه تیغه / نورگیر',
        type: 'chip',
        options: ['۰°', '۴۵°', '۹۰°'],
        defaultValue: '۴۵°',
      },
      {
        id: 'silentMode',
        label: 'حالت حرکت بی‌صدا (Silent Mode)',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'touchAndGo',
        label: 'کشیدن با دست (Touch & Go)',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'reverseDir',
        label: 'معکوس کردن جهت موتور',
        type: 'toggle',
        defaultValue: false,
      },
      {
        id: 'sunriseSchedule',
        label: 'باز شدن خودکار با طلوع آفتاب',
        type: 'toggle',
        defaultValue: false,
      },
      {
        id: 'sunsetSchedule',
        label: 'بسته شدن خودکار با غروب آفتاب',
        type: 'toggle',
        defaultValue: false,
      },
    ],
  },
  wireless_charger: {
    subtype: 'wireless_charger',
    primaryBadgeLabel: 'شارژ سریع فعال',
    options: [
      {
        id: 'fastCharge',
        label: 'شارژ سریع ۱۵ وات (Fast Charge)',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'nightLedOff',
        label: 'خاموش کردن LED در شب',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'autoCutoff',
        label: 'قطع خودکار هنگام شارژ کامل',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'notifyFull',
        label: 'اعلان تکمیل شارژ',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  climate: {
    subtype: 'ac',
    primaryBadgeLabel: 'سرمایش هوشمند',
    options: [
      {
        id: 'swingMode',
        label: 'چرخش باد (Swing)',
        type: 'chip',
        options: ['ثابت', 'عمودی', 'افقی', 'چهارجهته'],
        defaultValue: 'عمودی',
      },
      {
        id: 'ecoMode',
        label: 'حالت اقتصادی Eco',
        type: 'toggle',
        defaultValue: false,
      },
      {
        id: 'quietSleep',
        label: 'حالت خواب بی‌صدا',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  thermostat: {
    subtype: 'thermostat',
    primaryBadgeLabel: 'ترموستات مرکزی',
    options: [
      {
        id: 'sensorSource',
        label: 'مرجع دماسنجی',
        type: 'chip',
        options: ['داخلی', 'نشیمن', 'اتاق خواب', 'میانگین'],
        defaultValue: 'داخلی',
      },
      {
        id: 'openWindowDetect',
        label: 'تشخیص باز بودن پنجره',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'antiFreeze',
        label: 'محافظت ضد یخ‌زدگی',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },

  // === Batch 2 (Devices 11–20: Air, Security & Core Sensors) ===
  purifier: {
    subtype: 'purifier',
    primaryBadgeLabel: 'حالت: خودکار',
    options: [
      {
        id: 'mode',
        label: 'حالت تصفیه هوا',
        type: 'chip',
        options: ['خودکار', 'خواب', 'توربو', 'دستی'],
        defaultValue: 'خودکار',
      },
      {
        id: 'ionizer',
        label: 'یون‌ساز هوا (Ionizer)',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'filterAlert',
        label: 'یادآور تعویض فیلتر HEPA',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  dehumidifier: {
    subtype: 'dehumidifier',
    primaryBadgeLabel: 'هدف: ۴۵٪',
    options: [
      {
        id: 'targetHumidity',
        label: 'رطوبت هدف',
        type: 'chip',
        options: ['۴۰٪', '۴۵٪', '۵۰٪', '۵۵٪'],
        defaultValue: '۴۵٪',
      },
      {
        id: 'laundryMode',
        label: 'حالت خشک‌کن لباس (Laundry)',
        type: 'toggle',
        defaultValue: false,
      },
      {
        id: 'autoStopFull',
        label: 'توقف خودکار هنگام پر شدن مخزن',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  fan: {
    subtype: 'fan',
    primaryBadgeLabel: 'تهویه استاندارد',
    options: [
      {
        id: 'fanSpeed',
        label: 'سرعت تهویه',
        type: 'chip',
        options: ['کم', 'متوسط', 'زیاد', 'خودکار'],
        defaultValue: 'متوسط',
      },
      {
        id: 'circulation',
        label: 'گردش هوای پیوسته',
        type: 'toggle',
        defaultValue: false,
      },
      {
        id: 'humidityTrigger',
        label: 'روشن شدن خودکار با رطوبت بالا',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  lock: {
    subtype: 'door_lock',
    primaryBadgeLabel: 'قفل امن',
    options: [
      {
        id: 'autoLock',
        label: 'قفل خودکار پس از ۳۰ ثانیه',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'awayMode',
        label: 'حالت خروج از خانه (هشدار دستکاری)',
        type: 'toggle',
        defaultValue: false,
      },
      {
        id: 'voiceAlert',
        label: 'اعلان صوتی هنگام باز شدن',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  videocam: {
    subtype: 'camera',
    primaryBadgeLabel: '4K HDR • زنده',
    options: [
      {
        id: 'quality',
        label: 'کیفیت تصویر',
        type: 'chip',
        options: ['1080p', '2K', '4K HDR'],
        defaultValue: '4K HDR',
      },
      {
        id: 'privacyLens',
        label: 'حالت حریم خصوصی (بستن لنز)',
        type: 'toggle',
        defaultValue: false,
      },
      {
        id: 'nightVision',
        label: 'دید در شب رنگی',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'personDetect',
        label: 'تشخیص هوشمند انسان (AI)',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  security: {
    subtype: 'camera',
    primaryBadgeLabel: '4K HDR • زنده',
    options: [
      {
        id: 'quality',
        label: 'کیفیت تصویر',
        type: 'chip',
        options: ['1080p', '2K', '4K HDR'],
        defaultValue: '4K HDR',
      },
      {
        id: 'privacyLens',
        label: 'حالت حریم خصوصی (بستن لنز)',
        type: 'toggle',
        defaultValue: false,
      },
      {
        id: 'nightVision',
        label: 'دید در شب رنگی',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  intercom: {
    subtype: 'intercom',
    primaryBadgeLabel: 'آماده',
    options: [
      {
        id: 'chimeMode',
        label: 'زنگ آیفون',
        type: 'chip',
        options: ['کلاسیک', 'مدرن', 'بی‌صدا'],
        defaultValue: 'مدرن',
      },
      {
        id: 'autoSnapshot',
        label: 'ثبت تصویر خودکار هنگام زنگ',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'twoWayAudio',
        label: 'مکالمه دوطرفه با حذف نویز',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  sensor_door: {
    subtype: 'door_sensor',
    primaryBadgeLabel: 'پایش پیوسته',
    options: [
      {
        id: 'openAlert',
        label: 'اعلان فوری هنگام باز شدن',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'leftOpenTimer',
        label: 'هشدار باز ماندن بیش از',
        type: 'chip',
        options: ['۱ دقیقه', '۵ دقیقه', '۱۵ دقیقه'],
        defaultValue: '۵ دقیقه',
      },
    ],
  },
  motion_sensor_active: {
    subtype: 'motion_sensor',
    primaryBadgeLabel: 'پایش حرکت PIR',
    options: [
      {
        id: 'sensitivity',
        label: 'حساسیت تشخیص',
        type: 'chip',
        options: ['کم', 'متوسط', 'زیاد'],
        defaultValue: 'متوسط',
      },
      {
        id: 'petIgnore',
        label: 'نادیده گرفتن حیوان خانگی',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  mmwave: {
    subtype: 'mmwave_sensor',
    primaryBadgeLabel: 'پایش حضور دقیق',
    options: [
      {
        id: 'range',
        label: 'محدوده تشخیص (متر)',
        type: 'chip',
        options: ['۲m', '۴m', '۶m'],
        defaultValue: '۴m',
      },
      {
        id: 'staticPresence',
        label: 'تشخیص حضور ثابت (تنفس)',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  sensor: {
    subtype: 'temp_humidity',
    primaryBadgeLabel: 'گزارش زنده محیط',
    options: [
      {
        id: 'reportInterval',
        label: 'فاصله به‌روزرسانی',
        type: 'chip',
        options: ['۱ دقیقه', '۵ دقیقه', '۱۵ دقیقه'],
        defaultValue: '۵ دقیقه',
      },
      {
        id: 'comfortAlert',
        label: 'اعلان خروج از محدوده آسایش',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },

  // === Batch 3 (Devices 21–30: Safety, Access, Irrigation & Laundry/Fridge) ===
  water_drop: {
    subtype: 'water_leak',
    primaryBadgeLabel: 'پایش نشت آب',
    options: [
      {
        id: 'autoCloseValve',
        label: 'بستن خودکار شیر اصلی هنگام نشت',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'sirenLink',
        label: 'فعال‌سازی آژیر امنیتی',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  smoke_gas: {
    subtype: 'smoke_gas',
    primaryBadgeLabel: 'پایش دود و گاز CO',
    options: [
      {
        id: 'sensitivity',
        label: 'حساسیت تشخیص',
        type: 'chip',
        options: ['استاندارد', 'بالا'],
        defaultValue: 'بالا',
      },
      {
        id: 'autoExhaust',
        label: 'روشن کردن خودکار تهویه و قطع گاز',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  air_quality: {
    subtype: 'air_quality',
    primaryBadgeLabel: 'پایش CO2 و TVOC',
    options: [
      {
        id: 'autoPurifier',
        label: 'اجرای خودکار تصفیه هوا در PM>35',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'co2Threshold',
        label: 'آستانه هشدار CO2',
        type: 'chip',
        options: ['800 ppm', '1000 ppm', '1200 ppm'],
        defaultValue: '1000 ppm',
      },
    ],
  },
  siren: {
    subtype: 'siren',
    primaryBadgeLabel: 'آژیر امنیتی',
    options: [
      {
        id: 'alarmTone',
        label: 'نوع صدای آژیر',
        type: 'chip',
        options: ['امنیتی', 'آتش', 'هشدار ملایم'],
        defaultValue: 'امنیتی',
      },
      {
        id: 'strobeLight',
        label: 'چشمک‌زن هشدار LED',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  shutoff_valve: {
    subtype: 'shutoff_valve',
    primaryBadgeLabel: 'قطع خودکار نشت فعال',
    options: [
      {
        id: 'autoShutoff',
        label: 'قطع خودکار هنگام تشخیص نشت',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'weeklyTest',
        label: 'تست سلامت ماهانه شیر برقی',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  garage_door: {
    subtype: 'garage_door',
    primaryBadgeLabel: 'کنترل جک و پارکینگ',
    options: [
      {
        id: 'autoClose',
        label: 'بسته شدن خودکار پس از',
        type: 'chip',
        options: ['غیرفعال', '۵ دقیقه', '۱۰ دقیقه'],
        defaultValue: '۵ دقیقه',
      },
      {
        id: 'obstacleSensor',
        label: 'چشمی ایمنی تشخیص مانع',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  irrigation: {
    subtype: 'irrigation',
    primaryBadgeLabel: 'برنامه هفتگی',
    options: [
      {
        id: 'rainDelay',
        label: 'تاخیر خودکار هنگام بارندگی',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'zoneSelect',
        label: 'منطقه آبیاری',
        type: 'chip',
        options: ['همه', 'باغچه جلو', 'حیاط پشت', 'تراس'],
        defaultValue: 'همه',
      },
    ],
  },
  kitchen: {
    subtype: 'fridge',
    primaryBadgeLabel: 'حالت هوشمند AI Energy',
    options: [
      {
        id: 'aiEnergy',
        label: 'حالت هوشمند AI Energy',
        type: 'toggle',
        defaultValue: true,
      },
      {
        id: 'fridgeMode',
        label: 'حالت سرمایش',
        type: 'chip',
        options: ['استاندارد', 'سریع', 'سفر (Eco)'],
        defaultValue: 'استاندارد',
      },
      {
        id: 'doorOpenAlert',
        label: 'هشدار باز ماندن در یخچال',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },
  washer: {
    subtype: 'washer',
    primaryBadgeLabel: 'برنامه: کتان',
    options: [
      {
        id: 'program',
        label: 'برنامه شست‌وشو',
        type: 'chip',
        options: ['کتان', 'سریع ۱۵m', 'ظریف', 'بخارشوی'],
        defaultValue: 'کتان',
      },
      {
        id: 'spinSpeed',
        label: 'دور خشک‌کن',
        type: 'chip',
        options: ['800', '1000', '1200', '1400'],
        defaultValue: '1200',
      },
      {
        id: 'childLock',
        label: 'قفل کودک',
        type: 'toggle',
        defaultValue: false,
      },
    ],
  },
  dryer: {
    subtype: 'dryer',
    primaryBadgeLabel: 'برنامه: خودکار',
    options: [
      {
        id: 'program',
        label: 'برنامه خشک‌کن',
        type: 'chip',
        options: ['خودکار', 'کتان', 'ظریف', 'ضد چروک'],
        defaultValue: 'خودکار',
      },
      {
        id: 'antiCrease',
        label: 'چرخش ضد چروک پس از پایان',
        type: 'toggle',
        defaultValue: true,
      },
    ],
  },

  // === Batch 4 (Devices 31–40: Kitchen Appliances & Vacuums) ===
  dishwasher: {
    subtype: 'dishwasher',
    primaryBadgeLabel: 'برنامه: اقتصادی Eco',
    options: [
      { id: 'program', label: 'برنامه شست‌وشو', type: 'chip', options: ['Eco', 'خودکار', 'سریع', 'قدرتمند'], defaultValue: 'Eco' },
      { id: 'extraDry', label: 'خشک‌کن اضافی (Extra Dry)', type: 'toggle', defaultValue: true },
    ],
  },
  airdresser: {
    subtype: 'airdresser',
    primaryBadgeLabel: 'برنامه: بخاردهی',
    options: [
      { id: 'program', label: 'برنامه مراقبت لباس', type: 'chip', options: ['بخاردهی', 'ضدعفونی', 'خشک‌کن ملایم'], defaultValue: 'بخاردهی' },
      { id: 'deodorize', label: 'بوگیری هوشمند', type: 'toggle', defaultValue: true },
    ],
  },
  cooktop: {
    subtype: 'cooktop',
    primaryBadgeLabel: 'پایش ایمنی فعال',
    options: [
      { id: 'powerLevel', label: 'توان شعله فعال', type: 'chip', options: ['کم', 'متوسط', 'زیاد', 'Boost'], defaultValue: 'متوسط' },
      { id: 'childLock', label: 'قفل کودک و ایمنی لمسی', type: 'toggle', defaultValue: true },
      { id: 'residualHeat', label: 'هشدار سطح داغ', type: 'toggle', defaultValue: true },
    ],
  },
  oven: {
    subtype: 'oven',
    primaryBadgeLabel: 'حالت: کانوکشن',
    options: [
      { id: 'mode', label: 'حالت پخت', type: 'chip', options: ['کانوکشن', 'گریل', 'بالا/پایین', 'بخارپز'], defaultValue: 'کانوکشن' },
      { id: 'preheat', label: 'پیش‌گرمایش خودکار', type: 'toggle', defaultValue: true },
    ],
  },
  microwave: {
    subtype: 'microwave',
    primaryBadgeLabel: 'برنامه: گرم‌کردن',
    options: [
      { id: 'program', label: 'برنامه سریع', type: 'chip', options: ['گرم‌کردن', 'یخ‌زدایی', 'گریل', 'بخارپز'], defaultValue: 'گرم‌کردن' },
      { id: 'silentBeep', label: 'حالت بی‌صدای بوق پایان', type: 'toggle', defaultValue: false },
    ],
  },
  range_hood: {
    subtype: 'range_hood',
    primaryBadgeLabel: 'مکش هوشمند',
    options: [
      { id: 'speed', label: 'سرعت مکش', type: 'chip', options: ['کم', 'متوسط', 'توربو', 'خودکار'], defaultValue: 'خودکار' },
      { id: 'hoodLight', label: 'چراغ LED هود', type: 'toggle', defaultValue: true },
    ],
  },
  coffee_maker: {
    subtype: 'coffee_maker',
    primaryBadgeLabel: 'آماده دم‌آوری',
    options: [
      { id: 'drink', label: 'نوع نوشیدنی', type: 'chip', options: ['اسپرسو', 'آمریکانو', 'کاپوچینو', 'لاته'], defaultValue: 'اسپرسو' },
      { id: 'strength', label: 'غلظت', type: 'chip', options: ['ملایم', 'متوسط', 'قوی'], defaultValue: 'متوسط' },
      { id: 'autoClean', label: 'شست‌وشوی خودکار نازل', type: 'toggle', defaultValue: true },
    ],
  },
  water_purifier: {
    subtype: 'water_purifier',
    primaryBadgeLabel: 'فیلتر سالم',
    options: [
      { id: 'temp', label: 'دمای آب خروجی', type: 'chip', options: ['سرد', 'محیط', 'گرم', 'جوش'], defaultValue: 'محیط' },
      { id: 'uvSterilize', label: 'ضدعفونی UV خودکار', type: 'toggle', defaultValue: true },
    ],
  },
  robot_vacuum: {
    subtype: 'robot_vacuum',
    primaryBadgeLabel: 'حالت: جارو و تی',
    options: [
      { id: 'suction', label: 'قدرت مکش', type: 'chip', options: ['ساکت', 'استاندارد', 'قوی', 'توربو'], defaultValue: 'استاندارد' },
      { id: 'mopMode', label: 'تی‌کشی هوشمند هم‌زمان', type: 'toggle', defaultValue: true },
      { id: 'autoEmpty', label: 'تخلیه خودکار مخزن در داک', type: 'toggle', defaultValue: true },
    ],
  },
  stick_vacuum: {
    subtype: 'stick_vacuum',
    primaryBadgeLabel: 'شارژ روی پایه',
    options: [
      { id: 'powerMode', label: 'حالت مکش', type: 'chip', options: ['Eco', 'خودکار', 'Boost'], defaultValue: 'خودکار' },
      { id: 'batteryCare', label: 'محافظت عمر باتری در شارژ', type: 'toggle', defaultValue: true },
    ],
  },

  // === Batch 5 (Devices 41–50: Media, Wearables & Smart Hubs) ===
  tv: {
    subtype: 'tv',
    primaryBadgeLabel: '4K HDR • زنده',
    options: [
      { id: 'pictureMode', label: 'حالت تصویر', type: 'chip', options: ['سینما', 'استاندارد', 'ورزشی', 'گیم'], defaultValue: 'سینما' },
      { id: 'ambilight', label: 'هماهنگی نور پس‌زمینه', type: 'toggle', defaultValue: true },
    ],
  },
  soundbar: {
    subtype: 'soundbar',
    primaryBadgeLabel: 'Dolby Atmos',
    options: [
      { id: 'eqMode', label: 'اکولایزر صدا', type: 'chip', options: ['فیلم', 'موسیقی', 'دیالوگ', 'شب'], defaultValue: 'فیلم' },
      { id: 'bassBoost', label: 'تقویت باس (Subwoofer)', type: 'toggle', defaultValue: true },
    ],
  },
  speaker: {
    subtype: 'speaker',
    primaryBadgeLabel: 'آماده پخش',
    options: [
      { id: 'audioGroup', label: 'گروه پخش صوتی', type: 'chip', options: ['تکی', 'طبقه اول', 'کل خانه'], defaultValue: 'تکی' },
      { id: 'micMute', label: 'قطع میکروفون دستیار', type: 'toggle', defaultValue: false },
    ],
  },
  audio: {
    subtype: 'speaker',
    primaryBadgeLabel: 'آماده پخش',
    options: [
      { id: 'audioGroup', label: 'گروه پخش صوتی', type: 'chip', options: ['تکی', 'طبقه اول', 'کل خانه'], defaultValue: 'تکی' },
      { id: 'micMute', label: 'قطع میکروفون دستیار', type: 'toggle', defaultValue: false },
    ],
  },
  projector: {
    subtype: 'projector',
    primaryBadgeLabel: 'حالت سینمایی',
    options: [
      { id: 'ecoLamp', label: 'حالت اقتصادی لامپ', type: 'toggle', defaultValue: false },
      { id: 'autoKeystone', label: 'تنظیم خودکار تصویر (Keystone)', type: 'toggle', defaultValue: true },
    ],
  },
  monitor: {
    subtype: 'monitor',
    primaryBadgeLabel: 'HDR آماده',
    options: [
      { id: 'displayMode', label: 'پروفایل رنگ', type: 'chip', options: ['sRGB', 'مطالعه', 'گیم', 'کدنویسی'], defaultValue: 'کدنویسی' },
      { id: 'eyeCare', label: 'فیلتر نور آبی شبانه', type: 'toggle', defaultValue: true },
    ],
  },
  wearable: {
    subtype: 'smart_watch',
    primaryBadgeLabel: 'همگام با آوا',
    options: [
      { id: 'healthSync', label: 'همگام‌سازی ضربان و خواب', type: 'toggle', defaultValue: true },
      { id: 'findAlert', label: 'اعلان لرزشی ردیابی', type: 'toggle', defaultValue: true },
    ],
  },
  smart_watch: {
    subtype: 'smart_watch',
    primaryBadgeLabel: 'همگام با آوا',
    options: [
      { id: 'healthSync', label: 'همگام‌سازی ضربان و خواب', type: 'toggle', defaultValue: true },
      { id: 'findAlert', label: 'اعلان لرزشی ردیابی', type: 'toggle', defaultValue: true },
    ],
  },
  smart_ring: {
    subtype: 'smart_ring',
    primaryBadgeLabel: 'پایش خواب و استرس',
    options: [
      { id: 'sleepSync', label: 'اجرای خودکار سناریو خواب با حلقه', type: 'toggle', defaultValue: true },
      { id: 'airplaneMode', label: 'حالت کم‌مصرف شبانه', type: 'toggle', defaultValue: false },
    ],
  },
  tracker_tag: {
    subtype: 'tracker_tag',
    primaryBadgeLabel: 'در محدوده خانه',
    options: [
      { id: 'leftBehindAlert', label: 'هشدار جا ماندن از منزل', type: 'toggle', defaultValue: true },
      { id: 'lostMode', label: 'حالت گمشده (پایش گسترده)', type: 'toggle', defaultValue: false },
    ],
  },
  smart_hub: {
    subtype: 'smart_hub',
    primaryBadgeLabel: 'Zigbee / Thread آنلاین',
    options: [
      { id: 'pairingMode', label: 'حالت جفت‌سازی دستگاه جدید', type: 'toggle', defaultValue: false },
      { id: 'localBackup', label: 'پشتیبان‌گیری خودکار شبانه', type: 'toggle', defaultValue: true },
    ],
  },
  touch_panel: {
    subtype: 'touch_panel',
    primaryBadgeLabel: 'پنل دیواری آنلاین',
    options: [
      { id: 'autoBrightness', label: 'روشنایی خودکار نمایشگر', type: 'toggle', defaultValue: true },
      { id: 'screensaver', label: 'محافظ صفحه ساعت و دما', type: 'toggle', defaultValue: true },
    ],
  },
};
