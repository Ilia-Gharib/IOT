import asyncio
import json
import sys
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock

import pytest
import requests
from fastapi.testclient import TestClient

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

import app.ai_provider as ai_provider
import app.auth as app_auth
import app.main as main_app


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
def _sample_floor_entities():
    return [
        {
            "entity_id": "switch.kitchen_refrigerator_express_mode",
            "domain": "switch",
            "friendly_name": "حالت اکسپرس یخچال",
            "state": "off",
            "state_display": "خاموش",
        }
    ]


def _fake_piper_synthesize(text: str, wav_path: Path, cfg=None) -> bool:
    wav_path.parent.mkdir(parents=True, exist_ok=True)
    # Write >44 bytes dummy WAV header + payload
    wav_path.write_bytes(b"RIFF" + b"\x00" * 64)
    return True


@pytest.fixture(autouse=True)
def _clean_ai_env(monkeypatch, tmp_path):
    monkeypatch.setenv("LLM_PROVIDER", "cloud")
    monkeypatch.setenv("STT_PROVIDER", "local")
    monkeypatch.setenv("TTS_PROVIDER", "local")
    monkeypatch.setenv("AI_FALLBACK_TO_LOCAL", "true")
    monkeypatch.setenv("CLOUD_LLM_BASE_URL", "https://api.example.com/v1")
    monkeypatch.setenv("CLOUD_LLM_API_KEY", "test-cloud-key")
    monkeypatch.setenv("CLOUD_LLM_MODEL", "gemini-2.5-flash")
    monkeypatch.setenv("CLOUD_STT_BASE_URL", "https://api.example.com/v1")
    monkeypatch.setenv("CLOUD_STT_API_KEY", "test-stt-key")
    monkeypatch.setenv("CLOUD_STT_MODEL", "whisper-1")
    monkeypatch.setenv("CLOUD_TTS_BASE_URL", "https://api.example.com/v1")
    monkeypatch.setenv("CLOUD_TTS_API_KEY", "test-tts-key")
    monkeypatch.setenv("OLLAMA_MODEL", "qwen3.5:4b")
    monkeypatch.setenv("TTS_CACHE_DIR", str(tmp_path / "tts_cache"))
    monkeypatch.setenv("PIPER_MODELS_DIR", str(tmp_path / "models"))
    yield


# ---------------------------------------------------------------------------
# 1. Config Loading
# ---------------------------------------------------------------------------
def test_load_ai_config_reads_env(monkeypatch):
    monkeypatch.setenv("LLM_PROVIDER", "local")
    monkeypatch.setenv("STT_PROVIDER", "cloud")
    monkeypatch.setenv("TTS_PROVIDER", "cloud")
    monkeypatch.setenv("AI_FALLBACK_TO_LOCAL", "false")

    cfg = ai_provider.load_ai_config()
    assert cfg.llm_provider == "local"
    assert cfg.stt_provider == "cloud"
    assert cfg.tts_provider == "cloud"
    assert cfg.fallback_to_local is False


def test_invalid_provider_falls_back_to_safe_default(monkeypatch):
    monkeypatch.setenv("LLM_PROVIDER", "invalid_engine")
    cfg = ai_provider.load_ai_config()
    assert cfg.llm_provider == "cloud"


# ---------------------------------------------------------------------------
# 2. LLM Cloud Mode
# ---------------------------------------------------------------------------
def test_generate_intent_cloud_chat_success(monkeypatch):
    captured = {}

    def fake_post(url, headers=None, json=None, timeout=None):
        captured["url"] = url
        captured["headers"] = headers
        captured["json"] = json
        captured["timeout"] = timeout
        resp = MagicMock()
        resp.status_code = 200
        resp.json.return_value = {
            "choices": [
                {"message": {"content": '{"intent": "chat", "reply": "سلام! حالتون چطوره؟"}'}}
            ]
        }
        return resp

    monkeypatch.setattr(ai_provider.requests, "post", fake_post)
    result = ai_provider.generate_intent(
        "سلام آوا", default_floor=1, floor_entities=_sample_floor_entities()
    )

    assert captured["url"] == "https://api.example.com/v1/chat/completions"
    assert captured["headers"]["Authorization"] == "Bearer test-cloud-key"
    assert captured["json"]["model"] == "gemini-2.5-flash"
    assert result["intent"] == "chat"
    assert result["reply"] == "سلام! حالتون چطوره"
    assert result["model_used"] == "gemini-2.5-flash"
    assert result["provider_used"] == "cloud"
    assert result["fallback_used"] is False


