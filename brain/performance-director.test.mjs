import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {PerformanceDirector} from './performance-director.mjs';
import {catalog,performances,target} from './performance-catalog.mjs';
const manifest=JSON.parse(readFileSync(new URL('../phone/Resources/VPet/manifest.json',import.meta.url)));

function harness(options={}) {
  let now=1000,seq=0,progress=0,playing=false,playAt=0,roll=0,pitch=0,raw={roll:0,pitch:0};
  const commands=[],messages=[],acks=[];
  const director=new PerformanceDirector({motionProfile:{version:1,orientation:"landscapeRight",roll:{sign:1,gain:10},pitch:{sign:1,gain:10}},...options,now:()=>now,
    sendPhone:m=>{messages.push(m);if(m.op==='prepare'){seq=0;roll=0;pitch=0;progress=0;playing=false;}
      if(m.op==='play'){playing=true;playAt=now-(m.entryOffsetMs??0);}
      if(m.op==='stop'||m.op==='cancel')playing=false;},
    sendDriver:c=>{commands.push(c);if(c.op==='speed')raw=c;
      if(c.op==='arm')acks.push({type:'armed',id:c.id});if(c.op==='stop'){raw={roll:0,pitch:0};acks.push({type:'stopped',id:c.id});}}
  });
  function pose(extra={}) {
    const a=director.action;
    return {type:'pose',id:director.id,seq:++seq,time:now/1000,sampleTime:now/1000,
      gravity:{x:-Math.cos(roll*Math.PI/180),y:-Math.sin(roll*Math.PI/180),z:0},revision:catalog.revision,orientation:"landscapeRight",roll,pitch,flat:false,renderAge:0,activity:playing?a.id:'idle',
      progress,targetRoll:playing?target(a,progress,'roll').angle:0,targetPitch:playing?target(a,progress,'pitch').angle:0,
      positionContext:options.positionContext??{width:800,height:328,originX:400,dropX:.5},entryOffsetMs:options.entryOffsetMs??0,state:playing&&progress*1000>=a.durationMs?'finished':playing?'playing':'idle',...extra};
  }
  function step(withPose=true,extra={}) {
    now+=50;roll+=raw.roll/10*.05;pitch+=raw.pitch/10*.05;
    if(playing)progress=Math.min(director.action.durationMs/1000,(now-playAt)/1000);
    if(withPose)director.sample(pose(extra));director.tick();
    while(acks.length)director.driver(acks.shift());
  }
  director.driver({type:'stopped',id:''});director.attach();director.sample(pose());
  return {director,commands,messages,pose,step,advance:ms=>{now+=ms},setRaw:v=>{raw=v}};
}

test('all twelve groups, bilateral variants, shared clips, contacts and bounded targets are covered',()=>{
  assert.deepEqual([...new Set(catalog.actions.filter(a=>a.group).map(a=>a.group))].sort((a,b)=>a-b),Array.from({length:12},(_,i)=>i+1));
  const required=['climb-left','climb-right','climb-top-left','climb-top-right','fall-left','fall-right','walk-left','walk-right','walk-fast-left','walk-fast-right','hide-left','hide-right','ropeSkipping','squat','clean','water','bubbles','touch-head','touch-body','lift','drag','put-down','happy','music','boundary-tour','walk-center'];
  assert.deepEqual(new Set(performances.keys()),new Set(required));
  for(const a of catalog.actions) {
    let total=0;
    for(const s of a.stages) {
      assert.equal(s.atMs,total,a.id);
      const c=manifest.clips.find(c=>c.id===s.asset&&c.phase===s.phase);assert(c,a.id);
      assert.equal(s.durationMs,c.frames.reduce((sum,f)=>sum+f.durationMs,0)*s.repeat,a.id);
      for(const anchor of [s.start,s.end])assert(anchor==='current'||catalog.anchors[anchor],anchor);
      total+=s.durationMs;
    }
    assert.equal(a.durationMs,total);assert(total<70000);
    for(let ms=0;ms<total;ms+=25)for(const axis of ['roll','pitch']) {
      const v=target(a,ms/1000,axis);assert(Number.isFinite(v.angle)&&Number.isFinite(v.velocity),a.id);
      assert(Math.abs(v.angle)<= (axis==='roll'?10.5:3.5),a.id);
      if(!a.axes.includes(axis))assert.equal(v.angle,0,`${a.id} unowned ${axis}`);
    }
    assert.equal(target(a,total/1000,'roll').angle,a.screenBalance?a.roll.at(-1)[1]:0);
    assert.equal(target(a,total/1000,'pitch').angle,0);
  }
});

