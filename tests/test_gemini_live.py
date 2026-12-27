import asyncio
import json
import os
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
    assert live_cfg.temperature == pytest.approx(0.3)
    assert live_cfg.max_output_tokens is None
    assert live_cfg.speech_config.voice_config.prebuilt_voice_config.voice_name == "Zephyr"
    assert live_cfg.media_resolution == types.MediaResolution.MEDIA_RESOLUTION_LOW
    assert live_cfg.realtime_input_config is not None
    vad = live_cfg.realtime_input_config.automatic_activity_detection
    assert vad is not None
    assert vad.disabled is False
    assert vad.prefix_padding_ms == 200
    assert vad.silence_duration_ms == 750
    assert live_cfg.context_window_compression.trigger_tokens == 104857
    assert live_cfg.context_window_compression.sliding_window.target_tokens == 52428
    assert live_cfg.input_audio_transcription is not None
    assert live_cfg.output_audio_transcription is not None
    assert len(live_cfg.tools) >= 2
    decl_names = [d.name for d in live_cfg.tools[0].function_declarations]
    assert "list_floor_devices" in decl_names
    assert "control_light_or_switch" in decl_names
    assert "control_climate" in decl_names
    assert "control_cover" in decl_names
    assert "activate_scene" in decl_names
    assert "browse_web_page" in decl_names
    assert live_cfg.tools[1].google_search is not None


def test_browse_web_page_blocks_private_and_local_urls():
    user = _make_resident_user(1)
    res_local = asyncio.run(
        ha_tools.execute_ha_tool_call(
            "browse_web_page",
            {"url": "http://127.0.0.1:8124/api/states"},
            user,
        )
    )
    assert res_local["ok"] is False
    assert res_local["error_code"] == "INVALID_OR_FORBIDDEN_URL"

    res_lan = asyncio.run(
        ha_tools.execute_ha_tool_call(
            "browse_web_page",
            {"url": "http://192.168.1.1/"},
            user,
        )
    )
    assert res_lan["ok"] is False
    assert res_lan["error_code"] == "INVALID_OR_FORBIDDEN_URL"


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


def test_proxy_resolution_and_ha_direct_isolation(monkeypatch):
    import app.config as app_config
    import app.ha_client as ha_client

    assert ha_client._ha_direct_session.trust_env is False

    # 1) When TUN VPN is OFF and local proxy 10808 is open -> uses explicit proxy
    monkeypatch.setattr(app_config, "detect_active_tun_vpn", lambda: (False, ""))
    monkeypatch.setenv("GEMINI_PROXY_URL", "http://127.0.0.1:10808")
    monkeypatch.setattr(app_config, "is_tcp_port_open", lambda h, p, timeout=0.3: True)
    assert gemini_live.resolve_outbound_proxy() == "http://127.0.0.1:10808"
    assert app_config.resolve_gemini_route() == ("http://127.0.0.1:10808", "proxy")
    assert "127.0.0.1" in os.environ.get("NO_PROXY", "")
    assert "localhost" in os.environ.get("NO_PROXY", "")

    # 2) When TUN VPN is ON and proxy mode is auto (default 10808) -> skips explicit proxy to avoid TUN conflict
    monkeypatch.setattr(app_config, "detect_active_tun_vpn", lambda: (True, "Arman VPN"))
    assert gemini_live.resolve_outbound_proxy() is None
    assert app_config.resolve_gemini_route() == (None, "tun_direct")

    # 3) When TUN VPN is OFF and proxy ports are closed -> falls back to direct
    monkeypatch.setattr(app_config, "detect_active_tun_vpn", lambda: (False, ""))
    monkeypatch.setattr(app_config, "is_tcp_port_open", lambda h, p, timeout=0.3: False)
    monkeypatch.setattr(app_config, "_read_windows_registry_proxy", lambda: None)
    assert gemini_live.resolve_outbound_proxy() is None
    assert app_config.resolve_gemini_route() == (None, "direct")


