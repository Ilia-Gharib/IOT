# Smart Building Voice Gateway (AVA BMS)

[![Download AVA-9.apk](https://img.shields.io/badge/Download-AVA--9.apk-2ea44f?style=for-the-badge&logo=android)](https://github.com/Ilia-Gharib/IOT/releases/latest/download/AVA-9.apk)
[![All Releases](https://img.shields.io/badge/GitHub-Releases-blue?style=for-the-badge&logo=github)](https://github.com/Ilia-Gharib/IOT/releases)

- **دانلود مستقیم اپلیکیشن اندروید (AVA 9):** [AVA-9.apk](https://github.com/Ilia-Gharib/IOT/releases/latest/download/AVA-9.apk)
- **صفحه تمام نسخه‌ها (Releases):** https://github.com/Ilia-Gharib/IOT/releases

---

گیت‌وی کنترل صوتی هوشمند ساختمان با پشتیبانی از پردازش زبان فارسی، تفکیک طبقات چندمستاجره (Multi-Tenant)، اتصال به Home Assistant و معماری دوحالته **Cloud API + Local Fallback** (`Ollama` / `Faster-Whisper` / `Piper TTS`).

## ساختار شاخه‌ها
- `main` / `archive/local-v1` / تگ `v1.0.0-local`: نسخه پایدار فاز ۱ (۱۰۰٪ لوکال)
- `feat/phase2-cloud-ai`: نسخه فاز ۲ با لایه `app/ai_provider.py` (پشتیبانی از API ابری + بازگشت خودکار به موتور لوکال)