def test_generate_intent_cloud_iot_action_and_response_format_retry(monkeypatch):
    calls = []

    def fake_post(url, headers=None, json=None, timeout=None):
        calls.append(dict(json))
        resp = MagicMock()
        if len(calls) == 1:
            resp.status_code = 400
            resp.text = "Unsupported parameter: response_format"
            return resp
        resp.status_code = 200
        resp.json.return_value = {
            "choices": [
                {
                    "message": {
                        "content": json_lib_dumps(
                            {
                                "intent": "iot_action",
                                "initial_reply": "چشم، حالت اکسپرس یخچال رو روشن می‌کنم.",
                                "ha_action": {
                                    "domain": "switch",
                                    "service": "turn_on",
                                    "entity_id": "switch.kitchen_refrigerator_express_mode",
                                    "floor": 1,
                                    "data": {},
                                },
                            }
                        )
                    }
                }
            ]
        }
        return resp

    json_lib_dumps = json.dumps
    monkeypatch.setattr(ai_provider.requests, "post", fake_post)

    result = ai_provider.generate_intent(
        "اکسپرس یخچال رو روشن کن",
        default_floor=1,
        floor_entities=_sample_floor_entities(),
    )

    assert len(calls) == 2
    assert "response_format" in calls[0]
    assert "response_format" not in calls[1]
    assert result["intent"] == "iot_action"
    assert result["provider_used"] == "cloud"
    assert result["fallback_used"] is False
    assert result["ha_action"]["entity_id"] == "switch.kitchen_refrigerator_express_mode"
    assert result["command_data"].floor == 1


# ---------------------------------------------------------------------------
# 3. LLM Local Mode (Ollama)
# ---------------------------------------------------------------------------
def test_generate_intent_local_ollama_success(monkeypatch):
    monkeypatch.setenv("LLM_PROVIDER", "local")
    captured_chat = {}

    fake_ollama = SimpleNamespace(
        ResponseError=RuntimeError,
        RequestError=ConnectionError,
        list=lambda: {"models": [{"model": "qwen3.5:4b"}]},
        chat=lambda **kwargs: captured_chat.update(kwargs)
        or {
            "message": {
                "content": json.dumps(
                    {
                        "intent": "iot_action",
                        "initial_reply": "حالت اکسپرس روشن شد.",
                        "ha_action": {
                            "domain": "switch",
                            "service": "turn_on",
                            "entity_id": "switch.kitchen_refrigerator_express_mode",
                            "floor": 2,
                            "data": {},
                        },
                    }
                )
            }
        },
    )
    monkeypatch.setattr(ai_provider, "ollama", fake_ollama)

    # Ensure cloud requests.post is NOT called in local mode
    monkeypatch.setattr(
        ai_provider.requests,
        "post",
        lambda *a, **kw: pytest.fail("Cloud API must not be called when LLM_PROVIDER=local"),
    )

    result = ai_provider.generate_intent(
        "یخچال رو اکسپرس کن",
        default_floor=2,
        floor_entities=_sample_floor_entities(),
    )

    assert captured_chat["model"] == "qwen3.5:4b"
    assert captured_chat["think"] is False
    assert captured_chat["keep_alive"] == "24h"
    assert captured_chat["messages"][1]["content"].endswith("/no_think")
    assert result["intent"] == "iot_action"
    assert result["model_used"] == "qwen3.5:4b"
    assert result["provider_used"] == "local"
    assert result["fallback_used"] is False