test('review tuning freezes per lease, preserves phone contract checks without pre-play calibration',()=>{
  let tuning={rollScale:.5,pitchScale:.5,offsetMs:80};
  const h=harness({getTuning:()=>tuning});h.director.request('walk-left');
  assert.deepEqual(h.director.tuning,tuning);
  tuning={rollScale:0,pitchScale:0,offsetMs:-100};
  for(let i=0;i<1000&&h.director.phase!=='idle';i++)h.step();
  assert.equal(h.director.last.reason,'completed');assert.equal(h.director.last.tuning.rollScale,.5);
  assert(!h.messages.some(m=>m.op==='calibrate'));
  assert(h.director.history.some(r=>Math.abs(r.source-r.target)>.1));
  h.director.request('walk-left');
  assert.equal(h.director.tuning.rollScale,0);
  for(let i=0;i<400&&h.director.phase!=='playing';i++)h.step();
  const before=h.commands.length;
  h.step(true,{targetRoll:99});
  assert.equal(h.director.last.reason,'phone timeline mismatch');
  assert(h.commands.slice(before).some(c=>c.op==='stop'));
});

test('real director completes every action with a deterministic feedback plant; this is not hardware acceptance',()=>{
  for(const action of catalog.actions) {
    const h=harness();assert(h.director.request(action.id).accepted);
    for(let i=0;i<2000&&h.director.phase!=='idle'&&h.director.phase!=='fault';i++)h.step();
    assert.equal(h.director.phase,'idle',`${action.id}: ${JSON.stringify(h.director.last)}`);
    assert.equal(h.director.last.failed,false,`${action.id}: ${JSON.stringify(h.director.last)}`);
    assert.equal(h.director.last.stopConfirmed,true);
    for(const c of h.commands.filter(c=>c.op==='speed'))assert(Math.abs(c.roll)<=500&&Math.abs(c.pitch)<=400);
  }
});

test('water, bubbles and dragging acquire a lease yet send no nonzero speed',()=>{
  for(const id of ['water','bubbles','drag']) {
    const h=harness();h.director.request(id);for(let i=0;i<30;i++)h.step();
    assert(h.commands.some(c=>c.op==='arm'));
    assert(h.commands.filter(c=>c.op==='speed').every(c=>c.roll===0&&c.pitch===0));
  }
});

test('stale or flat posture, render stall and BLE failure stop and clear queued performances',()=>{
  for(const mode of ['stale','flat','render','ble']) {
    const h=harness();h.director.request('all');
    for(let i=0;i<400&&h.director.phase!=='playing';i++)h.step();
    assert.equal(h.director.phase,'playing');
    if(mode==='stale'){for(let i=0;i<14;i++)h.step(false);}
    if(mode==='flat')h.step(true,{flat:true});
    if(mode==='render')h.step(true,{renderAge:.3});
    if(mode==='ble')h.director.driver({type:'error',message:'BLE disconnected'});
    assert.equal(h.director.last.failed,true);assert.equal(h.director.suite.length,0);
    assert(h.commands.some(c=>c.op==='stop'));
  }
});

test('old IDs, duplicate/out of order samples and requests cannot affect a newer run',()=>{
  const h=harness();assert(h.director.request('water','request-one').accepted);
  assert.equal(h.director.request('water','request-one').accepted,false);
  const old=h.director.id;for(let i=0;i<20;i++)h.step();
  assert(h.director.request('bubbles').accepted);
  for(let i=0;i<40;i++)h.step();
  assert.notEqual(h.director.id,old);
  assert.equal(h.director.sample(h.pose({id:old})),false);
  h.advance(10);const s=h.pose();assert(h.director.sample(s));assert.equal(h.director.sample(s),false);
  h.director.driver({type:'stopped',id:old});assert.equal(h.director.phase,'playing');
});

test('stop acknowledgment is required before idle or preemption; missing ACK latches a fault',()=>{
  const h=harness();h.director.request('water');for(let i=0;i<20;i++)h.step();
  h.director.stop('cancelled',true);
  assert.equal(h.director.phase,'stopping');assert.equal(h.director.last.stopConfirmed,false);
  h.director.driver({type:'stopped',id:'old'});assert.equal(h.director.phase,'stopping');
  h.advance(1600);h.director.tick();assert.equal(h.director.phase,'fault');
  assert.equal(h.director.request('happy').accepted,false);
  assert.equal(h.director.last.faultReason,'stop unconfirmed');
  h.director.driver({type:'stopped',id:h.director.id});
  assert.equal(h.director.last.stopConfirmed,true);assert.equal(h.director.phase,'fault');
});


