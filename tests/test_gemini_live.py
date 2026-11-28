import asyncio
import json
import sys
from pathlib import Path
from typing import Any, Dict, List

import pytest
from dotenv import load_dotenv
from fastapi.testclient import TestClient
from google.genai import types
from starlette.websockets import WebSocketDisconnect

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

load_dotenv(ROOT_DIR / ".env")

import app.auth as app_auth
import app.main as main_app
from app.services import gemini_live, ha_tools


def _make_resident_user(floor: int = 1) -> app_auth.AuthUser:
    return app_auth.AuthUser(
        id=1,
        full_name="کاربر تست",
        username="floor1_user",
        role="resident",
        floor=floor,
        default_floor=floor,
        allowed_floors=(floor,),
        auth_method="jwt",
        email="floor1@building.local",
    )


def test_live_connect_config_matches_v2_spec(monkeypatch):
    monkeypatch.setenv("GEMINI_API_KEY", "dummy-test-key")
    monkeypatch.setenv("GEMINI_LIVE_MODEL", "models/gemini-3.8-live")
    monkeypatch.setenv("GEMINI_VOICE_NAME", "Zephyr")
    monkeypatch.setenv("GEMINI_API_VERSION", "v1beta")
    monkeypatch.setenv("GEMINI_MEDIA_RESOLUTION", "MEDIA_RESOLUTION_LOW")
    monkeypatch.setenv("GEMINI_CONTEXT_TRIGGER_TOKENS", "104857")
    monkeypatch.setenv("GEMINI_CONTEXT_TARGET_TOKENS", "52428")

    cfg = gemini_live.load_gemini_live_config()
    assert cfg.model == "models/gemini-3.8-live"
    assert cfg.voice_name == "Zephyr"
    assert cfg.api_version == "v1beta"
    assert cfg.media_resolution == "MEDIA_RESOLUTION_LOW"
    assert cfg.context_trigger_tokens == 104857
    assert cfg.context_target_tokens == 52428

    user = _make_resident_user(1)
    live_cfg = gemini_live.build_live_connect_config(cfg, user)
    assert live_cfg.response_modalities == [types.Modality.AUDIO]
    assert live_cfg.speech_config.voice_config.prebuilt_voice_config.voice_name == "Zephyr"
    assert live_cfg.media_resolution == types.MediaResolution.MEDIA_RESOLUTION_LOW
    assert live_cfg.context_window_compression.trigger_tokens == 104857
    assert live_cfg.context_window_compression.sliding_window.target_tokens == 52428
    assert live_cfg.input_audio_transcription is not None
    assert live_cfg.output_audio_transcription is not None
    assert len(live_cfg.tools) >= 1
    decl_names = [d.name for d in live_cfg.tools[0].function_declarations]
    assert "list_floor_devices" in decl_names
    assert "control_light_or_switch" in decl_names
    assert "control_climate" in decl_names
    assert "control_cover" in decl_names
    assert "activate_scene" in decl_names


def test_ha_tool_enforces_sqlite_floor_isolation(monkeypatch):
    user = _make_resident_user(1)

    # Unauthorized floor 2 must be rejected cleanly
    denied = asyncio.run(
        ha_tools.execute_ha_tool_call(
            "control_light_or_switch",
            {"entity_id": "light.living_room", "action": "turn_on", "floor": 2},
            user,
        )
    )
    assert denied["ok"] is False
    assert denied["error_code"] == "FLOOR_FORBIDDEN"

    # Authorized floor 1 dispatches HA service
    called: Dict[str, Any] = {}

    def _fake_ha_exec(cmd, allowed_floors=None):
        called["entity_id"] = cmd.entity_id
        called["floor"] = cmd.floor
        called["service"] = cmd.service
        return {"ok": True, "status_code": 200}

    monkeypatch.setattr(ha_tools, "execute_home_assistant_service", _fake_ha_exec)
    allowed_res = asyncio.run(
        ha_tools.execute_ha_tool_call(
            "control_light_or_switch",
            {"entity_id": "light.living_room", "action": "turn_on", "floor": 1},
            user,
        )
    )
    assert allowed_res["ok"] is True
    assert called == {"entity_id": "light.living_room", "floor": 1, "service": "turn_on"}


