// Exercises the real Pascal -> Go DLL -> SOCKS5 -> HTTP/WebSocket path.
const net=require('net'), http=require('http'), crypto=require('crypto'), assert=require('assert'),path=require('path');
const {spawn}=require('child_process');
const servers=[], sockets=new Set();let connects=0;
function track(s){sockets.add(s);s.on('close',()=>sockets.delete(s));s.on('error',()=>{});return s;}
function run(mode,port,url){return new Promise((resolve,reject)=>{const dir=path.resolve('artifacts','socks-fixture-'+mode+'-'+Date.now());const p=spawn(path.resolve(mode==='live'?'artifacts/bin/ProxyLiveProbe.exe':'artifacts/bin/ProxyAuthProbe.exe'),mode==='live'?[dir,String(port),url]:[dir,String(port),mode,url,'socks5']);let out='';const timer=setTimeout(()=>{p.kill();reject(Error('Probe timeout: '+out));},25000);p.stdout.on('data',b=>out+=b);p.stderr.on('data',b=>out+=b);p.on('error',reject);p.on('exit',c=>{clearTimeout(timer);c?reject(Error(out)):resolve(out)});});}
(async()=>{
 const origin=http.createServer((q,r)=>{assert(!q.headers['proxy-authorization']);let body='';q.on('data',b=>body+=b);q.on('end',()=>{assert.equal(body,'fixture-body');r.end('OK')})});servers.push(origin);origin.on('connection',track);
 origin.on('upgrade',(q,s)=>{assert(!q.headers['proxy-authorization']);const accept=crypto.createHash('sha1').update(q.headers['sec-websocket-key']+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');s.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: '+accept+'\r\n\r\n');s.on('data',()=>s.end(Buffer.from([0x88,2,3,0xe8])))});
 await new Promise(r=>origin.listen(0,'127.0.0.1',r));
 const proxy=net.createServer(s=>{track(s);let buf=Buffer.alloc(0),state=0;
 const data=b=>{buf=Buffer.concat([buf,b]);for(;;){
  if(state===0){if(buf.length<3)return;assert.equal(buf[0],5);assert(buf.subarray(2,2+buf[1]).includes(2));buf=buf.subarray(2+buf[1]);s.write(Buffer.from([5,2]));state=1;}
  if(state===1){if(buf.length<2)return;const n=buf[1];if(buf.length<n+3)return;const p=buf[n+2];if(buf.length<n+p+3)return;const user=buf.subarray(2,2+n).toString(),pass=buf.subarray(n+3,n+p+3).toString();buf=buf.subarray(n+p+3);if(user!=='lab-user'||pass!=='Lab:pass+@ %123'){s.end(Buffer.from([1,1]));return;}s.write(Buffer.from([1,0]));state=2;}
  if(state===2){if(buf.length<5)return;assert.equal(buf[1],1);assert.equal(buf[3],3);let n=buf[4];if(buf.length<n+7)return;assert.equal(buf.subarray(5,n+5).toString(),'auth-target.invalid');buf=buf.subarray(n+7);state=3;connects++;s.removeListener('data',data);s.pause();const u=track(net.connect(origin.address().port,'127.0.0.1',()=>{s.write(Buffer.from([5,0,0,1,127,0,0,1,0,80]));if(buf.length)u.write(buf);s.pipe(u);u.pipe(s);s.resume()}));s.on('close',()=>u.destroy());u.on('close',()=>s.destroy());return;}
 }};s.on('data',data);});servers.push(proxy);await new Promise(r=>proxy.listen(0,'127.0.0.1',r));
 console.log(await run('ok',proxy.address().port,'http://auth-target.invalid/test'));
 console.log(await run('wrong',proxy.address().port,'http://auth-target.invalid/test'));
 console.log(await run('wrong',proxy.address().port,'https://auth-target.invalid/test'));
 console.log(await run('ws',proxy.address().port,'http://auth-target.invalid/socket'));
 assert.equal(connects,2);console.log(await run('live',proxy.address().port,'http://127.0.0.1:'+origin.address().port+'/test'));assert.equal(connects,6);console.log('PASS real WinHTTP/DLL SOCKS5 HTTP and WebSocket, remote DNS, credentials isolation and rejection, clean process exit.');
})().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>{for(const s of sockets)s.destroy();for(const s of servers)s.close()});
