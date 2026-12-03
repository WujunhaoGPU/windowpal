import {createServer} from 'node:http';
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {randomUUID,timingSafeEqual} from 'node:crypto';
import {WebSocketServer,WebSocket} from 'ws';
import {getToken} from './config.mjs';
import {happyCurve,ropeCurve} from './performance-curve.mjs';

const credential=Buffer.from('Bearer '+getToken());
const authorized=req=>{const b=Buffer.from(req.headers.authorization||'');return b.length===credential.length&&timingSafeEqual(b,credential)};
const log=x=>console.log(JSON.stringify({at:new Date().toISOString(),...x}));
const device=process.env.OM6_DEVICE;
if(!device) throw Error('OM6_DEVICE required');
const driver=spawn('./tools/om6/run-servo',[device],{stdio:['pipe','pipe','pipe']});
let phone, phase='connecting', bleReady=false, sample, lastSample=0, id='', seq=0, lastPhoneSeq=-1;
let action='happy', started=0, stageAt=0, rawGain=10, sign=1, calibrationStart=0, stableSince=0, last, requested=false;
let history=[]; let previousPose, velocity=0, lastDesired=0, lastControlTime=0, lastAnimationProgress=0;
driver.stdin.on('error',error=>log({type:'driver-input-closed',message:error.message}));
const command=x=>{if(driver.exitCode===null&&!driver.stdin.destroyed&&driver.stdin.writable)driver.stdin.write(JSON.stringify(x)+'\n')};
const tell=x=>{if(phone?.readyState===WebSocket.OPEN)phone.send(JSON.stringify(x))};
const speed=(roll=0,pitch=0)=>command({op:'speed',id,seq:seq++,roll,pitch});
function stop(reason,failed=true){
  command({op:'stop'});tell({op:'stop',id});
  last={action,id,reason,failed,samples:history.length};
  if(history.length){last.maxError=Math.max(...history.map(x=>Math.abs(x.target-x.actual)));last.rmsError=Math.sqrt(history.reduce((s,x)=>s+(x.target-x.actual)**2,0)/history.length)}
  log({type:'result',...last});phase='stopping';requested=false;
}
function start(which){
  if(!['happy','ropeSkipping'].includes(which)||!phone||!bleReady||phase!=='idle'||!sample||performance.now()-lastSample>200||sample.flat)return false;
  id=randomUUID();seq=0;lastPhoneSeq=-1;action=which;history=[];sample=null;
  velocity=0;previousPose=null;stableSince=0;phase='preparing';stageAt=performance.now();started=stageAt;requested=true;tell({op:'prepare',id,action});
  log({type:'prepare',id,action});return true;
}
createInterface({input:driver.stdout}).on('line',line=>{
  let e;try{e=JSON.parse(line)}catch{return}log({driver:e});
  if(e.type==='stopped'){
    bleReady=true;
    if(phase==='connecting'||phase==='stopping')phase='idle';
  }
  if(e.type==='error'||e.type==='expired'||e.type==='rejected'){bleReady=false;stop(e.message||e.type);phase='fault'}
});
createInterface({input:driver.stderr}).on('line',message=>log({driverError:message}));
driver.on('exit',(code)=>{bleReady=false;stop('BLE service exited '+code);phase='fault'});
driver.on('error',error=>{bleReady=false;log({error:error.message});phase='fault'});
const ws=new WebSocketServer({noServer:true,maxPayload:4096});
const server=createServer(async(req,res)=>{
  const reply=(code,obj)=>{res.writeHead(code,{'Content-Type':'application/json'});res.end(JSON.stringify(obj))};
  if(!authorized(req))return reply(401,{error:'unauthorized'});
  if(req.method==='GET'&&req.url==='/status')return reply(200,{phase,bleReady,phone:!!phone,sample,last,rawGain,sign});
  if(!['127.0.0.1','::1','::ffff:127.0.0.1'].includes(req.socket.remoteAddress))return reply(403,{});
  if(req.method==='POST'&&req.url==='/stop'){stop('user stopped');return reply(200,{phase})}
  if(req.method==='POST'&&req.url==='/happy')return reply(start('happy')?200:409,{phase});
  if(req.method==='POST'&&req.url==='/rope')return reply(start('ropeSkipping')?200:409,{phase});
  reply(404,{});
});
server.on('upgrade',(req,socket,head)=>{
  if(req.url!=='/face'||!authorized(req)||phone){socket.destroy();return}
  ws.handleUpgrade(req,socket,head,client=>{
    phone=client;lastPhoneSeq=-1;sample=null;log({type:'phone-connected'});
    client.on('message',bytes=>{
      try{
        const s=JSON.parse(bytes);
        if(s.type==='request'){start(s.action);return}
        if(s.type!=='pose'||!['time','sampleTime','roll','pitch','progress','targetRoll','targetPitch','seq'].every(k=>Number.isFinite(s[k]))||s.time-s.sampleTime>0.15||s.time<s.sampleTime)return;
        if(phase!=='idle'&&phase!=='connecting'&&s.id!==id)return;
        if(s.seq<=lastPhoneSeq)return;lastPhoneSeq=s.seq;
        if(previousPose && s.id===previousPose.id && s.time>previousPose.time){const key=action==='happy'?'roll':'pitch';const v=(s[key]-previousPose[key])/(s.time-previousPose.time);velocity=0.5*velocity+0.5*v}
        previousPose=s;sample=s;lastSample=performance.now();
      }catch{client.close(1008,'invalid sample')}
    });
    client.on('error',()=>client.terminate());
    client.on('close',()=>{if(phone===client){phone=null;sample=null;if(requested)stop('phone disconnected')}});
  });
});
const tick=setInterval(()=>{
  const now=performance.now();
  if(!requested)return;
  if(now-started>18000)return stop('performance deadline');
  if(!sample){if(now-stageAt>2000)stop('no phone pose after prepare');return}
  if(now-lastSample>600||sample.flat||Math.abs(sample.roll)>22||Math.abs(sample.pitch)>15){log({type:'pose-stop',age:now-lastSample,roll:sample.roll,pitch:sample.pitch,flat:sample.flat});return stop('pose stale or outside envelope')}
  if(now-lastSample>150){speed();return;}
  if(phase==='preparing'){
    if(now-stageAt<350)return;
    command({op:'arm',id});phase='calibrating';stageAt=now;calibrationStart=action==='happy'?sample.roll:sample.pitch;speed(action==='happy'?100:0,action==='happy'?0:100);return;
  }
  if(phase==='calibrating'){
    if(now-stageAt<450){speed(action==='happy'?100:0,action==='happy'?0:100);return}
    speed();phase='calibrationObserve';stageAt=now;return;
  }
  if(phase==='calibrationObserve'){
    speed();if(now-stageAt<300)return;
    const delta=(action==='happy'?sample.roll:sample.pitch)-calibrationStart;
    if(Math.abs(delta)<0.7||Math.abs(delta)>9)return stop('roll calibration did not observe expected phone motion');
    sign=Math.sign(delta);rawGain=Math.max(5,Math.min(25,45/Math.abs(delta)));
    log({type:'calibration',delta,rawGain,sign});phase='settling';stageAt=now;
  }
  if(phase==='settling'){
    const angle=action==='happy'?sample.roll:sample.pitch;
    const raw=Math.abs(angle)<0.7 ? 0 : Math.max(-100,Math.min(100,(-angle*3-velocity*0.8)*rawGain*sign));speed(action==='happy'?raw:0,action==='happy'?0:raw);
    if(Math.abs(angle)<0.7){if(!stableSince)stableSince=now;if(now-stableSince>250){speed();phase='starting';stageAt=now;stableSince=0;tell({op:'play',id,action})}}else stableSince=0;
    if(now-stageAt>5000)stop('baseline did not settle');return;
  }
  if(phase==='starting'){
    speed();
    if(sample.activity===action){phase='playing';stageAt=now;lastDesired=0;lastControlTime=now;lastAnimationProgress=0;log({type:'playing',id,action})}
    else if(now-stageAt>1500)stop('phone did not start animation');return;
  }
  if(phase==='playing'){
    if(sample.activity!==action){if(lastAnimationProgress<(action==='happy'?5.4:5.8))return stop('animation interrupted');phase='returning';stageAt=now;stableSince=0;return}
    lastAnimationProgress=sample.progress;
    // Current source-frame target, not a separately timed sine/gesture.
    const target=action==='happy'?sample.targetRoll:sample.targetPitch;
    const actual=action==='happy'?sample.roll:sample.pitch;
    const error=target-actual;
    const curve=action==='happy'?happyCurve:ropeCurve;
    const predicted=curve(sample.progress+(now-lastSample)/1000+0.10);
    const current=curve(sample.progress);
    const dt=Math.max(.025,(now-lastControlTime)/1000);
    const feedforward=(predicted.angle-lastDesired)/dt;
    lastDesired=predicted.angle;lastControlTime=now;
    let physicalSpeed=(action==='happy'?predicted.velocity*0.95:feedforward)+(current.angle-actual)*1.5-velocity*0.1;
    const limit=action==='happy'?10.8:3.5;
    const brakingPose=actual+velocity*0.12;
    if((brakingPose>limit&&physicalSpeed>0)||(brakingPose< -limit&&physicalSpeed<0))physicalSpeed=0;
    const roll=Math.max(-500,Math.min(500,physicalSpeed*rawGain*sign));
    speed(action==='happy'?roll:0,action==='happy'?0:Math.max(-400,Math.min(400,roll)));
    const record={type:'tracking',id,t:sample.progress,target,actual,raw:roll};history.push(record);log(record);
  }
  if(phase==='returning'){
    const angle=action==='happy'?sample.roll:sample.pitch;
    const raw=Math.abs(angle)<0.7 ? 0 : Math.max(-100,Math.min(100,(-angle*3-velocity*0.8)*rawGain*sign));speed(action==='happy'?raw:0,action==='happy'?0:raw);
    if(Math.abs(angle)<0.8){if(!stableSince)stableSince=now;if(now-stableSince>300)stop('completed',false)}else stableSince=0;
    if(now-stageAt>4000)stop('return did not settle');
  }
},50);
server.listen(18766,'0.0.0.0',()=>log({type:'listening',port:18766}));
for(const sig of ['SIGINT','SIGTERM'])process.on(sig,()=>{stop('server shutting down');command({op:'shutdown'});clearInterval(tick);server.close();phone?.close();setTimeout(()=>process.exit(),2500)});