def test_websocket_auth_transcript_persistence_and_health(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_live.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users.json")
    app_auth.ensure_users_file()
    registry = app_auth.get_user_registry(force_reload=True)
    token, _ = app_auth.create_access_token(registry["floor1_user"])

    app_auth.save_voice_transcript(
        session_id="sess_1",
        username="floor1_user",
        floor_number=1,
        role="user",
        text="سلام آوا چراغ را روشن کن",
    )
    app_auth.save_voice_transcript(
        session_id="sess_1",
        username="floor1_user",
        floor_number=1,
        role="assistant",
        text="چراغ طبقه یک روشن شد.",
    )

    with TestClient(main_app.app) as client:
        health = client.get("/api/health")
        assert health.status_code == 200
        hdata = health.json()
        assert hdata["ai_engine"] == "gemini-live"
        assert hdata["voice"] == "Zephyr"

        tr_resp = client.get("/api/transcripts", headers={"Authorization": f"Bearer {token}"})
        assert tr_resp.status_code == 200
        tr_data = tr_resp.json()
        assert tr_data["count"] == 2
        assert tr_data["transcripts"][0]["role"] == "assistant"

        with pytest.raises(WebSocketDisconnect) as ws_exc:
            with client.websocket_connect("/ws/live"):
                pass
        assert ws_exc.value.code == 1008


def test_real_gemini_live_connection_audio_transcription_and_tool_call():
    """Live integration test against Google Gemini 3.8 Live API (Zephyr audio + transcription + tool call)."""
    cfg = gemini_live.load_gemini_live_config()
    if not cfg.api_key:
        pytest.skip("GEMINI_API_KEY is not set.")

    user = _make_resident_user(1)

    async def _run_live_probe() -> Dict[str, Any]:
        client = gemini_live.create_gemini_client(cfg)
        live_cfg = gemini_live.build_live_connect_config(
            cfg,
            user,
            floor_entities=[
                {
                    "entity_id": "light.living_room",
                    "domain": "light",
                    "friendly_name": "چراغ پذیرایی",
                    "state": "off",
                    "state_display": "خاموش",
                }
            ],
        )

        audio_chunks: List[bytes] = []
        output_transcripts: List[str] = []
        tool_calls_seen: List[str] = []

        async def _mock_light_handler(params: Dict[str, Any], auth_user: app_auth.AuthUser) -> Dict[str, Any]:
            return {
                "ok": True,
                "floor": 1,
                "entity_id": params.get("entity_id", "light.living_room"),
                "action": params.get("action", "turn_on"),
                "message": "چراغ پذیرایی طبقه ۱ روشن شد.",
            }

        async with client.aio.live.connect(model=cfg.model, config=live_cfg) as session:
            await session.send_client_content(
                turns=types.Content(
                    role="user",
                    parts=[
                        types.Part(
                            text=(
                                "سلام آوا، لطفاً همین الان ابزار control_light_or_switch را برای "
                                "روشن کردن light.living_room در طبقه ۱ صدا بزن و بعد نتیجه‌اش را خیلی کوتاه به فارسی بگو."
                            )
                        )
                    ],
                ),
                turn_complete=True,
            )

            async def _collect_turn() -> None:
                while True:
                    received_any = False
                    async for msg in session.receive():
                        received_any = True
                        if msg.tool_call and msg.tool_call.function_calls:
                            for call in msg.tool_call.function_calls:
                                tool_calls_seen.append(str(call.name))
                                result = await ha_tools.execute_ha_tool_call(
                                    str(call.name),
                                    dict(call.args or {}),
                                    user,
                                    custom_handlers={
                                        "control_light_or_switch": _mock_light_handler,
                                        "execute_home_assistant_command": _mock_light_handler,
                                    },
                                )
                                await session.send_tool_response(
                                    function_responses=[
                                        types.FunctionResponse(
                                            id=call.id,
                                            name=call.name,
                                            response=result,
                                        )
                                    ]
                                )

                        sc = msg.server_content
                        if sc is None:
                            continue
                        if sc.model_turn and sc.model_turn.parts:
                            for part in sc.model_turn.parts:
                                if part.inline_data and part.inline_data.data:
                                    audio_chunks.append(bytes(part.inline_data.data))
                        if sc.output_transcription and sc.output_transcription.text:
                            output_transcripts.append(sc.output_transcription.text)

                        if sc.turn_complete and audio_chunks and output_transcripts and tool_calls_seen:
                            return
                    if not received_any or (audio_chunks and output_transcripts and tool_calls_seen):
                        return

            await asyncio.wait_for(_collect_turn(), timeout=35.0)

        return {
            "audio_bytes": sum(len(c) for c in audio_chunks),
            "audio_chunk_count": len(audio_chunks),
            "transcript": " ".join(output_transcripts).strip(),
            "tool_calls": tool_calls_seen,
        }

    result = asyncio.run(_run_live_probe())
    print("\n[LIVE GEMINI 3.8 RESULT]:", json.dumps(result, ensure_ascii=False))
    assert result["audio_bytes"] > 0, "Expected 24kHz PCM audio output from Zephyr."
    assert result["transcript"], "Expected non-empty output_audio_transcription text."
    assert len(result["tool_calls"]) >= 1, f"Expected a tool call, got: {result['tool_calls']}"
