"""Prepare a separate rehearsal server; never read or change an existing NAS."""
from pathlib import Path
import argparse,sys,json,secrets,time
from datetime import datetime,timedelta,timezone
ROOT=Path(__file__).resolve().parents[1];sys.path.insert(0,str(ROOT))
from desktop_server.store import Store,password_hash
from desktop_server.public_data import from_record
from desktop_server.record_data import record_digest
from tools.generate_demo_illustrations import generate,NAMES
import hashlib,shutil

def prepare(destination: Path):
    destination=destination.resolve()
    if destination.exists() and any(destination.iterdir()): raise ValueError('请选择空目录；工具不会覆盖现有账号或数据。')
    destination.mkdir(parents=True,exist_ok=True)
    (destination/'VIDEO_DEMO_ONLY').write_text('Generated demonstration data, not measured GPS.',encoding='utf-8')
    images=destination/'demo-images';generate(images)
    store=Store(destination)
    passwords={name:secrets.token_urlsafe(12) for name in ['demo_owner','demo_friend']}
    accounts={}
    try:
        for name,password in passwords.items():
            accounts[name]=secrets.token_urlsafe(18)
            store.write('INSERT INTO users(id,name,password,admin,disabled) VALUES(?,?,?,?,0)',(accounts[name],name,password_hash(password),int(name=='demo_owner')))
        coords=json.loads((ROOT/'assets/demo_route.json').read_text(encoding='utf-8'))['coordinates']
        media=[]
        for name in NAMES:
            source=images/name;mid=secrets.token_urlsafe(18);filename=mid+'.jpg';shutil.copy2(source,destination/'media'/filename)
            store.write('INSERT INTO media(id,owner,filename,mime,bytes,preview,kind,hash) VALUES(?,?,?,?,?,?,?,?)',(mid,accounts['demo_owner'],filename,'image/jpeg',source.stat().st_size,filename,'photo',hashlib.sha256(source.read_bytes()).hexdigest()))
            media.append(mid)
        for index,title in enumerate(['山风慢行','树影与小桥','给下一次出发','只留给自己','沿途的三件小事']):
            started=datetime(2026,1,index+1,8,tzinfo=timezone.utc)
            points=[{'longitude':p[0],'latitude':p[1],'timestamp':(started+timedelta(seconds=n)).isoformat(),'segment':0,'provider':'demo-fixture'} for n,p in enumerate(coords)]
            stops=[]
            for n,(label,note) in enumerate([('山风','在这里停一下。'),('遇见','聊起了下一次出发。'),('休息','带走垃圾，把风景留在路上。')]):
                p=points[(n+1)*len(points)//4]
                stops.append({'id':f'video-moment-{index}-{n}','title':'[演示] '+label,'note':note+' 本条为录屏演示数据。','routeId':f'video-route-{index}','createdAt':p['timestamp'],'location':p,'photoId':media[n]})
            route={'id':f'video-route-{index}','title':'[演示] '+title,'points':points,'startedAt':points[0]['timestamp'],'endedAt':points[-1]['timestamp'],'status':'stopped','elapsedSeconds':0,'description':'录屏合成演示：几何来自 OSM 示例，插图为项目自绘；不是实测 GPS 或真实地点照片。','isDemo':False}
            record={'id':route['id'],'title':route['title'],'route':route,'checkIns':stops,'photoHashes':{s['id']:[hashlib.sha256((images/NAMES[n]).read_bytes()).hexdigest()] for n,s in enumerate(stops)}}
            rid=store.save_record(accounts['demo_owner'],record)
            if index<3:
                payload=from_record(record,hide=False)
                did=secrets.token_urlsafe(18)
                store.write('INSERT INTO discoveries(id,owner,record_id,title,payload,published,source_digest) VALUES(?,?,?,?,?,?,?)',(did,accounts['demo_owner'],rid,record['title'],json.dumps(payload,ensure_ascii=False),time.time()-index*100,record_digest(record)))
                for n,body in enumerate(['树荫多吗？适合带朋友来走一走吗？','演示回复：这段介绍只是示例，实际出发前请核实路况。','[演示长评论] '+('建议出发前准备好饮水、天气信息和离线参考路线。'*18)]):
                    store.write('INSERT INTO comments(id,discovery_id,owner,body,created) VALUES(?,?,?,?,?)',(secrets.token_urlsafe(18),did,accounts['demo_friend'] if n!=1 else accounts['demo_owner'],body,time.time()-n*20))
                if index==0:
                    store.write('INSERT INTO favorites VALUES(?,?,?,?,?,?)',(accounts['demo_friend'],'discovery-'+did,'discovery',record['title'],'demo_owner',time.time()))
                    share=secrets.token_urlsafe(18)
                    store.write('INSERT INTO shares(id,owner,title,payload,expires,created,created_by) VALUES(?,?,?,?,?,?,?)',(share,accounts['demo_owner'],record['title'],json.dumps(from_record({**record,'checkIns':stops[:2]},hide=False),ensure_ascii=False),time.time()+7*86400,time.time(),accounts['demo_owner']))
                    (destination/'演示分享路径.txt').write_text('/r/'+share,encoding='utf-8')
        store.write('INSERT INTO favorites VALUES(?,?,?,?,?,?)',(accounts['demo_friend'],'discovery-'+secrets.token_urlsafe(18),'discovery','[演示] 作者已撤回的路线','demo_owner',time.time()))
        credentials=destination/'演示账号-勿入镜.txt'
        credentials.write_text('\n'.join(f'{name}: {password}' for name,password in passwords.items()),encoding='utf-8')
        credentials.chmod(0o600)
        code=destination/'首次设置码.txt'
        if code.exists():code.unlink()
        return {'directory':str(destination),'records':5,'discoveries':3,'accounts':2,'credentialsFile':str(credentials),'productionDataTouched':False}
    finally:store.db.close()

if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--output',type=Path,default=ROOT/'.local/video-demo');args=parser.parse_args()
    print(json.dumps(prepare(args.output),ensure_ascii=False,indent=2))
