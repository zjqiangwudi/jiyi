'use strict';
const $=id=>document.getElementById(id);
function el(tag,text,className){const node=document.createElement(tag);if(text!==undefined)node.textContent=text;if(className)node.className=className;return node;}
async function start(){
 try{
  const id=location.pathname.split('/').pop();
  const response=await fetch('/api/public/'+encodeURIComponent(id));
  if(!response.ok)throw new Error('这条分享已关闭、过期或不存在。');
  const data=await response.json();document.title=data.title+' · 迹忆';$('title').textContent=data.title;
  $('notice').textContent=(data.isDemo?'示例路线与演示故事 · ':'')+(data.hiddenEndpoints?'已隐藏起终点附近位置':'作者选择分享的路线');
  function metric(value,label){const item=el('div',undefined,'share-stat');item.append(el('strong',value),el('small',label));$('stats').append(item);}
  metric((data.distanceMeters/1000).toFixed(2)+' km','路线长度');
  metric(String(data.stories.length),'沿途瞬间');
  if(data.elapsedSeconds>0)metric([Math.floor(data.elapsedSeconds/3600),Math.floor(data.elapsedSeconds%3600/60),Math.floor(data.elapsedSeconds%60)].map(v=>String(v).padStart(2,'0')).join(':'),'记录用时');
  if(Number.isFinite(data.ascentMeters))metric(Math.round(data.ascentMeters)+' m','累计爬升');
  $('stats').dataset.count=String($('stats').children.length);
  const information=el('section',undefined,'route-information');if(data.description)information.append(el('p',data.description,'route-description'));
  const notes=el('dl');for(const [key,label]of [['difficulty','难度'],['terrain','路况'],['transport','交通入口'],['supplies','沿途补给']]){if(data[key])notes.append(el('dt',label),el('dd',data[key]));}
  if(notes.children.length)information.append(notes);if(information.children.length)$('stats').after(information);
  window.JiyiGallery.render($('stories'),data.stories);
  for(const url of data.videos){const section=el('section',undefined,'story'),video=el('video');video.src=url;video.controls=true;video.playsInline=true;video.preload='metadata';section.append(el('h3','沿途影像'),video);$('videos').append(section);}
  await window.JiyiMap.render($('map'),data,{shareId:id,onSelect:story=>{const index=data.stories.indexOf(story);$('story-'+index)?.scrollIntoView({behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'auto':'smooth',block:'start'});}});
 }catch(error){document.body.classList.add('share-unavailable');$('share-retry').hidden=false;$('share-retry').onclick=()=>location.reload();$('title').textContent='这份分享暂时无法打开';$('notice').textContent=error.message;}
}
start();
