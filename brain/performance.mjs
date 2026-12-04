import {readMotionProfileForStartup} from './motion-profile.mjs';
import {createServer} from 'node:http';
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {timingSafeEqual} from 'node:crypto';
import {pathToFileURL,fileURLToPath} from 'node:url';
import {WebSocketServer,WebSocket} from 'ws';
import {getToken} from './config.mjs';
import {catalog} from './performance-catalog.mjs';
import {PerformanceDirector} from './performance-director.mjs';
import {TuningStore} from './performance-tuning.mjs';
import {createReviewServer} from './performance-review.mjs';
import {GimbalTelemetry} from './gimbal-telemetry.mjs';

export function createPerformanceServer({token,driver,log=()=>{},now,review=false,telemetryMounting={},motionProfile=null}) {
  const credential=Buffer.from('Bearer '+token);
  const authorized=req=>{const b=Buffer.from(req.headers.authorization||'');return b.length===credential.length&&timingSafeEqual(b,credential)};
  let phone;
  const command=x=>{
    if(driver.exitCode!==null||driver.stdin.destroyed||!driver.stdin.writable)return;
    // Never queue a stream of old velocities behind a blocked child pipe.
    if(x.op==='speed'&&driver.stdin.writableLength>0)return;
    const packet=['speed','arm','renew'].includes(x.op)?{...x,validUntilUnixMs:Date.now()+250}:x;
    driver.stdin.write(JSON.stringify(packet)+'\n');
  };
  const tell=x=>{if(phone?.readyState===WebSocket.OPEN)phone.send(JSON.stringify(x))};
  const tuning=review?new TuningStore(review.tuningPath??fileURLToPath(new URL('../.runtime/performance-tuning.json',import.meta.url))):null;
  const director=new PerformanceDirector({sendPhone:tell,sendDriver:command,log,now,motionProfile,...(tuning?{getTuning:id=>tuning.get(id)}:{})});
  const telemetry=new GimbalTelemetry(now,telemetryMounting);director.telemetry=telemetry;
  const reviewApp=review?createReviewServer({director,tuning}):null;
  if(reviewApp){
    reviewApp.server.listen(review.port??18767,'127.0.0.1',()=>log({type:'review-listening',port:reviewApp.server.address().port}));
    reviewApp.server.on('error',error=>log({type:'review-error',message:error.message}));
  }
  driver.stdin.on('error',()=>director.fault('driver input closed'));
  createInterface({input:driver.stdout}).on('line',line=>{
    try {const e=JSON.parse(line);log({driver:e});telemetry.consume(e);director.driver(e);}catch{ /* non-protocol output */ }
  });
  createInterface({input:driver.stderr}).on('line',message=>log({driverError:message}));
  driver.on('exit',code=>{telemetry.consume({type:'exit'});director.fault('BLE service exited '+code);});
  driver.on('error',()=>director.fault('BLE service failed'));
  const ws=new WebSocketServer({noServer:true,maxPayload:8192});
  const server=createServer({requestTimeout:5000,headersTimeout:5000},(req,res)=>{
    const reply=(code,obj)=>{res.writeHead(code,{'Content-Type':'application/json','Cache-Control':'no-store'});res.end(JSON.stringify(obj))};
    if(!authorized(req))return reply(401,{error:'unauthorized'});
    if(req.method==='GET'&&req.url==='/status')return reply(200,director.status());
    if(req.method==='GET'&&req.url==='/telemetry')return reply(200,telemetry.snapshot(true));
    if(req.method==='GET'&&req.url==='/actions')return reply(200,{revision:catalog.revision,actions:catalog.actions.filter(a=>!a.hidden).map(({id,label,group,durationMs,strategy})=>({id,label,group,durationMs,strategy}))});
    if(!['127.0.0.1','::1','::ffff:127.0.0.1'].includes(req.socket.remoteAddress))return reply(403,{});
    if(req.method==='POST'&&req.url==='/stop'){director.pending=null;director.suite=[];director.stop('user stopped',true);return reply(200,director.status())}
    if(req.method==='POST'&&req.url==='/cancel'){director.cancel();return reply(200,director.status())}
    if(req.method==='POST') {
      let action;
      try {action=req.url.startsWith('/play/')?decodeURIComponent(req.url.slice(6)):req.url.slice(1);} catch {return reply(400,{error:'invalid action path'});}
      const result=director.request(action);return reply(result.accepted?202:409,result);
    }
    reply(404,{});
  });
  server.on('upgrade',(req,socket,head)=>{
    if(req.url!=='/face'||!authorized(req)||phone){socket.destroy();return}
    ws.handleUpgrade(req,socket,head,client=>{
      phone=client;telemetry.phoneState(true);director.attach();tell({op:'hello',revision:catalog.revision});
      client.on('message',bytes=>{
        if(phone!==client)return;
        try{
          const s=JSON.parse(bytes);
          if(s.type==='request'&&typeof s.requestID==='string') {
            tell({op:'request-result',requestID:s.requestID,...director.request(s.action,s.requestID)});return;
          }
          if(s.type==='cancel' && (!s.id||s.id===director.id)){director.cancel(s.reason||'cancelled');return;}
          if(s.type==='emergency-stop'){director.pending=null;director.suite=[];director.stop('phone stopped',true);return;}
          if(s.type==='unavailable'&&s.id===director.id){director.stop(s.reason||'phone unavailable',true);return;}
          if(s.type==='pose'&&director.sample(s))telemetry.consumePhone(s);
        }catch{client.close(1008,'invalid message')}
      });
      client.on('error',()=>client.terminate());
      client.on('close',()=>{if(phone===client){phone=null;telemetry.phoneState(false);director.detach();}});
    });
  });
  let heartbeats=0;
  const tick=setInterval(()=>{director.tick();reviewApp?.observe();if(++heartbeats%10===0)tell({op:'heartbeat',revision:catalog.revision,phase:director.phase});},50);
  return {server,director,review:reviewApp,close(){director.pending=null;director.suite=[];director.stop('server shutting down',true);command({op:'shutdown'});clearInterval(tick);reviewApp?.server.close();phone?.close();ws.close();server.close();}};
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href) {
  if(!process.env.OM6_DEVICE)throw Error('OM6_DEVICE required');
  if(process.env.OM6_READY!=='1')throw Error('Confirm the phone is securely mounted and the gimbal is clear, then set OM6_READY=1.');
  const log=x=>console.log(JSON.stringify({at:new Date().toISOString(),...x}));
  const {profile:motionProfile,warning:profileWarning}=readMotionProfileForStartup(process.env.OM6_MOTION_PROFILE||fileURLToPath(new URL('../.runtime/om6-motion-profile.json',import.meta.url)),process.env.OM6_DEVICE);
  if(profileWarning)log({type:'motion-profile-unavailable',message:profileWarning,motionEnabled:false});
  const driver=spawn('./tools/om6/run-servo',[process.env.OM6_DEVICE],{stdio:['pipe','pipe','pipe']});
  const app=createPerformanceServer({token:getToken(),driver,log,motionProfile,review:{port:Number(process.env.REVIEW_PORT||18767)}});
  app.server.listen(Number(process.env.PERFORMANCE_PORT||18766),'0.0.0.0',()=>log({type:'listening',port:Number(process.env.PERFORMANCE_PORT||18766)}));
  app.server.on('error',error=>{log({type:'server-error',message:error.message});app.close();});
  for(const sig of ['SIGINT','SIGTERM','SIGHUP'])process.once(sig,()=>{app.close();setTimeout(()=>process.exit(),2500)});
}
