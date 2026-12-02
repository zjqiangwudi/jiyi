"""Owner restoration/export and selected-route metadata checks; temporary data only."""
from datetime import datetime, timedelta, timezone
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from xml.etree import ElementTree as ET

from fastapi.testclient import TestClient
from PIL import Image

from desktop_server.amap import AmapConfig
from desktop_server.app import create_app
from desktop_server.record_data import record_digest


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.app = create_app(Path(self.temp.name) / "data", amap_config=AmapConfig())
        self.store = self.app.state.store
        self.client = TestClient(self.app)
        code = (self.store.directory / "首次设置码.txt").read_text(encoding="utf-8")
        owner = self.client.post("/api/v2/setup", json={"name": "owner", "password": "owner-password", "setupCode": code}).json()
        self.auth = {"Authorization": "Bearer " + owner["token"]}
        invite = self.client.post("/api/v2/invites", headers=self.auth).json()["code"]
        friend = self.client.post("/api/v2/register", json={"name": "friend", "password": "friend-password", "invite": invite}).json()
        self.friend = {"Authorization": "Bearer " + friend["token"]}
        raw = io.BytesIO()
        Image.new("RGB", (50, 40), "blue").save(raw, "JPEG")
        self.original = raw.getvalue()
        self.photo = self.client.post("/api/v2/media", headers=self.auth, content=self.original).json()["id"]

    def tearDown(self):
        self.client.close()
        self.store.db.close()
        self.temp.cleanup()

    def payload(self, local_id="local-one"):
        start = datetime(2026, 11, 5, tzinfo=timezone.utc)
        points = [{"latitude": 30, "longitude": 120 + i * .001,
                   "timestamp": (start + timedelta(seconds=i * 30)).isoformat(),
                   "altitude": 100 + i, "segment": 0 if i < 3 else 1,
                   "photoPath": "C:/secret/point-path"} for i in range(6)]
        return {"id": local_id, "title": "溪边 <散步> & 秋天", "route": {
            "id": local_id, "title": "溪边 <散步> & 秋天", "startedAt": start.isoformat(),
            "endedAt": (start + timedelta(minutes=3)).isoformat(), "elapsedSeconds": 180,
            "status": "stopped", "points": points, "description": "适合慢慢散步的一段路",
            "difficulty": "轻松", "terrain": "石阶", "transport": "公交站下车",
            "supplies": "自备饮水", "coverCheckInId": "b", "storyOrder": ["b", "a"],
            "followPlan": {"sourceId": "reference", "title": "参考路线", "mode": "reverse",
                           "referencePoints": [{**points[0], "longitude": 121}], "startIndex": 0,
                           "checkpoints": [{"id": "view", "title": "看点", "latitude": 30, "longitude": 121,
                                            "photoPath": "C:/secret/checkpoint-photo.jpg"}]},
            "serverPath": "/private/route-path"},
            "checkIns": [
                {"id": "a", "title": "先拍的一张", "note": "自己的备注", "photoId": self.photo,
                 "photoPath": "C:/secret/phone-photo.jpg", "location": points[1]},
                {"id": "b", "title": "封面", "note": "推荐停下来", "photoId": self.photo, "location": points[4]},
            ]}

    def save(self, payload=None):
        result = self.client.post("/api/v2/records", headers=self.auth, json=payload or self.payload())
        self.assertEqual(result.status_code, 201, result.text)
        return result.json()

    def test_owner_restore_list_media_manifest_and_private_round_trip(self):
        saved = self.save()
        record_id = saved["id"]
        listing = self.client.get("/api/v2/records/owned", headers=self.auth).json()
        self.assertEqual(len(listing), 1)
        self.assertEqual(listing[0]["localId"], "local-one")
        self.assertEqual(listing[0]["photoCount"], 1)  # repeated use of one photo
        self.assertEqual(listing[0]["videoCount"], 0)
        self.assertEqual(listing[0]["sha256"], saved["sha256"])
        response = self.client.get("/api/v2/records/" + record_id + "/restore", headers=self.auth)
        self.assertEqual(response.status_code, 200, response.text)
        recovery = response.json()
        self.assertEqual(recovery["recordId"], record_id)
        self.assertEqual(recovery["localId"], "local-one")
        self.assertEqual(recovery["sha256"], record_digest(recovery["payload"]))
        self.assertEqual(recovery["media"], [{"id": self.photo, "kind": "photo", "mime": "image/jpeg", "bytes": len(self.original)}])
        for secret in ("photoPath", "serverPath", "C:/secret", "/private/route-path", "filename", "preview"):
            self.assertNotIn(secret, response.text)
        route = recovery["payload"]["route"]
        self.assertEqual(route["supplies"], "自备饮水")
        self.assertEqual(route["storyOrder"], ["b", "a"])
        self.assertEqual(route["coverCheckInId"], "b")
        self.assertEqual(route["followPlan"]["mode"], "reverse")
        self.assertEqual(route["followPlan"]["checkpoints"], [{"id": "view", "title": "看点", "latitude": 30, "longitude": 121}])
        again = self.save(recovery["payload"])
        self.assertEqual(again["id"], record_id)
        self.assertEqual(again["sha256"], saved["sha256"])
        self.assertEqual(self.client.get("/api/v2/media/" + self.photo + "/original", headers=self.auth).content, self.original)

    def test_circle_visibility_never_grants_restore_or_gpx(self):
        record_id = self.save()["id"]
        self.client.post("/api/v2/records/" + record_id + "/visibility", headers=self.auth, json={"visibility": "circle"})
        self.assertEqual(self.client.get("/api/v2/records/" + record_id, headers=self.friend).status_code, 200)
        self.assertEqual(self.client.get("/api/v2/records/owned", headers=self.friend).json(), [])
        self.assertEqual(self.client.get("/api/v2/records/owned").status_code, 401)
        for suffix in ("/restore", "/gpx"):
            url = "/api/v2/records/" + record_id + suffix
            self.assertEqual(self.client.get(url).status_code, 401)
            self.assertEqual(self.client.get(url, headers=self.friend).status_code, 404)
        denied = self.client.post("/api/v2/records/restore-batch", headers=self.friend, json={"recordIds": [record_id]})
        self.assertEqual(denied.status_code, 404)
        own = self.save({**self.payload(), "id": "owner-second"})["id"]
        mixed = self.client.post("/api/v2/records/restore-batch", headers=self.auth, json={"recordIds": [own, "missing"]})
        self.assertEqual(mixed.status_code, 404)
        self.assertNotIn("records", mixed.json())

    def test_batch_recovery_has_bounded_count_response_and_no_duplicate_items(self):
        one, two = self.save()["id"], self.save(self.payload("local-two"))["id"]
        url = "/api/v2/records/restore-batch"
        result = self.client.post(url, headers=self.auth, json={"recordIds": [two, one, one]})
        self.assertEqual([r["recordId"] for r in result.json()["records"]], [two, one])
        for ids in ([], [one] * 21, "not-a-list", [123]):
            self.assertEqual(self.client.post(url, headers=self.auth, json={"recordIds": ids}).status_code, 400)
        single = self.client.get("/api/v2/records/" + one + "/restore", headers=self.auth).json()
        size = len(json.dumps(single, ensure_ascii=False).encode("utf-8"))
        with patch("desktop_server.app.MAX_JSON", size + 20):
            oversized = self.client.post(url, headers=self.auth, json={"recordIds": [one, two]})
        self.assertEqual(oversized.status_code, 413)

    def test_gpx_is_portable_utf8_actual_track_with_segments_times_altitude(self):
        payload = self.payload()
        payload["title"] += "\u0000"
        record_id = self.save(payload)["id"]
        response = self.client.get("/api/v2/records/" + record_id + "/gpx", headers=self.auth)
        self.assertEqual(response.status_code, 200, response.text)
        self.assertIn("application/gpx+xml", response.headers["content-type"])
        self.assertIn('filename="jiyi-track.gpx"', response.headers["content-disposition"])
        self.assertIn("&lt;散步&gt; &amp;".encode(), response.content)
        root = ET.fromstring(response.content)
        ns = {"g": "http://www.topografix.com/GPX/1/1"}
        self.assertEqual(root.attrib["version"], "1.1")
        self.assertEqual(len(root.findall("g:trk/g:trkseg", ns)), 2)
        points = root.findall("g:trk/g:trkseg/g:trkpt", ns)
        self.assertEqual(len(points), 6)
        self.assertNotIn("121", [point.attrib["lon"] for point in points])
        self.assertEqual(points[0].find("g:ele", ns).text, "100")
        self.assertEqual(points[0].find("g:time", ns).text, "2026-11-05T00:00:00Z")
        empty = self.save({**self.payload("empty"), "route": {"points": []}})["id"]
        self.assertEqual(self.client.get("/api/v2/records/" + empty + "/gpx", headers=self.auth).status_code, 400)

    def test_selected_snapshot_metadata_cover_order_and_independent_updates(self):
        record_id = self.save()["id"]
        selection = {"recordId": record_id, "hideEndpoints": False, "selectedCheckInIds": ["a", "b"]}
        share = self.client.post("/api/v2/shares", headers=self.auth, json=selection).json()["id"]
        published = self.client.post("/api/v2/discover", headers=self.auth, json=selection)
        self.assertEqual(published.status_code, 201, published.text)
        public = self.client.get("/api/public/" + share).json()
        self.assertEqual(public["description"], "适合慢慢散步的一段路")
        self.assertEqual(public["difficulty"], "轻松")
        self.assertEqual(public["coverStoryIndex"], 0)
        self.assertEqual([s["title"] for s in public["stories"]], ["封面", "先拍的一张"])
        self.assertNotIn("coverCheckInId", public)
        self.assertNotIn("storyOrder", public)
        self.assertNotIn("followPlan", public)
        selected = self.client.post("/api/v2/shares", headers=self.auth, json={**selection, "selectedCheckInIds": ["a"]}).json()["id"]
        self.assertNotIn("coverStoryIndex", self.client.get("/api/public/" + selected).json())
        changed = self.payload()
        changed["route"]["description"] = "后来更新的私密草稿"
        self.save(changed)
        self.assertEqual(self.client.get("/api/public/" + share).json()["description"], "适合慢慢散步的一段路")
        discovery = self.client.get("/api/v2/discover", headers=self.friend).json()[0]
        self.assertEqual(discovery["payload"]["description"], "适合慢慢散步的一段路")

    def test_metadata_validation_rejects_oversize_without_changing_saved_data(self):
        record_id = self.save()["id"]
        for key, invalid in (("description", "x" * 4001), ("storyOrder", ["a"] * 201), ("storyOrder", [123])):
            changed = self.payload()
            changed["route"][key] = invalid
            self.assertEqual(self.client.post("/api/v2/records", headers=self.auth, json=changed).status_code, 400)
        restored = self.client.get("/api/v2/records/" + record_id + "/restore", headers=self.auth).json()
        self.assertEqual(restored["payload"]["route"]["description"], "适合慢慢散步的一段路")

    def test_standalone_moments_backup_restore_without_fake_hike_or_publication(self):
        source = self.payload()
        value = {"id": "moments-install-one", "title": "独立打卡", "route": None,
                 "checkIns": source["checkIns"]}
        saved = self.client.post("/api/v2/moments", headers=self.auth, json=value)
        self.assertEqual(saved.status_code, 201, saved.text)
        record_id = saved.json()["id"]
        item = self.client.get("/api/v2/records/owned", headers=self.auth).json()[0]
        self.assertEqual(item["recordKind"], "moments")
        self.assertEqual(item["photoCount"], 1)
        restored = self.client.get("/api/v2/records/" + record_id + "/restore", headers=self.auth).json()
        self.assertEqual(restored["recordKind"], "moments")
        self.assertEqual(restored["payload"]["recordKind"], "moments")
        self.assertEqual(restored["payload"]["route"], {})
        self.assertEqual(len(restored["payload"]["checkIns"]), 2)
        self.assertTrue(all(stop["routeId"] is None for stop in restored["payload"]["checkIns"]))
        for suffix, data in (("/visibility", {"visibility": "circle"}),):
            self.assertEqual(self.client.post("/api/v2/records/" + record_id + suffix, headers=self.auth, json=data).status_code, 400)
        for path in ("/discover", "/shares"):
            result = self.client.post("/api/v2" + path, headers=self.auth, json={"recordId": record_id, "hideEndpoints": False})
            self.assertEqual(result.status_code, 400)
        self.assertEqual(self.client.get("/api/v2/records", headers=self.friend).json(), [])
        self.assertEqual(self.client.get("/api/v2/records/" + record_id, headers=self.auth).json()["mapPayload"], None)
        self.assertEqual(self.client.get("/api/v2/records/" + record_id + "/gpx", headers=self.auth).status_code, 400)
        replace_route = {**source, "id": value["id"]}
        self.assertEqual(self.client.post("/api/v2/records", headers=self.auth, json=replace_route).status_code, 400)
        self.assertEqual(self.client.get("/api/v2/records/" + record_id + "/restore", headers=self.friend).status_code, 404)

    def test_legacy_recovery_sanitizes_paths_and_gpx_does_not_bridge_invalid_points(self):
        legacy = self.payload()
        # Simulate a pre-0.7 record, without mutating any real user's database.
        owner = self.store.one("SELECT id FROM users WHERE name='owner'")["id"]
        legacy["route"]["points"][2]["latitude"] = None
        legacy["route"]["isDemo"] = True
        record_id = self.store.save_record(owner, legacy)
        restored = self.client.get("/api/v2/records/" + record_id + "/restore", headers=self.auth)
        self.assertEqual(restored.status_code, 200, restored.text)
        self.assertNotIn("C:/secret", restored.text)
        self.assertNotIn("photoPath", restored.text)
        self.assertEqual(restored.json()["recordKind"], "route")
        exported = self.client.get("/api/v2/records/" + record_id + "/gpx", headers=self.auth)
        ns = {"g": "http://www.topografix.com/GPX/1/1"}
        root = ET.fromstring(exported.content)
        points = root.findall("g:trk/g:trkseg/g:trkpt", ns)
        self.assertEqual(len(points), 5)
        self.assertTrue(all(point.find("g:time", ns) is None for point in points))

    def test_multi_photo_recovery_selection_and_cover_do_not_expose_other_moments(self):
        output = io.BytesIO()
        Image.new("RGB", (50, 40), "red").save(output, "JPEG")
        second = self.client.post("/api/v2/media", headers=self.auth, content=output.getvalue()).json()["id"]
        output = io.BytesIO()
        Image.new("RGB", (50, 40), "green").save(output, "JPEG")
        unselected = self.client.post("/api/v2/media", headers=self.auth, content=output.getvalue()).json()["id"]
        value = self.payload()
        value["checkIns"][0]["photoIds"] = [self.photo, second]
        value["checkIns"][1]["photoId"] = unselected
        value["route"]["coverCheckInId"] = "a"
        record_id = self.save(value)["id"]
        restored = self.client.get("/api/v2/records/" + record_id + "/restore", headers=self.auth).json()
        self.assertEqual(restored["payload"]["checkIns"][0]["photoIds"], [self.photo, second])
        self.assertEqual({m["id"] for m in restored["media"]}, {self.photo, second, unselected})
        listed = self.client.get("/api/v2/records", headers=self.auth).json()[0]
        self.assertEqual(listed["photoCount"], 3)
        self.assertEqual(listed["previewMediaIds"], [self.photo, second, unselected])
        selected = {"recordId": record_id, "hideEndpoints": False, "selectedCheckInIds": ["a"]}
        discovery = self.client.post("/api/v2/discover", headers=self.auth, json=selected)
        self.assertEqual(discovery.status_code, 201, discovery.text)
        public = self.client.get("/api/v2/discover", headers=self.friend).json()[0]["payload"]
        self.assertEqual([s["photoId"] for s in public["stories"]], [self.photo, second])
        self.assertEqual(public["coverStoryIndex"], 0)
        for media_id in (self.photo, second):
            self.assertEqual(self.client.get("/api/v2/media/" + media_id + "/original", headers=self.friend).status_code, 200)
        self.assertEqual(self.client.get("/api/v2/media/" + unselected + "/original", headers=self.friend).status_code, 404)
        share_id = self.client.post("/api/v2/shares", headers=self.auth, json=selected).json()["id"]
        shared = self.client.get("/api/public/" + share_id).json()
        self.assertEqual(len(shared["stories"]), 2)
        self.assertEqual(self.client.get("/s/" + share_id + "/media/" + second + "/full").status_code, 200)
        self.assertEqual(self.client.get("/s/" + share_id + "/media/" + unselected + "/full").status_code, 404)
        value["checkIns"][0]["photoIds"] = [self.photo] * 10
        self.assertEqual(self.client.post("/api/v2/records", headers=self.auth, json=value).status_code, 400)


if __name__ == "__main__":
    unittest.main()
