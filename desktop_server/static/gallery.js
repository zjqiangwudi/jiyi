'use strict';
(() => {
  const instances=new WeakMap();
  function el(tag,text,className){const node=document.createElement(tag);if(text!==undefined)node.textContent=text;if(className)node.className=className;return node;}
  function metadata(story){
    const bits=[];
    if(story.timeLabel)bits.push(story.timeLabel);
    if(story.createdAt){const date=new Date(story.createdAt);if(!Number.isNaN(date.valueOf()))bits.push(date.toLocaleString());}
    if(Array.isArray(story.coordinate))bits.push(story.coordinate[1].toFixed(6)+', '+story.coordinate[0].toFixed(6));
    if(Number.isFinite(story.altitude))bits.push('海拔 '+Math.round(story.altitude)+' m');
    return bits.join(' · ');
  }
  function viewer(stories,index,options={}){
    const dialog=el('dialog',undefined,'gallery-viewer');
    const top=el('div',undefined,'gallery-viewer-top'),counter=el('span');
    const close=el('button','关闭','gallery-control');close.type='button';close.onclick=()=>dialog.close();top.append(counter,close);
    const stage=el('div',undefined,'gallery-stage'),image=el('img');image.alt='完整照片';image.draggable=false;
    const previous=el('button','‹','gallery-previous'),next=el('button','›','gallery-next');previous.setAttribute('aria-label','上一张');next.setAttribute('aria-label','下一张');previous.type=next.type='button';
    const tools=el('div',undefined,'gallery-zoom-tools');
    const minus=el('button','－','gallery-control'),reset=el('button','适应屏幕','gallery-control'),plus=el('button','＋','gallery-control');minus.type=reset.type=plus.type='button';tools.append(minus,reset,plus);
    const caption=el('div',undefined,'gallery-caption'),title=el('h2'),note=el('p'),info=el('p',undefined,'gallery-metadata'),status=el('p',undefined,'gallery-loading');caption.append(title,note,info,status);
    stage.append(image,previous,next);dialog.append(top,stage,tools,caption);document.body.append(dialog);
    let selected=Math.max(0,Math.min(index,stories.length-1)),request=0,scale=1,panX=0,panY=0,ownedUrl=null,active=true;
    const pointers=new Map();let drag=null,pinch=null;
    function transform(){image.style.transform='translate('+panX+'px,'+panY+'px) scale('+scale+')';}
    function zoom(value){scale=Math.max(1,Math.min(5,value));if(scale===1)panX=panY=0;transform();}
    function release(){if(ownedUrl){URL.revokeObjectURL(ownedUrl);ownedUrl=null;}}
    async function display(){
      const current=++request,story=stories[selected];release();scale=1;panX=panY=0;transform();
      counter.textContent=(selected+1)+' / '+stories.length;title.textContent=story.title||'路上的一刻';note.textContent=story.note||'';info.textContent=metadata(story);status.textContent='正在打开完整图片…';
      previous.disabled=selected===0;next.disabled=selected===stories.length-1;
      image.src=story.photoUrl||'';image.hidden=!story.photoUrl;
      if(!story.photoUrl){status.textContent='这条打卡没有附加照片。';return;}
      try{
        const result=options.resolveFull?await options.resolveFull(story):story.photoFullUrl||story.photoUrl;
        const url=typeof result==='string'?result:result.url;
        if(!active||request!==current){if(result?.revoke)URL.revokeObjectURL(url);return;}
        if(result?.revoke)ownedUrl=url;
        image.onload=()=>{if(request===current)status.textContent='完整图片 · 双指、滚轮或按钮缩放；放大后拖动查看';};
        image.onerror=()=>{if(request===current)status.textContent='完整图片暂时无法打开，请稍后重试。';};
        image.src=url;
      }catch(_){if(active&&request===current)status.textContent='完整图片暂时无法打开，当前显示预览。';}
    }
    function move(delta){const value=selected+delta;if(value<0||value>=stories.length)return;selected=value;display();}
    previous.onclick=()=>move(-1);next.onclick=()=>move(1);minus.onclick=()=>zoom(scale-.5);plus.onclick=()=>zoom(scale+.5);reset.onclick=()=>zoom(1);
    stage.onwheel=event=>{event.preventDefault();zoom(scale+(event.deltaY<0?.2:-.2));};image.ondblclick=()=>zoom(scale===1?2:1);
    stage.onpointerdown=event=>{if(event.target.closest('button'))return;pointers.set(event.pointerId,[event.clientX,event.clientY]);stage.setPointerCapture(event.pointerId);if(pointers.size===1)drag={x:event.clientX,y:event.clientY,panX,panY};if(pointers.size===2){const [a,b]=[...pointers.values()];pinch={distance:Math.hypot(a[0]-b[0],a[1]-b[1]),scale};}};
    stage.onpointermove=event=>{if(!pointers.has(event.pointerId))return;pointers.set(event.pointerId,[event.clientX,event.clientY]);if(pointers.size===2&&pinch){const [a,b]=[...pointers.values()];zoom(pinch.scale*Math.hypot(a[0]-b[0],a[1]-b[1])/Math.max(1,pinch.distance));}else if(drag&&scale>1){panX=drag.panX+event.clientX-drag.x;panY=drag.panY+event.clientY-drag.y;transform();}};
    stage.onpointerup=event=>{const swipe=drag&&pointers.size===1&&scale===1?event.clientX-drag.x:0;pointers.delete(event.pointerId);if(!pointers.size){drag=null;pinch=null;if(Math.abs(swipe)>65)move(swipe<0?1:-1);}};
    stage.onpointercancel=()=>{pointers.clear();drag=null;pinch=null;};
    dialog.onkeydown=event=>{if(event.key==='ArrowLeft')move(-1);if(event.key==='ArrowRight')move(1);};
    dialog.onclose=()=>{active=false;request++;release();dialog.remove();};
    dialog.showModal();display();return {close:()=>dialog.isConnected&&dialog.close()};
  }
  function destroy(host){const instance=instances.get(host);instance?.viewer?.close();instances.delete(host);host.replaceChildren();}
  function render(host,stories,options={}){
    destroy(host);const state={viewer:null};instances.set(host,state);
    const toolbar=el('div',undefined,'gallery-toolbar'),list=el('div',undefined,'gallery-list gallery-single');
    const modes=[['single','单列'],['double','双列'],['cards','卡片']];
    for(const [mode,label]of modes){const button=el('button',label,'secondary');button.type='button';button.setAttribute('aria-pressed',String(mode==='single'));button.onclick=()=>{list.className='gallery-list gallery-'+mode;for(const other of toolbar.children)other.setAttribute('aria-pressed',String(other===button));};toolbar.append(button);}
    stories.forEach((story,index)=>{
      const card=el('section',undefined,'story gallery-card');card.id=(options.idPrefix||'story-')+index;
      if(story.photoUrl){const button=el('button',undefined,'gallery-image-button');button.type='button';button.setAttribute('aria-label','查看完整图片 '+(index+1));const image=el('img');image.src=story.photoUrl;image.alt=story.title||'沿途照片';image.loading='lazy';button.append(image);button.onclick=()=>{state.viewer=viewer(stories,index,options);};card.append(button);}
      card.append(el('h3',(index+1)+'. '+(story.title||'路上的一刻')),el('p',story.note||''),el('small',metadata(story),'gallery-metadata'));list.append(card);
    });
    host.append(toolbar,list);
  }
  window.JiyiGallery={render,destroy,open:viewer};
})();