def test_detect_active_lan_ips_skips_disconnected_ethernet(monkeypatch):
    import socket
    from types import SimpleNamespace
    import psutil
    import app.config as app_config

    fake_addrs = {
        "Ethernet": [SimpleNamespace(family=socket.AF_INET, address="192.168.1.139")],
        "Wi-Fi": [SimpleNamespace(family=socket.AF_INET, address="192.168.1.70")],
        "Arman VPN": [SimpleNamespace(family=socket.AF_INET, address="198.18.0.1")],
    }
    fake_stats = {
        "Ethernet": SimpleNamespace(isup=False),
        "Wi-Fi": SimpleNamespace(isup=True),
        "Arman VPN": SimpleNamespace(isup=True),
    }
    monkeypatch.setattr(psutil, "net_if_addrs", lambda: fake_addrs)
    monkeypatch.setattr(psutil, "net_if_stats", lambda: fake_stats)
    assert app_config.detect_active_lan_ips() == ["192.168.1.70"]
    assert app_config.detect_primary_lan_ip() == "192.168.1.70"


def test_classify_gemini_error_stage_separates_stages():
    code1, stage1, msg1 = gemini_live.classify_gemini_error_stage(
        ConnectionError("voice_unavailable: getaddrinfo failed"),
        stage_hint="server_to_google",
        route_mode="direct",
    )
    assert code1 == "VOICE_UNAVAILABLE"
    assert stage1 == "server_to_google"
    assert "صدا در دسترس نیست" in msg1

    code2, stage2, msg2 = gemini_live.classify_gemini_error_stage(
        TimeoutError("timed out during opening handshake"),
        stage_hint="server_to_google",
        route_mode="tun_direct",
    )
    assert code2 == "GEMINI_SERVER_TO_GOOGLE_TIMEOUT"
    assert stage2 == "server_to_google"
    assert "اتصال سرور به گوگل" in msg2

    code3, stage3, msg3 = gemini_live.classify_gemini_error_stage(
        TimeoutError("model turn timeout"),
        stage_hint="gemini_model_response",
        route_mode="tun_direct",
    )
    assert code3 == "GEMINI_MODEL_TIMEOUT"
    assert stage3 == "gemini_model_response"
    assert "پاسخ مدل" in msg3


