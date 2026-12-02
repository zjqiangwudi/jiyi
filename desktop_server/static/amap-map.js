'use strict';
(() => {
  let sdkPromise;
  const instances = new WeakMap();
  const converted = new Map();
  const coordinateKey = p => p[0].toFixed(7) + ',' + p[1].toFixed(7);
  const valid = p => Array.isArray(p) && p.length === 2 && p.every(Number.isFinite) && Math.abs(p[0]) <= 180 && Math.abs(p[1]) <= 85.05112878;

  function destroy(host) {
    const previous = instances.get(host);
    if (!previous) return;
    previous.cancelled = true;
    previous.map?.destroy();
    instances.delete(host);
    host.replaceChildren();
  }

  async function load(config) {
    if (window.AMap) return window.AMap;
    if (!sdkPromise) {
      sdkPromise = new Promise((resolve, reject) => {
        window._AMapSecurityConfig = {serviceHost: location.origin + config.serviceHost};
        const script = document.createElement('script');
        const url = new URL('https://webapi.amap.com/maps');
        url.searchParams.set('v', '2.0');
        url.searchParams.set('key', config.key);
        url.searchParams.set('plugin', 'AMap.Scale,AMap.ToolBar');
        script.src = url.href;
        script.async = true;
        script.referrerPolicy = 'strict-origin-when-cross-origin';
        const timeout = setTimeout(() => { script.remove(); reject(new Error('高德地图加载较慢，请检查网络后重试。')); }, 20000);
        script.onload = () => {
          clearTimeout(timeout);
          if (window.AMap) resolve(window.AMap);
          else reject(new Error('高德地图未能启动，请检查网页地图配置。'));
        };
        script.onerror = () => { clearTimeout(timeout); script.remove(); reject(new Error('暂时无法连接高德地图，请检查网络。')); };
        document.head.append(script);
      }).catch(error => { sdkPromise = null; throw error; });
    }
    return sdkPromise;
  }

  // Simplification affects drawing only. Original WGS84 samples remain untouched.
  function simplify(points, tolerance = 2) {
    const clean = points.filter(valid);
    if (clean.length <= 100) return clean;
    const lat = clean.reduce((a,p)=>a+p[1],0)/clean.length*Math.PI/180;
    const xy = clean.map(p=>[p[0]*111320*Math.cos(lat),p[1]*111320]);
    const keep = new Set([0,clean.length-1]), stack = [[0,clean.length-1]];
    while(stack.length) {
      const [first,last] = stack.pop(), a=xy[first], b=xy[last], dx=b[0]-a[0],dy=b[1]-a[1],length=dx*dx+dy*dy;
      let far=-1,max=tolerance*tolerance;
      for(let i=first+1;i<last;i++) {
        const p=xy[i],t=length?Math.max(0,Math.min(1,((p[0]-a[0])*dx+(p[1]-a[1])*dy)/length)):0;
        const distance=(p[0]-a[0]-t*dx)**2+(p[1]-a[1]-t*dy)**2;
        if(distance>max){max=distance;far=i;}
      }
      if(far>=0){keep.add(far);stack.push([first,far],[far,last]);}
    }
    return [...keep].sort((a,b)=>a-b).map(i=>clean[i]);
  }

  async function displayCoordinates(AMap, points) {
    const unique = new Map(points.filter(valid).map(p=>[coordinateKey(p),p]));
    const pending = [...unique].filter(([key])=>!converted.has(key));
    const batches=[];
    for(let i=0;i<pending.length;i+=40)batches.push(pending.slice(i,i+40));
    let cursor=0;
    async function worker() {
      while(cursor<batches.length) {
        const batch=batches[cursor++];
        const locations=await new Promise((resolve,reject)=>{
          const timeout=setTimeout(()=>reject(new Error('地图坐标转换超时，请重试。')),20000);
          AMap.convertFrom(batch.map(([,p])=>[p[0],p[1]]),'gps',(status,result)=>{
            clearTimeout(timeout);
            if(status==='complete' && Array.isArray(result?.locations) && result.locations.length===batch.length) resolve(result.locations);
            else {window.__jiyiMapFailure={status,info:result?.info,type:Object.prototype.toString.call(result?.locations),count:result?.locations?.length,expected:batch.length};reject(new Error('高德坐标转换失败，请检查网页 Key 和服务权限。'));}
          });
        });
        locations.forEach((p,i)=>{
          const pair=[Number(p.lng??p.getLng?.()),Number(p.lat??p.getLat?.())];
          if(!valid(pair))throw new Error('地图返回的坐标无效。');
          converted.set(batch[i][0],pair);
        });
      }
    }
    await worker();
    const result=new Map([...unique].map(([key])=>[key,converted.get(key)]));
    if(converted.size>30000)converted.clear();
    return p=>result.get(coordinateKey(p));
  }

  function element(tag,text,className) {
    const node=document.createElement(tag);
    if(text!==undefined)node.textContent=text;
    if(className)node.className=className;
    return node;
  }

  async function render(host,data,options={}) {
    destroy(host);
    const state={cancelled:false,map:null};instances.set(host,state);
    host.hidden=false;
    const canvas=element('div',undefined,'amap-canvas'), status=element('div','正在加载高德地图…','amap-status');
    host.replaceChildren(canvas,status);
    try {
      const endpoint='/api/maps/config'+(options.shareId?'?share='+encodeURIComponent(options.shareId):'');
      const response=await fetch(endpoint,{headers:options.token?{Authorization:'Bearer '+options.token}:{}});
      if(!response.ok)throw new Error('地图会话已失效，请重新打开此记录。');
      const config=await response.json();
      if(!config.configured)throw new Error('尚未配置高德网页地图，请由电脑管理员填写网页 Key 和安全密钥。');
      if(typeof config.serviceHost!=='string'||!config.serviceHost.startsWith('/maps/'))throw new Error('地图服务配置不正确。');
      const AMap=await load(config);
      if(state.cancelled)return;
      const segments=(data.segments||[]).map(p=>simplify(p)).filter(s=>s.length);
      const stories=(data.stories||[]).filter(s=>valid(s.coordinate));
      const points=segments.flat();
      if(!points.length)throw new Error('这条记录还没有有效位置。');
      const display=await displayCoordinates(AMap,[...points,...stories.map(s=>s.coordinate)]);
      if(state.cancelled)return;
      const map=new AMap.Map(canvas,{viewMode:'2D',zoom:14,center:display(points[0]),mapStyle:'amap://styles/normal',resizeEnable:true});
      state.map=map;
      const overlays=[];
      for(const segment of segments)if(segment.length>1){
        const line=new AMap.Polyline({path:segment.map(display),strokeColor:'#cf7049',strokeWeight:5,isOutline:true,outlineColor:'#ffffff',borderWeight:2,lineJoin:'round',lineCap:'round',zIndex:10});
        map.add(line);overlays.push(line);
      }
      for(const [point,title,color] of [[points[0],'起','start'],[points[points.length-1],'终','end']]){
        const marker=new AMap.Marker({position:display(point),content:element('span',title,'amap-endpoint '+color),anchor:'center',zIndex:15});
        map.add(marker);overlays.push(marker);
      }
      stories.forEach((story,index)=>{
        const content=element('button',undefined,'amap-photo-pin');
        content.type='button';content.setAttribute('aria-label','查看打卡 '+(index+1)+' '+(story.title||''));
        if(story.photoUrl && (story.photoUrl.startsWith('/')||story.photoUrl.startsWith('blob:'))){
          const img=element('img');img.src=story.photoUrl;img.alt='';content.append(img);
        }else content.append(element('span','记','amap-photo-empty'));
        content.append(element('span',String(index+1),'amap-photo-number'));
        const marker=new AMap.Marker({position:display(story.coordinate),content,anchor:'bottom-center',offset:new AMap.Pixel(0,-8),zIndex:20});
        marker.on('click',()=>options.onSelect?.(story,index));
        map.add(marker);overlays.push(marker);
      });
      const fit=()=>map.setFitView(overlays,true,[75,45,55,45],17);
      map.addControl(new AMap.Scale());
      const button=element('button','整条路线','amap-fit');button.type='button';button.onclick=fit;host.append(button);
      map.on('complete',()=>{if(!state.cancelled){status.remove();fit();}});
      fit();status.textContent='高德地图 · 正在加载底图';
      setTimeout(()=>{if(!state.cancelled && status.isConnected){status.textContent='高德底图加载较慢，请检查网络或刷新页面。';}},15000);
    }catch(error){
      if(state.cancelled)return;
      status.replaceChildren(element('p',error.message));
      const retry=element('button','重试','secondary');retry.type='button';retry.onclick=()=>render(host,data,options);status.append(retry);
    }
  }
  window.JiyiMap={render,destroy,inspect:host=>instances.get(host)?.map};
})();
