const http=require('http'), net=require('net'),crypto=require('crypto'), fs=require('fs'),path=require('path');
const {spawn}=require('child_process');const assert=require('assert');
const servers=[];const auth='Basic '+Buffer.from('lab-user:Lab:pass+@ %123').toString('base64');
const root=path.resolve(__dirname,'../artifacts');
function run(mode,port,url){return new Promise((res,rej)=>{let out='';const dir=path.join(root,'auth-fixture-'+mode+'-'+Date.now());const p=spawn(path.join(root,'bin/ProxyAuthProbe.exe'),[dir,String(port),mode,url]);const timer=setTimeout(()=>p.kill(),30000);p.on('exit',()=>clearTimeout(timer));p.stdout.on('data',b=>out+=b);p.stderr.on('data',b=>out+=b);p.on('error',rej);p.on('exit',c=>c?rej(new Error(out)):res({dir,out}));});}
(async()=>{
 let hits=0, authorized=0;
 const proxy=http.createServer((q,r)=>{hits++;if(q.headers['proxy-authorization']!==auth){r.writeHead(407,{'Proxy-Authenticate':'Basic realm="lab"','Connection':'close'});r.end();return;}authorized++;let body='';q.on('data',b=>body+=b);q.on('end',()=>{assert.equal(body,'fixture-body');assert(!q.headers.authorization);r.end('OK');});});servers.push(proxy);
 proxy.on('connect',(q,s,head)=>{hits++;if(q.headers['proxy-authorization']!==auth){s.end('HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm="lab"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n');return;}authorized++;const upstream=net.connect(origin.address().port,'127.0.0.1',()=>{s.write('HTTP/1.1 200 Connection established\r\n\r\n');if(head.length)upstream.write(head);s.pipe(upstream);upstream.pipe(s);});s.on('error',()=>upstream.destroy());upstream.on('error',()=>s.destroy());s.on('close',()=>upstream.destroy());});
 const origin=http.createServer();servers.push(origin);await new Promise(r=>origin.listen(0,'127.0.0.1',r));origin.on('upgrade',(q,s)=>{assert(!q.headers['proxy-authorization'],'Proxy credentials leaked into tunnel');const accept=crypto.createHash('sha1').update(q.headers['sec-websocket-key']+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');s.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: '+accept+'\r\n\r\n');s.on('data',()=>s.end(Buffer.from([0x88,0x02,0x03,0xe8])));});
 await new Promise(r=>proxy.listen(0,'127.0.0.1',r));const port=proxy.address().port;
 console.log((await run('ok',port,'http://auth-target.invalid/test')).out);
 console.log((await run('wrong',port,'http://auth-target.invalid/test')).out);
 console.log((await run('wrong',port,'https://auth-target.invalid/test')).out);
 console.log((await run('ws',port,'http://auth-target.invalid/socket')).out);
 assert.equal(authorized,2);assert(hits>=3);console.log('PASS WinHTTP HTTP + WebSocket proxy auth, wrong credentials, POST body preserved.');
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>servers.forEach(s=>s.close()));
