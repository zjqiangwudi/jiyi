import io
from datetime import datetime, timedelta, timezone
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient
from PIL import Image

from desktop_server.amap import AmapConfig
from desktop_server.app import create_app


class OpenSourceHardeningTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.directory = Path(self.temp.name) / "data"
        self.app = create_app(self.directory, lan_url="http://192.168.1.8:8788", amap_config=AmapConfig())
        self.store = self.app.state.store
        self.client = TestClient(self.app)
        code = (self.directory / "首次设置码.txt").read_text(encoding="utf-8")
        owner = self.client.post("/api/v2/setup", json={"name": "owner", "password": "owner-password", "setupCode": code}).json()
        self.auth = {"Authorization": "Bearer " + owner["token"]}
        invite = self.client.post("/api/v2/invites", headers=self.auth).json()["code"]
        friend = self.client.post("/api/v2/register", json={"name": "friend", "password": "friend-password", "invite": invite}).json()
        self.friend = {"Authorization": "Bearer " + friend["token"]}

    def tearDown(self):
        self.client.close()
        self.store.db.close()
        self.temp.cleanup()

    def upload_photo(self, color="green"):
        buf = io.BytesIO()
        Image.new("RGB", (40, 40), color).save(buf, "JPEG")
        res = self.client.post("/api/v2/media", headers=self.auth, content=buf.getvalue())
        self.assertEqual(res.status_code, 201, res.text)
        return res.json()["id"]

    def make_record(self, local_id="walk-1", photo_ids=()):
        start = datetime(2026, 11, 5, tzinfo=timezone.utc)
        points = [{"latitude": 30.0, "longitude": 120.0 + i * 0.001, "segment": 0,
                   "timestamp": (start + timedelta(seconds=i * 30)).isoformat(), "accuracy": 5} for i in range(6)]
        stops = [{"id": f"stop-{i}", "title": f"点 {i}", "note": "备注", "location": points[min(i, 5)], "photoId": pid}
                 for i, pid in enumerate(photo_ids)]
        return {"id": local_id, "title": "测试徒步", "route": {"points": points, "status": "stopped"}, "checkIns": stops}

    def test_rate_limit_counts_failures_only_and_separates_trusted_proxy_ips(self):
        # 25 successful logins must never trigger 429.
        for _ in range(25):
            res = self.client.post("/api/v2/login", json={"name": "owner", "password": "owner-password"})
            self.assertEqual(res.status_code, 200)
        # Behind a trusted proxy, each client IP has its own failure bucket.
        with patch.dict("os.environ", {"JIYI_TRUST_PROXY": "1"}):
            for _ in range(20):
                res = self.client.post(
                    "/api/v2/login",
                    headers={"CF-Connecting-IP": "203.0.113.10"},
                    json={"name": "owner", "password": "wrong-password"},
                )
                self.assertEqual(res.status_code, 401)
            blocked = self.client.post(
                "/api/v2/login",
                headers={"CF-Connecting-IP": "203.0.113.10"},
                json={"name": "owner", "password": "owner-password"},
            )
            self.assertEqual(blocked.status_code, 429)
            other_ip = self.client.post(
                "/api/v2/login",
                headers={"CF-Connecting-IP": "203.0.113.11"},
                json={"name": "owner", "password": "owner-password"},
            )
            self.assertEqual(other_ip.status_code, 200)

    def test_cache_control_headers_differentiate_static_media_and_api(self):
        self.assertEqual(self.client.get("/static/app.js").headers["cache-control"], "public, max-age=3600")
        self.assertEqual(self.client.get("/api/v2/status").headers["cache-control"], "no-store")
        photo = self.upload_photo()
        self.assertEqual(self.client.get("/api/v2/media/" + photo, headers=self.auth).headers["cache-control"], "private, no-cache")
        rid = self.client.post("/api/v2/records", headers=self.auth, json=self.make_record(photo_ids=[photo])).json()["id"]
        share = self.client.post("/api/v2/shares", headers=self.auth, json={"recordId": rid, "hideEndpoints": False}).json()
        self.assertEqual(self.client.get(f"/s/{share['id']}/media/{photo}").headers["cache-control"], "private, no-cache")

    def test_runtime_public_url_config_and_quick_tunnel_invite(self):
        self.assertEqual(self.client.put("/api/v2/admin/config/public", headers=self.friend, json={"publicUrl": "https://jiyi.example.com"}).status_code, 403)
        self.assertEqual(self.client.put("/api/v2/admin/config/public", headers=self.auth, json={"publicUrl": "http://insecure.example.com"}).status_code, 400)
        saved = self.client.put("/api/v2/admin/config/public", headers=self.auth, json={"publicUrl": "https://jiyi.example.com/"})
        self.assertEqual(saved.status_code, 200, saved.text)
        self.assertEqual(saved.json()["cloudflare"]["publicUrl"], "https://jiyi.example.com")
        self.assertEqual(self.client.get("/api/v2/status").json()["publicBaseUrl"], "https://jiyi.example.com")
        self.assertEqual(self.client.post("/api/v2/invites", headers=self.auth).json()["serviceUrl"], "https://jiyi.example.com")
        # Quick Tunnel requests override even a stale configured URL.
        qt_invite = self.client.post(
            "/api/v2/invites",
            headers={**self.auth, "Host": "demo-walk.trycloudflare.com", "X-Forwarded-Proto": "https"},
        )
        self.assertEqual(qt_invite.json()["serviceUrl"], "https://demo-walk.trycloudflare.com")
        # Clearing saved publicUrl falls back to LAN address.
        cleared = self.client.put("/api/v2/admin/config/public", headers=self.auth, json={"publicUrl": ""})
        self.assertEqual(cleared.status_code, 200)
        self.assertEqual(self.client.get("/api/v2/status").json()["publicBaseUrl"], "")
        self.assertEqual(self.client.post("/api/v2/invites", headers=self.auth).json()["serviceUrl"], "http://192.168.1.8:8788")

    def test_delete_record_cleans_only_unreferenced_orphan_media(self):
        p_orphan = self.upload_photo("red")
        p_shared = self.upload_photo("blue")
        rid = self.client.post("/api/v2/records", headers=self.auth, json=self.make_record("walk-del", [p_orphan, p_shared])).json()["id"]
        # Publish a discovery referencing only p_shared (stop-1).
        disc = self.client.post("/api/v2/discover", headers=self.auth, json={"recordId": rid, "selectedCheckInIds": ["stop-1"], "hideEndpoints": False})
        self.assertEqual(disc.status_code, 201, disc.text)
        # Non-owner cannot delete.
        self.assertEqual(self.client.delete("/api/v2/records/" + rid, headers=self.friend).status_code, 404)
        # Owner deletes the record backup.
        deleted = self.client.delete("/api/v2/records/" + rid, headers=self.auth)
        self.assertEqual(deleted.status_code, 200, deleted.text)
        self.assertEqual(deleted.json(), {"deleted": True, "cleanedMedia": 1})
        self.assertEqual(self.client.get("/api/v2/records/" + rid, headers=self.auth).status_code, 404)
        # Orphan photo is gone from DB and disk, while discovery-referenced photo stays available.
        self.assertIsNone(self.store.one("SELECT id FROM media WHERE id=?", (p_orphan,)))
        self.assertFalse((self.directory / "media" / (p_orphan + ".original")).exists())
        self.assertIsNotNone(self.store.one("SELECT id FROM media WHERE id=?", (p_shared,)))
        self.assertEqual(self.client.get("/api/v2/media/" + p_shared, headers=self.friend).status_code, 200)

    def test_self_change_password_and_logout_others(self):
        other_login = self.client.post("/api/v2/login", json={"name": "owner", "password": "owner-password"}).json()
        other_auth = {"Authorization": "Bearer " + other_login["token"]}
        # Revoke other sessions while staying signed in.
        revoked = self.client.post("/api/v2/logout-others", headers=self.auth)
        self.assertEqual(revoked.status_code, 200)
        self.assertEqual(revoked.json()["revoked"], 1)
        self.assertEqual(self.client.get("/api/v2/me", headers=other_auth).status_code, 401)
        self.assertEqual(self.client.get("/api/v2/me", headers=self.auth).status_code, 200)
        # Wrong current password fails.
        self.assertEqual(self.client.post("/api/v2/me/password", headers=self.auth, json={"currentPassword": "bad-password", "newPassword": "new-password-123"}).status_code, 401)
        # Short new password fails.
        self.assertEqual(self.client.post("/api/v2/me/password", headers=self.auth, json={"currentPassword": "owner-password", "newPassword": "short"}).status_code, 400)
        # Admin can change their own password and get a fresh token.
        changed = self.client.post("/api/v2/me/password", headers=self.auth, json={"currentPassword": "owner-password", "newPassword": "new-password-123"})
        self.assertEqual(changed.status_code, 200, changed.text)
        fresh_auth = {"Authorization": "Bearer " + changed.json()["token"]}
        self.assertEqual(self.client.get("/api/v2/me", headers=self.auth).status_code, 401)
        self.assertEqual(self.client.get("/api/v2/me", headers=fresh_auth).status_code, 200)
        self.assertEqual(self.client.post("/api/v2/login", json={"name": "owner", "password": "owner-password"}).status_code, 401)
        self.assertEqual(self.client.post("/api/v2/login", json={"name": "owner", "password": "new-password-123"}).status_code, 200)

    def test_sample_validation_rejects_malformed_coordinates(self):
        for bad_point in (
            {"latitude": "not-a-number", "longitude": 120.0},
            {"latitude": 95.0, "longitude": 120.0},
            {"latitude": 30.0, "longitude": -181.0},
            {"latitude": 30.0, "longitude": 120.0, "segment": True},
            {"latitude": 30.0, "longitude": 120.0, "segment": -1},
        ):
            payload = {"id": "bad-walk", "title": "坏点", "route": {"points": [bad_point]}, "checkIns": []}
            res = self.client.post("/api/v2/records", headers=self.auth, json=payload)
            self.assertEqual(res.status_code, 400, f"Expected 400 for {bad_point}, got {res.status_code}")


if __name__ == "__main__":
    unittest.main()