# ---------------------------------------------------------------------------
# 4. LLM Automatic Fallback (Cloud -> Local Ollama)
# ---------------------------------------------------------------------------
@pytest.mark.parametrize(
    "cloud_side_effect",
    [
        requests.Timeout("cloud timed out"),
        requests.ConnectionError("dns failure"),
        502,
    ],
)
def test_generate_intent_cloud_error_falls_back_to_local_ollama(monkeypatch, cloud_side_effect):
    def fake_post(*args, **kwargs):
        if isinstance(cloud_side_effect, Exception):
            raise cloud_side_effect
        resp = MagicMock()
        resp.status_code = cloud_side_effect
        resp.text = "upstream gateway error"
        return resp

    fake_ollama = SimpleNamespace(
        ResponseError=RuntimeError,
        RequestError=ConnectionError,
        list=lambda: {"models": [{"model": "qwen3.5:4b"}]},
        chat=lambda **kwargs: {
            "message": {"content": '{"intent": "chat", "reply": "با موتور لوکال پاسخ دادم."}'}
        },
    )
    monkeypatch.setattr(ai_provider.requests, "post", fake_post)
    monkeypatch.setattr(ai_provider, "ollama", fake_ollama)

    result = ai_provider.generate_intent(
        "سلام", default_floor=1, floor_entities=_sample_floor_entities()
    )

    assert result["intent"] == "chat"
    assert result["reply"] == "با موتور لوکال پاسخ دادم"
    assert result["model_used"] == "qwen3.5:4b"
    assert result["provider_used"] == "local"
    assert result["fallback_used"] is True


def test_generate_intent_cloud_error_without_fallback_raises(monkeypatch):
    monkeypatch.setenv("AI_FALLBACK_TO_LOCAL", "false")

    def fake_post(*args, **kwargs):
        raise requests.Timeout("cloud timeout")

    monkeypatch.setattr(ai_provider.requests, "post", fake_post)
    monkeypatch.setattr(
        ai_provider,
        "ollama",
        SimpleNamespace(
            ResponseError=RuntimeError,
            RequestError=ConnectionError,
            list=lambda: pytest.fail("Local Ollama must not be called when AI_FALLBACK_TO_LOCAL=false"),
        ),
    )

    with pytest.raises(ai_provider.OllamaServiceError) as exc_info:
        ai_provider.generate_intent(
            "سلام", default_floor=1, floor_entities=_sample_floor_entities()
        )
    assert exc_info.value.error_code == "CLOUD_LLM_TIMEOUT"
    assert exc_info.value.status_code == 504


# ---------------------------------------------------------------------------
# 5. STT (Local, Cloud, and Cloud -> Local Fallback)
# ---------------------------------------------------------------------------
def test_transcribe_audio_local_whisper(monkeypatch, tmp_path):
    audio_file = tmp_path / "sample.wav"
    audio_file.write_bytes(b"RIFF" + b"\x00" * 64)

    fake_model = MagicMock()
    fake_model.transcribe.return_value = (
        [SimpleNamespace(text="سلام آوا")],
        SimpleNamespace(language_probability=0.98),
    )
    monkeypatch.setattr(ai_provider, "whisper_model", fake_model)

    text = ai_provider.transcribe_audio(audio_file)
    assert text == "سلام آوا"
    fake_model.transcribe.assert_called_once()


def test_transcribe_audio_cloud_success_and_fallback(monkeypatch, tmp_path):
    audio_file = tmp_path / "sample.wav"
    audio_file.write_bytes(b"RIFF" + b"\x00" * 64)

    monkeypatch.setenv("STT_PROVIDER", "cloud")

    # 1) Cloud STT succeeds
    def fake_post_ok(url, headers=None, data=None, files=None, timeout=None):
        assert url == "https://api.example.com/v1/audio/transcriptions"
        resp = MagicMock()
        resp.status_code = 200
        resp.json.return_value = {"text": "چراغ طبقه یک را روشن کن"}
        return resp

    monkeypatch.setattr(ai_provider.requests, "post", fake_post_ok)
    assert ai_provider.transcribe_audio(audio_file) == "چراغ طبقه یک را روشن کن"

    # 2) Cloud STT fails -> falls back to local Faster-Whisper
    def fake_post_fail(*args, **kwargs):
        raise requests.ConnectionError("cloud stt offline")

    fake_model = MagicMock()
    fake_model.transcribe.return_value = (
        [SimpleNamespace(text="متن لوکال ویسپر")],
        SimpleNamespace(language_probability=0.95),
    )
    monkeypatch.setattr(ai_provider.requests, "post", fake_post_fail)
    monkeypatch.setattr(ai_provider, "whisper_model", fake_model)

    assert ai_provider.transcribe_audio(audio_file) == "متن لوکال ویسپر"


