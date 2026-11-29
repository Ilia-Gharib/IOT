# Smart Building Voice Gateway (AVA BMS)

[![Download AVA-12.apk](https://img.shields.io/badge/Download-AVA--12.apk-2ea44f?style=for-the-badge&logo=android)](https://github.com/Ilia-Gharib/IOT/releases/download/v2.0.12-ava12/AVA-12.apk)
[![All Releases](https://img.shields.io/badge/GitHub-Releases-blue?style=for-the-badge&logo=github)](https://github.com/Ilia-Gharib/IOT/releases)

دستیار صوتی و کنترلر ساختمان هوشمند (آوا / AVA) با احراز هویت چندطبقه (SQLite Multi-Tenant)، ارتباط دوحالته هوشمند (وای‌فای محلی حتی بدون اینترنت + کلودفلر) و هسته ابری **Gemini 3.8 Live** (`/ws/live`).

---

## لینک مستقیم دانلود نسخه‌ها (Releases)

| نسخه | شاخه / تگ | توضیحات کلیدی | لینک دانلود مستقیم |
|------|-----------|---------------|-------------------|
| **AVA 12** (`2.0.12+12`) | `v2.0.12-ava12` | کشف موازی خودکار سابنت `/24` وای‌فای خانگی + تست مجزای آفلاین/آنلاین + سازگاری کامل با VPN لپ‌تاپ + یکپارچگی Docker HA | [دانلود AVA-12.apk](https://github.com/Ilia-Gharib/IOT/releases/download/v2.0.12-ava12/AVA-12.apk) |
| **AVA 11** (`2.0.11+11`) | `v2.0.11-ava11` | افزودن UDP LAN Discovery (پورت 8001) و اسکریپت یک‌کلیکی `Start-AVA.bat` | [دانلود AVA-11.apk](https://github.com/Ilia-Gharib/IOT/releases/download/v2.0.11-ava11/AVA-11.apk) |
| **AVA 10** (`2.0.10+10`) | `v2.0.0-ava10` | مهاجرت کامل به Gemini 3.8 Live (`/ws/live`)، پخش زنده AudioTrack 24kHz، Barge-in، بیدارباش سبک «آوا/ava» و امضای اختصاصی Release | [دانلود AVA-10.apk](https://github.com/Ilia-Gharib/IOT/releases/download/v2.0.0-ava10/AVA-10.apk) |
| **AVA 9** (`0.3.0+9`) | `v1.0.0-local` | نسخه پایدار فاز ۱ (۱۰۰٪ آفلاین و لوکال با Whisper/Piper/Ollama) | [دانلود AVA-9.apk](https://github.com/Ilia-Gharib/IOT/releases/download/v1.0.0-local/AVA-9.apk) |

- **صفحه تمام نسخه‌ها (Releases):** https://github.com/Ilia-Gharib/IOT/releases

---

## ساختار شاخه‌ها
- `main` / `archive/local-v1` / تگ `v1.0.0-local`: نسخه پایدار فاز ۱ (۱۰۰٪ لوکال)
- `feat/phase2-cloud-ai`: شاخه توسعه فاز ۲ (هسته ابری **Gemini 3.8 Live**، کشف وای‌فای محلی و کنترل هوشمند ساختمان)
