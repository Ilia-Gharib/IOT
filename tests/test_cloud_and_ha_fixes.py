import asyncio
import base64
import json
import struct
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest
import requests
from fastapi.testclient import TestClient

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

import app.auth as app_auth
import app.ha_client as ha_client
import app.main as main_app
from app.services import cloud_ws_bridge, llm_service


def _pcm_tone(rms_amp: int, duration_ms: int = 32, sample_rate: int = 16000) -> bytes:
    samples = int(sample_rate * duration_ms / 1000)
    # Alternating square wave at +/- rms_amp produces exact RMS == rms_amp
    vals = [rms_amp if (i % 2 == 0) else -rms_amp for i in range(samples)]
    return struct.pack(f"<{samples}h", *vals)


def test_ha_entity_filtering_removes_system_noise_and_keeps_floor_devices(monkeypatch):
    ha_client.invalidate_floor_entities_cache()
    sample_states = [
        {"entity_id": "sun.sun", "state": "above_horizon", "attributes": {"friendly_name": "Sun"}},
        {"entity_id": "zone.home", "state": "zoning", "attributes": {"friendly_name": "Home"}},
        {"entity_id": "person.admin", "state": "home", "attributes": {"friendly_name": "Admin"}},
        {"entity_id": "weather.forecast_home", "state": "sunny", "attributes": {"friendly_name": "Weather"}},
        {"entity_id": "update.home_assistant_core_update", "state": "off", "attributes": {"friendly_name": "Core Update"}},
        {"entity_id": "sensor.sun_next_dawn", "state": "2026-12-17T06:00:00Z", "attributes": {"device_class": "timestamp"}},
        {"entity_id": "sensor.backup_state", "state": "idle", "attributes": {}},
        {"entity_id": "binary_sensor.sun_solar_rising", "state": "on", "attributes": {}},
        {"entity_id": "light.living_room", "state": "on", "attributes": {"friendly_name": "چراغ پذیرایی"}},
        {"entity_id": "input_boolean.ac_power", "state": "off", "attributes": {"friendly_name": "کولر گازی طبقه ۱"}},
        {"entity_id": "input_number.thermostat_target", "state": "24.0", "attributes": {"friendly_name": "دمای ترموستات", "unit_of_measurement": "°C"}},
        {"entity_id": "sensor.outside_temperature", "state": "21.5", "attributes": {"friendly_name": "دمای بیرون", "unit_of_measurement": "°C"}},
        {"entity_id": "binary_sensor.movement_backyard", "state": "off", "attributes": {"friendly_name": "سنسور حرکت"}},
    ]

    monkeypatch.setattr(
        ha_client,
        "get_ha_instance_config",
        lambda floor: {"url": f"http://127.0.0.1:{8123 + floor}", "token": "tok"},
    )
    monkeypatch.setattr(
        ha_client._ha_direct_session,
        "get",
        lambda url, headers=None, timeout=3.0: SimpleNamespace(status_code=200, json=lambda: sample_states),
    )

    entities = ha_client.get_floor_entities_summary(1, raise_on_error=True, use_cache=False)
    eids = {e["entity_id"] for e in entities}

    assert eids == {
        "light.living_room",
        "input_boolean.ac_power",
        "input_number.thermostat_target",
        "sensor.outside_temperature",
        "binary_sensor.movement_backyard",
    }


def test_devices_endpoints_enforce_floor_isolation_and_return_real_503_when_ha_offline(monkeypatch, tmp_path):
    ha_client.invalidate_floor_entities_cache()
    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_devices.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users.json")
    app_auth.ensure_users_file()
    registry = app_auth.get_user_registry(force_reload=True)
    token_f1, _ = app_auth.create_access_token(registry["floor1_user"])

    def fake_get_unreachable(url, headers=None, timeout=3.0):
        raise requests.exceptions.ConnectionError("HA container down")

    monkeypatch.setattr(
        ha_client,
        "get_ha_instance_config",
        lambda floor: {"url": f"http://127.0.0.1:{8123 + floor}", "token": "tok"},
    )
    monkeypatch.setattr(ha_client._ha_direct_session, "get", fake_get_unreachable)

    with TestClient(main_app.app) as client:
        # Cross-floor access strictly forbidden (403)
        resp_forbidden = client.get(
            "/api/devices?floor=2",
            headers={"Authorization": f"Bearer {token_f1}"},
        )
        assert resp_forbidden.status_code == 403
        assert resp_forbidden.json()["error_code"] == "FLOOR_FORBIDDEN"

        # Offline HA must return real 503 (never mock 200)
        resp_offline = client.get(
            "/api/devices",
            headers={"Authorization": f"Bearer {token_f1}"},
        )
        assert resp_offline.status_code == 503
        assert resp_offline.json()["error_code"] == "HA_UNREACHABLE"

        # /api/live/tool-call list_floor_devices also returns real 503 when HA offline
        resp_tool_offline = client.post(
            "/api/live/tool-call",
            headers={"Authorization": f"Bearer {token_f1}"},
            json={"name": "list_floor_devices", "args": {"floor": 1}},
        )
        assert resp_tool_offline.status_code == 503
        assert resp_tool_offline.json()["ok"] is False
        assert resp_tool_offline.json()["error_code"] == "HA_UNREACHABLE"


