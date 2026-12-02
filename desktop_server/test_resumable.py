import asyncio
import hashlib
import io
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest
from unittest.mock import patch

from fastapi import HTTPException
from fastapi.testclient import TestClient
from PIL import Image

from desktop_server.amap import AmapConfig
from desktop_server.app import create_app
from desktop_server.resumable import CHUNK_SIZE, MIN_FREE


class ResumableTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.directory = Path(self.temp.name) / "data"
        self.app = create_app(self.directory, amap_config=AmapConfig())
        self.store = self.app.state.store
        self.client = TestClient(self.app)
        code = (self.directory / "首次设置码.txt").read_text(encoding="utf-8")
        owner = self.client.post("/api/v2/setup", json={"name": "owner", "password": "owner-password", "setupCode": code}).json()
        self.auth = {"Authorization": "Bearer " + owner["token"]}
        invite = self.client.post("/api/v2/invites", headers=self.auth).json()["code"]
        friend = self.client.post("/api/v2/register", json={"name": "friend", "password": "friend-password", "invite": invite}).json()
        self.friend = {"Authorization": "Bearer " + friend["token"]}
        image = io.BytesIO()
        Image.new("RGB", (50, 40), "green").save(image, "JPEG")
        self.raw = image.getvalue() + b"upload-resume-padding" * ((CHUNK_SIZE // 20) + 5)

    def tearDown(self):
        self.client.close()
        self.store.db.close()
        self.temp.cleanup()

    def initialize(self, raw=None, kind="photo", auth=None):
        raw = self.raw if raw is None else raw
        result = self.client.post("/api/v2/media/uploads", headers=auth or self.auth,
                                  json={"kind": kind, "size": len(raw), "sha256": hashlib.sha256(raw).hexdigest()})
        self.assertEqual(result.status_code, 200, result.text)
        return result.json()

    def put(self, identifier, offset, raw, client=None, auth=None):
        return (client or self.client).put("/api/v2/media/uploads/" + identifier + "?offset=" + str(offset),
                                           headers=auth or self.auth, content=raw)

    def finish(self, identifier, client=None, auth=None):
        return (client or self.client).post("/api/v2/media/uploads/" + identifier + "/complete", headers=auth or self.auth)

    def test_resume_survives_new_server_and_completion_is_idempotent(self):
        upload = self.initialize()
        self.assertLessEqual(upload["chunkSize"], 2 * 1024**2)
        first = CHUNK_SIZE // 2
        self.assertEqual(self.put(upload["id"], 0, self.raw[:first]).json(), {"offset": first})
        restored = create_app(self.directory, amap_config=AmapConfig())
        try:
            with TestClient(restored) as client:
                request = {"kind": "photo", "size": len(self.raw), "sha256": hashlib.sha256(self.raw).hexdigest()}
                resume = client.post("/api/v2/media/uploads", headers=self.auth, json=request).json()
                self.assertEqual(resume["id"], upload["id"])
                self.assertEqual(resume["offset"], first)
                self.assertEqual(self.put(resume["id"], first, self.raw[first:], client=client).status_code, 200)
                completed = self.finish(resume["id"], client=client)
                self.assertEqual(completed.status_code, 200, completed.text)
                media_id = completed.json()["id"]
                self.assertEqual(self.finish(resume["id"], client=client).json()["id"], media_id)
                self.assertEqual(client.get("/api/v2/media/" + media_id + "/original", headers=self.auth).content, self.raw)
                self.assertFalse((self.directory / "uploads" / (resume["id"] + ".part")).exists())
                dedup = client.post("/api/v2/media/uploads", headers=self.auth, json=request).json()
                self.assertEqual(dedup["mediaId"], media_id)
                self.assertEqual(restored.state.store.one("SELECT COUNT(*) n FROM media")["n"], 1)
        finally:
            restored.state.store.db.close()

    def test_owner_isolation_and_existing_media_hash_deduplication(self):
        media = self.client.post("/api/v2/media", headers=self.auth, content=self.raw).json()["id"]
        upload = self.initialize()
        self.assertEqual(upload["mediaId"], media)
        self.assertEqual(upload["offset"], len(self.raw))
        friend_upload = self.initialize(auth=self.friend)
        self.assertIsNone(friend_upload["mediaId"])
        self.assertEqual(friend_upload["offset"], 0)
        url = "/api/v2/media/uploads/" + upload["id"]
        for method, endpoint, options in (("get", url, {}), ("put", url + "?offset=0", {"content": b"x"}),
                                           ("post", url + "/complete", {})):
            self.assertEqual(getattr(self.client, method)(endpoint, headers=self.friend, **options).status_code, 404)
            self.assertEqual(getattr(self.client, method)(endpoint, **options).status_code, 401)
        self.assertEqual(self.client.get("/api/v2/media/uploads/not-valid-id", headers=self.auth).status_code, 404)

    def test_offset_bounds_and_hash_mismatch_do_not_commit_corrupt_content(self):
        upload = self.initialize()
        identifier = upload["id"]
        self.assertEqual(self.put(identifier, 1, b"x").status_code, 409)
        self.assertEqual(self.put(identifier, 0, b"x" * (CHUNK_SIZE + 1)).status_code, 413)
        self.assertEqual(self.put(identifier, -1, b"x").status_code, 400)
        self.assertEqual(self.finish(identifier).status_code, 409)
        for offset in range(0, len(self.raw), CHUNK_SIZE):
            self.assertEqual(self.put(identifier, offset, b"z" * min(CHUNK_SIZE, len(self.raw) - offset)).status_code, 200)
        self.assertEqual(self.finish(identifier).status_code, 400)
        status = self.client.get("/api/v2/media/uploads/" + identifier, headers=self.auth).json()
        self.assertEqual(status["offset"], 0)
        for offset in range(0, len(self.raw), CHUNK_SIZE):
            self.assertEqual(self.put(identifier, offset, self.raw[offset:offset + CHUNK_SIZE]).status_code, 200)
        self.assertEqual(self.finish(identifier).status_code, 200)

    def test_uncommitted_tail_and_failed_database_commit_roll_back(self):
        identifier = self.initialize()["id"]
        self.assertEqual(self.put(identifier, 0, self.raw[:100]).status_code, 200)
        path = self.app.state.uploads.path(identifier)
        with path.open("ab") as output:
            output.write(b"uncommitted-tail")
        self.assertEqual(self.client.get("/api/v2/media/uploads/" + identifier, headers=self.auth).json()["offset"], 100)
        self.assertEqual(path.stat().st_size, 100)
        original_write = self.store.write
        def fail_commit(sql, args=()):
            if sql.startswith("UPDATE media_uploads SET offset="):
                raise OSError("simulated disk failure")
            return original_write(sql, args)
        with patch.object(self.store, "write", side_effect=fail_commit):
            failed = self.put(identifier, 100, self.raw[100:200])
        self.assertEqual(failed.status_code, 503)
        self.assertEqual(path.stat().st_size, 100)
        self.assertEqual(self.store.one("SELECT offset FROM media_uploads WHERE id=?", (identifier,))["offset"], 100)
        path.unlink()
        self.assertEqual(self.client.get("/api/v2/media/uploads/" + identifier, headers=self.auth).json()["offset"], 0)

    def test_expiry_quota_disk_and_declared_size_limits(self):
        identifier = self.initialize()["id"]
        self.put(identifier, 0, self.raw[:10])
        path = self.app.state.uploads.path(identifier)
        self.store.write("UPDATE media_uploads SET expires=? WHERE id=?", (time.time() - 1, identifier))
        self.assertEqual(self.client.get("/api/v2/media/uploads/" + identifier, headers=self.auth).status_code, 404)
        replacement = self.initialize()
        self.assertNotEqual(identifier, replacement["id"])
        self.assertFalse(path.exists())
        self.app.state.uploads.quota = 100
        request = {"kind": "photo", "size": 200, "sha256": "a" * 64}
        self.assertEqual(self.client.post("/api/v2/media/uploads", headers=self.auth, json=request).status_code, 413)
        self.app.state.uploads.quota = 10 * 1024**3
        usage = shutil.disk_usage(self.directory)
        with patch("desktop_server.resumable.shutil.disk_usage", return_value=usage._replace(free=MIN_FREE)):
            self.assertEqual(self.client.post("/api/v2/media/uploads", headers=self.auth, json=request).status_code, 507)
        for invalid in ({**request, "size": True}, {**request, "size": 251 * 1024**2}, {**request, "kind": "other"},
                        {**request, "sha256": "../bad"}, {**request, "size": 26 * 1024**2}):
            self.assertEqual(self.client.post("/api/v2/media/uploads", headers=self.auth, json=invalid).status_code, 400)

    def test_concurrent_same_offset_only_commits_one_chunk(self):
        identifier = self.initialize()["id"]
        owner = self.store.one("SELECT id FROM users WHERE name='owner'")["id"]
        async def concurrent():
            return await asyncio.gather(self.app.state.uploads.append(identifier, owner, 0, self.raw[:100]),
                                        self.app.state.uploads.append(identifier, owner, 0, self.raw[:100]),
                                        return_exceptions=True)
        result = asyncio.run(concurrent())
        self.assertEqual(sum(isinstance(item, dict) and item["offset"] == 100 for item in result), 1)
        failures = [item for item in result if isinstance(item, HTTPException)]
        self.assertEqual([item.status_code for item in failures], [409])

    @unittest.skipUnless(shutil.which("ffmpeg"), "FFmpeg not installed")
    def test_video_completion_records_hash_and_deduplicates_retry(self):
        source = Path(self.temp.name) / "tiny.mp4"
        subprocess.run([shutil.which("ffmpeg"), "-v", "error", "-nostdin", "-y", "-f", "lavfi", "-i",
                        "color=c=green:s=64x64:d=0.1", "-c:v", "libx264", "-pix_fmt", "yuv420p", str(source)],
                       check=True, capture_output=True, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        raw = source.read_bytes()
        identifier = self.initialize(raw, "video")["id"]
        self.assertEqual(self.put(identifier, 0, raw).status_code, 200)
        completed = self.finish(identifier)
        self.assertEqual(completed.status_code, 200, completed.text)
        media_id = completed.json()["id"]
        self.assertEqual(self.store.one("SELECT hash FROM media WHERE id=?", (media_id,))["hash"], hashlib.sha256(raw).hexdigest())
        self.assertEqual(self.initialize(raw, "video")["mediaId"], media_id)
        self.assertEqual(self.client.get("/api/v2/media/" + media_id + "/original", headers=self.auth).content, raw)


if __name__ == "__main__":
    unittest.main()
