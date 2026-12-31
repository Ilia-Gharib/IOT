# AVA Flutter In-Place UI/UX Upgrade Plan (`v2.0.15` → `v3.0`)

> **Senior Architecture Edition — Balanced for Gemini Helium (Medium)**
> Foundation work (icons, theme, 4 base widgets) is grouped into **1 fast phase**, while the **50 real devices** are cleanly split into **small 3–5 device batches** so every single device gets a rich, custom, bug-free detail screen without rushing or overflowing context.

---

## Golden Rules (Read in EVERY Phase)

1. **In-Place Upgrade Only:** Upgrade `mobile/` (`ava_mobile`, currently `v2.0.15+15`). **DO NOT** create a new Flutter app.
2. **Preserve 100% of Existing Logic:** Never delete or break `mobile/lib/models/*` or `mobile/lib/services/*`:
   - `api_service.dart`, `connection_service.dart`, `gemini_live_service.dart`
   - `native_audio_bridge.dart`, `native_network_bridge.dart`
   - `storage_service.dart`, `unified_audio_service.dart`
   - `auth_user.dart`, `connection_mode.dart`, `process_audio_response.dart`
3. **Design Source of Truth:** `DESIGN.md` + Stitch project `projects/7827848123217465992` (`screens/ava-smart-building/AvaPrototype-copy-0bf385.html`) + `web/src/data/mockData.ts` (for exact Persian names, device IDs, and 7 rooms).
   - BG: `#0D0F12` | Surface: `#141619` | Elevated: `#1B1E23` | Dim: `#0A0B0E`
   - Active: `#FF8A00` → `#FF6B00` | Cyan: `#38BDF8` | Green: `#34D399` | Red: `#F87171`
   - Text: `#F5F5F7` / `#9A9AA6` / `#646973` | Border: `rgba(255,255,255,0.08)`
   - Strict **Persian RTL** + **`Vazirmatn`** + **`FontFeature.tabularFigures()`** on all numbers.
4. **Universal Device States:**
   - `switchable`: Apple Split Hit-Zone (icon toggles ON/OFF with 550ms radial orange fill; body opens detail page).
   - `alwaysOn`: No OFF toggle or dimming; tap anywhere opens detail page.
   - `disconnected` (`قطع`): Muted border + `Icons.link_off_rounded` badge + Persian label `قطع`.
5. **Minimal Reads & Verification:** Read only the files listed in each phase. Never dump full `APP.html` / `avaEngine.js` into context. Always end with `flutter analyze` and check off `[x]` below.

---

## Inventory Check (50 Devices Total across 7 Rooms)
- روشنایی، پرده و برق (`lighting-curtain-power`): **8**
- سرمایش، گرمایش و تهویه (`climate-hvac`): **5**
- امنیت و دسترسی (`security-access`): **7**
- سنسورهای هوشمند (`smart-sensors`): **9** (all `alwaysOn`)
- صوتی و نمایشگرها (`audio-media`): **5**
- پوشیدنی‌ها (`wearables`): **3** (all `alwaysOn`)
- لوازم خانگی و آشپزخانه (`appliances-kitchen`): **13**

---

## Phase Roadmap (19 Balanced Phases)

### A. Foundation & Shell (3 Phases)

