from pathlib import Path
import tempfile,unittest
from fastapi.testclient import TestClient
from tools.prepare_video_demo import prepare
from desktop_server.app import create_app

class VideoDemoTests(unittest.TestCase):
    def test_generated_data_supports_login_restore_discover_comments_and_share(self):
        with tempfile.TemporaryDirectory() as tmp:
            data=Path(tmp)/'isolated-demo'; result=prepare(data)
            self.assertEqual(result['records'],5)
            accounts=dict(line.split(': ',1) for line in (data/'演示账号-勿入镜.txt').read_text(encoding='utf-8').splitlines())
            app=create_app(data)
            try:
                with TestClient(app) as client:
                    owner=client.post('/api/v2/login',json={'name':'demo_owner','password':accounts['demo_owner']})
                    self.assertEqual(owner.status_code,200)
                    auth={'Authorization':'Bearer '+owner.json()['token']}
                    records=client.get('/api/v2/records/owned',headers=auth).json();self.assertEqual(len(records),5)
                    restored=client.get('/api/v2/records/'+records[0]['id']+'/restore',headers=auth)
                    self.assertEqual(restored.status_code,200)
                    self.assertTrue(restored.json()['payload']['title'].startswith('[演示]'))
                    rows=client.get('/api/v2/discover',headers=auth).json();self.assertEqual(len(rows),3)
                    comments=client.get('/api/v2/discover/'+rows[0]['id']+'/discussion?limit=3',headers=auth).json()
                    self.assertEqual(comments['total'],3)
                    page=client.get((data/'演示分享路径.txt').read_text(encoding='utf-8'));self.assertEqual(page.status_code,200)
                    friend=client.post('/api/v2/login',json={'name':'demo_friend','password':accounts['demo_friend']}).json()
                    favorites=client.get('/api/v2/favorites',headers={'Authorization':'Bearer '+friend['token']}).json()
                    self.assertEqual(len(favorites),2);self.assertTrue(any(not item['available'] for item in favorites))
            finally:app.state.store.db.close()

    def test_existing_data_directory_is_never_overwritten(self):
        with tempfile.TemporaryDirectory() as tmp:
            data=Path(tmp)/'existing';data.mkdir();sentinel=data/'my-record.txt';sentinel.write_text('keep')
            with self.assertRaises(ValueError):prepare(data)
            self.assertEqual(sentinel.read_text(),'keep');self.assertFalse((data/'jiyi.sqlite3').exists())
