'use strict';
const $=id=>document.getElementById(id);
let token=localStorage.getItem('jiyi-computer-session')||'', account=null, serverStatus=null, registering=false, selectedRecord=null,publishDestination='share';
let confirmationPending=false,shareBusy=false,shareOpening=false,logoutBusy=false;
const objectUrls=[],cardUrls=[];
let adminLoading=false,passwordMember=null,passwordBusy=false;
function tell(message,error=false){$('message').textContent=message;$('message').hidden=!message;$('message').classList.toggle('error',error);}
async function api(path,options={}){const headers={...options.headers};if(token)headers.Authorization='Bearer '+token;if(options.json){headers['Content-Type']='application/json';options.body=JSON.stringify(options.json);delete options.json;}const response=await fetch('/api/v2'+path,{...options,headers});const data=await response.json();if(!response.ok)throw new Error(typeof data.detail==='string'?data.detail:'暂时无法完成操作，请重试。');return data;}
function node(tag,content,className){const el=document.createElement(tag);if(content!==undefined)el.textContent=content;if(className)el.className=className;return el;}
function photoIds(stop){return [...new Set([stop.photoId,...(Array.isArray(stop.photoIds)?stop.photoIds:[])].filter(id=>typeof id==='string'&&id))];}
function routeInformation(payload){
 const section=node('section',undefined,'route-information');
 if(payload.description)section.append(node('p',payload.description,'route-description'));
 const list=node('dl');for(const [key,label]of [['difficulty','难度'],['terrain','路况'],['transport','交通入口'],['supplies','沿途补给']]){if(payload[key])list.append(node('dt',label),node('dd',payload[key]));}
 if(list.children.length)section.append(list);return section.childElementCount?section:null;
}
function formatBytes(bytes){if(bytes>=1024**3)return (bytes/1024**3).toFixed(1)+' GB';if(bytes>=1024**2)return (bytes/1024**2).toFixed(1)+' MB';return Math.round(bytes/1024)+' KB';}
function button(title,action,style='secondary'){const el=node('button',title,style);el.type='button';el.onclick=()=>{if(el.disabled)return;el.disabled=true;run(async()=>{try{await action(el);}finally{if(el.isConnected)el.disabled=false;}});};return el;}
async function run(action){try{await action();}catch(error){tell(error.message,true);}}
function confirmAction(title,message,accept='确认',danger=false){
 if(confirmationPending)return Promise.resolve(false);confirmationPending=true;
 const dialog=$('confirm-dialog');$('confirm-title').textContent=title;$('confirm-message').textContent=message;$('confirm-accept').textContent=accept;$('confirm-accept').className=danger?'danger':'primary';
 return new Promise(resolve=>{let result=false;const close=()=>{dialog.removeEventListener('close',close);confirmationPending=false;resolve(result);};dialog.addEventListener('close',close);$('confirm-cancel').onclick=()=>dialog.close();$('confirm-accept').onclick=()=>{result=true;dialog.close();};dialog.showModal();$('confirm-cancel').focus();});
}
function authMode(){const setup=serverStatus.setupRequired;$('setup-label').hidden=!setup;$('setup-note').hidden=!setup;$('invite-label').hidden=setup||!registering;$('toggle-register').hidden=setup;$('toggle-register').textContent=registering?'已有账号，返回登录':'使用邀请码加入';$('login-title').textContent=setup?'设置我的电脑相册':registering?'加入这个小圈子':'登录电脑相册';$('login-button').textContent=setup?'创建管理员账号':registering?'加入并登录':'登录';$('password').autocomplete=setup||registering?'new-password':'current-password';}
async function boot(){try{serverStatus=await api('/status');$('network').textContent=serverStatus.external?'已配置外网入口':'同一 Wi-Fi 预览 · 外网未连接';if(token){try{account=await api('/me');await home();return;}catch(_){token='';localStorage.removeItem('jiyi-computer-session');}}document.body.classList.remove('signed-in');$('dashboard').hidden=true;$('login').hidden=false;authMode();}catch(error){tell('电脑服务暂时无法连接，请确认启动窗口仍在运行。',true);}}
$('toggle-register').onclick=()=>{registering=!registering;authMode();};
$('auth-form').onsubmit=event=>{event.preventDefault();run(async()=>{const submit=$('login-button');submit.disabled=true;try{const result=await api(serverStatus.setupRequired?'/setup':registering?'/register':'/login',{method:'POST',json:{name:$('name').value,password:$('password').value,setupCode:$('setup-code').value.trim(),invite:$('invite-code').value.trim()}});token=result.token;account=result;localStorage.setItem('jiyi-computer-session',token);$('password').value='';$('setup-code').value='';$('invite-code').value='';tell('');await home();}finally{submit.disabled=false;}});};
async function home(){document.body.classList.add('signed-in');$('login').hidden=true;$('dashboard').hidden=false;$('welcome').textContent=account.name+' · 我的路线与圈内故事';$('members-tab').hidden=!account.admin;$('configuration-tab').hidden=!account.admin;for(const section of document.querySelectorAll('.tab'))section.hidden=section.id!=='records';for(const tab of document.querySelectorAll('[data-tab]'))tab.classList.toggle('active',tab.dataset.tab==='records');$('storage-summary').replaceChildren();$('member-list').replaceChildren();$('admin-message').textContent='';await refresh();}
let refreshSequence=0;
async function addThumbnails(card,ids,total,onOpen,sequence){
 if(!ids?.length)return;
 const strip=node('div',undefined,'card-thumbnails');strip.dataset.count=String(Math.min(ids.length,3));
 for(const [index,id]of ids.slice(0,3).entries()){
  const tile=button('',onOpen,'card-thumbnail');tile.setAttribute('aria-label','查看路线照片 '+(index+1));
  const img=node('img');img.alt='路线中的一刻';img.loading='lazy';tile.append(img);
  if(index===2&&total>3)tile.append(node('span','+'+(total-3),'thumbnail-more'));
  strip.append(tile);
  fetch('/api/v2/media/'+encodeURIComponent(id),{headers:{Authorization:'Bearer '+token}}).then(async response=>{if(!response.ok)return;const blob=await response.blob();if(sequence!==refreshSequence||!tile.isConnected)return;const url=URL.createObjectURL(blob);cardUrls.push(url);img.src=url;}).catch(()=>{});
 }
 card.prepend(strip);
}
function recordStatuses(record){
 const statuses=node('div',undefined,'record-statuses');
 if(record.recordKind==='moments'){statuses.append(node('span','独立打卡 · 仅自己','tag tag-private'));return statuses;}
 statuses.append(node('span',record.visibility==='circle'?'原始记录 · 圈内可见':'原始记录 · 仅自己','tag '+(record.visibility==='circle'?'tag-circle':'tag-private')));
 if(record.mine)statuses.append(node('span',record.published?(record.changed?'发现副本 · 有更新未发布':'发现副本 · 已发布 · 第 '+(record.revision||1)+' 版'):'发现副本 · 未发布','tag '+(record.published?'tag-published':'tag-neutral')));
 return statuses;
}
async function changeVisibility(record){
 const expanding=record.visibility!=='circle';
 const message=expanding?'圈内所有已登录成员都能查看这条完整记录，包括未选入发现的照片、文字和视频。只想分享部分内容，请使用「发布到发现」。':'圈内成员将无法查看完整原始记录。已发布的发现副本和有效分享链接仍可访问，需要时请分别撤回或关闭。';
 if(!await confirmAction(expanding?'让圈内成员查看完整记录？':'将原始记录改为仅自己？',message,expanding?'共享完整记录':'改为仅自己'))return;
 await api('/records/'+record.id+'/visibility',{method:'POST',json:{visibility:expanding?'circle':'private'}});await refresh();tell(expanding?'完整原始记录已向圈内成员开放。':'原始记录已改为仅自己；发现副本和分享链接保持各自的状态。');
}
async function withdrawDiscovery(id){
 if(!await confirmAction('从发现撤回这条路线？','这份发现副本、评论和更新记录会被删除，无法恢复。你的原始记录和单独生成的分享链接会保留。','撤回发布',true))return;
 await api('/discover/'+id,{method:'DELETE'});await refresh();tell('已从发现撤回，原始记录仍保留。');
}
async function deleteRecordBackup(record){
 if(!await confirmAction('删除电脑上的这条备份？','将从服务器删除「'+record.title+'」的原始备份，并清理未被其他记录、发现副本或有效分享链接引用的媒体文件。手机本地副本、已发布的发现副本和有效分享链接不会自动删除。','确认删除备份',true))return;
 const result=await api('/records/'+encodeURIComponent(record.id),{method:'DELETE'});await refresh();tell('已删除备份'+(result.cleanedMedia?'，并清理了 '+result.cleanedMedia+' 个未引用媒体文件。':'。'));
}
async function refresh(){
 const sequence=++refreshSequence;
 const [records,shares,discoveries,statuses]=await Promise.all([api('/records'),api('/shares'),api('/discover'),api('/records/status')]);for(const record of records){if(record.mine)Object.assign(record,statuses.find(s=>s.recordId===record.id)||{});}if(sequence!==refreshSequence)return;
 $('library-summary').replaceChildren();for(const [value,label] of [[records.length,'可见记录'],[discoveries.length,'发现路线'],[shares.length,'分享链接']]){const metric=node('div');metric.append(node('strong',String(value)),node('span',label));$('library-summary').append(metric);}cardUrls.splice(0).forEach(URL.revokeObjectURL);renderDiscoveries(discoveries,sequence);$('record-list').replaceChildren();$('share-list').replaceChildren();
 if(!records.length)$('record-list').append(node('p','还没有电脑备份。用 App 打开一条路线，选择「备份到我的电脑」。','empty'));
 for(const record of records){
  const card=node('article',undefined,'card route-card'),content=node('div',undefined,'card-content');
  content.append(recordStatuses(record),node('h3',record.title),node('p',record.author+' · '+new Date(record.updated*1000).toLocaleDateString(),'card-meta'));
  const mainActions=node('div',undefined,'actions card-main-actions');mainActions.append(button(record.photoCount>3?'查看详情':'查看故事',()=>detail(record),'primary'));
  if(record.mine&&record.recordKind!=='moments')mainActions.append(button(record.published?'更新发现内容':'发布到发现',()=>openShare(record,'discover'),'secondary'));
  const facts=node('div',undefined,'record-facts');facts.append(node('span',(record.photoCount||0)+' 张照片'),node('span',record.recordKind==='moments'?'独立瞬间':'徒步手记'));content.append(facts,mainActions);
  if(record.mine&&record.recordKind!=='moments'){
   const options=node('details',undefined,'card-options'),summary=node('summary','管理与分享');options.append(summary);const actions=node('div',undefined,'actions management-actions');
   actions.append(button(record.visibility==='circle'?'原始记录改为仅自己':'共享完整记录到圈内',()=>changeVisibility(record),'text-button'));
   if(record.published&&record.discoveryId)actions.append(button('撤回发现副本',()=>withdrawDiscovery(record.discoveryId),'text-button destructive-text'));
   actions.append(button('生成分享链接',()=>openShare(record,'share'),'text-button'),button('添加视频',()=>{selectedRecord=record;$('video-file').click();},'text-button'),button('导出轨迹 GPX',()=>downloadGpx(record),'text-button'),button('删除备份',()=>deleteRecordBackup(record),'text-button destructive-text'));options.append(actions);content.append(options);
  }
  card.append(content);$('record-list').append(card);addThumbnails(card,record.previewMediaIds,record.photoCount,()=>detail(record),sequence);
 }
 if(!shares.length)$('share-list').append(node('p','还没有正在分享的链接。','empty'));
 for(const share of shares){
  const card=node('article',undefined,'card');const url=share.url||location.origin+share.path;const link=node('a',url,'share-url');link.href=url;link.target='_blank';link.rel='noopener noreferrer';card.append(node('span',share.external?'外网地址':'局域网地址','tag'),node('h3',share.title),node('p','有效至 '+new Date(share.expires*1000).toLocaleString()),link);const actions=node('div',undefined,'actions');actions.append(button('复制链接',async()=>{await copy(url);tell('链接已复制。'+(share.external?'':'当前仅在可访问此电脑的网络内有效。'));},'primary'));
  actions.append(button('关闭分享',async()=>{if(!await confirmAction('关闭这个分享链接？','拿到链接的人将无法再打开这份内容。原始记录和发现副本不受影响。','关闭分享',true))return;await api('/shares/'+share.id,{method:'DELETE'});await refresh();tell('此分享链接已关闭。');},'text-button destructive-text'));card.append(actions);$('share-list').append(card);
 }
}
async function copy(value){if(navigator.clipboard&&window.isSecureContext){await navigator.clipboard.writeText(value);return;}const input=node('textarea',value);document.body.append(input);input.select();const ok=document.execCommand('copy');input.remove();if(!ok)throw new Error('请长按链接手动复制。');}
$('refresh').onclick=()=>run(refresh);
$('logout').onclick=()=>{if(logoutBusy)return;logoutBusy=true;$('logout').disabled=true;run(async()=>{try{if(!await confirmAction('退出当前账号？','此浏览器将需要重新登录。电脑上保存的记录和手机上的连接不会被删除。','退出登录'))return;await api('/logout',{method:'POST'});token='';localStorage.removeItem('jiyi-computer-session');account=null;$('library-summary').replaceChildren();clearConfiguration();cardUrls.splice(0).forEach(URL.revokeObjectURL);for(const id of ['record-list','share-list','discover-list','storage-summary','member-list'])$(id).replaceChildren();$('admin-message').textContent='';$('member-password').value='';tell('');await boot();}finally{logoutBusy=false;$('logout').disabled=false;}});};
for(const tab of document.querySelectorAll('[data-tab]'))tab.onclick=()=>{for(const section of document.querySelectorAll('.tab'))section.hidden=section.id!==tab.dataset.tab;for(const other of document.querySelectorAll('[data-tab]'))other.classList.toggle('active',other===tab);if(tab.dataset.tab==='members')refreshAdmin();if(tab.dataset.tab==='configuration')loadConfiguration();};
$('create-invite').onclick=()=>run(async()=>{const result=await api('/invites',{method:'POST'});const info='迹忆服务地址：'+(result.serviceUrl||location.origin)+'\n邀请码：'+result.code; $('invite-result').textContent=info;await copy(info);tell('请将服务地址和邀请码一起发给好友。每位好友需独立邀请码，7 天有效。');});
$('cancel-share').onclick=$('close-share').onclick=()=>{if(!shareBusy)$('share-options').close();};
$('share-options').addEventListener('cancel',event=>{if(shareBusy)event.preventDefault();});
function selectionCount(){const inputs=[...$('share-items').querySelectorAll('input[type=checkbox]')],count=inputs.filter(i=>i.checked).length;$('selection-count').textContent='已选 '+count+' / '+inputs.length+' 项';$('select-all').disabled=!inputs.length||count===inputs.length;$('clear-selection').disabled=!count;}
$('select-all').onclick=()=>{$('share-items').querySelectorAll('input[type=checkbox]').forEach(i=>i.checked=true);selectionCount();};
$('clear-selection').onclick=()=>{$('share-items').querySelectorAll('input[type=checkbox]').forEach(i=>i.checked=false);selectionCount();};
$('share-items').onchange=selectionCount;
async function openShare(record,destination='share'){
 if(shareBusy||shareOpening)return;shareOpening=true;
 try{
 $('share-feedback').hidden=true;$('share-feedback').textContent='';
 publishDestination=destination;selectedRecord=record;$('share-title').textContent=destination==='discover'?(record.published?'更新发现内容':'发布到圈子发现'):'分享这次徒步';$('share-options').querySelector('button[type=submit]').textContent=destination==='discover'?'发布到发现':'生成链接';$('share-days-label').hidden=destination==='discover';const response=await api('/records/'+record.id),data=response.payload;
 const previous=destination==='discover'?record.selection:null;$('hide-endpoints').checked=previous?previous.hideEndpoints:destination!=='discover';$('update-note-label').hidden=destination!=='discover'||!record.published;$('update-note').value='';$('share-items').replaceChildren();$('share-items').append(node('h3','选择要公开的沿途打卡'));
 for(const stop of data.checkIns){const label=node('label',undefined,'check'),checkbox=document.createElement('input');checkbox.type='checkbox';checkbox.value=stop.id;checkbox.dataset.kind='story';checkbox.checked=!!previous?.selectedCheckInIds?.includes(stop.id);label.append(checkbox,node('span',stop.title||'路上的一刻'));$('share-items').append(label);}
 if(data.attachments?.length){$('share-items').append(node('h3','选择要公开的附加视频'));data.attachments.forEach((id,index)=>{const label=node('label',undefined,'check'),checkbox=document.createElement('input');checkbox.type='checkbox';checkbox.value=id;checkbox.dataset.kind='video';checkbox.checked=!!previous?.attachmentIds?.includes(id);label.append(checkbox,node('span','沿途视频 '+(index+1)));$('share-items').append(label);});}
 selectionCount();$('share-options').showModal();$('share-options').querySelector('.dialog-body').scrollTop=0;
 }finally{shareOpening=false;}
}
$('share-form').onsubmit=event=>{event.preventDefault();run(async()=>{
 if(shareBusy)return;
 const destination=publishDestination,recordId=selectedRecord.id;
 const selected=[...$('share-items').querySelectorAll('input:checked')];
 const options={recordId,hideEndpoints:$('hide-endpoints').checked,includeStories:true,selectedCheckInIds:selected.filter(i=>i.dataset.kind==='story').map(i=>i.value),attachmentIds:selected.filter(i=>i.dataset.kind==='video').map(i=>i.value),days:Number($('share-days').value),updateNote:$('update-note').value};
 const submit=$('share-options').querySelector('button[type=submit]'),controls=[...$('share-form').querySelectorAll('input,select,button')],disabledBefore=controls.map(c=>c.disabled),submitLabel=submit.textContent;
 shareBusy=true;$('share-feedback').hidden=true;$('share-form').setAttribute('aria-busy','true');controls.forEach(c=>c.disabled=true);submit.textContent=destination==='discover'?'正在发布…':'正在生成…';
 try{
 const result=await api(destination==='discover'?'/discover':'/shares',{method:'POST',json:options});
 $('share-options').close();await refresh();if(destination==='discover'){tell('已发布到圈子发现，只展示这次选中的内容。原始记录的可见范围保持不变。');return;}const url=result.url||location.origin+result.path;await copy(url);tell((result.external?'分享链接已复制：':'局域网链接已复制，同一网络内可打开；外网入口尚未配置：')+'\n'+url);
 }catch(error){if($('share-options').open){$('share-feedback').textContent='暂时未能完成：'+error.message;$('share-feedback').hidden=false;}throw error;}finally{shareBusy=false;$('share-form').removeAttribute('aria-busy');controls.forEach((c,index)=>c.disabled=disabledBefore[index]);submit.textContent=submitLabel;}
});};
async function blobUrl(id){const response=await fetch('/api/v2/media/'+encodeURIComponent(id),{headers:{Authorization:'Bearer '+token}});if(!response.ok)throw new Error('素材暂时无法打开。');const url=URL.createObjectURL(await response.blob());objectUrls.push(url);return url;}
async function detail(record){
 const result=await api('/records/'+record.id),data=result.payload;$('detail-title').textContent=record.title;$('detail-body').replaceChildren();
 const moments=result.recordKind==='moments'||data.recordKind==='moments',information=routeInformation(data.route||{});if(information)$('detail-body').append(information);
 const map=moments?null:node('div',undefined,'route-map');if(map){map.id='private-map';$('detail-body').append(map);}else $('detail-body').append(node('p','独立打卡备份 · 仅账号本人可见，可从 App 恢复到手机。','muted'));const stories=[],galleryStories=[];
 const positions=new Map((data.route?.storyOrder||[]).map((id,index)=>[id,index]));const ordered=[...data.checkIns].sort((a,b)=>(positions.get(a.id)??positions.size)-(positions.get(b.id)??positions.size));
 for(const stop of ordered){
  const coordinate=stop.location?[stop.location.longitude,stop.location.latitude]:null;
  const images=photoIds(stop);for(const id of images.length?images:[null]){const photoUrl=id?await blobUrl(id):null,index=galleryStories.length;
   const story={...stop,photoId:id,coordinate,photoUrl,altitude:stop.location?.altitude,sectionId:'private-story-'+index};galleryStories.push(story);if(coordinate)stories.push(story);
  }
 }
 const gallery=node('div');gallery.id='private-gallery';$('detail-body').append(gallery);
 window.JiyiGallery.render(gallery,galleryStories,{idPrefix:'private-story-',resolveFull:async story=>{
  const response=await fetch('/api/v2/media/'+encodeURIComponent(story.photoId)+'/original',{headers:{Authorization:'Bearer '+token}});if(!response.ok)throw new Error('full image unavailable');return {url:URL.createObjectURL(await response.blob()),revoke:true};
 }});
 for(const id of data.attachments||[]){const video=node('video');video.controls=true;video.playsInline=true;video.preload='metadata';video.src=await blobUrl(id);$('detail-body').append(video);}
 const segments=[];let lastSegment;for(const point of data.route?.points||[]){const current=point.segment||0;if(!segments.length||current!==lastSegment)segments.push([]);segments.at(-1).push([point.longitude,point.latitude]);lastSegment=current;}
 $('detail').showModal();$('detail-body').scrollTop=0;if(map)window.JiyiMap.render(map,{segments:result.mapPayload?.segments||segments,stories},{token,onSelect:story=>document.getElementById(story.sectionId)?.scrollIntoView({behavior:'smooth',block:'start'})});
}
$('close-detail').onclick=()=>$('detail').close();$('detail').onclose=()=>{const gallery=$('private-gallery');if(gallery)window.JiyiGallery.destroy(gallery);const map=$('private-map');if(map)window.JiyiMap.destroy(map);for(const video of $('detail').querySelectorAll('video'))video.pause();$('detail-body').replaceChildren();objectUrls.splice(0).forEach(URL.revokeObjectURL);};
function renderDiscoveries(discoveries,sequence=refreshSequence){
 $('discover-list').replaceChildren();if(!discoveries.length)$('discover-list').append(node('p','还没有成员发布路线。在自己的记录卡片中选择「发布到发现」。','empty'));
 for(const entry of discoveries){const card=node('article',undefined,'card route-card'),content=node('div',undefined,'card-content');content.append(node('span','发现副本 · '+entry.author,'tag tag-published'),node('h3',entry.title),node('p',(entry.payload.distanceMeters/1000).toFixed(2)+' km · '+entry.payload.stories.length+' 个沿途瞬间'));if(entry.payload.description)content.append(node('p',entry.payload.description,'card-description'));const actions=node('div',undefined,'actions');actions.append(button('查看路线与照片',()=>discoveryDetail(entry),'primary'));actions.append(button('评论 '+(entry.commentCount||0)+' · 第 '+(entry.revision||1)+' 版',()=>openDiscussion(entry.id),'secondary'));if(entry.own)actions.append(button('撤回发布',()=>withdrawDiscovery(entry.id),'text-button destructive-text'));content.append(actions);card.append(content);$('discover-list').append(card);const cover=entry.payload.stories[entry.payload.coverStoryIndex]?.photoId,images=[...new Set([cover,...entry.payload.stories.map(s=>s.photoId)].filter(Boolean))];addThumbnails(card,images,images.length,()=>discoveryDetail(entry),sequence);}
}
async function discoveryDetail(entry){
 $('detail-title').textContent=entry.title;$('detail-body').replaceChildren();const information=routeInformation(entry.payload);if(information)$('detail-body').append(information);const map=node('div',undefined,'route-map');map.id='private-map';$('detail-body').append(map);
 const gallery=node('div');gallery.id='private-gallery';$('detail-body').append(gallery);const stories=[];
 for(const [index,story]of entry.payload.stories.entries()){stories.push({...story,photoUrl:story.photoId?await blobUrl(story.photoId):null,sectionId:'private-story-'+index});}
 window.JiyiGallery.render(gallery,stories,{idPrefix:'private-story-',resolveFull:async story=>{const response=await fetch('/api/v2/media/'+encodeURIComponent(story.photoId)+'/original',{headers:{Authorization:'Bearer '+token}});if(!response.ok)throw new Error('full image unavailable');return {url:URL.createObjectURL(await response.blob()),revoke:true};}});
 for(const id of entry.payload.videos||[]){const video=node('video');video.controls=true;video.playsInline=true;video.preload='metadata';video.src=await blobUrl(id);$('detail-body').append(video);}$('detail').showModal();$('detail-body').scrollTop=0;window.JiyiMap.render(map,{segments:entry.payload.segments,stories},{token,onSelect:story=>document.getElementById(story.sectionId)?.scrollIntoView({behavior:'smooth',block:'start'})});
}
async function uploadVideo(file){
 if(file.size<=8*1024*1024||!crypto.subtle)return api('/media?kind=video',{method:'POST',headers:{'Content-Type':file.type||'video/mp4'},body:file});
 const bytes=await file.arrayBuffer(),digest=await crypto.subtle.digest('SHA-256',bytes),hash=[...new Uint8Array(digest)].map(v=>v.toString(16).padStart(2,'0')).join('');
 const session=await api('/media/uploads',{method:'POST',json:{kind:'video',size:file.size,sha256:hash}});
 if(session.mediaId)return {id:session.mediaId};
 if(!/^[A-Za-z0-9_-]{16,64}$/.test(session.id)||!Number.isInteger(session.offset)||session.offset<0||session.offset>file.size||!Number.isInteger(session.chunkSize)||session.chunkSize<65536||session.chunkSize>2*1024*1024)throw new Error('上传任务信息不正确。');
 let offset=session.offset;
 while(offset<file.size){const end=Math.min(offset+session.chunkSize,file.size);const result=await api('/media/uploads/'+session.id+'?offset='+offset,{method:'PUT',headers:{'Content-Type':'application/octet-stream'},body:file.slice(offset,end)});if(result.offset!==end)throw new Error('上传进度异常，请重新选择同一视频重试。');offset=end;tell('视频已上传 '+Math.round(offset/file.size*100)+'%，请保持页面打开；中断后重新选择同一文件可续传。');}
 tell('上传完成，正在处理视频…');return api('/media/uploads/'+session.id+'/complete',{method:'POST'});
}
$('video-file').onchange=event=>run(async()=>{const file=event.target.files[0];event.target.value='';if(!file)return;if(!serverStatus.videoAvailable)throw new Error('电脑未配置视频处理组件，当前请先同步照片。');if(file.size>250*1024*1024)throw new Error('单个视频最多 250 MB。');if(!await confirmAction('添加这个视频？','完整原片会保存在电脑，并生成最多前 10 分钟的浏览版本。原始记录将改为仅自己，已发布的发现和分享副本不变。','添加视频'))return;tell('正在上传和处理视频，请保持此页面打开…');const recordId=selectedRecord.id;const media=await uploadVideo(file);await api('/records/'+recordId+'/attachments',{method:'POST',json:{mediaId:media.id}});tell('视频已保存到电脑。发布或生成链接时勾选该视频，朋友才能在副本中播放。');await refresh();});
async function downloadGpx(record){
 const response=await fetch('/api/v2/records/'+encodeURIComponent(record.id)+'/gpx',{headers:{Authorization:'Bearer '+token}});
 if(!response.ok){const error=await response.json();throw new Error(error.detail||'轨迹暂时无法导出。');}
 const url=URL.createObjectURL(await response.blob()),link=node('a');link.href=url;link.download='jiyi-track.gpx';document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);
}
async function refreshAdmin(){
 if(!account?.admin||adminLoading)return;adminLoading=true;$('refresh-admin').disabled=true;$('admin-message').textContent='正在读取成员与存储信息…';
 try{
  const [storage,members]=await Promise.all([api('/admin/storage'),api('/admin/members')]);
  $('storage-summary').replaceChildren();
  for(const [label,value,note]of [['磁盘可用',formatBytes(storage.freeBytes),'磁盘总容量 '+formatBytes(storage.totalBytes)],['原片占用',formatBytes(storage.mediaBytes),storage.mediaCount+' 个素材'],['备份记录',String(storage.recordCount),'包括徒步与独立打卡'],['可用成员',storage.activeMemberCount+' / '+storage.memberCount,'每个账号测试额度 '+formatBytes(storage.accountQuotaBytes)]]){
   const metric=node('article',undefined,'admin-metric');metric.append(node('span',label,'muted'),node('strong',value),node('span',note,'muted'));$('storage-summary').append(metric);
  }
  $('member-list').replaceChildren();for(const member of members){
   const card=node('article',undefined,'card member-card');card.dataset.memberId=member.id;
   card.append(node('span',member.admin?'管理员':member.disabled?'已停用':'可用成员','tag'),node('h3',member.name),node('p',member.recordCount+' 条备份 · 原片 '+formatBytes(member.mediaBytes)));
   if(!member.admin){const actions=node('div',undefined,'actions');actions.append(button(member.disabled?'启用成员':'停用成员',async()=>{
    const disabling=!member.disabled,message=disabling?'此成员将退出所有设备，暂时无法登录。记录、已发布的发现副本和有效分享链接都会保留。':'此成员可以重新登录，原有记录继续保留。';
    if(!await confirmAction((disabling?'停用':'启用')+'「'+member.name+'」？',message,disabling?'确认停用':'确认启用',disabling))return;
    await api('/admin/members/'+encodeURIComponent(member.id)+'/disabled',{method:'POST',json:{disabled:disabling}});await refreshAdmin();
   },'text-button'),button('重置密码',()=>openPasswordReset(member),'text-button'));card.append(actions);}
   $('member-list').append(card);
  }
  $('admin-message').textContent='停用只收回成员登录权限，不删除记录，也不自动撤下发现或关闭分享链接。';
 }catch(error){$('admin-message').textContent='管理信息暂未读取：'+error.message;}finally{adminLoading=false;$('refresh-admin').disabled=false;}
}
function openPasswordReset(member){if(passwordBusy)return;passwordMember=member;$('reset-title').textContent='重置「'+member.name+'」的密码';$('member-password').value='';$('reset-error').hidden=true;$('reset-password').showModal();$('member-password').focus();}
$('refresh-admin').onclick=refreshAdmin;
$('cancel-reset').onclick=()=>{if(!passwordBusy)$('reset-password').close();};
$('reset-password').addEventListener('cancel',event=>{if(passwordBusy)event.preventDefault();});
$('reset-password').addEventListener('close',()=>{$('member-password').value='';passwordMember=null;});
$('reset-password-form').onsubmit=event=>{event.preventDefault();if(passwordBusy||!passwordMember)return;const password=$('member-password').value,memberId=passwordMember.id;if(password.length<8){$('reset-error').textContent='新密码至少 8 位。';$('reset-error').hidden=false;return;}
 passwordBusy=true;const controls=[...$('reset-password-form').querySelectorAll('button,input')];controls.forEach(control=>control.disabled=true);
 (async()=>{try{await api('/admin/members/'+encodeURIComponent(memberId)+'/password',{method:'POST',json:{password}});$('reset-password').close();await refreshAdmin();tell('成员密码已重置，原有登录已退出。');}catch(error){$('reset-error').textContent='重置失败：'+error.message;$('reset-error').hidden=false;}finally{passwordBusy=false;controls.forEach(control=>control.disabled=false);}})();
};
let ownPasswordBusy=false;
$('change-own-password').onclick=()=>{if(ownPasswordBusy)return;$('current-password').value='';$('new-own-password').value='';$('own-password-error').hidden=true;$('own-password').showModal();$('current-password').focus();};
$('cancel-own-password').onclick=()=>{if(!ownPasswordBusy)$('own-password').close();};
$('own-password').addEventListener('cancel',event=>{if(ownPasswordBusy)event.preventDefault();});
$('own-password').addEventListener('close',()=>{$('current-password').value='';$('new-own-password').value='';});
$('own-password-form').onsubmit=event=>{event.preventDefault();if(ownPasswordBusy)return;const currentPassword=$('current-password').value,newPassword=$('new-own-password').value;if(newPassword.length<8){$('own-password-error').textContent='新密码至少 8 位。';$('own-password-error').hidden=false;return;}
 ownPasswordBusy=true;const controls=[...$('own-password-form').querySelectorAll('button,input')];controls.forEach(control=>control.disabled=true);
 (async()=>{try{const result=await api('/me/password',{method:'POST',json:{currentPassword,newPassword}});if(result.token){token=result.token;localStorage.setItem('jiyi-computer-session',token);}$('own-password').close();tell('密码已修改，其他设备的登录已退出。');}catch(error){$('own-password-error').textContent='修改失败：'+error.message;$('own-password-error').hidden=false;}finally{ownPasswordBusy=false;controls.forEach(control=>control.disabled=false);}})();
};
boot();

