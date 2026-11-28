import asyncio
import json
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

import app.ai_provider as ai_provider
import app.auth as app_auth
import app.main as main_app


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


def test_parse_llm_decision_chat_and_iot():
    chat_res = ai_provider.parse_llm_decision(
        raw_content='{"intent": "chat", "reply": "سلام! حالتون چطوره؟"}',
        transcript="سلام آوا",
        effective_default=1,
        model_used="test-model",
    )
    assert chat_res["intent"] == "chat"
    assert chat_res["reply"] == "سلام! حالتون چطوره"
    assert chat_res["model_used"] == "test-model"

    iot_raw = json.dumps(
        {
            "intent": "iot_action",
            "initial_reply": "حالت اکسپرس روشن شد.",
            "ha_action": {
                "domain": "switch",
                "service": "turn_on",
                "entity_id": "switch.kitchen_refrigerator_express_mode",
                "floor": 1,
                "data": {},
            },
        }
    )
    iot_res = ai_provider.parse_llm_decision(
        raw_content=iot_raw,
        transcript="اکسپرس یخچال رو روشن کن",
        effective_default=1,
        model_used="test-model",
    )
    assert iot_res["intent"] == "iot_action"
    assert iot_res["ha_action"]["entity_id"] == "switch.kitchen_refrigerator_express_mode"
    assert iot_res["command_data"].floor == 1


def test_unconfigured_cloud_entrypoints_raise_clean_errors(tmp_path):
    audio_file = tmp_path / "sample.wav"
    audio_file.write_bytes(b"RIFF" + b"\x00" * 64)

    with pytest.raises(ai_provider.STTServiceError) as stt_exc:
        ai_provider.transcribe_audio(audio_file)
    assert stt_exc.value.status_code == 503
    assert stt_exc.value.error_code == "AI_PROVIDER_NOT_CONFIGURED"

    with pytest.raises(ai_provider.LLMServiceError) as llm_exc:
        ai_provider.generate_intent("سلام", default_floor=1, floor_entities=_sample_floor_entities())
    assert llm_exc.value.status_code == 503
    assert llm_exc.value.error_code == "AI_PROVIDER_NOT_CONFIGURED"

    tts_res = asyncio.run(ai_provider.synthesize_speech("سلام", tmp_path / "out"))
    assert tts_res["ok"] is False
    assert tts_res["engine"] == "none"


def test_core_gateway_health_auth_and_process_audio_contract(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_ava_bms.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users.json")
    app_auth.ensure_users_file()
    registry = app_auth.get_user_registry(force_reload=True)
    token, _ = app_auth.create_access_token(registry["floor1_user"])
    admin_token, _ = app_auth.create_access_token(registry["admin"])

    monkeypatch.setattr(main_app, "TEMP_AUDIO_DIR", tmp_path / "audio_tmp")
    monkeypatch.setattr(main_app, "transcribe_audio", lambda p: "اکسپرس یخچال رو روشن کن")
    monkeypatch.setattr(
        main_app,
        "generate_intent",
        lambda transcript, default_floor, pending_context: ai_provider.parse_llm_decision(
            raw_content=json.dumps(
                {
                    "intent": "iot_action",
                    "initial_reply": "حالت اکسپرس روشن شد.",
                    "ha_action": {
                        "domain": "switch",
                        "service": "turn_on",
                        "entity_id": "switch.kitchen_refrigerator_express_mode",
                        "floor": 1,
                        "data": {},
                    },
                }
            ),
            transcript=transcript,
            effective_default=default_floor,
            model_used="test-cloud-model",
        ),
    )

    async def _fake_tts(text: str, output_stem: Path, allow_cache_hit: bool = True):
        wav_path = output_stem.with_suffix(".wav")
        wav_path.parent.mkdir(parents=True, exist_ok=True)
        wav_path.write_bytes(b"RIFF" + b"\x00" * 64)
        return {
            "ok": True,
            "engine": "cloud-tts",
            "provider": "cloud",
            "fallback_used": False,
            "voice": "test",
            "path": wav_path,
            "fallback_message": None,
            "error": None,
        }

    monkeypatch.setattr(main_app, "synthesize_speech", _fake_tts)
    monkeypatch.setattr(
        main_app,
        "execute_home_assistant_service",
        lambda cmd, floors: {"ok": True, "entity_id": cmd.entity_id},
    )

    with TestClient(main_app.app, raise_server_exceptions=True) as client:
        health_resp = client.get("/api/health")
        assert health_resp.status_code == 200
        health_data = health_resp.json()
        assert health_data["status"] == "healthy"
        assert health_data["version"] == "2.0.0"

        stats_resp = client.get(
            "/api/admin/system-stats",
            headers={"Authorization": f"Bearer {admin_token}"},
        )
        assert stats_resp.status_code == 200
        node_ids = [n["id"] for n in stats_resp.json()["topology"]]
        assert node_ids == ["voice_gateway", "ha_floor1", "ha_floor2"]

        resp = client.post(
            "/process-audio",
            headers={"Authorization": f"Bearer {token}"},
            files={"audio": ("cmd.wav", b"RIFF" + b"\x00" * 128, "audio/wav")},
        )
        assert resp.status_code == 200
        body = resp.json()
        assert body["status"] == "success"
        assert body["intent"] == "iot_action"
        assert body["parsed_command"]["entity_id"] == "switch.kitchen_refrigerator_express_mode"
        assert body["parsed_command"]["floor"] == 1
        assert body["ha_execution"]["status"] == "pending"
        assert body["audio_url"].startswith("/play-response?id=")

        monkeypatch.setattr(main_app, "transcribe_audio", lambda p: "چراغ طبقه دو رو روشن کن")
        forbidden_resp = client.post(
            "/process-audio",
            headers={"Authorization": f"Bearer {token}"},
            files={"audio": ("cmd.wav", b"RIFF" + b"\x00" * 128, "audio/wav")},
        )
        assert forbidden_resp.status_code == 403
        assert forbidden_resp.json()["error_code"] == "FLOOR_FORBIDDEN"