def test_transcribe_audio_cloud_failure_no_fallback_raises(monkeypatch, tmp_path):
    audio_file = tmp_path / "sample.wav"
    audio_file.write_bytes(b"RIFF" + b"\x00" * 64)

    monkeypatch.setenv("STT_PROVIDER", "cloud")
    monkeypatch.setenv("AI_FALLBACK_TO_LOCAL", "false")
    monkeypatch.setattr(
        ai_provider.requests,
        "post",
        lambda *a, **kw: (_ for _ in ()).throw(requests.Timeout("stt timeout")),
    )

    with pytest.raises(ai_provider.STTServiceError) as exc_info:
        ai_provider.transcribe_audio(audio_file)
    assert exc_info.value.error_code == "CLOUD_STT_TIMEOUT"


# ---------------------------------------------------------------------------
# 6. TTS (Local Piper, Cloud TTS, and Cloud -> Local Piper Fallback)
# ---------------------------------------------------------------------------
def test_synthesize_speech_local_cloud_and_fallback(monkeypatch, tmp_path):
    monkeypatch.setattr(ai_provider, "_synthesize_with_piper_sync", _fake_piper_synthesize)

    # 1) Local Piper default
    res_local = asyncio.run(ai_provider.synthesize_speech("سلام", tmp_path / "out_local"))
    assert res_local["ok"] is True
    assert res_local["engine"] == "piper-offline"
    assert res_local["provider"] == "local"
    assert res_local["fallback_used"] is False
    assert res_local["path"].exists()

    # 2) Cloud TTS success
    monkeypatch.setenv("TTS_PROVIDER", "cloud")

    def fake_tts_post(url, headers=None, json=None, timeout=None):
        assert url == "https://api.example.com/v1/audio/speech"
        resp = MagicMock()
        resp.status_code = 200
        resp.content = b"ID3" + b"\x01" * 100
        return resp

    monkeypatch.setattr(ai_provider.requests, "post", fake_tts_post)
    res_cloud = asyncio.run(ai_provider.synthesize_speech("سلام ابری", tmp_path / "out_cloud"))
    assert res_cloud["ok"] is True
    assert res_cloud["engine"] == "cloud-tts"
    assert res_cloud["provider"] == "cloud"
    assert res_cloud["fallback_used"] is False
    assert res_cloud["path"].suffix == ".mp3"

    # 3) Cloud TTS error -> fallback to local Piper
    monkeypatch.setattr(
        ai_provider.requests,
        "post",
        lambda *a, **kw: (_ for _ in ()).throw(requests.ConnectionError("tts down")),
    )
    res_fb = asyncio.run(ai_provider.synthesize_speech("سلام فالبک", tmp_path / "out_fb"))
    assert res_fb["ok"] is True
    assert res_fb["engine"] == "piper-offline"
    assert res_fb["provider"] == "local"
    assert res_fb["fallback_used"] is True
    assert res_fb["path"].suffix == ".wav"


