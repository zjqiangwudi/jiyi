// Development-only browser check, using exclusively generated/demo data.
const { chromium } = require(process.env.PLAYWRIGHT_MODULE_PATH || 'playwright');
const fs = require('node:fs');
const path = require('node:path');
const net = require('node:net');
const {spawn} = require('node:child_process');
const crypto = require('node:crypto');
const root = path.resolve(__dirname,'..');
const live=process.env.AMAP_LIVE_TEST==='1';
const python=process.env.JIYI_TEST_PYTHON || path.join(root,'.local/pc-venv',process.platform==='win32'?'Scripts/python.exe':'bin/python');
const qa = path.join(root,'.qa','pc-browser-'+Date.now());
const previewDir = process.env.JIYI_UPDATE_PREVIEWS==='1' ? path.join(root,'设计预览') : qa;
fs.mkdirSync(qa,{recursive:true});
fs.mkdirSync(previewDir,{recursive:true});
async function port(){const server=net.createServer();await new Promise(r=>server.listen(0,'127.0.0.1',r));const port=server.address().port;await new Promise(r=>server.close(r));return port;}

async function configure(context){
 if(live)return;
 await context.route('https://webapi.amap.com/maps**',route=>route.fulfill({contentType:'application/javascript',body:`
 window.AMap={
 Map:class{constructor(root){this.root=root;root.classList.add('amap-container');this.handlers={};}add(items){for(const i of [].concat(items)){if(i.options?.content)this.root.append(i.options.content);}}addControl(){}on(name,fn){if(name==='complete')setTimeout(fn,20);}setFitView(){}destroy(){this.root.replaceChildren();}},
 Polyline:class{constructor(options){this.options=options;(window.__amapLines||=[]).push(options.path);}},
 Marker:class{constructor(options){this.options=options;}on(name,fn){this.options.content?.addEventListener(name,fn);}},
 Pixel:class{},Scale:class{},ToolBar:class{},
 convertFrom:(points,type,callback)=>{setTimeout(()=>callback('complete',{info:'ok',locations:points.map(p=>({lng:p[0]+.005,lat:p[1]+.002}))}),0);}
 };`}));
}
async function waitMap(page,selector){
 try{await page.waitForFunction(selector=>{
  const root=document.querySelector(selector);if(root?.querySelector('.amap-status')?.textContent.includes('失败'))throw new Error('map failed');
  return root?.querySelector('.amap-photo-pin') && !root?.querySelector('.amap-status');
 },selector,{timeout:45000});}
 catch(_){const status=await page.locator(selector+' .amap-status').textContent().catch(()=> 'unknown');const failure=await page.evaluate(()=>window.__jiyiMapFailure);throw new Error('Map did not finish: '+status+' '+JSON.stringify(failure));}
}

