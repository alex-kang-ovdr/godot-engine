import http from 'node:http';
import {readFileSync,statSync} from 'node:fs';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {resolve,sep} from 'node:path';
import {handleProfile} from './cutting_profile.mjs';
import {gzipSync} from 'node:zlib';
const root=process.env.CUT_ROOT ? pathToFileURL(resolve(process.env.CUT_ROOT)+sep) : new URL('../local/cutting-web/',import.meta.url);
const profile=process.env.CUT_PROFILE || fileURLToPath(new URL('../local/cutting-profile.json',import.meta.url));
const types={html:'text/html; charset=utf-8',js:'text/javascript; charset=utf-8',png:'image/png',jpg:'image/jpeg',jpeg:'image/jpeg',pck:'application/octet-stream',wasm:'application/wasm',glb:'model/gltf-binary'};
const cache=new Map();
// 네이티브 EzCloth WASM(side module 포함), 쇼군 단일 PCK 및 기술 설명 발표자료(docs/) 서빙 허용.
const allowed=/^(?:index\.html|docs\/(?:[a-z0-9-]+\.html|img\/[a-z0-9_-]+\.jpg)|engine\/(?:cache-worker\.js|bridge\.js|ezcloth(?:_sheet)?\.wasm|index(?:\.side|\.audio(?:\.position)?\.worklet)?\.(?:wasm|png|pck|js|html))|assets\/(?:(?:eve|tachy)\.glb|shogun\.pck|loading-(?:eve|tachy|shogun)\.jpg))$/;
const server=http.createServer((req,res)=>{
  if(process.env.CUT_FIXED!=='1' && handleProfile(req,res,profile)) return;
  const key=req.url.split('?')[0].slice(1)||'index.html';
  if((process.env.CUT_FIXED==='1' && key.startsWith('docs/')) || !allowed.test(key) || !['GET','HEAD'].includes(req.method)){res.writeHead(404);res.end();return}
  try {
    const file=fileURLToPath(new URL(key,root)),mtime=statSync(file).mtimeMs;
    const ext=key.split('.').at(-1),zip=/\bgzip\b/.test(req.headers['accept-encoding']||'')&&!['png','jpg','jpeg'].includes(ext);
    let item=cache.get(key);
    if(!item || item.mtime!==mtime){item={mtime,raw:readFileSync(file)};cache.set(key,item)}
    if(zip&&!item.gz)item.gz=gzipSync(item.raw,{level:5});
    const payload=zip?item.gz:item.raw;
    const tag='"'+mtime.toString(36)+'-'+payload.length+'"';
    res.setHeader('Cache-Control',ext==='html'?'no-store':'no-cache');
    res.setHeader('ETag',tag);
    res.setHeader('Vary','Accept-Encoding');
    res.setHeader('X-Content-Type-Options','nosniff');
    res.setHeader('X-Frame-Options','SAMEORIGIN');
    if(req.headers['if-none-match']===tag){res.writeHead(304);res.end();return}
    if(zip)res.setHeader('Content-Encoding','gzip');
    res.writeHead(200,{'Content-Type':types[ext],'Content-Length':payload.length});
    res.end(req.method==='HEAD'?undefined:payload);
  }catch{res.writeHead(404);res.end()}
});
server.listen(Number(process.env.CUT_PORT||8794),'127.0.0.1',()=>console.log('Ready on',server.address().port));
