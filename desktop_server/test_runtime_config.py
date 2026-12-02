from pathlib import Path
import tempfile
import time
import unittest
import json
from unittest.mock import AsyncMock, patch
from fastapi.testclient import TestClient
from desktop_server.app import create_app
from desktop_server.amap import AmapConfig


class RuntimeConfigurationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.directory = Path(self.temp.name)
        self.app = create_app(self.directory, amap_config=AmapConfig())
        self.client = TestClient(self.app)
        code = (self.directory/'首次设置码.txt').read_text(encoding='utf-8')
        self.owner = self.client.post('/api/v2/setup', json={'name': 'owner', 'password': 'fixture-password', 'setupCode': code}).json()
        self.auth = {'Authorization': 'Bearer '+self.owner['token']}
        invite = self.client.post('/api/v2/invites', headers=self.auth).json()['code']
        self.friend = self.client.post('/api/v2/register', json={'name': 'friend', 'password': 'fixture-password', 'invite': invite}).json()
        self.friend_auth = {'Authorization': 'Bearer '+self.friend['token']}

    def tearDown(self):
        self.client.close()
        self.app.state.store.db.close()
        self.temp.cleanup()

    def test_only_admin_can_read_masked_settings_and_save_valid_values(self):
        self.assertEqual(self.client.get('/static/config.js').status_code, 200)
        self.assertEqual(self.client.get('/static/web-polish.css').status_code, 200)
        self.assertIn('image/svg+xml', self.client.get('/static/brand.svg').headers['content-type'])
        path = '/api/v2/admin/config'
        self.assertEqual(self.client.get(path).status_code, 401)
        self.assertEqual(self.client.get(path, headers=self.friend_auth).status_code, 403)
        self.assertEqual(self.client.put(path+'/amap', headers=self.friend_auth, json={'webKey': 'a'*32, 'webSecurityCode': 'b'*32}).status_code, 403)
        self.assertEqual(self.client.put(path+'/amap', headers=self.auth, json={'webKey': 'a***a', 'webSecurityCode': 'b'*32}).status_code, 400)
        response = self.client.put(path+'/amap', headers=self.auth, json={'webKey': 'a'*32, 'webSecurityCode': 'b'*32})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()['amap']['webKey'], 'aaa***aaa')
        self.assertNotIn('a'*32, response.text)
        self.assertNotIn('b'*32, response.text)
        result = self.client.get('/api/maps/config', headers=self.auth).json()
        self.assertTrue(result['configured'])
        self.assertEqual(result['key'], 'a'*32)  # JS SDK requires its public client Key.
        self.assertNotIn('b'*32, json.dumps(result))
        self.assertTrue(self.client.get('/api/v2/status').json()['mapConfigured'])
        restarted = create_app(self.directory, amap_config=AmapConfig())
        try:
            with TestClient(restarted) as client:
                self.assertTrue(client.get('/api/v2/status').json()['mapConfigured'])
                self.assertEqual(client.get(path, headers=self.auth).json()['amap']['webSecurityCode'], 'bbb***bbb')
        finally:
            restarted.state.store.db.close()

    def test_saved_ai_key_is_used_without_restart_and_never_returned(self):
        key = 'fixture-deepseek-private-value'
        value = {'deepseekKey': key, 'deepseekModel': 'deepseek-flash'}
        response = self.client.put('/api/v2/admin/config/deepseek', headers=self.auth, json=value)
        self.assertEqual(response.status_code, 200)
        self.assertNotIn(key, response.text)
        self.assertTrue(self.client.get('/api/v2/ai/config', headers=self.friend_auth).json()['configured'])
        with patch('desktop_server.ai_draft.generate', new_callable=AsyncMock) as generate:
            generate.return_value = {'title': '游记', 'description': '走了一小段。'}
            response = self.client.post('/api/v2/ai/draft', headers=self.friend_auth, json={'confirmed': True, 'stops': [{'title': '树影', 'note': '风吹过。'}]})
            self.assertEqual(response.status_code, 200)
            self.assertEqual(generate.call_args.args[1]['key'], key)
        self.assertNotIn(key, self.client.get('/api/v2/status').text)

    def test_expired_session_can_reauthenticate_same_account_without_logout(self):
        self.app.state.store.write('UPDATE sessions SET expires=?', (time.time()-1,))
        self.assertEqual(self.client.get('/api/v2/me', headers=self.auth).status_code, 401)
        response = self.client.post('/api/v2/login', json={'name': 'owner', 'password': 'fixture-password', 'previousToken': self.owner['token']})
        self.assertEqual(response.status_code, 200)
        current = response.json()
        self.assertTrue(current['previousSessionMatched'])
        self.assertEqual(current['accountId'], self.owner['accountId'])
        self.assertEqual(current['instanceId'], self.client.get('/api/v2/status').json()['instanceId'])
        wrong = self.client.post('/api/v2/login', json={'name': 'friend', 'password': 'fixture-password', 'previousToken': self.owner['token']}).json()
        self.assertFalse(wrong['previousSessionMatched'])
        self.assertNotEqual(wrong['accountId'], current['accountId'])
