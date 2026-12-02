from datetime import datetime,timedelta,timezone
import io
import json
from pathlib import Path
import tempfile
import unittest

from fastapi.testclient import TestClient
from PIL import Image

from desktop_server.amap import AmapConfig
from desktop_server.app import create_app
from desktop_server.public_data import accepted_track,distance,from_record


def samples(coords):
    start=datetime(2026,11,5,tzinfo=timezone.utc)
    return [{"longitude":p[0],"latitude":p[1],"timestamp":(start+timedelta(seconds=30*i)).isoformat(),"accuracy":5,"segment":0} for i,p in enumerate(coords)]


class DistanceTests(unittest.TestCase):
    def test_closed_loop_and_out_and_back_count_travelled_edges(self):
        a,b,c,d=[120,30],[120.001,30],[120.001,30.001],[120,30.001]
        for coords in ([a,b,c,d,a],[a,b,c,b,a]):
            route={"points":samples(coords)}
            measured=accepted_track(route)[-1][2]
            expected=sum(distance(x,y) for x,y in zip(coords,coords[1:]))
            self.assertAlmostEqual(measured,expected,places=5)
            self.assertGreater(measured,350)
            self.assertEqual(distance(coords[0],coords[-1]),0)

    def test_pauses_long_gaps_accuracy_and_speed_spikes_do_not_add_jumps(self):
        points=samples([[120,30],[120.001,30],[121,31],[120.002,30]])
        # A far, fast spike does not become the next valid point's anchor.
        track=accepted_track({"points":points})
        self.assertAlmostEqual(track[-1][2],distance([120,30],[120.002,30]),places=4)
        self.assertNotEqual(track[1][1],track[-1][1])
        points[2]['accuracy']=150
        track=accepted_track({"points":points})
        self.assertAlmostEqual(track[-1][2],distance([120,30],[120.001,30]),places=4)
        points=samples([[120,30],[120.001,30],[120.5,30],[120.501,30]])
        points[2]['segment']=points[3]['segment']=1
        track=accepted_track({"points":points})
        expected=distance([120,30],[120.001,30])+distance([120.5,30],[120.501,30])
        self.assertAlmostEqual(track[-1][2],expected,places=4)
        points[2]['segment']=points[3]['segment']=0
        points[2]['timestamp']='2026-11-05T00:20:00+00:00'
        points[3]['timestamp']='2026-11-05T00:20:30+00:00'
        self.assertAlmostEqual(accepted_track({"points":points})[-1][2],expected,places=4)


class DiscoveryTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.directory=Path(self.temp.name)/'data'
        self.app=create_app(self.directory,amap_config=AmapConfig())
        self.store=self.app.state.store
        self.client=TestClient(self.app)
        code=(self.directory/'首次设置码.txt').read_text(encoding='utf-8')
        result=self.client.post('/api/v2/setup',json={'name':'owner','password':'owner-password','setupCode':code})
        self.auth={'Authorization':'Bearer '+result.json()['token']}
        invite=self.client.post('/api/v2/invites',headers=self.auth).json()['code']
        result=self.client.post('/api/v2/register',json={'name':'friend','password':'friend-password','invite':invite})
        self.friend={'Authorization':'Bearer '+result.json()['token']}

    def tearDown(self):
        self.client.close();self.store.db.close();self.temp.cleanup()

    def photo(self,color='green'):
        output=io.BytesIO();image=Image.new('RGB',(2100,1900),color)
        exif=image.getexif();exif[270]='private GPS and exact timestamp metadata'
        image.save(output,'JPEG',exif=exif)
        raw=output.getvalue()
        response=self.client.post('/api/v2/media',headers=self.auth,content=raw)
        self.assertEqual(response.status_code,201,response.text)
        return response.json()['id'],raw

    def record(self,photo=None):
        points=samples([[120+i*.001,30] for i in range(21)])
        stops=[{'id':'selected','title':'中途风景','note':'可以分享的记录','location':points[10],**({'photoId':photo} if photo else {})},
               {'id':'private','title':'自己的备注','note':'private-secret-note','location':points[12]}]
        payload={'id':'local-walk','title':'我的一段徒步','route':{'points':points,'status':'stopped','elapsedSeconds':600},'checkIns':stops}
        result=self.client.post('/api/v2/records',headers=self.auth,json=payload)
        self.assertEqual(result.status_code,201,result.text)
        return result.json()['id'],payload

    def test_discovery_requires_explicit_publish_selected_snapshot_and_owner_withdraw(self):
        photo,_=self.photo();record_id,original=self.record(photo)
        self.assertEqual(self.client.get('/api/v2/discover').status_code,401)
        self.assertEqual(self.client.get('/api/v2/discover',headers=self.friend).json(),[])
        self.assertEqual(self.client.get('/api/v2/records/'+record_id,headers=self.friend).status_code,404)
        result=self.client.post('/api/v2/discover',headers=self.auth,json={'recordId':record_id,'selectedCheckInIds':['selected']})
        self.assertEqual(result.status_code,201,result.text)
        discovery_id=result.json()['id']
        published=self.client.get('/api/v2/discover',headers=self.friend)
        entry=published.json()[0]
        self.assertFalse(entry['own']);self.assertEqual(entry['author'],'owner')
        self.assertEqual(len(entry['payload']['stories']),1)
        self.assertNotIn('private-secret-note',published.text)
        self.assertNotIn('timestamp',published.text)
        self.assertNotIn([120,30],entry['payload']['segments'][0])
        self.assertEqual(self.client.get('/api/v2/records/'+record_id,headers=self.friend).status_code,404)
        self.assertEqual(self.client.post('/api/v2/discover',headers=self.friend,json={'recordId':record_id}).status_code,404)
        self.assertEqual(self.client.delete('/api/v2/discover/'+discovery_id,headers=self.friend).status_code,404)
        again=self.client.post('/api/v2/discover',headers=self.auth,json={'recordId':record_id,'selectedCheckInIds':[]})
        self.assertEqual(again.json()['id'],discovery_id)
        self.assertEqual(len(self.client.get('/api/v2/discover',headers=self.friend).json()),1)
        self.assertEqual(self.client.delete('/api/v2/discover/'+discovery_id,headers=self.auth).status_code,200)
        self.assertEqual(self.client.get('/api/v2/discover',headers=self.friend).json(),[])

    def test_full_image_owner_original_and_published_reader_metadata_stripped(self):
        photo,raw=self.photo();record_id,_=self.record(photo)
        owner=self.client.get('/api/v2/media/'+photo+'/original',headers=self.auth)
        self.assertEqual(owner.content,raw)
        self.assertEqual(owner.headers['content-type'],'image/jpeg')
        self.assertEqual(self.client.get('/api/v2/media/'+photo+'/original',headers=self.friend).status_code,404)
        discovery=self.client.post('/api/v2/discover',headers=self.auth,json={'recordId':record_id,'selectedCheckInIds':['selected']}).json()['id']
        response=self.client.get('/api/v2/media/'+photo+'/original',headers=self.friend)
        self.assertEqual(response.status_code,200)
        with Image.open(io.BytesIO(response.content)) as image:
            self.assertEqual(image.size,(2100,1900));self.assertFalse(image.getexif())
        preview=self.client.get('/api/v2/media/'+photo,headers=self.friend)
        with Image.open(io.BytesIO(preview.content)) as image:self.assertLessEqual(max(image.size),1800)
        self.client.delete('/api/v2/discover/'+discovery,headers=self.auth)
        self.assertEqual(self.client.get('/api/v2/media/'+photo+'/original',headers=self.friend).status_code,404)
        share=self.client.post('/api/v2/shares',headers=self.auth,json={'recordId':record_id,'selectedCheckInIds':['selected']}).json()['id']
        data=self.client.get('/api/public/'+share).json()
        full=self.client.get(data['stories'][0]['photoFullUrl'])
        with Image.open(io.BytesIO(full.content)) as image:self.assertEqual(image.size,(2100,1900));self.assertFalse(image.getexif())
        self.assertEqual(self.client.get('/s/'+share+'/media/'+photo+'/original').status_code,404)
        self.client.delete('/api/v2/shares/'+share,headers=self.auth)
        self.assertEqual(self.client.get(data['stories'][0]['photoFullUrl']).status_code,404)

    def test_owner_status_distinguishes_source_access_from_published_snapshot(self):
        record_id,source=self.record()
        status_url='/api/v2/records/status'
        self.assertEqual(self.client.get(status_url).status_code,401)
        initial=self.client.get(status_url,headers=self.auth).json()
        self.assertEqual(initial,[{'localId':'local-walk','recordId':record_id,'visibility':'private',
                                  'published':False,'discoveryId':None,'sourceMarker':None,'revision':None,'changed':False,'selection':None,'sourceKnown':False}])
        self.assertEqual(self.client.get(status_url,headers=self.friend).json(),[])
        self.client.post('/api/v2/records/'+record_id+'/visibility',headers=self.auth,json={'visibility':'circle'})
        self.assertEqual(self.client.get(status_url,headers=self.auth).json()[0]['visibility'],'circle')
        # Full-record access does not reveal the owner's phone-local ids/status list.
        self.assertEqual(self.client.get(status_url,headers=self.friend).json(),[])
        discovery=self.client.post('/api/v2/discover',headers=self.auth,
            json={'recordId':record_id,'selectedCheckInIds':['selected']}).json()['id']
        published=self.client.get(status_url,headers=self.auth).json()[0]
        self.assertTrue(published['published']);self.assertEqual(published['discoveryId'],discovery)
        # A fresh backup may add private media, so it resets the full source to
        # private without changing the already selected discovery snapshot.
        self.client.post('/api/v2/records',headers=self.auth,json=source)
        private_published=self.client.get(status_url,headers=self.auth).json()[0]
        self.assertEqual(private_published['visibility'],'private')
        self.assertTrue(private_published['published'])
        listing=self.client.get('/api/v2/records',headers=self.auth).json()[0]
        self.assertEqual(listing['discoveryId'],discovery);self.assertTrue(listing['published'])
        self.assertEqual(self.client.get('/api/v2/records',headers=self.friend).json(),[])
        # Another account may back up a route with the same phone-local id;
        # each status response still contains only that account's own record.
        friend_id=self.client.post('/api/v2/records',headers=self.friend,json=source).json()['id']
        friend_status=self.client.get(status_url,headers=self.friend).json()
        self.assertEqual([r['recordId'] for r in friend_status],[friend_id])
        self.assertFalse(friend_status[0]['published'])
        self.client.delete('/api/v2/discover/'+discovery,headers=self.auth)
        withdrawn=self.client.get(status_url,headers=self.auth).json()[0]
        self.assertFalse(withdrawn['published']);self.assertIsNone(withdrawn['discoveryId'])

    def test_record_thumbnails_are_limited_ordered_and_follow_source_permissions(self):
        photos=[self.photo(color)[0] for color in ('red','green','blue','yellow')]
        record_id,source=self.record(photos[0])
        source['checkIns'] += [
            {'id':'photo-'+str(i),'title':'自己的照片','location':source['route']['points'][12],
             'photoId':photo} for i,photo in enumerate(photos[1:])]
        # Repeated use of one photo should not inflate the preview/count.
        source['checkIns'].append({**source['checkIns'][0],'id':'duplicate'})
        self.client.post('/api/v2/records',headers=self.auth,json=source)
        row=self.client.get('/api/v2/records',headers=self.auth).json()[0]
        self.assertEqual(row['previewMediaIds'],photos[:3]);self.assertEqual(row['photoCount'],4)
        self.client.post('/api/v2/records/'+record_id+'/visibility',headers=self.auth,json={'visibility':'circle'})
        row=self.client.get('/api/v2/records',headers=self.friend).json()[0]
        self.assertEqual(row['previewMediaIds'],photos[:3]);self.assertEqual(row['photoCount'],4)
        self.client.post('/api/v2/discover',headers=self.auth,
            json={'recordId':record_id,'selectedCheckInIds':['selected']})
        self.client.post('/api/v2/records/'+record_id+'/visibility',headers=self.auth,json={'visibility':'private'})
        # Discovery exposes only its selection; the private source's thumbnail
        # list and unselected media remain inaccessible to a circle member.
        self.assertEqual(self.client.get('/api/v2/records',headers=self.friend).json(),[])
        discovery=self.client.get('/api/v2/discover',headers=self.friend).json()[0]
        self.assertEqual([s['photoId'] for s in discovery['payload']['stories']],[photos[0]])
        self.assertEqual(self.client.get('/api/v2/media/'+photos[0],headers=self.friend).status_code,200)
        for photo in photos[1:]:
            self.assertEqual(self.client.get('/api/v2/media/'+photo,headers=self.friend).status_code,404)


if __name__=='__main__':unittest.main()
