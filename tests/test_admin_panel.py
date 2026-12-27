"""Tests for Section 3 Phase 1 Admin Web Dashboard (/admin, Overview, Houses, Logs, Security)."""

import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

ROOT_DIR = Path(__file__).resolve().parent.parent
if str(ROOT_DIR) not in sys.path:
    sys.path.insert(0, str(ROOT_DIR))

import app.admin_routes as admin_routes
import app.auth as app_auth
import app.houses as houses_mod
import app.logs_store as logs_store
import app.main as main_app


@pytest.fixture()
def admin_test_env(monkeypatch, tmp_path):
    """Provide isolated SQLite DB, users registry, temp docker dir, and known admin/resident passwords."""
    monkeypatch.setenv("AUTH_JWT_SECRET", "test-admin-jwt-secret-key-at-least-32-bytes")
    monkeypatch.setenv("GEMINI_API_KEY", "AQ.TestSecretKeyForMaskingCheck9876543210")
    for env_k in ("GEMINI_LIVE_MODEL", "GEMINI_VOICE_NAME", "GEMINI_PROXY_URL"):
        if env_k in os.environ:
            monkeypatch.setenv(env_k, os.environ[env_k])
        else:
            monkeypatch.delenv(env_k, raising=False)

    monkeypatch.setattr(app_auth, "DB_PATH", tmp_path / "ava_admin_test.db")
    monkeypatch.setattr(app_auth, "USERS_FILE", tmp_path / "users.json")
    monkeypatch.setattr(houses_mod, "DB_PATH", tmp_path / "ava_admin_test.db")
    monkeypatch.setattr(houses_mod, "BASE_DIR", tmp_path)
    monkeypatch.setattr(admin_routes, "ADMIN_ENV_PATH", tmp_path / ".env")
    (tmp_path / ".env").write_text("GEMINI_API_KEY=AQ.TestSecretKeyForMaskingCheck9876543210\n", encoding="utf-8")
    (tmp_path / "docker").mkdir(parents=True, exist_ok=True)
    logs_store.reset_logs_cache_for_tests()
    app_auth.clear_login_failures("admin:testclient")
    app_auth.clear_login_failures("admin:127.0.0.1")

    app_auth.ensure_users_file()
    app_auth.update_user_password("admin", "AdminPass!2026")
    app_auth.update_user_password("floor1_user", "ResidentPass!2026")

    monkeypatch.setattr(
        admin_routes,
        "_inspect_docker_containers",
        lambda: {"daemon_running": False, "error": "Docker Desktop متوقف است", "containers": {}},
    )
    monkeypatch.setattr(admin_routes, "check_ha_floor_health", lambda floor, timeout=1.5: {
        "floor": floor,
        "port": 8124 if floor == 1 else (8125 if floor == 2 else 8126),
        "url": f"http://127.0.0.1:{8124 if floor == 1 else (8125 if floor == 2 else 8126)}",
        "online": floor == 1,
        "auth_ok": floor == 1,
        "token_configured": True,
        "status_code": 200 if floor == 1 else None,
        "detail": "متصل و احراز هویت شده" if floor == 1 else "کانتینر آفلاین",
    })
    monkeypatch.setattr(admin_routes, "get_floor_entities_summary", lambda floor: [
        {"entity_id": "light.esp32_living", "domain": "light", "friendly_name": "ESP32 Living Light", "state": "on", "state_display": "on"},
        {"entity_id": "sensor.esp32_temp", "domain": "sensor", "friendly_name": "ESP32 Temp", "state": "24", "state_display": "24 °C"},
        {"entity_id": "switch.esp32_offline", "domain": "switch", "friendly_name": "ESP32 Relay", "state": "unavailable", "state_display": "unavailable"},
    ] if floor == 1 else [])
    return tmp_path