#### Phase 01 — Assets, Theme, `Vazirmatn`, Model & Core UI Primitives
- [x] **Status:** Done
- **Goal:** Complete the entire foundation in one clean pass (no wasted separate chats).
- **Read First:** `DESIGN.md`, `mobile/pubspec.yaml`, `mobile/lib/main.dart`
- **Tasks:**
  1. Extract `AVA5945-main/public/assets/images/*` and `AVA5945-main/public/assets/aistudio/*` from `C:\Users\Ilia\Downloads\AVA5945-main.zip` into `mobile/assets/` and register in `pubspec.yaml` (do **not** copy `APP.html` into assets).
  2. Create `mobile/lib/data/device_icon_map.dart` (maps every `iconKey` to ON/OFF asset paths with safe icon fallback).
  3. Bundle `Vazirmatn` font weights (400–800) in `mobile/assets/fonts/` (offline-first).
  4. Create `mobile/lib/theme/ava_colors.dart` & `mobile/lib/theme/ava_theme.dart`; update **only** `theme:` in `mobile/lib/main.dart`.
  5. Create `mobile/lib/models/smart_device.dart` (`DeviceMode`, `DeviceConnection`, `DeviceCategory`, `DeviceSpan`, `SmartDevice`, `SmartRoom`, `SceneItem`, `AutomationRule`).
  6. Create 5 core widgets in `mobile/lib/widgets/ava/`:
     - `ava_icon_box.dart` (42×42 / 44×44, `#141619`, radius 12, border 8% white)
     - `bento_device_card.dart` (Switchable 550ms radial orange fill + Apple Split Hit-Zone, AlwaysOn, `قطع` Disconnected badge, max 2 lines on wide cards)
     - `ava_bottom_sheet.dart` (`#141619`, top radius 24, drag handle, backdrop blur)
     - `tactile_3d_slider.dart` (38px concave pill track, 30px knob, shimmer chevrons, haptic tick)
     - `wheel_time_picker.dart` (2-col hour/min scroll wheel, `tabularFigures`, quick chips)
- **Verify:** `cd mobile; flutter pub get; flutter analyze`

#### Phase 02 — Upgrade Login Screen & Mandatory App Lock Screen (PIN + Biometrics)
- [x] **Status:** Done
- **Goal:** Redesign `login_screen.dart` in-place (preserving 100% of real auth/connection logic) + add Android-Keystore-backed PIN/Biometric lock.
- **Read First:** `mobile/lib/screens/login_screen.dart`, `mobile/lib/main.dart`, `mobile/lib/services/storage_service.dart`
- **Tasks:**
  1. Add `flutter_secure_storage` and `local_auth` to `mobile/pubspec.yaml` (`flutter pub get`).
  2. Restyle `login_screen.dart` `build()` only (Obsidian bg, ambient glow, RTL glass inputs, orange CTA, server settings in `AvaBottomSheet`, restyled `ConnectionBadge`). Preserve every `ApiService`/`ConnectionService`/`StorageService` call.
  3. Create `mobile/lib/services/security_lock_service.dart` (hashed PIN in Keystore, safe biometric prompt with PIN fallback, failed-attempt cooldown, sensitive-action auth helper for doors/garage).
  4. Create `mobile/lib/screens/app_lock_screen.dart` (Setup + Unlock modes, numpad, animated dots, shake error, biometric button) and wire into `main.dart` **only when PIN is enabled**.
- **Verify:** `cd mobile; flutter analyze`

#### Phase 03 — App Shell, Header, Filters, Glass Footer & Home Tab (7 Rooms / 50 Cards)
- [x] **Status:** Done
- **Goal:** Upgrade `main_screen.dart` into the multi-tab shell and build the full Home Bento dashboard with all 50 device slots and room management.
- **Read First:** `mobile/lib/screens/main_screen.dart`, `web/src/data/mockData.ts`, `mobile/lib/widgets/ava/bento_device_card.dart`
- **Tasks:**
  1. Create `mobile/lib/data/device_catalog.dart` containing all **7 exact rooms**, **6 scenes**, and **all 50 devices** with exact IDs, Persian names, `roomId`, `mode`, `iconKey`, `span`, and default state from `web/src/data/mockData.ts`.
  2. Create shell widgets in `mobile/lib/widgets/ava/`:
     - `ava_header.dart` (greeting/house name, restyled `ConnectionBadge`, search/add, profile button)
     - `category_filter_bar.dart` (horizontal RTL chips: همه، دما، روشنایی، امنیت، سنسورها، رسانه، آشپزخانه، پوشیدنی‌ها)
     - `ava_bottom_nav.dart` (fixed glass footer: خانه / اتومیشن / آوا لایو orb / تنظیمات)
  3. Create `mobile/lib/screens/home_dashboard_tab.dart`:
     - Room switcher pills + `⋯` management sheet (rename, delete, reorder) + `+ اتاق جدید`.
     - Responsive Bento Grid respecting spans (`1x1`, `2x1`, `1x2`, `2x2`), instant Apple Split Hit-Zone toggle, drag-to-reorder persisted in `SharedPreferences`.
  4. Create skeleton `mobile/lib/screens/devices/device_detail_router.dart` (dispatches taps on card body to device sheets added in Phases 04–15).
  5. Update `main_screen.dart` to host tabs via `IndexedStack` (keeping all existing backend/voice service instances alive).
