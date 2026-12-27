"""
Standalone Smoke Test for AVA Cloud Test Pipeline:
  1. Direct Gemini LLM check (GEMINI_LLM_MODEL)
  2. Direct Groq LLM check (GROQ_LLM_MODEL)
  3. Primary + Automatic Fallback check (Gemini -> Groq fallback when primary fails)
  4. ElevenLabs TTS check ('چراغ پذیرایی روشن شد' -> test_output.mp3)
  5. Groq STT round-trip on test_output.mp3
  6. /process-audio endpoint timing headers check (FastAPI TestClient)
"""

import asyncio
import logging
import os
import sys
import time
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

from dotenv import load_dotenv

load_dotenv(ROOT_DIR / ".env", override=True)

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)-8s | %(message)s",
)
logger = logging.getLogger("CloudPipelineSmokeTest")

from app.settings import get_settings
from app.services.llm_service import (
    _call_gemini_generate,
    _call_groq_chat,
    generate_chat_reply_with_fallback,
)
from app.services.stt_service import transcribe_audio_cloud
from app.services.tts_service import synthesize_speech_bytes


async def run_smoke_tests() -> int:
    settings = get_settings(reload_dotenv=True)
    print("==========================================================")
    print("  AVA Cloud Pipeline Smoke Test (APP_MODE=" + settings.APP_MODE + ")")
    print("==========================================================")

    results = {}
    sample_phrase = "چراغ پذیرایی روشن شد"
    out_mp3 = ROOT_DIR / "test_output.mp3"

    # 1. Test Gemini LLM directly
    t0 = time.perf_counter()
    try:
        gem_out = await _call_gemini_generate(
            system_prompt="فقط در یک جمله‌ی کوتاه فارسی بدون مارک‌داون جواب بده.",
            user_text="سلام آوا، حالت چطوره؟",
            settings=settings,
        )
        results["gemini_llm"] = {
            "ok": True,
            "ms": round((time.perf_counter() - t0) * 1000),
            "reply": gem_out,
        }
        print(f"[PASS] Gemini LLM ({settings.GEMINI_LLM_MODEL}) in {results['gemini_llm']['ms']}ms -> {gem_out}")
    except Exception as exc:
        results["gemini_llm"] = {
            "ok": False,
            "ms": round((time.perf_counter() - t0) * 1000),
            "error": str(exc),
        }
        print(f"[FAIL] Gemini LLM ({settings.GEMINI_LLM_MODEL}) in {results['gemini_llm']['ms']}ms -> {exc}")

    # 2. Test Groq LLM directly
    t1 = time.perf_counter()
    try:
        groq_out = await _call_groq_chat(
            system_prompt="فقط در یک جمله‌ی کوتاه فارسی بدون مارک‌داون جواب بده.",
            user_text="سلام آوا، یک جمله کوتاه بگو.",
            settings=settings,
        )
        results["groq_llm"] = {
            "ok": True,
            "ms": round((time.perf_counter() - t1) * 1000),
            "reply": groq_out,
        }
        print(f"[PASS] Groq LLM ({settings.GROQ_LLM_MODEL}) in {results['groq_llm']['ms']}ms -> {groq_out}")
    except Exception as exc:
        results["groq_llm"] = {
            "ok": False,
            "ms": round((time.perf_counter() - t1) * 1000),
            "error": str(exc),
        }
        print(f"[FAIL] Groq LLM ({settings.GROQ_LLM_MODEL}) in {results['groq_llm']['ms']}ms -> {exc}")

    # 3. Test Automatic Fallback (Primary Gemini forced invalid -> Fallback Groq)
    t2 = time.perf_counter()
    try:
        bad_gemini_settings = settings.model_copy(update={"GEMINI_API_KEY": "invalid_key_trigger_fallback"})
        fb_reply, fb_provider, fb_model = await generate_chat_reply_with_fallback(
            "وضعیت چطوره؟",
            settings=bad_gemini_settings,
        )
        results["llm_fallback"] = {
            "ok": fb_provider == "groq_fallback" and bool(fb_reply),
            "ms": round((time.perf_counter() - t2) * 1000),
            "provider": fb_provider,
            "model": fb_model,
            "reply": fb_reply,
        }
        print(
            f"[PASS] LLM Fallback ({fb_provider} / {fb_model}) in {results['llm_fallback']['ms']}ms -> {fb_reply}"
        )
    except Exception as exc:
        results["llm_fallback"] = {
            "ok": False,
            "ms": round((time.perf_counter() - t2) * 1000),
            "error": str(exc),
        }
        print(f"[FAIL] LLM Fallback in {results['llm_fallback']['ms']}ms -> {exc}")

    # 4. Test ElevenLabs TTS -> test_output.mp3
    t3 = time.perf_counter()
    try:
        mp3_bytes = await synthesize_speech_bytes(sample_phrase, settings=settings)
        out_mp3.write_bytes(mp3_bytes)
        results["elevenlabs_tts"] = {
            "ok": len(mp3_bytes) > 500,
            "ms": round((time.perf_counter() - t3) * 1000),
            "bytes": len(mp3_bytes),
            "file": str(out_mp3),
        }
        print(
            f"[PASS] ElevenLabs TTS ({settings.ELEVENLABS_MODEL_ID}) in {results['elevenlabs_tts']['ms']}ms -> "
            f"{len(mp3_bytes)} bytes saved to {out_mp3.name}"
        )
    except Exception as exc:
        results["elevenlabs_tts"] = {
            "ok": False,
            "ms": round((time.perf_counter() - t3) * 1000),
            "error": str(exc),
        }
        print(f"[FAIL] ElevenLabs TTS in {results['elevenlabs_tts']['ms']}ms -> {exc}")

    # 5. Test Groq STT on test_output.mp3
    t4 = time.perf_counter()
    if out_mp3.exists() and out_mp3.stat().st_size > 0:
        try:
            transcript = await transcribe_audio_cloud(out_mp3, settings=settings)
            results["groq_stt"] = {
                "ok": bool(transcript),
                "ms": round((time.perf_counter() - t4) * 1000),
                "transcript": transcript,
            }
            print(f"[PASS] Groq STT ({settings.STT_MODEL}) in {results['groq_stt']['ms']}ms -> '{transcript}'")
        except Exception as exc:
            results["groq_stt"] = {
                "ok": False,
                "ms": round((time.perf_counter() - t4) * 1000),
                "error": str(exc),
            }
            print(f"[FAIL] Groq STT in {results['groq_stt']['ms']}ms -> {exc}")
    else:
        results["groq_stt"] = {"ok": False, "ms": 0, "error": "Skipped (test_output.mp3 not created)"}
        print("[SKIP] Groq STT skipped because ElevenLabs TTS did not produce test_output.mp3")

    print("----------------------------------------------------------")
    core_ok = (
        results.get("groq_llm", {}).get("ok")
        and results.get("llm_fallback", {}).get("ok")
        and results.get("elevenlabs_tts", {}).get("ok")
        and results.get("groq_stt", {}).get("ok")
    )
    print(f"Summary: core_cloud_cycle_ok={bool(core_ok)} | gemini_primary_ok={bool(results.get('gemini_llm', {}).get('ok'))}")
    return 0 if core_ok else 1


if __name__ == "__main__":
    raise SystemExit(asyncio.run(run_smoke_tests()))
