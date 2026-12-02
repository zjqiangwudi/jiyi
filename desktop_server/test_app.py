import base64
import io
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from fastapi.testclient import TestClient
from PIL import Image

from desktop_server.app import create_app
from desktop_server.backup import backup
from desktop_server.amap import AmapConfig


class ComputerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.directory = Path(self.temp.name)/"data"
        self.app = create_app(self.directory, lan_url="http://192.168.1.8:8788", amap_config=AmapConfig("a"*32,"b"*32))
        self.store = self.app.state.store
        self.client = TestClient(self.app)
        code = (self.directory/"首次设置码.txt").read_text(encoding="utf-8")
        result = self.client.post("/api/v2/setup", json={"name":"owner","password":"test-password-123","setupCode":code})
        self.assertEqual(result.status_code, 200, result.text)
        self.auth = {"Authorization":"Bearer "+result.json()["token"]}

    def tearDown(self):
        self.client.close()
        self.store.db.close()
        self.temp.cleanup()

    def invite_member(self):
        invite = self.client.post("/api/v2/invites", headers=self.auth).json()["code"]
        result = self.client.post("/api/v2/register", json={"name":"friend","password":"friend-password-123","invite":invite})
        self.assertEqual(result.status_code, 200, result.text)
        return {"Authorization":"Bearer "+result.json()["token"]}, invite

    def test_invite_clipboard_normalization_wrong_server_used_and_legacy(self):
        from desktop_server.store import digest
        import time
        code=self.client.post('/api/v2/invites',headers=self.auth).json()['code']
        full='迹忆服务地址：http://192.168.1.8:8788\n邀请码：\u200b'+code+'\u200b'
        result=self.client.post('/api/v2/register',json={'name':'invite-friend','password':'friend-password-123','invite':full})
        self.assertEqual(result.status_code,200,result.text)
        used=self.client.post('/api/v2/register',json={'name':'second-friend','password':'friend-password-123','invite':code})
        self.assertEqual(used.status_code,403);self.assertIn('已被使用',used.text)
        wrong='JY-'+('00000000' if self.store.instance_id!='00000000' else '11111111')+'-abcdefghijklmnop'
        bad=self.client.post('/api/v2/register',json={'name':'other-friend','password':'friend-password-123','invite':wrong})
        self.assertEqual(bad.status_code,403);self.assertIn('另一台',bad.text)
        legacy='legacy_123456789012345'
        self.store.write('INSERT INTO invites VALUES(?,?,1)',(digest(legacy),time.time()+60))
        old=self.client.post('/api/v2/register',json={'name':'legacy-friend','password':'friend-password-123','invite':'  '+legacy+'\n'})
        self.assertEqual(old.status_code,200,old.text)

    def photo(self):
        output = io.BytesIO()
        image = Image.new("RGB",(60,40),"green")
        exif = image.getexif(); exif[270]="private-metadata"
        image.save(output,"JPEG",exif=exif)
        return output.getvalue()

    def record(self, photo_id=None):
        points = [{"latitude":30.0,"longitude":120+i*.001,"segment":0,"timestamp":(datetime(2026,11,4,tzinfo=timezone.utc)+timedelta(seconds=i*30)).isoformat()} for i in range(21)]
        return {"id":"phone-hike-one","title":"在山里散步","route":{"points":points,"elapsedSeconds":1200},"checkIns":[{
            "id":"check-1","title":"<img src=x onerror=alert(1)>","note":"只有选择分享的文字","location":points[10],
            "photoPath":"/private/phone/secret.jpg", **({"photoId":photo_id} if photo_id else {})}]}

    def test_setup_invites_login_and_logout(self):
        self.assertFalse((self.directory/"首次设置码.txt").exists())
        self.assertNotIn("test-password-123", self.store.one("SELECT password FROM users")["password"])
        member, invite = self.invite_member()
        self.assertEqual(self.client.post("/api/v2/register", json={"name":"friend2","password":"password123","invite":invite}).status_code, 403)
        self.assertEqual(self.client.post("/api/v2/invites", headers=member).status_code,403)
        self.assertEqual(self.client.post("/api/v2/login",json={"name":"owner","password":"incorrect-password"}).status_code,401)
        self.assertEqual(self.client.post("/api/v2/logout",headers=member).status_code,200)
        self.assertEqual(self.client.get("/api/v2/me",headers=member).status_code,401)

    def test_private_records_circle_visibility_and_rebackup(self):
        member,_=self.invite_member()
        result=self.client.post("/api/v2/records",headers=self.auth,json=self.record())
        self.assertEqual(result.status_code,201,result.text)
        record_id=result.json()["id"]
        self.assertEqual(self.client.get("/api/v2/records").status_code,401)
        self.assertEqual(self.client.get("/api/v2/records",headers=member).json(),[])
        self.assertEqual(self.client.get("/api/v2/records/"+record_id,headers=member).status_code,404)
        self.client.post("/api/v2/records/"+record_id+"/visibility",headers=self.auth,json={"visibility":"circle"})
        self.assertEqual(len(self.client.get("/api/v2/records",headers=member).json()),1)
        again=self.client.post("/api/v2/records",headers=self.auth,json=self.record())
        self.assertEqual(again.json()["id"],record_id)
        self.assertEqual(self.client.get("/api/v2/records",headers=member).json(),[])
        stored=self.client.get("/api/v2/records/"+record_id,headers=self.auth).json()
        self.assertNotIn("photoPath",json.dumps(stored))

    def test_media_access_ownership_and_photo_deduplication(self):
        member,_=self.invite_member()
        raw=self.photo()
        self.assertEqual(self.client.post("/api/v2/media",content=raw).status_code,401)
        photo=self.client.post("/api/v2/media",headers=self.auth,content=raw)
        self.assertEqual(photo.status_code,201,photo.text)
        photo_id=photo.json()["id"]
        again=self.client.post("/api/v2/media",headers=self.auth,content=raw)
        self.assertEqual(again.json()["id"],photo_id)
        self.assertEqual(self.client.get("/api/v2/media/"+photo_id,headers=member).status_code,404)
        self.assertEqual(self.client.post("/api/v2/records",headers=member,json=self.record(photo_id)).status_code,404)
        self.assertEqual(self.client.post("/api/v2/media",headers=self.auth,content=b'not an image').status_code,400)

    def test_share_redaction_media_revoke_and_expiry(self):
        photo=self.client.post("/api/v2/media",headers=self.auth,content=self.photo()).json()["id"]
        record_id=self.client.post("/api/v2/records",headers=self.auth,json=self.record(photo)).json()["id"]
        result=self.client.post("/api/v2/shares",headers=self.auth,json={"recordId":record_id,"hideEndpoints":True})
        self.assertEqual(result.status_code,201,result.text)
        share=result.json(); self.assertFalse(share["external"])
        self.assertTrue(share["url"].startswith("http://192.168.1.8:8788/r/"))
        payload=self.client.get("/api/public/"+share["id"]).json()
        self.assertNotIn([120,30],payload["segments"][0])
        self.assertNotIn("timestamp",json.dumps(payload))
        self.assertNotIn("photoPath",json.dumps(payload))
        photo_url=payload["stories"][0]["photoUrl"]
        public_photo=self.client.get(photo_url)
        self.assertEqual(public_photo.status_code,200)
        with Image.open(io.BytesIO(public_photo.content)) as image:
            self.assertFalse(image.getexif())
        html=self.client.get(share["path"])
        self.assertEqual(html.status_code,200)
        self.assertNotIn(b'onerror=alert',html.content)
        self.assertIn("script-src 'self'",html.headers["content-security-policy"])
        member,_=self.invite_member()
        self.client.delete("/api/v2/shares/"+share["id"],headers=member)
        self.assertEqual(self.client.get(share["path"]).status_code,200)
        self.client.delete("/api/v2/shares/"+share["id"],headers=self.auth)
        self.assertEqual(self.client.get(share["path"]).status_code,404)
        self.assertEqual(self.client.get(photo_url).status_code,404)
        other=self.client.post("/api/v2/shares",headers=self.auth,json={"recordId":record_id}).json()
        self.store.write("UPDATE shares SET expires=0 WHERE id=?",(other["id"],))
        self.assertEqual(self.client.get("/api/public/"+other["id"]).status_code,404)

    def test_structured_share_rejects_html_and_does_not_expose_unselected_media(self):
        photo=self.client.post("/api/v2/media",headers=self.auth,content=self.photo()).json()["id"]
        self.assertEqual(self.client.post("/api/v2/shares",headers=self.auth,json={"html":"<script>alert(1)</script>"}).status_code,400)
        payload={"title":"普通路线","segments":[[[120,30],[120.01,30]]],"stories":[],"privatePassword":"not-public"}
        result=self.client.post("/api/v2/shares",headers=self.auth,json={"payload":payload})
        self.assertEqual(result.status_code,201,result.text)
        share_id=result.json()["id"]
        self.assertNotIn("privatePassword", self.client.get("/api/public/"+share_id).text)
        self.assertEqual(self.client.get("/s/"+share_id+"/media/"+photo).status_code,404)
        self.assertEqual(self.client.get("/static/..%2Fstore.py").status_code,404)

    def test_consistent_backup(self):
        photo=self.client.post("/api/v2/media",headers=self.auth,content=self.photo()).json()["id"]
        self.client.post("/api/v2/records",headers=self.auth,json=self.record(photo))
        target=backup(self.directory,Path(self.temp.name)/"backup")
        restored=create_app(target)
        client=TestClient(restored)
        self.assertEqual(len(client.get("/api/v2/records",headers=self.auth).json()),1)
        self.assertEqual(client.get("/api/v2/media/"+photo,headers=self.auth).status_code,200)
        client.close();restored.state.store.db.close()

    def test_choose_individual_stories_without_sharing_other_content(self):
        record=self.record()
        other={**record["checkIns"][0],"id":"check-2","title":"不要分享这条","note":"private-only-note"}
        record["checkIns"].append(other)
        record_id=self.client.post("/api/v2/records",headers=self.auth,json=record).json()["id"]
        result=self.client.post("/api/v2/shares",headers=self.auth,json={"recordId":record_id,"selectedCheckInIds":["check-1"]})
        self.assertEqual(result.status_code,201,result.text)
        public=self.client.get("/api/public/"+result.json()["id"])
        self.assertEqual(len(public.json()["stories"]),1)
        self.assertNotIn("private-only-note",public.text)
        self.assertEqual(len(self.client.get("/api/v2/records/"+record_id,headers=self.auth).json()["payload"]["checkIns"]),2)
        result=self.client.post("/api/v2/shares",headers=self.auth,json={"recordId":record_id,"selectedCheckInIds":[]})
        self.assertEqual(self.client.get("/api/public/"+result.json()["id"]).json()["stories"],[])
        self.assertEqual(self.client.post("/api/v2/shares",headers=self.auth,json={"recordId":record_id,"selectedCheckInIds":["someone-else"]}).status_code,400)

    def test_map_key_is_scoped_and_security_code_stays_on_server(self):
        self.assertEqual(self.client.get("/api/maps/config").status_code,401)
        config=self.client.get("/api/maps/config",headers=self.auth)
        self.assertEqual(config.status_code,200)
        self.assertNotIn("b"*32,config.text)
        self.assertNotIn("security_code",config.text)
        path=config.json()["serviceHost"]
        self.assertEqual(self.client.get(path+"/http://evil.example/").status_code,404)
        self.assertEqual(self.client.get(path+"/v3/place/text").status_code,404)
        self.client.post("/api/v2/logout",headers=self.auth)
        self.assertEqual(self.client.get(path+"/v3/assistant/coordinate/convert").status_code,403)

    def test_closed_share_cannot_use_map_proxy_and_upstream_is_fixed(self):
        import httpx
        from unittest.mock import patch
        record_id=self.client.post("/api/v2/records",headers=self.auth,json=self.record()).json()["id"]
        share=self.client.post("/api/v2/shares",headers=self.auth,json={"recordId":record_id}).json()
        config=self.client.get("/api/maps/config?share="+share["id"]).json()
        native_client=httpx.AsyncClient
        calls=[]
        def upstream(request):
            calls.append(request)
            self.assertEqual(request.url.host,"restapi.amap.com")
            self.assertEqual(request.url.params['key'],"a"*32)
            self.assertEqual(request.url.params['jscode'],"b"*32)
            self.assertNotIn("Authorization",request.headers)
            return httpx.Response(200,json={"info":"ok","echo":"b"*32})
        def mock_client(**kwargs):
            return native_client(transport=httpx.MockTransport(upstream))
        with patch('desktop_server.app.httpx.AsyncClient',side_effect=mock_client):
            response=self.client.get(config["serviceHost"]+"/v3/assistant/coordinate/convert?key=wrong&jscode=wrong&locations=120,30&callback=mapCallback")
        self.assertEqual(response.status_code,200)
        self.assertEqual(len(calls),1)
        self.assertNotIn("b"*32,response.text)
        self.assertTrue(response.headers["content-type"].startswith("application/javascript"))
        self.assertEqual(self.client.get(config["serviceHost"]+"/v3/assistant/coordinate/convert?callback=x);alert(1)//").status_code,400)
        self.client.delete("/api/v2/shares/"+share["id"],headers=self.auth)
        self.assertEqual(self.client.get(config["serviceHost"]+"/v3/assistant/coordinate/convert").status_code,404)
        self.assertEqual(self.client.get("/api/maps/config?share="+share["id"]).status_code,404)

    @unittest.skipUnless(shutil.which("ffmpeg"),"FFmpeg not installed")
    def test_video_preview_and_h5_range_requests(self):
        source=Path(self.temp.name)/"video.mp4"
        command=[shutil.which("ffmpeg"),"-v","error","-f","lavfi","-i","color=c=green:s=64x64:d=1","-c:v","libx264","-pix_fmt","yuv420p","-metadata","comment=private-location",str(source)]
        subprocess.run(command,check=True,capture_output=True,creationflags=getattr(subprocess,"CREATE_NO_WINDOW",0))
        result=self.client.post("/api/v2/media?kind=video",headers=self.auth,content=source.read_bytes())
        self.assertEqual(result.status_code,201,result.text)
        video_id=result.json()["id"]
        record_id=self.client.post("/api/v2/records",headers=self.auth,json=self.record()).json()["id"]
        self.assertEqual(self.client.post("/api/v2/records/"+record_id+"/attachments",headers=self.auth,json={"mediaId":video_id}).status_code,200)
        result=self.client.post("/api/v2/shares",headers=self.auth,json={"recordId":record_id,"attachmentIds":[video_id]})
        self.assertEqual(result.status_code,201,result.text)
        payload=self.client.get("/api/public/"+result.json()["id"]).json()
        video=self.client.get(payload["videos"][0],headers={"Range":"bytes=0-99"})
        self.assertEqual(video.status_code,206)
        self.assertEqual(len(video.content),100)
        original=self.store.one("SELECT filename,preview FROM media WHERE id=?",(video_id,))
        self.assertEqual((self.directory/"media"/original["filename"]).read_bytes(),source.read_bytes())
        self.assertNotIn(b'private-location',(self.directory/"media"/original["preview"]).read_bytes())


if __name__ == "__main__":
    unittest.main()
