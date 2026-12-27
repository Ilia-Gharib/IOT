import json
import sys
from pathlib import Path

import pytest
from dotenv import load_dotenv
from fastapi.testclient import TestClient

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

load_dotenv(ROOT_DIR / ".env")

import app.auth as app_auth
import app.main as main_app
from app.services import gemini_live


def test_web_client_uses_ws_live_and_has_no_legacy_offline_endpoints():
    with TestClient(main_app.app) as client:
        resp = client.get("/")
        assert resp.status_code == 200
        html = resp.text
        csp = resp.headers.get("content-security-policy", "")
        assert "ws:" in csp and "wss:" in csp

    assert "/ws/live" in html
    assert "audio_stream_end" in html
    assert "input_transcription" in html
    assert "output_transcription" in html
    assert "interrupt" in html
    assert "pcm-capture-worklet.js" in html
    assert "pcm-playback-worklet.js" in html
    assert "createScriptProcessor" not in html
    assert "/process-audio" not in html
    assert "/play-response" not in html
    assert "/api/pending-event" not in html

    with TestClient(main_app.app) as client:
        cap_js = client.get("/pcm-capture-worklet.js")
        assert cap_js.status_code == 200
        assert "pcm-capture-processor" in cap_js.text

        play_js = client.get("/pcm-playback-worklet.js")
        assert play_js.status_code == 200
        assert "pcm-playback-processor" in play_js.text


@pytest.mark.parametrize("auth_mode", ["header", "query"])
def test_ws_live_end_to_end_text_and_pcm_via_fastapi_router(monkeypatch, tmp_path, auth_mode):
    cfg = gemini_live.load_gemini_live_config()
    if not cfg.api_key:
        pytest.skip("GEMINI_API_KEY is not set.")

    monkeypatch.setenv("AUTH_JWT_SECRET", "test-jwt-secret-key-with-at-least-32-characters")
    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "test_ws_e2e.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users.json")
    app_auth.ensure_users_file()
    registry = app_auth.get_user_registry(force_reload=True)
    token, _ = app_auth.create_access_token(registry["floor1_user"])

    with TestClient(main_app.app) as client:
        if auth_mode == "header":
            ws_ctx = client.websocket_connect(
                "/ws/live",
                headers={"Authorization": f"Bearer {token}"},
            )
        else:
            ws_ctx = client.websocket_connect(f"/ws/live?token={token}")

        with ws_ctx as ws:
            connected_ev = ws.receive_json()
            assert connected_ev["type"] == "status"
            while connected_ev.get("status") in ("session_ready", "reconnecting"):
                connected_ev = ws.receive_json()
                assert connected_ev["type"] == "status"
            assert connected_ev["status"] == "connected"
            assert connected_ev["voice"] == "Zephyr"
            assert connected_ev["input_sample_rate"] == 16000
            assert connected_ev["output_sample_rate"] == 24000

            ws.send_json({"type": "ping"})
            got_pong = False
            for _ in range(5):
                msg = ws.receive()
                if "text" in msg and msg["text"]:
                    ev = json.loads(msg["text"])
                    if ev.get("type") == "pong":
                        got_pong = True
                        break
            assert got_pong

            # Send silent 16kHz PCM frame + text prompt to verify bidirectional pipeline
            ws.send_bytes(b"\x00\x00" * 320)
            ws.send_json({"type": "text", "text": "سلام آوا، فقط بگو سلام!", "end_of_turn": True})

            pcm_bytes = 0
            transcripts = []
            turn_done = False
            for _ in range(250):
                msg = ws.receive()
                if msg.get("bytes"):
                    pcm_bytes += len(msg["bytes"])
                elif msg.get("text"):
                    ev = json.loads(msg["text"])
                    if ev.get("type") == "output_transcription" and ev.get("text"):
                        transcripts.append(ev["text"])
                    elif ev.get("type") == "turn_complete":
                        turn_done = True
                        break
                    elif ev.get("type") == "error":
                        pytest.fail(f"WebSocket error event: {ev}")

            assert pcm_bytes > 0, "Expected 24kHz PCM audio bytes from /ws/live"
            assert len(transcripts) > 0, "Expected output_transcription events from /ws/live"
            assert turn_done, "Expected turn_complete event from /ws/live"