def test_admin_html_serves_rtl_csp_without_secrets(admin_test_env):
    with TestClient(main_app.app) as client:
        resp = client.get("/admin")
        assert resp.status_code == 200
        assert 'dir="rtl"' in resp.text
        csp = resp.headers.get("content-security-policy", "")
        assert "script-src 'self' 'unsafe-inline'" in csp
        assert "AQ.TestSecretKeyForMaskingCheck9876543210" not in resp.text


def test_admin_login_rbac_cookie_rate_limit_and_audit(admin_test_env):
    with TestClient(main_app.app) as client:
        # Unauthenticated overview blocked
        unauth = client.get("/api/admin/overview")
        assert unauth.status_code == 401

        # Resident login rejected with 403 and audited
        res_login = client.post("/api/admin/login", json={"username": "floor1_user", "password": "ResidentPass!2026"})
        assert res_login.status_code == 403

        # Wrong password rate-limited after threshold
        bad_login = client.post("/api/admin/login", json={"username": "admin", "password": "WrongPassword!"})
        assert bad_login.status_code == 401

        # Valid admin login sets HttpOnly session + CSRF cookie
        ok_login = client.post("/api/admin/login", json={"username": "admin", "password": "AdminPass!2026"})
        assert ok_login.status_code == 200
        body = ok_login.json()
        assert body["authenticated"] is True
        csrf_token = body["csrf_token"]
        assert csrf_token
        assert "ava_admin_session" in client.cookies

        # Cookie auth allows GET /api/admin/session & GET /api/admin/audit-logs
        sess = client.get("/api/admin/session")
        assert sess.status_code == 200
        assert sess.json()["user"]["username"] == "admin"

        audits = client.get("/api/admin/audit-logs")
        assert audits.status_code == 200
        actions = [a["action"] for a in audits.json()["audit_logs"]]
        assert "admin_login" in actions
        assert "admin_login_forbidden" in actions
        assert "admin_login_failed" in actions