(async()=>{
 const p=await port(),base='http://127.0.0.1:'+p;

 const child=spawn(python,['-m','desktop_server.app','--port',String(p),'--data-dir',path.join(qa,'data')],{cwd:root,windowsHide:true,env:{...process.env,PYTHONUTF8:'1'},stdio:['ignore','pipe','pipe']});
 let browser;const errors=[];child.stderr.on('data',()=>{});child.stdout.on('data',()=>{});
 try{
  let ready=false;for(let i=0;i<80;i++){try{if((await fetch(base+'/api/v2/status')).ok){ready=true;break;}}catch(_){}await new Promise(r=>setTimeout(r,200));}if(!ready)throw new Error('local test service did not start');
  browser=await chromium.launch({headless:true,channel:process.env.BROWSER_CHANNEL||'msedge',args:['--enable-unsafe-swiftshader']});
  const context=await browser.newContext({viewport:{width:1280,height:920}});await configure(context);const page=await context.newPage();
  page.on('pageerror',e=>errors.push(e.message.replace(/[a-f0-9]{32}/gi,'[redacted]')));
  await page.goto(base);await page.locator('#login:not([hidden])').waitFor();
  await page.screenshot({path:path.join(qa,'setup.png'),fullPage:true});
  const password=crypto.randomBytes(18).toString('hex');
  await page.locator('#setup-code').fill(fs.readFileSync(path.join(qa,'data','首次设置码.txt'),'utf8').trim());
  await page.locator('#name').fill('preview-owner');await page.locator('#password').fill(password);await page.locator('#login-button').click();await page.locator('#dashboard:not([hidden])').waitFor();
  const token=await page.evaluate(()=>localStorage.getItem('jiyi-computer-session'));
  async function api(endpoint,body,raw=false){const r=await fetch(base+'/api/v2'+endpoint,{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':raw?'application/octet-stream':'application/json'},body:raw?body:JSON.stringify(body)});const data=await r.json();if(!r.ok)throw new Error(endpoint+': '+JSON.stringify(data));return data;}
  await page.locator('#configuration-tab').click();await page.locator('#config-amap .config-edit').waitFor();
  await page.locator('#config-amap .config-edit').click();await page.locator('[name=webKey]').fill('a'.repeat(32));await page.locator('[name=webSecurityCode]').fill('b'.repeat(32));await page.locator('#config-amap button[type=submit]').click();
  await page.waitForFunction(()=>document.querySelector('#config-amap .config-saved').textContent.includes('aaa***aaa'));
  if(await page.locator('[name=webKey]').inputValue()!=='')throw new Error('saved map key left in editor');
  await page.locator('#config-deepseek .config-edit').click();await page.locator('[name=deepseekKey]').fill('fixture-browser-ai-key');await page.locator('#config-deepseek button[type=submit]').click();await page.waitForFunction(()=>document.querySelector('#config-deepseek .config-saved').textContent.includes('fix***key'));
  await page.screenshot({path:path.join(qa,'service-configuration.png'),fullPage:true});
  await page.locator('[data-tab=records]').click();
  const coords=JSON.parse(fs.readFileSync(path.join(root,'assets/demo_route.json'),'utf8')).coordinates;
  const points=coords.map(p=>({longitude:p[0],latitude:p[1],segment:0}));
  const photos=fs.readdirSync(path.join(root,'assets/photos')).filter(p=>/\.(jpg|jpeg|png)$/.test(p));
  const stops=[];
  for(let i=0;i<4;i++){const source=fs.readFileSync(path.join(root,'assets/photos',photos[i%photos.length])),image=i===3?Buffer.concat([source,Buffer.from('test-fourth-image')]):source;const photo=await api('/media?kind=photo',image,true);stops.push({id:'demo'+i,title:['在山里慢慢走','停下来，看看远处','拐过弯，又见一片山','把这一刻留住'][i],note:'示例照片与故事，用来验证电脑存储和分享页面，不代表当地实景。',location:points[[20,100,200,150][i]],photoId:photo.id});}
  await api('/records',{id:'browser-demo',title:'山里慢慢走 · 电脑预览',route:{points,elapsedSeconds:0,isDemo:true},checkIns:stops});
  await page.locator('#refresh').click();await page.getByRole('heading',{name:'山里慢慢走 · 电脑预览',exact:true}).waitFor();
  await page.getByRole('button',{name:'退出登录',exact:true}).click();await page.locator('#confirm-dialog[open]').waitFor();await page.locator('#confirm-cancel').click();if(await page.locator('#dashboard').isHidden())throw new Error('logout cancel changed session');
  if(await page.locator('#record-list .tag-private').innerText()!=='原始记录 · 仅自己'||await page.locator('#record-list .tag-neutral').innerText()!=='发现副本 · 未发布')throw new Error('independent visibility labels missing');
  if(await page.locator('#record-list .card-thumbnail').count()!==3||await page.locator('.thumbnail-more').innerText()!=='+1')throw new Error('three-thumbnail limit missing');
  await page.waitForFunction(()=>[...document.querySelectorAll('#record-list .card-thumbnail img')].every(i=>i.naturalWidth>0));
  await page.screenshot({path:path.join(previewDir,'电脑存储首页-0.6.png'),fullPage:true});
  await page.locator('#record-list summary').click();await page.getByRole('button',{name:'生成分享链接',exact:true}).click();await page.locator('#share-options[open]').waitFor();if(await page.locator('#share-items input[data-kind=story]').count()!==4)throw new Error('story selection missing');if(await page.locator('#share-items input:checked').count()!==0)throw new Error('sharing materials should default unselected');
  await page.locator('#select-all').click();if(await page.locator('#share-items input:checked').count()!==4||await page.locator('#selection-count').innerText()!=='已选 4 / 4 项')throw new Error('select all failed');await page.locator('#clear-selection').click();if(await page.locator('#share-items input:checked').count()!==0)throw new Error('clear selection failed');
  await page.screenshot({path:path.join(previewDir,'发布选择-0.6.png'),fullPage:false});
  await page.locator('#cancel-share').click();await page.getByRole('button',{name:'查看详情',exact:true}).click();await page.locator('#detail[open]').waitFor();
  if(await page.locator('#detail .story img').count()!==4)throw new Error('private story photos missing');
  const closeBefore=await page.locator('#close-detail').boundingBox();await page.locator('#detail-body').evaluate(e=>e.scrollTop=e.scrollHeight);const closeAfter=await page.locator('#close-detail').boundingBox();if(Math.abs(closeBefore.y-closeAfter.y)>1||closeAfter.y<0||closeAfter.y+closeAfter.height>920)throw new Error('detail close scrolls out of view');
  await page.screenshot({path:path.join(previewDir,'路线详情滚动-0.6.png'),fullPage:false});await page.locator('#detail-body').evaluate(e=>e.scrollTop=0);
  await page.locator('#private-gallery button').filter({hasText:'双列'}).click();if(await page.locator('#private-gallery .gallery-double').count()!==1)throw new Error('two-column gallery missing');
  await page.locator('#private-gallery button').filter({hasText:'卡片'}).click();if(await page.locator('#private-gallery .gallery-cards').count()!==1)throw new Error('card gallery missing');
  await page.locator('#private-gallery .gallery-image-button').first().click();await page.locator('dialog.gallery-viewer[open]').waitFor();
  await page.waitForFunction(()=>document.querySelector('dialog.gallery-viewer .gallery-stage img')?.naturalWidth>0);
  if(await page.locator('dialog.gallery-viewer .gallery-stage img').evaluate(e=>getComputedStyle(e).objectFit)!=='contain')throw new Error('viewer crops image');
  await page.getByRole('button',{name:'下一张',exact:true}).click();if(!(await page.locator('.gallery-viewer-top').innerText()).includes('2 / 4'))throw new Error('photo next failed');
  await page.locator('dialog.gallery-viewer .gallery-zoom-tools button').last().click();
  await page.locator('dialog.gallery-viewer').getByRole('button',{name:'关闭',exact:true}).click();await page.locator('dialog.gallery-viewer').waitFor({state:'detached'});
  await waitMap(page,'#private-map');if(live)await page.waitForTimeout(4500);if(live)await page.screenshot({path:path.join(previewDir,'电脑后台高德路线.png'),fullPage:true});await page.locator('#close-detail').click();
  await page.getByRole('button',{name:'发布到发现',exact:true}).click();await page.locator('#share-options[open]').waitFor();await page.locator('#share-items input[data-kind=story]').first().check();
  await page.route('**/api/v2/discover',route=>route.request().method()==='POST'?route.fulfill({status:503,contentType:'application/json',body:JSON.stringify({detail:'测试服务稍后恢复'})}):route.continue());
  await page.locator('#share-options button[type=submit]').click();await page.locator('#share-feedback').filter({hasText:'测试服务稍后恢复'}).waitFor();if(!await page.locator('#share-options').evaluate(e=>e.open)||await page.locator('#share-options button[type=submit]').isDisabled())throw new Error('failed publish did not restore editable dialog');await page.unroute('**/api/v2/discover');
  let releasePublish,publishRequests=0;const publishGate=new Promise(resolve=>releasePublish=resolve);
  await page.route('**/api/v2/discover',async route=>{if(route.request().method()==='POST'){publishRequests++;await publishGate;}await route.continue();});
  try{
   await page.locator('#share-options button[type=submit]').click();await page.locator('#share-form[aria-busy=true]').waitFor();
   if(await page.locator('#share-form input:not(:disabled),#share-form select:not(:disabled),#share-form button:not(:disabled)').count())throw new Error('publish controls remain enabled while saving');
   if(await page.locator('#share-options button[type=submit]').innerText()!=='正在发布…')throw new Error('publish progress label missing');
   await page.keyboard.press('Escape');if(!await page.locator('#share-options').evaluate(e=>e.open))throw new Error('Escape dismissed a pending publish');
   await page.locator('#share-form').evaluate(e=>e.dispatchEvent(new Event('submit',{cancelable:true,bubbles:true})));await page.waitForTimeout(100);if(publishRequests!==1)throw new Error('repeated submit duplicated publish');
  }finally{releasePublish();}
  await page.locator('#message').filter({hasText:'已发布到圈子发现'}).waitFor();await page.unroute('**/api/v2/discover');
  if(await page.locator('#record-list .tag-private').innerText()!=='原始记录 · 仅自己'||await page.locator('#record-list .tag-published').innerText()!=='发现副本 · 已发布 · 第 1 版')throw new Error('private source / published discovery states not distinguished');
  await page.locator('#record-list summary').click();await page.getByRole('button',{name:'共享完整记录到圈内',exact:true}).click();await page.locator('#confirm-cancel').click();if(await page.locator('#record-list .tag-private').count()!==1)throw new Error('cancelled visibility changed');await page.getByRole('button',{name:'共享完整记录到圈内',exact:true}).click();await page.locator('#confirm-accept').click();await page.locator('#record-list .tag-circle').waitFor();await page.locator('#record-list summary').click();await page.getByRole('button',{name:'原始记录改为仅自己',exact:true}).click();await page.locator('#confirm-accept').click();await page.locator('#record-list .tag-private').waitFor();if(await page.locator('#record-list .tag-published').count()!==1)throw new Error('source privacy unexpectedly withdrew discovery');
  await page.locator('[data-tab=discover]').click();await page.locator('#discover-list .card').first().waitFor();
  const discovered=await (await fetch(base+'/api/v2/discover',{headers:{Authorization:'Bearer '+token}})).json();if(discovered.length!==1||discovered[0].payload.stories.length!==1)throw new Error('selected discovery publication failed');
  await page.getByRole('button',{name:'评论 0 · 第 1 版',exact:true}).click();await page.locator('#discussion-dialog[open]').waitFor();
  await page.getByRole('textbox',{name:'评论内容'}).fill('桥边的风很好，适合慢慢走。');await page.locator('#discussion-dialog').getByRole('button',{name:'发送',exact:true}).click();
  await page.locator('#discussion-dialog').getByText('桥边的风很好，适合慢慢走。',{exact:true}).waitFor();
  await page.locator('#discussion-dialog').getByRole('button',{name:'删除评论',exact:true}).click();await page.locator('#confirm-cancel').click();
  if(await page.locator('#discussion-dialog').getByText('桥边的风很好，适合慢慢走。',{exact:true}).count()!==1)throw new Error('cancelled comment deletion removed content');
  await page.locator('#discussion-dialog').getByRole('button',{name:'回复',exact:true}).click();
  if(!(await page.getByRole('textbox',{name:'评论内容'}).getAttribute('placeholder')).includes('preview-owner'))throw new Error('reply recipient missing');
  if(!(await page.locator('#discussion-dialog details summary').innerText()).includes('km'))throw new Error('route context missing while commenting');
  await page.getByRole('textbox',{name:'评论内容'}).fill('这里的补给也很方便。');await page.waitForTimeout(5100);
  await page.locator('#discussion-dialog').getByRole('button',{name:'发送回复',exact:true}).click();await page.locator('#discussion-dialog').getByText('这里的补给也很方便。',{exact:true}).waitFor();
  await page.locator('#discussion-dialog .card').filter({has:page.getByText('桥边的风很好，适合慢慢走。',{exact:true})}).getByRole('button',{name:'删除评论',exact:true}).click();await page.locator('#confirm-accept').click();
  await page.locator('#discussion-dialog blockquote').filter({hasText:'原评论已删除'}).waitFor();
  await page.locator('#discussion-dialog').getByRole('button',{name:'删除评论',exact:true}).click();await page.locator('#confirm-accept').click();
  await page.locator('#discussion-dialog').getByText('还没有评论，分享你的路线经验吧。',{exact:true}).waitFor();
  await page.locator('#discussion-dialog').getByRole('button',{name:'关闭 ×',exact:true}).click();
  await page.getByRole('button',{name:'撤回发布',exact:true}).click();await page.locator('#confirm-cancel').click();if(await page.locator('#discover-list .card').count()!==1)throw new Error('cancelled withdrawal removed discovery');await page.getByRole('button',{name:'撤回发布',exact:true}).click();await page.locator('#confirm-accept').click();await page.locator('#discover-list .empty').waitFor();
  const sharing=await api('/shares',{recordId:(await (await fetch(base+'/api/v2/records',{headers:{Authorization:'Bearer '+token}})).json())[0].id,hideEndpoints:true});
  const publicContext=await browser.newContext({viewport:{width:390,height:844}});await configure(publicContext);const mobile=await publicContext.newPage();
  mobile.on('pageerror',e=>errors.push(e.message.replace(/[a-f0-9]{32}/gi,'[redacted]')));
  await mobile.goto(base+sharing.path);await mobile.locator('#stories .story').first().waitFor();await mobile.waitForTimeout(1500);
  const stats=await mobile.locator('#stats').innerText();if(!stats.includes('3.72'))throw new Error('whole route distance missing');
  const overflow=await mobile.evaluate(()=>document.documentElement.scrollWidth>innerWidth+1);if(overflow)throw new Error('390px overflow');
  await waitMap(mobile,'#map');if(live)await mobile.waitForTimeout(4500);if(await mobile.locator('#map .amap-photo-pin').count()!==4)throw new Error('AMap story markers missing');
  await mobile.screenshot({path:live?path.join(previewDir,'电脑分享H5-高德.png'):path.join(qa,'mock-map-h5.png'),fullPage:true});
  await mobile.setViewportSize({width:320,height:740});await mobile.reload();await mobile.locator('#stories .story').first().waitFor();if(await mobile.evaluate(()=>document.documentElement.scrollWidth>innerWidth+1))throw new Error('320px overflow');
  if(await mobile.locator('script[src="x"]').count())throw new Error('unsafe user text rendered');
  await page.locator('[data-tab=shares]').click();await page.locator('#refresh').evaluate(el=>el.click());await page.locator('#share-list .card').first().waitFor();
  await page.getByRole('button',{name:'关闭分享',exact:true}).click();await page.locator('#confirm-cancel').click();if(await page.locator('#share-list .card').count()!==1)throw new Error('cancelled share revoke changed access');await page.getByRole('button',{name:'关闭分享',exact:true}).click();await page.locator('#confirm-accept').click();await page.locator('#share-list .empty').waitFor();
  const closed=await mobile.goto(base+sharing.path);if(closed.status()!==404)throw new Error('revoked share still available');
  const multipleStops=[{...stops[0],photoIds:[stops[0].photoId,stops[1].photoId]},stops[2]];
  const multi=await api('/records',{id:'browser-multi',title:'多图路线与说明',route:{points,isDemo:true,description:'适合慢走 <img src=x onerror=alert(1)>',difficulty:'轻松',terrain:'石阶与小路',transport:'公交入口',supplies:'自备饮水',coverCheckInId:stops[2].id,storyOrder:[stops[2].id,stops[0].id]},checkIns:multipleStops});
  await api('/moments',{id:'moments-browser-install',title:'独立打卡测试',checkIns:multipleStops});
  await page.locator('[data-tab=records]').click();await page.locator('#refresh').click();
  const multiCard=page.locator('#record-list .route-card').filter({has:page.getByRole('heading',{name:'多图路线与说明',exact:true})});
  const momentCard=page.locator('#record-list .route-card').filter({has:page.getByRole('heading',{name:'独立打卡测试',exact:true})});
  await multiCard.waitFor();await momentCard.waitFor();
  if(await momentCard.getByRole('button').count()!==4||await momentCard.locator('summary').count())throw new Error('standalone backup exposed route management actions');
  if(await momentCard.locator('.tag').innerText()!=='独立打卡 · 仅自己')throw new Error('standalone kind label missing');
  await momentCard.getByRole('button',{name:'查看故事',exact:true}).click();await page.locator('#detail[open]').waitFor();
  if(await page.locator('#private-gallery .gallery-image-button').count()!==3||await page.locator('#private-map').count())throw new Error('standalone multi-photo backup rendered a fake hiking map');
  await page.locator('#close-detail').click();
  await multiCard.getByRole('button',{name:'查看故事',exact:true}).click();await page.locator('#detail[open]').waitFor();
  if(await page.locator('#private-gallery .gallery-image-button').count()!==3||!(await page.locator('.route-information').innerText()).includes('公交入口'))throw new Error('multi-photo private detail or route notes missing');
  if(!(await page.locator('#private-gallery .story').first().innerText()).includes(stops[2].title))throw new Error('private story order not applied');
  if(await page.locator('#detail img[src="x"]').count())throw new Error('route introduction rendered unsafe HTML');
  await page.locator('#close-detail').click();await multiCard.locator('summary').click();
  const downloadEvent=page.waitForEvent('download');await multiCard.getByRole('button',{name:'导出轨迹 GPX',exact:true}).click();const download=await downloadEvent;let gpx='';for await(const part of await download.createReadStream())gpx+=part.toString('utf8');if(!gpx.includes('<gpx')||!gpx.includes('多图路线与说明'))throw new Error('GPX download did not contain actual route');
  const multiShare=await api('/shares',{recordId:multi.id,hideEndpoints:false,selectedCheckInIds:[stops[0].id]});
  await mobile.goto(base+multiShare.path);await mobile.locator('#stories .gallery-image-button').first().waitFor();
  if(await mobile.locator('#stories .gallery-image-button').count()!==2||!(await mobile.locator('.route-information').innerText()).includes('自备饮水'))throw new Error('selected multiple photos or public route notes missing');
  if(await mobile.evaluate(()=>document.documentElement.scrollWidth>innerWidth+1))throw new Error('route metadata overflow at320px');
  const invite=await api('/invites',{}),friendPassword=crypto.randomBytes(18).toString('hex');
  async function loginFriend(password){const response=await fetch(base+'/api/v2/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:'preview-friend',password})});return{status:response.status,data:await response.json()};}
  const registration=await fetch(base+'/api/v2/register',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:'preview-friend',password:friendPassword,invite:invite.code})});const friendToken=(await registration.json()).token;
  async function friendStatus(token){return(await fetch(base+'/api/v2/me',{headers:{Authorization:'Bearer '+token}})).status;}
  await page.locator('[data-tab=members]').click();await page.locator('#member-list .member-card').filter({hasText:'preview-friend'}).waitFor();
  if(await page.locator('#storage-summary .admin-metric').count()!==4)throw new Error('storage summary missing');
  let friendCard=page.locator('#member-list .member-card').filter({hasText:'preview-friend'});
  await friendCard.getByRole('button',{name:'停用成员',exact:true}).click();await page.locator('#confirm-cancel').click();if(await friendStatus(friendToken)!==200)throw new Error('cancelled member disable revoked access');
  await friendCard.getByRole('button',{name:'停用成员',exact:true}).click();await page.locator('#confirm-accept').click();await friendCard.getByRole('button',{name:'启用成员',exact:true}).waitFor();if(await friendStatus(friendToken)!==401)throw new Error('disabled member session remained active');
  await friendCard.getByRole('button',{name:'启用成员',exact:true}).click();await page.locator('#confirm-accept').click();await friendCard.getByRole('button',{name:'停用成员',exact:true}).waitFor();
  const enabled=await loginFriend(friendPassword);if(enabled.status!==200)throw new Error('enabled member could not log in');
  await friendCard.getByRole('button',{name:'重置密码',exact:true}).click();await page.locator('#reset-password[open]').waitFor();if(await page.locator('#member-password').getAttribute('type')!=='password')throw new Error('member reset field was not masked');await page.locator('#cancel-reset').click();if(await friendStatus(enabled.data.token)!==200)throw new Error('cancelled password reset changed access');
  const nextPassword=crypto.randomBytes(18).toString('hex');await friendCard.getByRole('button',{name:'重置密码',exact:true}).click();await page.locator('#member-password').fill(nextPassword);await page.locator('#reset-password button[type=submit]').click();await page.locator('#reset-password').waitFor({state:'hidden'});await page.locator('#message').filter({hasText:'成员密码已重置'}).waitFor();if(await friendStatus(enabled.data.token)!==401||(await loginFriend(nextPassword)).status!==200)throw new Error('password reset did not replace credentials and revoke sessions');
  await page.screenshot({path:path.join(previewDir,'成员与存储-0.7.png'),fullPage:true});
  if(errors.length)throw new Error(errors.join('\n'));
  await page.getByRole('button',{name:'退出登录',exact:true}).click();await page.locator('#confirm-accept').click();await page.locator('#login:not([hidden])').waitFor();
  await page.locator('#name').fill('preview-friend');await page.locator('#password').fill(nextPassword);await page.locator('#login-button').click();await page.locator('#dashboard:not([hidden])').waitFor();if(!await page.locator('#members-tab').isHidden()||await page.locator('#member-list').textContent())throw new Error('admin member data survived account switch');
  fs.writeFileSync(path.join(root,live?'.qa/pc-browser-amap-live.json':'.qa/pc-browser-amap-mock.json'),JSON.stringify({pass:true,liveAMap:live,widths:[1280,390,320],pageErrors:errors,checks:['first setup','private account login','photo upload and route storage','private story images','whole-route H5','literal user text','share revocation confirmation and cancel','single/two-column/swipe-card gallery','full image contain and navigation','publish selected discovery and withdraw confirmation','independent original/discovery status','visibility scope confirmation','select all and clear selection counts','three thumbnail limit and overflow count','fixed detail close after scrolling','logout confirmation and cancel','pending publication disables cancel and Escape and repeated submissions','publication error shown inline with editable retry','multi-photo owner recovery details and selected public sharing','standalone moments stay private without fake hike','route notes and order at320px','GPX download','admin capacity and disable confirmation','member password reset and session revocation','admin DOM cleared on account switch'],realWeChatTested:false},null,2));
  console.log('Computer browser/H5 checks passed; live AMap: '+live);
 }finally{if(browser)await browser.close();child.kill();}
})().catch(e=>{console.error(e.message);process.exitCode=1;});