- **Verify:** `cd mobile; flutter analyze`

---

### B. All 50 Device Detail Screens (12 Surgical Batches: 3–5 Devices Each)

> Reference design behavior for each batch from `web/src/data/deviceStitchConfig.ts` (read only the matching device entries!) and Stitch `projects/7827848123217465992`. Put screens under `mobile/lib/screens/devices/`.

#### Phase 04 — Lighting (4 Devices)
- [x] **Status:** Done
- **Devices:**
  1. `lcp-switch` — کلید ۴ پل (4 independent gang toggles, rename gangs, master off, timer)
  2. `lcp-chandelier` — لوستر سقفی (brightness `Tactile3DSlider`, warm/neutral/cool Kelvin chips, timer)
  3. `lcp-lamp` — آباژور هوشمند (brightness slider, bedtime dim/wake fade, color temp, timer)
  4. `lcp-led-strip` — ریسه LED (brightness slider, RGB color wheel/swatches, effect presets, timer)
- **File:** `mobile/lib/screens/devices/lighting_detail_sheet.dart` + wire in `device_detail_router.dart`.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

#### Phase 05 — Curtain & Power (4 Devices)
- [x] **Status:** Done
- **Devices:**
  1. `lcp-curtain` — پرده برقی (position `Tactile3DSlider` 0–100%, animated drape visual, Open / Stop / Close, schedule)
  2. `lcp-plug` — پریز هوشمند (live Watt/Voltage/Current telemetry, daily kWh bar, auto-off `WheelTimePicker`)
  3. `lcp-breaker` — فیوز هوشمند (load Watts, over-current alert status, **confirmation dialog** before trip/cut, energy summary)
  4. `lcp-charger` — شارژر بی‌سیم (charging status, coil wattage, thermal status, fast/night mode toggle)
- **File:** `mobile/lib/screens/devices/curtain_power_detail_sheet.dart` + wire in `device_detail_router.dart`.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

#### Phase 06 — Climate & HVAC (5 Devices)
- [x] **Status:** Done
- **Devices:**
  1. `hvac-split` — اسپلیت سالن (hero target temp, `+/-` & slider, Cool/Heat/Dry/Fan/Auto modes, fan speed, swing, timer)
  2. `hvac-thermostat` — ترموستات مرکزی (dial/slider, current vs target, **persistent presets** + `+ حالت جدید` modal)
  3. `hvac-fan` — فن تهویه هوا (speed levels 1–4, boost mode, humidity auto-trigger, timer)
  4. `hvac-purifier` — تصفیه هوا (PM2.5 readout, filter life %, Auto/Sleep/Turbo modes, child lock)
  5. `hvac-dehumidifier` — رطوبت‌گیر (target humidity slider, tank level %, continuous/auto mode)
- **File:** `mobile/lib/screens/devices/climate_detail_sheet.dart` + wire in `device_detail_router.dart`.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

#### Phase 07 — Critical Access & Security (4 Devices)
- [x] **Status:** Done
- **Devices (ALL sensitive actions gated by `SecurityLockService` when enabled!):**
  1. `sec-lock` — قفل هوشمند ورودی (locked/unlocked hero, **biometric/PIN gate on unlock**, auto-lock timer, battery %, recent unlock log)
  2. `sec-garage` — در پارکینگ (Open/Stop/Close position, **biometric/PIN gate on open**, obstacle status, auto-close timer)
  3. `sec-siren` — آژیر امنیتی (arm/disarm, volume slider, siren pattern chips, **confirm dialog before test trigger**)
  4. `sec-valve` — شیر قطع‌کن آب (flow readout, pressure, **confirm dialog before shutoff**, auto-shutoff on leak toggle)