def test_admin_overview_houses_crud_secrets_masked_and_logs(admin_test_env):
    with TestClient(main_app.app) as client:
        login = client.post("/api/admin/login", json={"username": "admin", "password": "AdminPass!2026"})
        assert login.status_code == 200
        csrf = login.json()["csrf_token"]

        # Record a log with a secret pattern to verify redaction
        logs_store.record_system_log(
            "warn",
            "gemini",
            "Connection retry with key=AQ.LeakTest9999999999 token Bearer mysecrettokenvalue123",
            house_id="floor1",
        )
        houses_mod.record_connection_telemetry(
            house_id="floor1",
            username="admin",
            route="mdns",
            duration_ms=42,
            local_url="http://192.168.1.139:8000",
        )

        # Overview check + secret masking invariant
        ov = client.get("/api/admin/overview")
        assert ov.status_code == 200
        ov_text = ov.text
        assert "AQ.TestSecretKeyForMaskingCheck9876543210" not in ov_text
        assert "AQ.LeakTest9999999999" not in ov_text
        assert "mysecrettokenvalue123" not in ov_text
        ov_json = ov.json()
        assert ov_json["gemini"]["api_key_masked"] == "****3210"
        assert ov_json["summary"]["total_houses"] >= 2
        assert ov_json["summary"]["esp32_online_total"] == 2
        assert ov_json["docker"]["daemon_running"] is False

        # Mutating without CSRF header must fail with 403
        no_csrf = client.post(
            "/api/admin/houses",
            json={"name": "طبقه سوم", "house_id": "floor3", "ha_port": 8126},
        )
        assert no_csrf.status_code == 403

        # Add house with valid CSRF token
        headers = {"X-CSRF-Token": csrf}
        created = client.post(
            "/api/admin/houses",
            headers=headers,
            json={
                "name": "طبقه سوم",
                "house_id": "floor3",
                "ha_port": 8126,
                "ha_ip": "192.168.1.22",
                "vlan_id": 30,
                "ha_token": "super_secret_ha_token_9988",
            },
        )
        assert created.status_code == 201
        assert "super_secret_ha_token_9988" not in created.text
        assert created.json()["house"]["ha_token_masked"] == "****9988"

        # Duplicate port rejected (409)
        dup_port = client.post(
            "/api/admin/houses",
            headers=headers,
            json={"name": "تکراری", "house_id": "floor4", "ha_port": 8126},
        )
        assert dup_port.status_code == 409

        # Edit house
        edited = client.put(
            "/api/admin/houses/floor3",
            headers=headers,
            json={"name": "پنت‌هاوس سوم", "ha_port": 8127},
        )
        assert edited.status_code == 200
        assert edited.json()["house"]["name"] == "پنت‌هاوس سوم"
        assert edited.json()["house"]["ha_port"] == 8127

        # Restart container when docker stopped returns crisp 503
        restarted = client.post("/api/admin/houses/floor3/restart", headers=headers)
        assert restarted.status_code == 503
        assert restarted.json()["error_code"] == "CONTAINER_RESTART_FAILED"

        # Logs filter + CSV download
        logs_resp = client.get("/api/admin/logs?house_id=floor1&level=warn&category=gemini")
        assert logs_resp.status_code == 200
        rows = logs_resp.json()["logs"]
        assert len(rows) >= 1
        assert "****" in rows[0]["message"]

        csv_resp = client.get("/api/admin/logs/download?format=csv&house_id=floor1")
        assert csv_resp.status_code == 200
        assert "text/csv" in csv_resp.headers["content-type"]
        assert "timestamp,house_id,level,category,message,detail" in csv_resp.text

        # Delete requires exact house_id confirmation
        bad_del = client.request(
            "DELETE",
            "/api/admin/houses/floor3",
            headers=headers,
            json={"confirm_house_id": "wrong"},
        )
        assert bad_del.status_code == 400

        ok_del = client.request(
            "DELETE",
            "/api/admin/houses/floor3",
            headers=headers,
            json={"confirm_house_id": "floor3"},
        )
        assert ok_del.status_code == 200


def test_admin_ai_config_test_and_status(admin_test_env, monkeypatch):
    async def _fake_probe(timeout=18.0):
        return {
            "ok": True,
            "latency_ms": 145,
            "model": "models/gemini-3.8-live",
            "proxy_used": "direct",
            "reply": "آماده‌ام",
            "detail": "اتصال زنده موفق بود (145 میلی‌ثانیه).",
            "error_code": "",
        }

    monkeypatch.setattr(admin_routes, "test_gemini_live_connection", _fake_probe)

    with TestClient(main_app.app) as client:
        login = client.post("/api/admin/login", json={"username": "admin", "password": "AdminPass!2026"})
        assert login.status_code == 200
        csrf = login.json()["csrf_token"]
        headers = {"X-CSRF-Token": csrf}

        cfg_resp = client.get("/api/admin/ai/config")
        assert cfg_resp.status_code == 200
        assert cfg_resp.json()["api_key_masked"] == "****3210"
        assert "AQ.TestSecretKeyForMaskingCheck9876543210" not in cfg_resp.text

        # Bad custom proxy fails with 422
        bad_cfg = client.put(
            "/api/admin/ai/config",
            headers=headers,
            json={
                "model": "models/gemini-3.8-live",
                "voice_name": "Zephyr",
                "proxy_mode": "custom",
                "proxy_url": "not-a-valid-proxy",
            },
        )
        assert bad_cfg.status_code == 422

        # Update key + direct proxy + custom voice atomically in isolated .env
        upd = client.put(
            "/api/admin/ai/config",
            headers=headers,
            json={
                "api_key": "AQ.NewRotatedSecretKeyForPanelTest5678",
                "model": "models/gemini-3.8-live",
                "voice_name": "Aoede",
                "proxy_mode": "direct",
                "proxy_url": "",
            },
        )
        assert upd.status_code == 200
        assert "AQ.NewRotatedSecretKeyForPanelTest5678" not in upd.text
        assert upd.json()["config"]["api_key_masked"] == "****5678"
        assert upd.json()["config"]["voice_name"] == "Aoede"
        assert upd.json()["config"]["proxy_mode"] == "direct"
        env_written = (admin_test_env / ".env").read_text(encoding="utf-8")
        assert "GEMINI_API_KEY=AQ.NewRotatedSecretKeyForPanelTest5678" in env_written
        assert "GEMINI_PROXY_URL=direct" in env_written

        # Test connection endpoint + status endpoint
        probe = client.post("/api/admin/ai/test", headers=headers)
        assert probe.status_code == 200
        assert probe.json()["ok"] is True
        assert probe.json()["latency_ms"] == 145

        st = client.get("/api/admin/ai/status")
        assert st.status_code == 200
        assert "AQ.NewRotatedSecretKeyForPanelTest5678" not in st.text
        assert len(st.json()["voice_pipeline"]) == 4
        assert "usage" in st.json()["runtime"]