def test_llm_prompt_includes_sensors_and_custom_controllables_and_wake_verify(monkeypatch, tmp_path):
    entities = [
        {"entity_id": "light.living_room", "domain": "light", "friendly_name": "چراغ پذیرایی", "state": "on", "state_display": "on"},
        {"entity_id": "input_boolean.ac_power", "domain": "input_boolean", "friendly_name": "کولر طبقه ۱", "state": "off", "state_display": "off"},
        {"entity_id": "input_number.thermostat_target", "domain": "input_number", "friendly_name": "دمای ترموستات", "state": "24", "state_display": "24 °C"},
        {"entity_id": "sensor.outside_temperature", "domain": "sensor", "friendly_name": "دمای بیرون", "state": "21.5", "state_display": "21.5 °C"},
    ]
    prompt = llm_service.build_cloud_voice_prompt(default_floor=1, floor_entities=entities)
    assert "light.living_room" in prompt
    assert "input_boolean.ac_power" in prompt
    assert "input_number.thermostat_target" in prompt
    assert "sensor.outside_temperature" in prompt
    assert "21.5 °C" in prompt

    # Verify /api/wake-verify endpoint matches Hey AVA and Persian هی آوا
    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_wake.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users.json")
    app_auth.ensure_users_file()
    registry = app_auth.get_user_registry(force_reload=True)
    token_f1, _ = app_auth.create_access_token(registry["floor1_user"])

    async def fake_stt(audio_path, settings=None):
        return "Hey AVA"

    monkeypatch.setattr(main_app, "transcribe_audio_cloud", fake_stt)
    pcm_b64 = base64.b64encode(_pcm_tone(300, duration_ms=300)).decode("ascii")
    with TestClient(main_app.app) as client:
        r = client.post(
            "/api/wake-verify",
            headers={"Authorization": f"Bearer {token_f1}"},
            json={"pcm_base64": pcm_b64, "sample_rate": 16000},
        )
        assert r.status_code == 200
        assert r.json()["detected"] is True


def test_cloud_ws_vad_flushes_in_noise_and_recovers_after_stt_error(monkeypatch):
    class FakeWebSocket:
        def __init__(self):
            self.sent_json = []
            self.sent_bytes = []

        async def accept(self):
            pass

        async def send_json(self, data):
            self.sent_json.append(data)

        async def send_bytes(self, data):
            self.sent_bytes.append(data)

        async def close(self):
            pass

    user = app_auth.AuthUser(
        username="ilia",
        role="resident",
        floor=1,
        default_floor=1,
        allowed_floors=(1,),
        auth_method="jwt",
    )
    ws = FakeWebSocket()
    bridge = cloud_ws_bridge.CloudVoiceWebSocketBridge(ws, user)

    flushed_calls = []

    async def run_vad_test():
        monkeypatch.setattr(
            bridge,
            "_flush_pcm_and_respond",
            lambda pcm, peak: _record_flush(pcm, peak),
        )

        async def _record_flush(pcm, peak):
            flushed_calls.append((len(pcm), peak))
            bridge._processing_turn = False
            bridge._reset_vad_state()

        # 1) Feed 400ms of loud speech (rms=500)
        for _ in range(13):
            await bridge._handle_pcm_chunk(_pcm_tone(500, duration_ms=32))
        assert bridge._in_speech is True

        # 2) Feed 800ms of steady moderate background noise (rms=85, below peak*0.18=90)
        for _ in range(25):
            await bridge._handle_pcm_chunk(_pcm_tone(85, duration_ms=32))
            if bridge._turn_task is not None:
                await bridge._turn_task
                bridge._turn_task = None

        assert len(flushed_calls) == 1

    asyncio.run(run_vad_test())

    # Verify _flush_pcm_and_respond resets _processing_turn=False on STTServiceError
    async def run_stt_error_recovery():
        bridge2 = cloud_ws_bridge.CloudVoiceWebSocketBridge(FakeWebSocket(), user)
        bridge2._processing_turn = True

        async def fail_stt(path, settings=None):
            raise cloud_ws_bridge.STTServiceError("simulated STT outage")

        monkeypatch.setattr(cloud_ws_bridge, "transcribe_audio_cloud", fail_stt)
        await bridge2._flush_pcm_and_respond(_pcm_tone(400, duration_ms=250), 400.0)
        assert bridge2._processing_turn is False

    asyncio.run(run_stt_error_recovery())