test('the complete suite advances only after confirmed stops and cancel clears its remainder',()=>{
  const h=harness();assert(h.director.request('all').accepted);
  for(let i=0;i<20000&&h.director.phase!=='idle'&&h.director.phase!=='fault';i++)h.step();
  assert.equal(h.director.last.failed,false);
  assert.equal(h.director.phase,'idle');
  assert.deepEqual(h.messages.filter(m=>m.op==='play').map(m=>m.action),catalog.all);
  assert.equal(h.commands.filter(c=>c.op==='stop').length,catalog.all.length);
  h.step();assert(h.director.request('all').accepted);
  for(let i=0;i<400&&h.director.phase!=='playing';i++)h.step();
  h.director.cancel();for(let i=0;i<200&&h.director.phase!=='idle';i++)h.step();
  assert.equal(h.director.suite.length,0);assert.equal(h.director.phase,'idle');
});

test('direct dragging preempts motion with zero speed and a confirmed stop before its stationary lease',()=>{
  const h=harness();assert(h.director.request('happy').accepted);
  for(let i=0;i<400&&h.director.phase!=='playing';i++)h.step();
  for(let i=0;i<5;i++)h.step();
  const old=h.director.id;h.director.cancel();assert.equal(h.director.phase,'stopping');
  assert(h.director.request('drag').accepted);
  assert.equal(h.director.phase,'stopping');
  assert.equal(h.director.last.stopConfirmed,false);
  const speed=h.commands.filter(c=>c.op==='speed').at(-1);
  assert.equal(speed.roll,0);assert.equal(speed.pitch,0);
  for(let i=0;i<30&&h.director.phase!=='playing';i++)h.step();
  assert.notEqual(h.director.id,old);assert.equal(h.director.action.id,'drag');
  assert.equal(h.director.phase,'playing');
  assert(h.commands.filter(c=>c.op==='speed'&&c.id===h.director.id).every(c=>c.roll===0&&c.pitch===0));
  for(let i=0;i<1000&&h.director.phase!=='idle';i++)h.step();
  assert.equal(h.director.last.failed,false);assert.equal(h.director.last.reason,'completed');
});


test('a held drag renews only its stationary lease and loses it promptly when pose feedback stops',()=>{
  const h=harness();h.director.request('drag');
  for(let i=0;i<30&&h.director.phase!=='playing';i++)h.step();
  for(let i=0;i<1400;i++)h.step(true,{state:'holding'});
  assert.equal(h.director.phase,'playing');
  assert(h.commands.filter(c=>c.op==='renew').length>=6);
  assert(h.commands.filter(c=>c.op==='speed').every(c=>c.roll===0&&c.pitch===0));
  for(let i=0;i<14;i++)h.step(false);
  assert.equal(h.director.last.failed,true);assert.equal(h.director.last.stopConfirmed,true);
});


test('TCP-delayed pose packets cannot renew freshness merely by arriving now',()=>{
  const h=harness();h.director.request('water');for(let i=0;i<20;i++)h.step();
  h.advance(50);const delayed=h.pose();h.advance(350);
  assert.equal(h.director.sample(delayed),false);
  h.director.tick();const zero=h.commands.filter(c=>c.op==='speed').at(-1);
  assert.equal(zero.roll,0);assert.equal(zero.pitch,0);
  h.advance(250);h.director.tick();assert.equal(h.director.phase,'stopping');
  assert.equal(h.director.last.reason,'pose stale or outside envelope');
});


test('a reconnected phone has an independent monotonic clock and sequence',()=>{
  const h=harness();h.director.request('water');for(let i=0;i<20;i++)h.step();
  h.director.detach();h.step(false);assert.equal(h.director.phase,'idle');
  h.director.attach();
  assert(h.director.sample(h.pose({id:'',seq:1,time:.1,sampleTime:.1,activity:'idle',progress:0})));
  assert(h.director.request('bubbles').accepted);
});

test('every action waits for rendered playback without probe velocities and stops in place on completion',()=>{
 for(const action of catalog.actions){
  const h=harness();h.director.request(action.id);
  for(let i=0;i<10&&h.director.phase!=='starting';i++){h.step();assert(h.commands.filter(c=>c.op==='speed').every(c=>c.roll===0&&c.pitch===0));}
  assert.equal(h.director.phase,'starting');h.step();assert.equal(h.director.phase,'playing');
  while(h.director.pose.progress<action.durationMs/1000-.1)h.step();
  const before=h.commands.length;
  h.step(true,{state:'finished',progress:action.durationMs/1000,roll:4,pitch:2});
  assert.equal(h.director.last.reason,'completed');assert.equal(h.director.phase,'idle');
  assert(h.commands.slice(before).filter(c=>c.op==='speed').every(c=>c.roll===0&&c.pitch===0));
 }
});

