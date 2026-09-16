// Run after compiling PACResolverTests.lpr. Uses loopback fixtures only.
const http = require('http');
const {spawn} = require('child_process');
const path = require('path');
const assert = require('assert');
const servers=[];
async function server(handler){
 const s=http.createServer(handler);servers.push(s);
 await new Promise(r=>s.listen(0,'127.0.0.1',r));return s;
}
function run(pac,url,success,text){return new Promise((resolve,reject)=>{
 const p=spawn(path.join(__dirname,'../artifacts/bin/PACResolverTests.exe'),[pac,url]);
 let out='';p.stdout.on('data',b=>out+=b);p.stderr.on('data',b=>out+=b);
 p.on('error',reject);p.on('exit',code=>{try{assert.equal(code===0,success,out);if(text)assert(out.includes(text),out);resolve();}catch(e){reject(e)}});
});}
(async()=>{
 let directHits=0,proxyHits=0;
 const dest=await server((q,r)=>{directHits++;r.end('DIRECT-FIXTURE')});
 const proxy=await server((q,r)=>{proxyHits++;r.end('PROXY-FIXTURE')});
 const pp=proxy.address().port,dp=dest.address().port;
 const pac=await server((q,r)=>{
  r.setHeader('Content-Type','application/x-ns-proxy-autoconfig');
  r.setHeader('Cache-Control','no-store');
  if(q.url==='/bad.pac'){r.end('invalid javascript {');return;}
  const result=q.url==='/direct.pac'?'DIRECT':q.url==='/refused.pac'?'PROXY 127.0.0.1:1':`PROXY 127.0.0.1:${pp}`;
  r.end(`function FindProxyForURL(url,host){return ${JSON.stringify(result)};}`);
 });
 const base=`http://127.0.0.1:${pac.address().port}`;
 const target="http://pac-target.invalid/";
 await run(base+'/proxy.pac',target,true,'PROXY-FIXTURE');
 assert.equal(directHits,0);assert.equal(proxyHits,1);
 await run(base+'/bad.pac',target,false,'PAC/WPAD resolution failed');
 await run(base+'/refused.pac',target,false,'HTTP 0');
 await run('http://127.0.0.1:1/missing.pac',target,false,'PAC/WPAD resolution failed');
 assert.equal(directHits,0,'A failed proxy/PAC leaked to direct');
 await run(base+'/direct.pac',`http://127.0.0.1:${dp}/`,true,'DIRECT-FIXTURE');
 assert.equal(directHits,1);
 console.log('PASS WinHTTP PAC: proxy, explicit DIRECT, invalid/unreachable script, refused proxy; no implicit direct fallback');
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>servers.forEach(s=>s.close()));
