const http=require('http'),assert=require('assert'),path=require('path');
const {spawn}=require('child_process');
const servers=[];
async function serve(fn){const s=http.createServer(fn);servers.push(s);await new Promise(r=>s.listen(0,'127.0.0.1',r));return s;}
(async()=>{
 let approved=0,other=0,direct=0;
 const expected='Basic '+Buffer.from('scope-user:scope-password').toString('base64');
 const a=await serve((q,r)=>{if(q.headers['proxy-authorization']!==expected){r.writeHead(407,{'Proxy-Authenticate':'Basic realm="fixture"'});r.end();return;}approved++;r.end('OK');});
 const b=await serve((q,r)=>{assert(!q.headers['proxy-authorization']);assert(!q.headers.authorization);other++;r.end('OK');});
 const d=await serve((q,r)=>{assert(!q.headers['proxy-authorization']);assert(!q.headers.authorization);direct++;r.end('OK');});
 const pac=await serve((q,r)=>{r.setHeader('Content-Type','application/x-ns-proxy-autoconfig');r.end(`function FindProxyForURL(url,host){if(host==='approved.invalid')return 'PROXY 127.0.0.1:${a.address().port}';if(host==='other.invalid')return 'PROXY 127.0.0.1:${b.address().port}';return 'DIRECT';}`);});
 await new Promise((resolve,reject)=>{const p=spawn(path.join(__dirname,'../artifacts/bin/SystemProxyAuthProbe.exe'),[`http://127.0.0.1:${pac.address().port}/proxy.pac`,`http://127.0.0.1:${a.address().port}`,`http://127.0.0.1:${d.address().port}/`]);let out='';p.stdout.on('data',v=>out+=v);p.stderr.on('data',v=>out+=v);p.on('error',reject);p.on('exit',code=>code?reject(Error(out)): (console.log(out),resolve()));});
 assert(approved>0);assert.equal(other,1);assert.equal(direct,1);
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>servers.forEach(s=>s.close()));
