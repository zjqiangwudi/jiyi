'use strict';
let configurationState=null,configurationBusy=false;
function clearConfiguration(){configurationState=null;for(const input of document.querySelectorAll('#configuration input'))input.value='';for(const p of document.querySelectorAll('#configuration .config-saved'))p.textContent='';}
function showConfiguration(data,resetGroup=null){
 configurationState=data;
 const tunnel=data.cloudflare||{},cloudUrl=tunnel.publicUrl||'';
 $('cloudflare-status').textContent=cloudUrl?(cloudUrl.includes('trycloudflare.com')?'已配置 · 临时入口':'已配置 · 自定义入口'):'未配置公开入口';
 $('cloudflare-url').textContent=cloudUrl?'分享链接入口：'+cloudUrl:'可配置自定义 HTTPS 反向代理地址，或在服务器启动 Cloudflare 隧道。';
 const publicForm=$('config-public');
 if(publicForm&&(resetGroup===null||resetGroup==='public')){
  $('public-url-input').value=tunnel.savedPublicUrl||'';
  publicForm.querySelector('.config-fields').hidden=true;
  publicForm.querySelector('.config-edit').hidden=false;
  publicForm.querySelector('.config-edit').textContent=tunnel.savedPublicUrl?'修改公开地址':'填写公开地址';
 }
 $('cloudflare-usage').textContent='此处无法读取 Cloudflare 的实时转发流量。官方 Quick Tunnel 说明没有按月 1 GB 的用量面板或上限字段；它最多支持 200 个同时处理中的请求、没有可用性保证，且每次新建可能更换域名。测试分享时尽量使用照片，视频和大量大文件的公开传输需留意 Cloudflare 服务条款。';
 for(const group of ['amap','deepseek']){
  const form=$('config-'+group),configured=data[group].configured;
  form.querySelector('.config-status').textContent=configured?'已保存':'未配置';
  form.querySelector('.config-saved').textContent=group==='amap'?'Key：'+(data.amap.webKey||'未填写')+' · 安全密钥：'+(data.amap.webSecurityCode||'未填写'):'Key：'+(data.deepseek.key||'未填写')+' · 模型：'+data.deepseek.model;
  if(resetGroup===null||resetGroup===group){
   for(const input of form.querySelectorAll('input'))input.value='';
   form.querySelector('.config-fields').hidden=true;
   form.querySelector('.config-edit').hidden=false;
  }
  form.querySelector('.config-edit').textContent=configured?'修改':'填写配置';
 }
}
async function loadConfiguration(){
 for(const button of document.querySelectorAll('#configuration .config-edit'))button.disabled=true;
 try{showConfiguration(await api('/admin/config'));$('config-message').textContent='配置只保存在此服务器的数据目录；保存后生效，无需重启。';}
 catch(error){$('config-message').textContent=error.message;}
 finally{for(const button of document.querySelectorAll('#configuration .config-edit'))button.disabled=false;}
}
for(const group of ['public','amap','deepseek']){
 const form=$('config-'+group);
 if(!form)continue;
 form.querySelector('.config-edit').onclick=()=>{
  if(configurationBusy||!configurationState)return;
  form.querySelector('.config-fields').hidden=false;form.querySelector('.config-edit').hidden=true;
  if(group==='deepseek')$('deepseek-model').value=configurationState?.deepseek.model||'deepseek-flash';
  if(group==='public')$('public-url-input').value=configurationState?.cloudflare?.savedPublicUrl||'';
  form.querySelector('input').focus();
 };
 form.querySelector('.config-cancel').onclick=()=>{if(!configurationBusy&&configurationState)showConfiguration(configurationState,group);};
 form.onsubmit=async event=>{
  event.preventDefault();if(configurationBusy)return;
  const values=Object.fromEntries([...form.querySelectorAll('input')].map(input=>[input.name,input.value.trim()]));
  configurationBusy=true;for(const control of document.querySelectorAll('#configuration button,#configuration input'))control.disabled=true;
  $('config-message').textContent='正在保存配置…';
  try{showConfiguration(await api('/admin/config/'+group,{method:'PUT',json:values}),group);$('config-message').textContent=group==='public'?'公开地址已保存并立即生效，无需重启容器。':'已保存。这里只显示脱敏信息；地图请重新打开详情，AI 下次生成时使用新配置。';}
  catch(error){$('config-message').textContent=error.message;}
  finally{configurationBusy=false;for(const control of document.querySelectorAll('#configuration button,#configuration input'))control.disabled=false;}
 };
}