test('nonzero starting posture is the reference; cancel/preempt does not drive toward old zero',()=>{
 const h=harness();h.director.request('walk-left');
 h.step(true,{roll:12,pitch:-4});assert.equal(h.director.phase,'starting');
 assert.deepEqual(h.director.origin,{roll:12,pitch:-4});
 h.step(true,{roll:12,pitch:-4});assert.equal(h.director.phase,'playing');
 h.step(true,{roll:12,pitch:-4});
 const first=h.director.history[0];assert.equal(first.actual,0);assert(Math.abs(first.error)<1);
 const before=h.commands.length;h.director.cancel();
 assert.equal(h.director.phase,'stopping');assert(h.commands.slice(before).filter(c=>c.op==='speed').every(c=>!c.roll&&!c.pitch));
});

test('missing profile and changed mount cannot start or continue moving, while stationary actions remain usable',()=>{
 const h=harness({motionProfile:null});assert.equal(h.director.request('happy').accepted,false);
 assert.equal(h.director.request('all').accepted,false);assert(h.director.request('water').accepted);
 const m=harness();m.director.request('happy');m.step();m.step();
 m.step(true,{orientation:'landscapeLeft'});assert.equal(m.director.last.reason,'mounting orientation changed');
 assert.equal(m.director.phase,'idle');
});


test('shifted walking from an already loaded side does not produce another weight shift',()=>{
 for(const offsetMs of [-200,200]){
  const h=harness({getTuning:()=>({rollScale:1,pitchScale:1,offsetMs})});
  const pose={roll:0,pitch:0,gravity:{x:-Math.cos(8*Math.PI/180),y:-Math.sin(8*Math.PI/180),z:0}};
  h.step(true,pose);assert(h.director.request('walk-right').accepted);
  for(let i=0;i<200&&h.director.phase!=='idle';i++)h.step(true,pose);
  assert.equal(h.director.last.reason,'completed');
  assert(h.director.history.length>20);
  assert(h.director.history.every(r=>Math.abs(r.target)<.01),offsetMs);
 }
});


test('position-aware entry skips approach for every applicable action and keeps one shared clock',()=>{
  for(const action of catalog.actions.filter(a=>a.approach)) {
    const h=harness({entryOffsetMs:action.approach.endMs});
    assert(h.director.request(action.id).accepted);
    for(let i=0;i<2000&&h.director.phase!=='idle'&&h.director.phase!=='fault';i++)h.step();
    assert.equal(h.director.last.reason,'completed',action.id);
    assert.equal(h.messages.find(m=>m.op==='play').entryOffsetMs,action.approach.endMs);
    assert(h.director.history.every(r=>r.t>=action.approach.endMs/1000));
    if(action.id==='hide-right') {
      const targets=h.director.history.filter(r=>r.axis==='roll').map(r=>r.target);
      assert(targets.length>0);assert(Math.max(...targets)<=10.001);assert(Math.min(...targets)>=-.001);
    }
  }
});

test('invalid or changed entry cannot overwrite pose or velocity in an active lease',()=>{
  const action=performances.get('hide-right');
  const h=harness({entryOffsetMs:action.approach.endMs});h.director.request(action.id);
  for(let i=0;i<20&&h.director.phase!=='playing';i++)h.step();
  assert.equal(h.director.phase,'playing');
  for(const entryOffsetMs of [1,NaN,0]) {
    const previous=h.director.pose,velocity={...h.director.velocity};h.advance(50);
    assert.equal(h.director.sample(h.pose({entryOffsetMs,roll:15})),false);
    assert.equal(h.director.pose,previous);assert.deepEqual(h.director.velocity,velocity);
  }
});

test('position geometry must be valid and immutable before it can command moving hardware',()=>{
 const h=harness();h.director.request('climb-right');
 const bad=[undefined,{width:800,height:328,originX:400,dropX:NaN},{width:0,height:328,originX:400,dropX:.5}];
 for(const positionContext of bad){h.advance(20);assert.equal(h.director.sample(h.pose({positionContext})),false);}
 assert(!h.commands.some(c=>c.op==='arm'));
 for(let i=0;i<20&&h.director.phase!=='playing';i++)h.step();
 assert.equal(h.director.phase,'playing');h.advance(20);
 assert.equal(h.director.sample(h.pose({positionContext:{width:800,height:328,originX:500,dropX:.5}})),false);
});
