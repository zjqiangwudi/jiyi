import json
from pathlib import Path
import sqlite3
import tempfile
import unittest

from fastapi.testclient import TestClient

from desktop_server.amap import AmapConfig
from desktop_server.app import ACCOUNT_QUOTA, create_app
from desktop_server.store import password_hash


class AdministrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.app = create_app(Path(self.temp.name) / "data", amap_config=AmapConfig())
        self.store = self.app.state.store
        self.client = TestClient(self.app)
        code = (self.store.directory / "首次设置码.txt").read_text(encoding="utf-8")
        result = self.client.post("/api/v2/setup", json={"name": "owner", "password": "owner-password", "setupCode": code}).json()
        self.auth = {"Authorization": "Bearer " + result["token"]}
        invite = self.client.post("/api/v2/invites", headers=self.auth).json()["code"]
        result = self.client.post("/api/v2/register", json={"name": "friend", "password": "friend-password", "invite": invite}).json()
        self.friend = {"Authorization": "Bearer " + result["token"]}
        self.friend_id = self.store.one("SELECT id FROM users WHERE name='friend'")["id"]
        self.owner_id = self.store.one("SELECT id FROM users WHERE name='owner'")["id"]

    def tearDown(self):
        self.client.close()
        self.store.db.close()
        self.temp.cleanup()

    def test_admin_capacity_and_members_do_not_disclose_passwords_or_paths(self):
        for url in ("/api/v2/admin/storage", "/api/v2/admin/members"):
            self.assertEqual(self.client.get(url).status_code, 401)
            self.assertEqual(self.client.get(url, headers=self.friend).status_code, 403)
        response = self.client.get("/api/v2/admin/storage", headers=self.auth)
        data = response.json()
        self.assertEqual(data["memberCount"], 2)
        self.assertEqual(data["activeMemberCount"], 2)
        self.assertEqual(data["accountQuotaBytes"], ACCOUNT_QUOTA)
        self.assertGreaterEqual(data["totalBytes"], data["freeBytes"])
        self.assertEqual(data["mediaBytes"], 0)
        members = self.client.get("/api/v2/admin/members", headers=self.auth)
        self.assertEqual(len(members.json()), 2)
        self.assertTrue(members.json()[0]["admin"])
        for item in members.json():
            self.assertEqual(set(item), {"id", "name", "admin", "disabled", "mediaBytes", "recordCount", "activeSessionCount"})
        for body in (response.text, members.text):
            self.assertNotIn(str(self.store.directory), body)
            self.assertNotIn("owner-password", body)
            self.assertNotIn("friend-password", body)
            self.assertNotIn("password", body)

    def test_disable_revokes_access_without_deleting_records_or_public_copies(self):
        record = {"id": "friend-local", "title": "保留的记录", "route": {"points": []}, "checkIns": []}
        self.client.post("/api/v2/records", headers=self.friend, json=record)
        url = "/api/v2/admin/members/" + self.friend_id + "/disabled"
        self.assertEqual(self.client.post(url, headers=self.friend, json={"disabled": True}).status_code, 403)
        self.assertEqual(self.client.post(url, headers=self.auth, json={"disabled": "true"}).status_code, 400)
        self.assertEqual(self.client.post(url, headers=self.auth, json={"disabled": True}).status_code, 200)
        self.assertEqual(self.client.get("/api/v2/me", headers=self.friend).status_code, 401)
        self.assertEqual(self.client.post("/api/v2/login", json={"name": "friend", "password": "friend-password"}).status_code, 401)
        self.assertEqual(self.store.one("SELECT COUNT(*) n FROM records WHERE owner=?", (self.friend_id,))["n"], 1)
        self.assertEqual(self.client.get("/api/v2/admin/storage", headers=self.auth).json()["activeMemberCount"], 1)
        self.assertEqual(self.client.post(url, headers=self.auth, json={"disabled": False}).status_code, 200)
        self.assertEqual(self.client.get("/api/v2/me", headers=self.friend).status_code, 401)
        fresh = self.client.post("/api/v2/login", json={"name": "friend", "password": "friend-password"})
        self.assertEqual(fresh.status_code, 200)
        fresh_auth = {"Authorization": "Bearer " + fresh.json()["token"]}
        self.assertEqual(len(self.client.get("/api/v2/records/owned", headers=fresh_auth).json()), 1)
        self.assertEqual(self.client.post("/api/v2/admin/members/" + self.owner_id + "/disabled", headers=self.auth, json={"disabled": True}).status_code, 400)
        self.assertEqual(self.client.get("/api/v2/me", headers=self.auth).status_code, 200)

    def test_member_password_reset_revokes_all_sessions_and_protects_admin(self):
        second = self.client.post("/api/v2/login", json={"name": "friend", "password": "friend-password"}).json()["token"]
        url = "/api/v2/admin/members/" + self.friend_id + "/password"
        self.assertEqual(self.client.post(url, headers=self.friend, json={"password": "next-password"}).status_code, 403)
        self.assertEqual(self.client.post(url, headers=self.auth, json={"password": "short"}).status_code, 400)
        result = self.client.post(url, headers=self.auth, json={"password": "next-password"})
        self.assertEqual(result.json(), {"ok": True, "sessionsRevoked": True})
        for auth in (self.friend, {"Authorization": "Bearer " + second}):
            self.assertEqual(self.client.get("/api/v2/me", headers=auth).status_code, 401)
        self.assertEqual(self.client.post("/api/v2/login", json={"name": "friend", "password": "friend-password"}).status_code, 401)
        self.assertEqual(self.client.post("/api/v2/login", json={"name": "friend", "password": "next-password"}).status_code, 200)
        self.assertNotIn("next-password", self.store.one("SELECT password FROM users WHERE id=?", (self.friend_id,))["password"])
        own_url = "/api/v2/admin/members/" + self.owner_id + "/password"
        self.assertEqual(self.client.post(own_url, headers=self.auth, json={"password": "other-password"}).status_code, 400)
        self.assertEqual(self.client.get("/api/v2/me", headers=self.auth).status_code, 200)