def test_ws_live_immediate_error_on_upstream_connect_failure(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("GEMINI_API_KEY", "dummy-key-for-failure-test")
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_ws_fail.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users.json")
    app_auth.ensure_users_file()
    registry = app_auth.get_user_registry(force_reload=True)
    token, _ = app_auth.create_access_token(registry["floor1_user"])

    class _FailingLive:
        def connect(self, **kwargs):
            raise ConnectionRefusedError("simulated upstream failure")

    class _FailingAio:
        live = _FailingLive()

    class _FailingClient:
        aio = _FailingAio()

    monkeypatch.setattr(gemini_live, "create_gemini_client", lambda cfg=None: _FailingClient())

    with TestClient(main_app.app) as client:
        with client.websocket_connect("/ws/live", headers={"Authorization": f"Bearer {token}"}) as ws:
            first = ws.receive_json()
            assert first["type"] == "status"
            assert first["status"] == "session_ready"

            err_ev = ws.receive_json()
            assert err_ev["type"] == "error"
            assert err_ev.get("message")
            assert err_ev.get("detail")


def test_refresh_endpoint_and_ws_no_403_on_bad_token(monkeypatch, tmp_path):
    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_refresh.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users.json")
    app_auth.ensure_users_file()
    registry = app_auth.get_user_registry(force_reload=True)
    token, _ = app_auth.create_access_token(registry["floor1_user"])

    with TestClient(main_app.app) as client:
        ref = client.post("/api/auth/refresh", headers={"Authorization": f"Bearer {token}"})
        assert ref.status_code == 200
        rdata = ref.json()
        assert rdata["authenticated"] is True
        assert rdata["token"]

        bad_ref = client.post("/api/auth/refresh", headers={"Authorization": "Bearer bad.tok.en"})
        assert bad_ref.status_code == 401

        # Sending a bad token must upgrade and emit JSON error + close 1008 (never raw HTTP 403)
        with client.websocket_connect("/ws/live", headers={"Authorization": "Bearer bad.tok.en"}) as ws:
            err = ws.receive_json()
            assert err["type"] == "error"
            assert err["error_code"] == "UNAUTHORIZED"


def test_section1_discover_houses_compose_and_mdns(monkeypatch, tmp_path):
    import app.houses as houses_mod

    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_sec1.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users.json")
    monkeypatch.setattr(houses_mod, "BASE_DIR", tmp_path)
    app_auth.ensure_users_file()
    registry = app_auth.get_user_registry(force_reload=True)
    token, _ = app_auth.create_access_token(registry["floor1_user"])

    created = houses_mod.add_house(
        name="طبقه سوم",
        house_id="floor3",
        ha_port=8126,
        ha_ip="192.168.1.243",
        vlan_iface="eth0.30",
        vlan_id=30,
    )
    assert created["house_id"] == "floor3"
    assert created["mdns_host"] == "ha-floor3.local"
    assert (tmp_path / "docker" / "docker-compose.yml").exists()
    macvlan_yaml = (tmp_path / "docker" / "docker-compose.macvlan.yml").read_text(encoding="utf-8")
    assert "driver: macvlan" in macvlan_yaml
    assert "ipv4_address: 192.168.1.243" in macvlan_yaml

    # Duplicate port must be rejected
    with pytest.raises(ValueError):
        houses_mod.add_house(name="تکراری", house_id="floor9", ha_port=8126, ha_ip="192.168.1.249")

    with TestClient(main_app.app) as client:
        d_ok = client.get("/api/discover?house_id=floor3")
        assert d_ok.status_code == 200
        d_json = d_ok.json()
        assert d_json["id"] == "floor3"
        assert d_json["type"] == "ava-gateway"
        assert d_json["mdns_host"] == "ha-floor3.local"

        d_miss = client.get("/api/discover?house_id=floor99")
        assert d_miss.status_code == 404

        hd = client.get("/api/houses/discovery", headers={"Authorization": f"Bearer {token}"})
        assert hd.status_code == 200
        assert hd.json()["default_house_id"] == "floor1"

        h = client.get("/api/health")
        assert h.status_code == 200
        assert h.json()["network_mode"] in ("bridge", "macvlan")

        # Per-house heartbeat token security & telemetry
        house_secret_row = houses_mod.get_house_by_id("floor3", include_secrets=True)
        assert house_secret_row is not None
        hb_bad = client.post(
            "/api/houses/heartbeat",
            json={"house_id": "floor3", "local_url": "http://192.168.1.243:8000"},
            headers={"X-House-Id": "floor3", "X-House-Token": "wrong-token"},
        )
        assert hb_bad.status_code == 401

        hb_cross = client.post(
            "/api/houses/heartbeat",
            json={"house_id": "floor1", "local_url": "http://192.168.1.241:8000"},
            headers={"X-House-Id": "floor3", "X-House-Token": house_secret_row["discovery_token"]},
        )
        assert hb_cross.status_code == 403

        hb_ok = client.post(
            "/api/houses/heartbeat",
            json={"house_id": "floor3", "local_url": "http://192.168.1.243:8000"},
            headers={"X-House-Id": "floor3", "X-House-Token": house_secret_row["discovery_token"]},
        )
        assert hb_ok.status_code == 200

        tel = client.post(
            "/api/telemetry/connection",
            json={"house_id": "floor1", "route": "mdns", "duration_ms": 142, "local_url": "http://192.168.1.139:8000"},
            headers={"Authorization": f"Bearer {token}"},
        )
        assert tel.status_code == 200
        assert tel.json()["route"] == "mdns"


def test_gemini4_default_quota_cooldown_and_ha_direct_ip(monkeypatch, tmp_path):
    import app.ha_client as ha_client_mod
    import app.houses as houses_mod
    import app.main as main_mod
    from fastapi.testclient import TestClient

    monkeypatch.delenv("GEMINI_LIVE_MODEL", raising=False)
    monkeypatch.delenv("GEMINI_API_VERSION", raising=False)
    cfg = gemini_live.load_gemini_live_config()
    assert cfg.model == "gemini-4-live"
    assert cfg.api_version == "v1alpha"

    # HA default URLs must use 127.0.0.1 instead of localhost to avoid Windows IPv6 SYN delay
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_cd.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users_cd.json")
    monkeypatch.setattr(houses_mod, "BASE_DIR", tmp_path)
    monkeypatch.delenv("HA_FLOOR1_URL", raising=False)
    app_auth.ensure_users_file()
    assert not ha_client_mod.get_ha_instance_config(1)["url"].startswith("http://localhost:")

    # Trigger 60s 429 cooldown and verify /ws/live immediately blocks reconnect loops
    gemini_live.reset_quota_cooldown_for_tests()
    rem = gemini_live.trigger_quota_cooldown(60.0)
    assert rem >= 60
    assert gemini_live.get_quota_cooldown_remaining() >= 58

    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("GEMINI_API_KEY", "AQ.dummy-test-key")
    registry = app_auth.get_user_registry(force_reload=True)
    token, _ = app_auth.create_access_token(registry["floor1_user"])

    with TestClient(main_mod.app) as client:
        with client.websocket_connect(f"/ws/live?token={token}") as ws:
            ev = ws.receive_json()
            assert ev["type"] == "error"
            assert ev["error_code"] == "GEMINI_QUOTA_EXCEEDED"
            assert 40 <= int(ev.get("retry_after_seconds", 0)) <= 60

    gemini_live.reset_quota_cooldown_for_tests()


def test_token_optimization_prompt_floor_tools_and_floor_minute_quota(monkeypatch, tmp_path):
    import json
    import app.main as main_mod
    from fastapi.testclient import TestClient

    user = _make_resident_user(2)
    prompt = gemini_live.build_ava_system_instruction(user, floor_entities=[])
    assert "۳ تا ۶ کلمه" in prompt
    assert "طبقه 2" in prompt

    tools = gemini_live.build_ha_live_tools(target_floor=2)
    assert "طبقه 2" in tools[0].function_declarations[0].description

    quota_file = tmp_path / "floor_quotas.json"
    quota_file.write_text(
        json.dumps({"default_daily_minutes": 1, "default_monthly_minutes": 10, "floors": {"2": {"daily_minutes": 1, "monthly_minutes": 10}}}),
        encoding="utf-8",
    )
    monkeypatch.setattr(gemini_live, "_floor_quotas_config_path", lambda: quota_file)
    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setenv("GEMINI_API_KEY", "AQ.dummy-test-key")
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_fq.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users_fq.json")
    app_auth.ensure_users_file()
    gemini_live.reset_quota_cooldown_for_tests()

    # Record 65 seconds on floor 2 -> exceeds 1 minute daily limit
    gemini_live.record_floor_voice_seconds(2, 65.0)
    ok, msg, summary = gemini_live.check_floor_voice_quota(2)
    assert ok is False
    assert "سهمیه" in msg
    assert summary["daily_used_minutes"] >= 1.0

    registry = app_auth.get_user_registry(force_reload=True)
    token, _ = app_auth.create_access_token(registry["floor2_user"])
    with TestClient(main_mod.app) as client:
        with client.websocket_connect(f"/ws/live?token={token}") as ws:
            ev = ws.receive_json()
            assert ev["type"] == "error"
            assert ev["error_code"] == "FLOOR_QUOTA_EXCEEDED"