- **File:** `mobile/lib/screens/devices/security_access_detail_sheet.dart` + wire in `device_detail_router.dart`.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

#### Phase 08 — Cameras, Intercom & Irrigation (3 Devices)
- [x] **Status:** Done
- **Devices:**
  1. `sec-cam` — دوربین حیاط (preview frame `camera_preview.jpg`, Live/HD badges, snapshot/record/audio/PTZ pad, motion sensitivity)
  2. `sec-intercom` — آیفون تصویری (live preview frame, Talk/Mute/Snapshot buttons, **gated door-release button**, call history)
  3. `sec-irrigation` — آبیاری هوشمند باغچه (manual run duration, moisture threshold, **full weekly scheduler** `ش`–`ج` + `WheelTimePicker` start times)
- **File:** `mobile/lib/screens/devices/camera_irrigation_detail_sheet.dart` + wire in `device_detail_router.dart`.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

#### Phase 09 — Environmental & Safety Sensors (`Always-On`, 5 Devices)
- [x] **Status:** Done
- **Devices (NO OFF toggle! Build reusable lightweight `CustomPainter` 24h chart widget first):**
  1. `living-temp` — سنسور دما و رطوبت (temp + humidity hero, comfort zone badge, 24h dual chart, battery)
  2. `sns-air` — سنسور کیفیت هوا (AQI score ring, PM2.5 / CO₂ / TVOC tiles, 24h chart)
  3. `sns-smoke` — سنسور دود و گاز (safe/alert banner, ppm readouts, silence/test button, battery)
  4. `sns-water` — سنسور نشت آب (dry/leak alert banner, linked shutoff valve shortcut, battery)
  5. `sns-door` — سنسور در و پنجره (open/closed timeline log, chime toggle, battery)