class LegacyMigrationTests(unittest.TestCase):
    def test_legacy_four_column_users_gain_disabled_without_losing_login_or_records(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            connection = sqlite3.connect(root / "jiyi.sqlite3")
            connection.executescript("""CREATE TABLE users(id TEXT PRIMARY KEY,name TEXT UNIQUE NOT NULL,
                password TEXT NOT NULL,admin INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE records(id TEXT PRIMARY KEY,owner TEXT NOT NULL,local_id TEXT NOT NULL,
                title TEXT NOT NULL,payload TEXT NOT NULL,visibility TEXT NOT NULL DEFAULT 'private',
                updated REAL NOT NULL,UNIQUE(owner,local_id));""")
            connection.execute("INSERT INTO users VALUES(?,?,?,1)", ("old-owner", "legacy", password_hash("legacy-password")))
            payload = {"id": "old-local", "title": "以前的记录", "route": {"points": []}, "checkIns": []}
            connection.execute("INSERT INTO records VALUES(?,?,?,?,?,?,?)", ("old-record", "old-owner", "old-local", "以前的记录", json.dumps(payload), "private", 1))
            connection.commit()
            connection.close()
            app = create_app(root, amap_config=AmapConfig())
            with TestClient(app) as client:
                result = client.post("/api/v2/login", json={"name": "legacy", "password": "legacy-password"})
                self.assertEqual(result.status_code, 200)
                auth = {"Authorization": "Bearer " + result.json()["token"]}
                self.assertEqual(client.get("/api/v2/records/owned", headers=auth).json()[0]["id"], "old-record")
                self.assertEqual(app.state.store.one("SELECT disabled FROM users WHERE id='old-owner'")["disabled"], 0)
            app.state.store.db.close()


if __name__ == "__main__":
    unittest.main()