# ---------------------------------------------------------------------------
# 7. FastAPI /api/health & /process-audio AVA-9 Contract Compatibility
# ---------------------------------------------------------------------------
def test_process_audio_preserves_ava9_contract_with_cloud_and_fallback(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_ava_bms.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users.json")
    app_auth.ensure_users_file()
    registry = app_auth.get_user_registry(force_reload=True)
    token, _ = app_auth.create_access_token(registry["floor1_user"])

    monkeypatch.setattr(main_app, "TEMP_AUDIO_DIR", tmp_path / "audio_tmp")
    monkeypatch.setattr(ai_provider, "initialize_local_stt", lambda: False)
    monkeypatch.setattr(ai_provider, "initialize_local_tts", lambda: False)
    async def _noop_async():
        return None
    monkeypatch.setattr(main_app, "prewarm_common_error_tts_cache", _noop_async)
    monkeypatch.setattr(main_app, "warmup_local_llm", _noop_async)

    # Mock STT + TTS + HA background execution
    monkeypatch.setattr(main_app, "transcribe_audio", lambda p: "اکسپرس یخچال رو روشن کن")
    monkeypatch.setattr(ai_provider, "_synthesize_with_piper_sync", _fake_piper_synthesize)
    monkeypatch.setattr(
        ai_provider,
        "get_floor_entities_summary",
        lambda floor: _sample_floor_entities(),
    )
    monkeypatch.setattr(
        main_app,
        "execute_home_assistant_service",
        lambda cmd, floors: {"ok": True, "entity_id": cmd.entity_id},
    )

    # 1) Cloud LLM succeeds
    def fake_cloud_ok(url, headers=None, json=None, timeout=None):
        resp = MagicMock()
        resp.status_code = 200
        resp.json.return_value = {
            "choices": [
                {
                    "message": {
                        "content": '{"intent": "iot_action", "initial_reply": "حالت اکسپرس روشن شد.", "ha_action": {"domain": "switch", "service": "turn_on", "entity_id": "switch.kitchen_refrigerator_express_mode", "floor": 1, "data": {}}}'
                    }
                }
            ]
        }
        return resp

    monkeypatch.setattr(ai_provider.requests, "post", fake_cloud_ok)
    with TestClient(main_app.app, raise_server_exceptions=True) as client:
        health_resp = client.get("/api/health")
        assert health_resp.status_code == 200
        health_data = health_resp.json()
        assert health_data["status"] == "healthy"
        assert health_data["ai_providers"] == {
            "llm": "cloud",
            "stt": "local",
            "tts": "local",
            "fallback_to_local": True,
        }

        cloud_resp = client.post(
            "/process-audio",
            headers={"Authorization": f"Bearer {token}"},
            files={"audio": ("cmd.wav", b"RIFF" + b"\x00" * 128, "audio/wav")},
        )
        assert cloud_resp.status_code == 200
        cloud_body = cloud_resp.json()
        assert cloud_body["status"] == "success"
        assert cloud_body["intent"] == "iot_action"
        assert cloud_body["llm_model"] == "gemini-2.5-flash"
        assert cloud_body["parsed_command"]["entity_id"] == "switch.kitchen_refrigerator_express_mode"
        assert cloud_body["parsed_command"]["floor"] == 1
        assert cloud_body["ha_execution"]["status"] == "pending"
        assert cloud_body["audio_url"].startswith("/play-response?id=")

        # 2) Cloud LLM fails -> automatic fallback to local Ollama
        monkeypatch.setattr(
            ai_provider.requests,
            "post",
            lambda *a, **kw: (_ for _ in ()).throw(requests.Timeout("cloud down")),
        )
        monkeypatch.setattr(
            ai_provider,
            "ollama",
            SimpleNamespace(
                ResponseError=RuntimeError,
                RequestError=ConnectionError,
                list=lambda: {"models": [{"model": "qwen3.5:4b"}]},
                chat=lambda **kwargs: {
                    "message": {
                        "content": json.dumps(
                            {
                                "intent": "iot_action",
                                "initial_reply": "چشم، روشنش می‌کنم.",
                                "ha_action": {
                                    "domain": "switch",
                                    "service": "turn_on",
                                    "entity_id": "switch.kitchen_refrigerator_express_mode",
                                    "floor": 1,
                                    "data": {},
                                },
                            }
                        )
                    }
                },
            ),
        )

        resp = client.post(
            "/process-audio",
            headers={"Authorization": f"Bearer {token}"},
            files={"audio": ("cmd.wav", b"RIFF" + b"\x00" * 128, "audio/wav")},
        )
        assert resp.status_code == 200
        body = resp.json()
        assert body["status"] == "success"
        assert body["intent"] == "iot_action"
        assert body["transcript"] == "اکسپرس یخچال رو روشن کن"
        assert body["initial_reply"] == "چشم، روشنش می‌کنم."
        assert body["parsed_command"]["entity_id"] == "switch.kitchen_refrigerator_express_mode"
        assert body["parsed_command"]["floor"] == 1
        assert body["llm_model"] == "qwen3.5:4b"
        assert body["ha_execution"]["status"] == "pending"
        assert body["audio_url"].startswith("/play-response?id=")
        assert body["tts_status"]["ok"] is True

        # 3) Floor guard still rejects unauthorized floor
        monkeypatch.setattr(main_app, "transcribe_audio", lambda p: "چراغ طبقه دو رو روشن کن")
        forbidden_resp = client.post(
            "/process-audio",
            headers={"Authorization": f"Bearer {token}"},
            files={"audio": ("cmd.wav", b"RIFF" + b"\x00" * 128, "audio/wav")},
        )
        assert forbidden_resp.status_code == 403
        assert forbidden_resp.json()["error_code"] == "FLOOR_FORBIDDEN"