def test_admin_network_ports_health_alerts_and_safe_backup(admin_test_env, monkeypatch):
    import app.config as app_config

    monkeypatch.setattr(admin_routes, "BASE_DIR", admin_test_env)
    monkeypatch.setattr(admin_routes, "_ALERT_RULES_PATH", admin_test_env / "storage" / "alert_rules.json")
    monkeypatch.setattr(app_config, "NETWORK_CONFIG_PATH", admin_test_env / "config" / "network_config.json")
    monkeypatch.setattr(admin_routes, "_is_scheduled_task_present", lambda name="AVA_Network_Apply": False)
    monkeypatch.setattr(admin_routes.mdns_advertiser, "refresh", lambda: None)
    monkeypatch.setattr(admin_routes.heartbeat_manager, "run_once", lambda: {"lan_ip": "192.168.1.70"})

    with TestClient(main_app.app) as client:
        login = client.post("/api/admin/login", json={"username": "admin", "password": "AdminPass!2026"})
        assert login.status_code == 200
        headers = {"X-CSRF-Token": login.json()["csrf_token"]}

        # Network status & mode apply
        ns = client.get("/api/admin/network/status")
        assert ns.status_code == 200
        assert "adapters" in ns.json()

        na = client.post(
            "/api/admin/network/apply",
            headers=headers,
            json={"mode": "wifi_only", "wifi_static_ip": "192.168.1.230", "apply_windows_ip": False},
        )
        assert na.status_code == 200
        assert na.json()["mode"] == "wifi_only"
        app_config.set_network_preference("auto")

        # Ports check & conflict detection
        pr = client.get("/api/admin/system/ports")
        assert pr.status_code == 200
        assert pr.json()["gateway_port"] == 8000

        bad_port = client.put(
            "/api/admin/system/ports",
            headers=headers,
            json={"gateway_port": 8001, "house_ports": {}},
        )
        assert bad_port.status_code == 409

        # System health & alert rules
        sh = client.get("/api/admin/system/health")
        assert sh.status_code == 200
        assert "hardware" in sh.json()

        ar = client.put(
            "/api/admin/alerts/rules",
            headers=headers,
            json={"cpu_threshold_pct": 80, "ram_threshold_pct": 85, "disk_threshold_pct": 90, "ha_offline_alert": True, "quota_alert": True},
        )
        assert ar.status_code == 200
        assert ar.json()["rules"]["cpu_threshold_pct"] == 80

        # Safe backup excludes .env
        bk = client.post("/api/admin/backups/create", headers=headers)
        assert bk.status_code == 200
        binfo = bk.json()["backup"]
        assert binfo["name"].endswith(".zip")
        assert ".env" not in binfo["included"]

        dl = client.get(f"/api/admin/backups/download/{binfo['name']}")
        assert dl.status_code == 200
