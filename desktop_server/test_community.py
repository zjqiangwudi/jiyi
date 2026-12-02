import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch, AsyncMock
import httpx
from fastapi.testclient import TestClient
from desktop_server.app import create_app
from desktop_server.ai_draft import selected_text


class CommunityTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.directory=Path(self.temp.name)
        self.app=create_app(self.directory)
        self.client=TestClient(self.app)
        setup=(self.directory/'首次设置码.txt').read_text(encoding='utf-8')
        owner=self.client.post('/api/v2/setup',json={'name':'owner','password':'owner-password','setupCode':setup}).json()
        self.auth={'Authorization':'Bearer '+owner['token']}
        self.friend=self.join('friend')
        self.other=self.join('other')

    def tearDown(self):
        self.client.close();self.app.state.store.db.close();self.temp.cleanup()

    def join(self,name):
        code=self.client.post('/api/v2/invites',headers=self.auth).json()['code']
        result=self.client.post('/api/v2/register',json={'name':name,'password':'friend-password','invite':code})
        self.assertEqual(result.status_code,200,result.text)
        return {'Authorization':'Bearer '+result.json()['token']}

    def publish(self):
        points=[{'latitude':30,'longitude':120+i*.001,'timestamp':f'2026-11-06T08:00:{i*30:02d}Z','accuracy':5} for i in range(2)]
        record={'id':'walk','title':'山间漫步','route':{'points':points,'description':'树影'},'checkIns':[{'id':'moment','title':'小桥','note':'风很轻'}]}
        rid=self.client.post('/api/v2/records',headers=self.auth,json=record).json()['id']
        options={'recordId':rid,'selectedCheckInIds':['moment'],'hideEndpoints':False,'sourceMarker':'original'}
        result=self.client.post('/api/v2/discover',headers=self.auth,json=options)
        self.assertEqual(result.status_code,201,result.text)
        return rid,result.json()['id'],record,options

    def test_explicit_snapshot_update_logs_public_change_and_keeps_comments(self):
        rid,did,record,options=self.publish()
        url='/api/v2/discover/'+did
        comment=self.client.post(url+'/comments',headers=self.friend,json={'body':'桥边适合休息。'})
        self.assertEqual(comment.status_code,201,comment.text)
        record['title']='新的路线标题'
        record['checkIns'].append({'id':'secret','title':'未分享的住址','note':'PRIVATE-HOME'})
        self.client.post('/api/v2/records',headers=self.auth,json=record)
        current=self.client.get('/api/v2/discover',headers=self.friend).json()[0]
        self.assertEqual(current['title'],'山间漫步')
        self.assertNotIn('PRIVATE-HOME',json.dumps(current))
        status=self.client.get('/api/v2/records/status',headers=self.auth).json()[0]
        self.assertTrue(status['changed']);self.assertEqual(status['sourceMarker'],'original')
        options.update(sourceMarker='new',updateNote='修正了标题')
        changed=self.client.post('/api/v2/discover',headers=self.auth,json=options).json()
        self.assertEqual(changed['id'],did);self.assertEqual(changed['revision'],2)
        discussion=self.client.get(url+'/discussion',headers=self.friend).json()
        self.assertEqual(discussion['total'],1)
        self.assertEqual(discussion['history'][0]['note'],'修正了标题')
        self.assertNotIn('PRIVATE-HOME',json.dumps(discussion))
        duplicate=self.client.post('/api/v2/discover',headers=self.auth,json=options).json()
        self.assertFalse(duplicate['changed']);self.assertEqual(duplicate['revision'],2)
        self.assertFalse(self.client.get('/api/v2/records/status',headers=self.auth).json()[0]['changed'])

    def test_comment_permissions_blank_limits_and_withdrawal(self):
        _,did,_,_=self.publish();base='/api/v2/discover/'+did
        self.assertEqual(self.client.get(base+'/discussion').status_code,401)
        self.assertEqual(self.client.post(base+'/comments',headers=self.friend,json={'body':'   '}).status_code,400)
        self.assertEqual(self.client.post(base+'/comments',headers=self.friend,json={'body':'x'*1001}).status_code,400)
        result=self.client.post(base+'/comments',headers=self.friend,json={'body':'<script>text only</script>'})
        self.assertEqual(result.status_code,201)
        cid=result.json()['id']
        self.assertEqual(self.client.post(base+'/comments',headers=self.friend,json={'body':'too fast'}).status_code,429)
        self.assertEqual(self.client.delete(base+'/comments/'+cid,headers=self.other).status_code,404)
        self.assertEqual(self.client.delete(base+'/comments/'+cid,headers=self.friend).status_code,200)
        cid=self.client.post(base+'/comments',headers=self.other,json={'body':'管理员可处理'}).json()['id']
        self.assertEqual(self.client.delete(base+'/comments/'+cid,headers=self.auth).status_code,200)
        self.assertEqual(self.client.delete(base,headers=self.friend).status_code,404)
        self.assertEqual(self.client.delete(base,headers=self.auth).status_code,200)
        self.assertEqual(self.client.get(base+'/discussion',headers=self.friend).status_code,404)
        self.assertEqual(self.app.state.store.one('SELECT COUNT(*) n FROM discovery_history')['n'],0)

    def test_ai_explicit_confirmation_allowlist_mock_generation_and_quota(self):
        self.assertEqual(self.client.get('/api/v2/ai/config').status_code,401)
        with patch.dict('os.environ',{'DEEPSEEK_API_KEY':'test-private-key'}):
            config=self.client.get('/api/v2/ai/config',headers=self.friend).json()
            self.assertTrue(config['configured']);self.assertNotIn('test-private-key',json.dumps(config))
            payload={'stops':[{'title':'小桥','note':'听见溪水','latitude':1,'photoId':'secret-photo'}],'confirmed':False}
            self.assertEqual(self.client.post('/api/v2/ai/draft',headers=self.friend,json=payload).status_code,400)
            fake=AsyncMock()
            fake.post.return_value=httpx.Response(200,json={'choices':[{'finish_reason':'stop','message':{'content':json.dumps({'title':'溪边漫步','description':'沿途听见溪水。'})}}]})
            with patch('desktop_server.ai_draft.httpx.AsyncClient') as factory:
                factory.return_value.__aenter__.return_value=fake
                payload['confirmed']=True
                result=self.client.post('/api/v2/ai/draft',headers=self.friend,json=payload)
                self.assertEqual(result.status_code,200,result.text)
                sent=fake.post.call_args.kwargs['json']
                material=json.loads(sent['messages'][1]['content'])
                self.assertEqual(material,{'stops':[{'title':'小桥','note':'听见溪水'}]})
                self.assertNotIn('secret-photo',json.dumps(sent))
                self.assertEqual(self.client.post('/api/v2/ai/draft',headers=self.friend,json=payload).status_code,429)
                self.assertEqual(fake.post.call_count,1)
            self.assertEqual(self.app.state.store.one('SELECT COUNT(*) n FROM records')['n'],0)
        with patch.dict('os.environ',{'DEEPSEEK_API_KEY':''}):
            self.assertEqual(self.client.post('/api/v2/ai/draft',headers=self.auth,json=payload).status_code,503)
        with self.assertRaises(ValueError): selected_text({'stops':[]})

    def test_account_favorites_are_idempotent_private_and_survive_new_login(self):
        _,did,_,_=self.publish(); url='/api/v2/favorites/discovery-'+did
        self.assertEqual(self.client.get('/api/v2/favorites').status_code,401)
        for _ in range(2):
            result=self.client.put(url,headers=self.friend,json={'title':'旧标题','author':'旧作者'})
            self.assertEqual(result.status_code,200,result.text)
            self.assertEqual(result.json()['title'],'山间漫步')
        self.assertEqual(len(self.client.get('/api/v2/favorites',headers=self.friend).json()),1)
        self.assertEqual(self.client.get('/api/v2/favorites',headers=self.other).json(),[])
        self.client.delete(url,headers=self.other)
        login=self.client.post('/api/v2/login',json={'name':'friend','password':'friend-password'})
        new_auth={'Authorization':'Bearer '+login.json()['token']}
        rows=self.client.get('/api/v2/favorites',headers=new_auth).json()
        self.assertEqual(len(rows),1);self.assertTrue(rows[0]['available'])
        self.assertNotIn('payload',rows[0]);self.assertNotIn('coordinate',json.dumps(rows))
        self.client.delete(url,headers=new_auth)
        self.assertEqual(self.client.get('/api/v2/favorites',headers=self.friend).json(),[])

    def test_withdrawn_favorite_keeps_title_and_reason_but_not_route_content(self):
        _,did,_,_=self.publish();url='/api/v2/favorites/discovery-'+did
        self.client.put(url,headers=self.friend,json={})
        self.client.delete('/api/v2/discover/'+did,headers=self.auth)
        row=self.client.get('/api/v2/favorites',headers=self.friend).json()[0]
        self.assertFalse(row['available']);self.assertEqual(row['title'],'山间漫步')
        self.assertIn('撤回',row['reason']);self.assertNotIn('小桥',json.dumps(row))
        self.assertEqual(self.client.get('/api/v2/discover/'+did+'/discussion?limit=3',headers=self.friend).status_code,404)
        self.client.delete(url,headers=self.friend)
        self.assertEqual(self.client.get('/api/v2/favorites',headers=self.friend).json(),[])

    def test_favorite_of_local_route_never_reads_another_members_private_backup(self):
        self.publish()
        row=self.client.put('/api/v2/favorites/walk',headers=self.friend,json={'title':'我本机的路线'}).json()
        self.assertFalse(row['available']);self.assertEqual(row['title'],'我本机的路线')
        self.assertNotIn('山间漫步',json.dumps(row))
        self.assertEqual(self.client.put('/api/v2/favorites/bad.key',headers=self.friend,json={}).status_code,400)

    def test_comment_preview_limits_and_cursor_keep_complete_comments(self):
        _,did,_,_=self.publish();base='/api/v2/discover/'+did
        for i in range(5):
            with patch('desktop_server.app.time.time',return_value=2000000+i*10):
                result=self.client.post(base+'/comments',headers=self.friend,json={'body':str(i)+'一条需要展开的长评论。'*30})
                self.assertEqual(result.status_code,201,result.text)
        data=self.client.get(base+'/discussion?limit=3',headers=self.auth).json()
        self.assertEqual(data['total'],5);self.assertEqual(len(data['comments']),3)
        self.assertTrue(data['comments'][0]['body'].startswith('4'))
        self.assertGreater(len(data['comments'][0]['body']),200)
        next_page=self.client.get(base+'/discussion?before='+str(data['nextBefore'])+'&limit=3',headers=self.auth).json()
        self.assertEqual(len(next_page['comments']),2)
        self.assertEqual(self.client.get(base+'/discussion?limit=0',headers=self.auth).status_code,400)

    def test_reply_context_same_route_only_and_deleted_parent_hides_original(self):
        _,did,_,_=self.publish();base='/api/v2/discover/'+did
        parent=self.client.post(base+'/comments',headers=self.friend,json={'body':'山顶风大吗？'}).json()['id']
        reply=self.client.post(base+'/comments',headers=self.other,json={'body':'下午风比较大。','parentId':parent})
        self.assertEqual(reply.status_code,201,reply.text)
        data=self.client.get(base+'/discussion',headers=self.auth).json()
        self.assertEqual(data['discovery']['title'],'山间漫步')
        self.assertEqual(data['comments'][0]['replyTo']['author'],'friend')
        self.assertEqual(data['comments'][0]['replyTo']['body'],'山顶风大吗？')
        nested=self.client.post(base+'/comments',headers=self.auth,json={'body':'谢谢分享','parentId':reply.json()['id']})
        self.assertEqual(nested.status_code,201,nested.text)
        other_record={'id':'other-walk','title':'另一条路线','route':{'points':[{'longitude':120,'latitude':30,'timestamp':'2026-11-06T08:00:00Z'},{'longitude':120.001,'latitude':30,'timestamp':'2026-11-06T08:00:30Z'}]},'checkIns':[]}
        rid=self.client.post('/api/v2/records',headers=self.auth,json=other_record).json()['id']
        other_did=self.client.post('/api/v2/discover',headers=self.auth,json={'recordId':rid,'hideEndpoints':False}).json()['id']
        self.assertEqual(self.client.post('/api/v2/discover/'+other_did+'/comments',headers=self.friend,json={'body':'跨路线无效','parentId':parent}).status_code,404)
        self.client.delete(base+'/comments/'+parent,headers=self.friend)
        after=self.client.get(base+'/discussion',headers=self.auth).json()
        self.assertEqual(after['total'],2)
        quoted=next(r for r in after['comments'] if r['id']==reply.json()['id'])
        self.assertEqual(quoted['replyTo']['body'],'原评论已删除')
        self.assertNotIn('山顶风大吗',json.dumps(after,ensure_ascii=False))
        self.assertEqual(self.client.post(base+'/comments',headers=self.friend,json={'body':'已删除对象','parentId':parent}).status_code,404)

    def test_backup_comparison_checks_text_photo_content_and_owner_without_upload(self):
        import io,hashlib
        from PIL import Image
        rid,_,record,_=self.publish()
        output=io.BytesIO();Image.new('RGB',(4,4),'green').save(output,'PNG');raw=output.getvalue()
        media=self.client.post('/api/v2/media',headers=self.auth,content=raw).json()['id']
        record['checkIns'][0]['photoId']=media
        self.client.post('/api/v2/records',headers=self.auth,json=record)
        local=json.loads(json.dumps(record));del local['checkIns'][0]['photoId']
        local['photoHashes']={'moment':[hashlib.sha256(raw).hexdigest()]}
        url='/api/v2/records/'+rid+'/matches'
        self.assertTrue(self.client.post(url,headers=self.auth,json=local).json()['matches'])
        self.assertEqual(self.client.post(url,headers=self.friend,json=local).status_code,404)
        local['checkIns'][0]['note']='已经修改的文字'
        self.assertFalse(self.client.post(url,headers=self.auth,json=local).json()['matches'])
        local['checkIns'][0]['note']=record['checkIns'][0]['note'];local['photoHashes']['moment']=['0'*64]
        self.assertFalse(self.client.post(url,headers=self.auth,json=local).json()['matches'])
        owned=self.client.get('/api/v2/records/owned',headers=self.auth).json()
        self.assertEqual(owned[0]['checkInIds'],['moment'])
        self.assertEqual(self.app.state.store.one('SELECT COUNT(*) n FROM media')['n'],1)