- **Files:** `mobile/lib/widgets/ava/sparkline_24h_chart.dart`, `mobile/lib/screens/devices/env_sensor_detail_sheet.dart` + wire in router.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/ lib/widgets/ava/sparkline_24h_chart.dart`

#### Phase 10 — Presence, Motion, Hub & Wall Panel (`Always-On`, 4 Devices)
- [x] **Status:** Done
- **Devices (NO OFF toggle!):**
  1. `sns-mmwave` — سنسور حضور mmWave (zone occupancy status, sensitivity slider, hold timeout, 24h chart)
  2. `sns-pir` — سنسور حرکت (PIR) (last motion timestamp, lux level, event log, battery)
  3. `sns-hub` — هاب مرکزی آوا (uptime, Zigbee/Matter/Wi-Fi node count, CPU/RAM bars, firmware info, safe restart button)
  4. `sns-touch-panel` — تاچ پنل دیواری (screen brightness slider, wake-on-approach toggle, active floor/theme selector, online status)
- **File:** `mobile/lib/screens/devices/system_sensor_detail_sheet.dart` + wire in router.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

#### Phase 11 — Audio & Displays (5 Devices)
- [x] **Status:** Done
- **Devices:**
  1. `med-tv` — تلویزیون پذیرایی (volume `Tactile3DSlider`, mute, HDMI/Input chips, D-pad remote, sleep timer)
  2. `med-soundbar` — ساندبار (volume slider, EQ presets: Movie/Music/Voice/Night, bass/treble sliders, source selector)
  3. `med-speaker` — اسپیکر هوشمند (now-playing card, play/pause/skip, volume slider, multi-room group toggle)
  4. `med-projector` — پروژکتور سینمایی (source input, focus/keystone adjustments, lamp hours, Eco/Cinema mode, cooldown status)
  5. `med-monitor` — مانیتور میز کار (brightness & contrast sliders, Eye-Care/HDR/sRGB modes, input source)
- **File:** `mobile/lib/screens/devices/media_detail_sheet.dart` + wire in router.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

#### Phase 12 — Wearables (`Always-On`, 3 Devices)
- [x] **Status:** Done
- **Devices (NO OFF toggle!):**
  1. `bed-watch` — ساعت هوشمند (battery %, heart rate, sleep score, presence status, step count, 24h trend)
  2. `med-ring` — حلقه هوشمند (battery %, sleep stage summary, readiness score, skin temp delta, SpO₂)
  3. `med-tag` — تگ ردیاب کلید (battery %, signal strength / distance meter, last seen room & time, **Ring Tag** button)
- **File:** `mobile/lib/screens/devices/wearable_detail_sheet.dart` + wire in router.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

#### Phase 13 — Kitchen Cooking Appliances (5 Devices)
- [x] **Status:** Done
- **Devices:**
  1. `app-coffee` — قهوه‌ساز هوشمند (drink selector: Espresso/Latte/Cappuccino/Americano, strength slider, water/bean level, scheduled brew)
  2. `app-cooktop` — اجاق گاز القایی (4 zone power sliders, child lock, residual heat warning, timer)
  3. `app-oven` — فر برقی (temp slider, bake/grill/fan modes, preheat indicator, `WheelTimePicker` cook timer)
  4. `app-microwave` — مایکروویو (power level %, quick presets +30s/Defrost/Reheat, timer, door status)
  5. `app-hood` — هود آشپزخانه (fan speed 1–4 + boost, built-in light toggle, filter clean reminder, auto-delay off)
- **File:** `mobile/lib/screens/devices/kitchen_cooking_detail_sheet.dart` + wire in router.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

#### Phase 14 — Laundry & Dish Care Appliances (4 Devices)
- [x] **Status:** Done
- **Devices:**
  1. `app-washer` — لباسشویی (remaining time hero, cycle selector, temp/spin chips, delay start `WheelTimePicker`, child lock)
  2. `app-dryer` — خشک‌کن لباس (dryness level, cycle presets, anti-crease toggle, lint filter status, timer)
  3. `app-dishwasher` — ظرفشویی (Eco/Intensive/Quick/Glass modes, remaining time, salt/rinse-aid status, delay start)
  4. `app-airdresser` — مراقبت لباس (steam refresh/sanitize/deodorize modes, delicate toggle, cycle timer, water tank status)
- **File:** `mobile/lib/screens/devices/laundry_detail_sheet.dart` + wire in router.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

#### Phase 15 — Kitchen Cooling, Water & Vacuums (4 Devices)
- [x] **Status:** Done
- **Devices:**
  1. `kitchen-fridge` — یخچال و فریزر (`alwaysOn`, fridge/freezer temp sliders, Super Cool/Freeze, door-ajar alert, water filter life)
  2. `app-purifier` — تصفیه آب (`alwaysOn`, TDS ppm readout, filter stages health %, daily liters, leak status)
  3. `app-robot` — جارو رباتیک (battery %, suction/mop sliders, Start/Pause/Dock buttons, room checkboxes, clean area log)
  4. `app-stick` — جارو شارژی (`alwaysOn`, battery %, charging dock status, brush health, last session stats)
- **File:** `mobile/lib/screens/devices/home_care_detail_sheet.dart` + wire in router.
- **Verify:** `cd mobile; flutter analyze lib/screens/devices/`

---

### C. Automation, Settings, Voice, Backend & Release (4 Phases)

#### Phase 16 — Automation Tab, Profile & Upgraded Settings Screen
- [x] **Status:** Done
- **Goal:** Build Automation tab (`6 scenes` + `4 initial rules` + `+ سناریو جدید`) and redesign `settings_screen.dart` keeping 100% of server/ping/admin logic.
- **Read First:** `mobile/lib/screens/settings_screen.dart`, `mobile/lib/widgets/ping_test_panel.dart`, `mobile/lib/screens/admin_webview_screen.dart`
- **Tasks:**
  1. Create `mobile/lib/screens/automation_screen.dart` (scenes carousel, automation rules toggles, `+ سناریو جدید` builder sheet).
  2. Redesign `settings_screen.dart` (Profile header + logout, Security/PIN/Biometrics controls, Server/Connection settings + restyled `ping_test_panel.dart`, Voice/AVA settings, Admin panel link, About `v3.0.0`).
  3. Restyle `admin_webview_screen.dart` AppBar to match `#0D0F12`.
