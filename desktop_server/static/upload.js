'use strict';
// Incremental SHA-256 works on LAN HTTP as well as HTTPS. WebCrypto alone is
// unavailable on ordinary http://192.168... origins, and whole-file buffering
// would unnecessarily duplicate a large video in memory.
(function(root){
 const constants=new Uint32Array([
  0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
  0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
  0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
  0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
  0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
  0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
  0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
  0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2]);
 const rotate=(value,bits)=>(value>>>bits)|(value<<(32-bits));
 class Sha256{
  constructor(){this.state=new Uint32Array([0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19]);this.block=new Uint8Array(64);this.words=new Uint32Array(64);this.used=0;this.bytes=0;}
  compress(block){
   const w=this.words;for(let i=0;i<16;i++)w[i]=((block[i*4]<<24)|(block[i*4+1]<<16)|(block[i*4+2]<<8)|block[i*4+3])>>>0;
   for(let i=16;i<64;i++){const x=w[i-15],y=w[i-2],a=rotate(x,7)^rotate(x,18)^(x>>>3),b=rotate(y,17)^rotate(y,19)^(y>>>10);w[i]=(w[i-16]+a+w[i-7]+b)>>>0;}
   let[a,b,c,d,e,f,g,h]=this.state;
   for(let i=0;i<64;i++){const sigma=rotate(e,6)^rotate(e,11)^rotate(e,25),choice=(e&f)^(~e&g),one=(h+sigma+choice+constants[i]+w[i])>>>0,two=((rotate(a,2)^rotate(a,13)^rotate(a,22))+((a&b)^(a&c)^(b&c)))>>>0;h=g;g=f;f=e;e=(d+one)>>>0;d=c;c=b;b=a;a=(one+two)>>>0;}
   const add=[a,b,c,d,e,f,g,h];for(let i=0;i<8;i++)this.state[i]=(this.state[i]+add[i])>>>0;
  }
  update(bytes){this.bytes+=bytes.length;let offset=0;while(offset<bytes.length){const count=Math.min(64-this.used,bytes.length-offset);this.block.set(bytes.subarray(offset,offset+count),this.used);this.used+=count;offset+=count;if(this.used===64){this.compress(this.block);this.used=0;}}return this;}
  digest(){const bytes=this.bytes;this.block[this.used++]=0x80;if(this.used>56){this.block.fill(0,this.used);this.compress(this.block);this.used=0;}this.block.fill(0,this.used,56);const view=new DataView(this.block.buffer);view.setUint32(56,Math.floor(bytes/0x20000000));view.setUint32(60,(bytes*8)>>>0);this.compress(this.block);return [...this.state].map(value=>value.toString(16).padStart(8,'0')).join('');}
 }
 async function hashFile(file,onProgress=()=>{}){
  const hash=new Sha256(),size=file.size,chunk=2*1024*1024;
  for(let offset=0;offset<size;offset+=chunk){hash.update(new Uint8Array(await file.slice(offset,offset+chunk).arrayBuffer()));onProgress({phase:'hashing',offset:Math.min(size,offset+chunk),size});await new Promise(resolve=>setTimeout(resolve,0));}
  return hash.digest();
 }
 async function upload(file,{kind,api,onProgress=()=>{}}){
  const sha256=await hashFile(file,onProgress),task=await api('/media/uploads',{method:'POST',json:{kind,size:file.size,sha256}});
  if(task.mediaId)return{id:task.mediaId,kind};
  const path='/media/uploads/'+encodeURIComponent(task.id),chunk=Math.min(2*1024*1024,task.chunkSize),valid=offset=>Number.isInteger(offset)&&offset>=0&&offset<=file.size;
  if(!valid(task.offset)||!Number.isInteger(chunk)||chunk<1)throw new Error('上传服务返回了无效进度，请更新服务后重试。');
  let offset=task.offset;onProgress({phase:'uploading',offset,size:file.size});
  while(offset<file.size){
   let success=false,lastError;
   for(let attempt=0;attempt<3&&!success;attempt++){
    try{const result=await api(path+'?offset='+offset,{method:'PUT',headers:{'Content-Type':'application/octet-stream'},body:file.slice(offset,Math.min(file.size,offset+chunk))});if(!valid(result.offset)||result.offset<=offset)throw new Error('上传进度未能保存。');offset=result.offset;success=true;}
    catch(error){lastError=error;try{const current=await api(path);if(current.mediaId)return{id:current.mediaId,kind};if(valid(current.offset)&&current.offset!==offset){offset=current.offset;success=true;}}catch(_){}if(!success)await new Promise(resolve=>setTimeout(resolve,(attempt+1)*500));}
   }
   if(!success)throw lastError;onProgress({phase:'uploading',offset,size:file.size});
  }
  onProgress({phase:'processing',offset:file.size,size:file.size});
  try{return await api(path+'/complete',{method:'POST'});}catch(error){try{const current=await api(path);if(current.mediaId)return{id:current.mediaId,kind};}catch(_){}throw error;}
 }
 root.JiyiUpload={Sha256,hashFile,upload};if(typeof module!=='undefined'&&module.exports)module.exports=root.JiyiUpload;
})(globalThis);