async function openDiscussion(id){
 let dialog=$('discussion-dialog');if(!dialog){dialog=node('dialog');dialog.id='discussion-dialog';document.body.append(dialog);}
 const head=node('div',undefined,'dialog-head'),body=node('div',undefined,'dialog-body'),footer=node('form',undefined,'dialog-footer');
 head.append(node('h2','评论与更新记录'),button('关闭 ×',()=>dialog.close(),'close-button'));
 const input=node('textarea');input.placeholder='聊聊这条路线…';input.maxLength=1000;input.required=true;input.rows=2;input.setAttribute('aria-label','评论内容');
 const send=node('button','发送','primary');send.type='submit';
 let reply=null;const cancelReply=button('取消回复',()=>{reply=null;cancelReply.hidden=true;input.placeholder='聊聊这条路线…';send.textContent='发送';},'text-button');cancelReply.hidden=true;
 footer.append(cancelReply,input,send);dialog.replaceChildren(head,body,footer);dialog.showModal();
 let data=null,rows=[],busy=false;
 const draw=()=>{
  body.replaceChildren();
  if(data.discovery){const d=data.discovery,p=d.payload,context=node('details',undefined,'discussion-route-context');context.append(node('summary',d.title+' · '+(p.distanceMeters/1000).toFixed(2)+' km · '+p.stories.length+' 个瞬间'));if(p.description)context.append(node('p',p.description));for(const story of p.stories.slice(0,6)){context.append(node('h4',story.title),node('p',story.note));}body.append(context);}
  body.append(node('h3','更新记录 · 第 '+data.revision+' 版'));
  for(const h of data.history){body.append(node('p','第 '+h.revision+' 版 · '+h.note),node('p',new Date(h.created*1000).toLocaleString(),'muted'));}
  if(!data.history.length)body.append(node('p','旧版发布尚未记录更新历史。','muted'));
  body.append(node('h3','圈内评论 · '+data.total+' 条'));
  if(!rows.length)body.append(node('p','还没有评论，分享你的路线经验吧。','muted'));
  for(const row of rows){const card=node('article',undefined,'card');card.append(node('strong',row.author));if(row.replyTo)card.append(node('blockquote','回复 '+row.replyTo.author+'：'+row.replyTo.body));card.append(node('p',row.body),node('p',new Date(row.created*1000).toLocaleString(),'muted'));
   card.append(button('回复',()=>{if(busy)return;reply=row;cancelReply.hidden=false;input.placeholder='回复 '+row.author+'…';send.textContent='发送回复';input.focus();},'text-button'));
   if(row.canDelete)card.append(button('删除评论',async()=>{if(busy)return;if(!await confirmAction('删除这条评论？','删除后无法恢复。别人的回复会保留，引用处显示“原评论已删除”。','删除',true))return;busy=true;try{await api('/discover/'+id+'/comments/'+row.id,{method:'DELETE'});await load();await refresh();}finally{busy=false;}},'text-button destructive-text'));body.append(card);}
  if(data.nextBefore)body.append(button('加载更早评论',()=>load(true),'secondary'));
 };
 const load=async(more=false)=>{data=await api('/discover/'+id+'/discussion'+(more?'?before='+data.nextBefore:''));rows=more?rows.concat(data.comments):data.comments;draw();};
 footer.onsubmit=event=>{event.preventDefault();if(busy||!input.value.trim())return;busy=true;send.disabled=true;run(async()=>{try{await api('/discover/'+id+'/comments',{method:'POST',json:{body:input.value.trim(),...(reply?{parentId:reply.id}:{})}});input.value='';reply=null;cancelReply.hidden=true;input.placeholder='聊聊这条路线…';send.textContent='发送';await load();await refresh();}finally{busy=false;send.disabled=false;}});};
 try{await load();}catch(error){body.append(node('p',error.message,'error'));send.disabled=true;}
}