- **Verify:** `cd mobile; flutter analyze`

#### Phase 17 — AVA Live Voice Chat Screen (Ultra-Low Latency UI)
- [x] **Status:** Done
- **Goal:** Build full-screen **AVA Live** wired straight into existing `GeminiLiveService`, `UnifiedAudioService`, and `NativeAudioBridge` (zero extra latency hops).
- **Read First:** `mobile/lib/services/gemini_live_service.dart`, `mobile/lib/services/unified_audio_service.dart`, `mobile/lib/services/native_audio_bridge.dart`, `mobile/lib/widgets/live_aura_wave.dart`
- **Tasks:**
  1. Upgrade `live_aura_wave.dart` (Obsidian + Orange/Cyan pulsing aura driven by live audio amplitude).
  2. Create `mobile/lib/screens/ava_live_screen.dart` (state pill, live transcript, **instant tool-call action pills** showing command execution before TTS finishes, mute/PTT/continuous/text fallback controls).
  3. Wire AVA Live orb in `ava_bottom_nav.dart` to open this screen smoothly.
- **Verify:** `cd mobile; flutter analyze lib/screens/ava_live_screen.dart lib/widgets/live_aura_wave.dart`

#### Phase 18 — Real Backend / Home Assistant State Wiring & `قطع` Handling
- [x] **Status:** Done
- **Goal:** Centralize state in `DeviceStateController` connected to real `ApiService` / `ConnectionService`.
- **Read First:** `mobile/lib/services/api_service.dart`, `mobile/lib/services/connection_service.dart`, `mobile/lib/screens/home_dashboard_tab.dart`
- **Tasks:**
  1. Create `mobile/lib/services/device_state_controller.dart` (`ChangeNotifier`):
     - Optimistic toggle (instant 550ms fill) with rollback + Persian error toast on failure.
     - Real `ConnectionService` disconnect → universal `قطع` badges across affected devices.
     - Persists rooms, device order, presets, and scenes locally (offline-first awareness).
  2. Wire `home_dashboard_tab.dart`, `device_detail_router.dart`, `automation_screen.dart`, and `ava_live_screen.dart` to `DeviceStateController`.
  3. Add unit test `mobile/test/device_state_controller_test.dart` (toggle, rollback, disconnected state).
- **Verify:** `cd mobile; flutter analyze; flutter test`

#### Phase 19 — Security Hardening, Version Bump & Google Play Store `.aab`
- [x] **Status:** Done
- **Goal:** Final security check, release obfuscation, version bump (`3.0.0+16`), and Play Store bundle verification.
- **Read First:** `mobile/pubspec.yaml`, `mobile/android/app/build.gradle` (or `.kts`), `mobile/android/app/src/main/AndroidManifest.xml`
- **Tasks:**
  1. Audit `mobile/lib/` for zero hardcoded secrets/keys/tokens.
  2. Confirm minimal `AndroidManifest.xml` permissions (mic, internet, network state, biometric).
  3. Configure R8 / ProGuard shrinking & obfuscation for release builds + verify signing template (no committed secrets).
  4. Bump `version: 3.0.0+16` in `mobile/pubspec.yaml`.
  5. Run `flutter analyze`, `flutter test`, and `flutter build appbundle --release` (or `flutter build apk --release` for direct phone testing if keystore isn't configured yet).
- **Verify:** Zero analyzer errors, tests pass, release bundle succeeds.

---

## Copy-Paste Prompt for Every Fresh Chat

> ادامه آپدیت درجا (In-Place) اپ فلاتر `mobile/` طبق فایل `mobile/FLUTTER_UPGRADE_PLAN.md`.
> فقط **Phase XX** رو دقیقاً طبق قوانین طلایی و لیست فایل‌های همون فاز انجام بده.
> هیچ کد منطقی قبلی در `lib/models/` و `lib/services/` رو خراب یا حذف نکن.
> در پایان `flutter analyze` بزن و تیک فاز رو در `FLUTTER_UPGRADE_PLAN.md` بزن.
