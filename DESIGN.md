# AVA Smart Home (آوا) — Design System (`DESIGN.md`)

> Single source of truth extracted from Google Stitch project **`AVA`** (`projects/7827848123217465992`, `Cupertino Ambient Glass` / `AvaPrototype.html`) and aligned to strict **RTL Persian (`dir="rtl"`)** with **`Vazirmatn`**.

---

## 1. Color Palette

| Token | Hex / Value | Usage |
| :--- | :--- | :--- |
| `--ava-bg` | `#0D0F12` | Primary obsidian viewport background |
| `--ava-surface` | `#141619` | Primary charcoal card background (OFF / idle) & icon containers |
| `--ava-surface-elevated` | `#1B1E23` | Modal highlights, hover states, tactile slider track base |
| `--ava-surface-dim` | `#0A0B0E` | Deep recessed slider tracks & wheel picker masks |
| `--ava-orange` | `#FF8A00` | Primary active accent (switchable ON fill, active sliders, icons) |
| `--ava-orange-amber` | `#FF6B00` | Active gradient end / deep amber radial fill |
| `--ava-orange-soft` | `rgba(255, 138, 0, 0.14)` | Subtle orange badge / highlight surface |
| `--ava-cyan` | `#38BDF8` | Secondary accent (cooling, water, info telemetry) |
| `--ava-green` | `#34D399` | Success / connected / normal sensor states |
| `--ava-red` | `#F87171` | Error / alert / locked-out / disconnected indicator |
| `--ava-text-primary` | `#F5F5F7` | Primary headings, device names, numeric readouts |
| `--ava-text-secondary` | `#9A9AA6` | Subtitles, room labels, secondary telemetry |
| `--ava-text-muted` | `#646973` | Inactive labels, muted units, timestamps |
| `--ava-border` | `rgba(255, 255, 255, 0.08)` | Standard subtle border for cards & icon containers |
| `--ava-border-active` | `rgba(255, 138, 0, 0.35)` | Subtle warm border when a switchable card is ON |

### Shadows & Glass
- **Card Shadow (OFF)**: `0 8px 24px -12px rgba(0, 0, 0, 0.65), inset 0 1px 0 rgba(255, 255, 255, 0.04)`
- **Card Shadow (ON)**: `0 12px 32px -12px rgba(255, 138, 0, 0.32), inset 0 1px 0 rgba(255, 255, 255, 0.22)`
- **Bottom Sheet**: `background: #141619`, `border-radius: 24px 24px 0 0`, `border-top: 1px solid rgba(255, 255, 255, 0.08)`, backdrop blur `24px`.

---

## 2. Typography

- **Primary Font**: `Vazirmatn` (Persian RTL, weights 400, 500, 600, 700, 800)
- **Direction**: Strict `dir="rtl"`, `lang="fa"`
- **Numeric Style**: `font-variant-numeric: tabular-nums;` on **all** numbers, temperatures, percentages, timers, and wheel pickers.
- **Scale**:
  - Hero / Temperature Readout: `32px–40px`, Bold (`700`), `tabular-nums`
  - Screen Title: `22px`, Bold (`700`)
  - Section Title: `16px`, SemiBold (`600`)
  - Card Title: `14px`, SemiBold (`600`) — no ellipsis (`...`)
  - Card Subtitle / State: `12px`, Medium (`500`)
  - Micro Label / Badge: `11px`, Medium (`500`)

---

## 3. Bento Grid Rules

- **Columns**: 2-column dense CSS grid (`grid-template-columns: repeat(2, minmax(0, 1fr))`)
- **Row Height**: `grid-auto-rows: 128px`
- **Gap**: `12px`–`14px`
- **Card Spans**:
  - `1x1`: `grid-column: span 1; grid-row: span 1;`
  - `2x1` (Compact wide): `grid-column: span 2; grid-row: span 1;` — **STRICT max 2 text lines**, **zero ellipsis (`...`)**
  - `1x2`: `grid-column: span 1; grid-row: span 2;`
  - `2x2`: `grid-column: span 2; grid-row: span 2;`
- **Card Radius**: `20px` (`rounded-[20px]`)

---

## 4. Icon Container Rules

- **Background**: `#141619` (never pitch-black darkening on OFF state)
- **Border**: `1px solid rgba(255, 255, 255, 0.08)`
- **Radius**: `12px` (`rounded-[12px]`)
- **Size**: `42px × 42px` (or `44px × 44px` on `2x1` cards)
- **Asset Organization**: `/public/icons/<device-id>/on.png` and `/public/icons/<device-id>/off.png` (sourced from Stitch project `projects/7827848123217465992`).

---

## 5. Core Interaction & State Patterns

### A. `BentoDeviceCard`
1. **`Switchable` Mode**:
   - **Apple Split Hit-Zone**:
     - Tapping the **icon zone / power badge** toggles ON ↔ OFF immediately.
     - Tapping the **card body / title** opens the device detail sheet/page.
   - **550ms Radial Orange Fill Animation**: Smooth expanding radial gradient from the icon corner (`#FF8A00` → `#FF6B00`) with `cubic-bezier(0.22, 1, 0.36, 1)` over `550ms`.
2. **`AlwaysOn` Mode**:
   - Tap anywhere on the card opens the device detail view. No Power OFF toggle or dimming.
3. **`Disconnected` (`قطع`) Universal State**:
   - Subtle muted border, dashed/reduced-opacity status treatment, and a crisp **`Link2Off` broken-chain badge** with Persian label `قطع`.

### B. `Tactile3DSlider`
- **Track Height**: `36px–40px` concave 3D recessed pill track (`inset 0 2px 6px rgba(0,0,0,0.65), inset 0 -1px 1px rgba(255,255,255,0.06)`).
- **Knob**: Embedded `30px` tactile circular knob with soft 3D bevel highlight.
- **Directional Shimmer Chevrons**: Sequential open chevron arrows (`› › ›`) with subtle shimmer moving toward the increase direction.

### C. `WheelTimePicker`
- **2-Column Vertical Scroll Wheel**: Hours (`00–23`) and Minutes (`00–59`) with `tabular-nums`, center selection band, top/bottom gradient fade masks, and quick-preset chips (`15 دقیقه`, `30 دقیقه`, `1 ساعت`, `2 ساعت`).

### D. `BottomSheet`
- Dark modal sheet (`#141619`), `border-radius: 24px 24px 0 0`, drag handle bar, smooth backdrop blur (`rgba(0,0,0,0.55)` + `backdrop-filter: blur(12px)`), escape/backdrop close support.
