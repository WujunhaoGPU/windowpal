import test from 'node:test';
import assert from 'node:assert/strict';
import {once} from 'node:events';
import {request} from 'node:http';
import {mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createReviewServer} from './performance-review.mjs';
import {TuningStore,defaultTuning,validateTuning,tunedTarget} from './performance-tuning.mjs';
import {catalog,performances,target} from './performance-catalog.mjs';
import {frameAt,layoutAt} from '../previews/performance-review/timeline.js';
const manifest=JSON.parse(readFileSync(new URL('../phone/Resources/VPet/manifest.json',import.meta.url)));

test('tuning is bounded, persists atomically and invalidates on catalog change',t=>{
  const directory=mkdtempSync(join(tmpdir(),'windowpal-review-'));t.after(()=>rmSync(directory,{recursive:true,force:true}));
  const path=join(directory,'tuning.json'),store=new TuningStore(path);
  assert.deepEqual(store.get('happy'),defaultTuning);
  for(const value of [{...defaultTuning,rollScale:1.01},{...defaultTuning,pitchScale:-1},{...defaultTuning,offsetMs:201},{...defaultTuning,offsetMs:1.5},{...defaultTuning,unexpected:1}])assert.throws(()=>validateTuning(value));
  const value={rollScale:.65,pitchScale:1,offsetMs:90};store.save('happy',value);
  assert.deepEqual(new TuningStore(path).get('happy'),value);
  writeFileSync(path,JSON.stringify({revision:'old',actions:{happy:value}}));
  const old=new TuningStore(path);assert.deepEqual(old.get('happy'),defaultTuning);assert(old.warning);
});

test('all browser source frames and anchors resolve at stage boundaries; default tuning is unchanged',()=>{
  for(const action of catalog.actions){
    for(let ms=0;ms<=action.durationMs;ms+=50)for(const axis of ['roll','pitch'])assert.deepEqual(tunedTarget(action,ms/1000,axis),target(action,ms/1000,axis));
    for(const stage of action.stages)for(const ms of [stage.atMs,stage.atMs+stage.durationMs-.001]){
      const frame=frameAt(action,manifest,ms),layout=layoutAt(action,catalog,manifest,ms);
      assert.equal(frame.stage,stage);assert(frame.frame.texture.startsWith('textures/'));
      for(const key of ['left','top','width','height'])assert(Number.isFinite(layout[key]),`${action.id} ${key}`);
    }
  }
  const action=performances.get('happy');
  assert.equal(tunedTarget(action,.4,'roll',{rollScale:.5,pitchScale:1,offsetMs:100}).angle,target(action,.5,'roll').angle*.5);
});

test('local dashboard rejects cross-site control, invalid input, replay backlog and arbitrary assets',async t=>{
  const calls=[];let clock=1000;
  const director={phase:'idle',phone:true,bleReady:true,id:'',action:null,pose:{roll:0,pitch:0,progress:0,activity:'idle'},lastSample:clock,now:()=>clock,fresh:()=>true,
    status(){return {phase:this.phase,phone:true,bleReady:true};},request(id){calls.push(id);return {accepted:true};},stop(reason){calls.push(reason);},cancel(){calls.push('cancel');}};
  const tuning=new TuningStore(),app=createReviewServer({director,tuning});
  app.server.listen(0,'127.0.0.1');await once(app.server,'listening');t.after(()=>{app.server.closeAllConnections();app.server.close();});
  const base=`http://127.0.0.1:${app.server.address().port}`;
  const headers={'Content-Type':'application/json','X-WindowPal-Review':'1',Origin:base};
  const post=(path,body,h=headers)=>fetch(base+path,{method:'POST',headers:h,body:JSON.stringify(body)});
  assert.equal((await fetch(base)).status,200);
  assert.equal((await fetch(base+'/api/catalog')).status,200);
  assert.equal((await fetch(base+'/assets/textures/idle/single/0000.png')).status,200);
  assert.equal((await fetch(base+'/.runtime/token')).status,404);
  const badHost=await new Promise(resolve=>{const req=request(base+'/api/state',{headers:{Host:'attacker.invalid'}},res=>{res.resume();resolve(res.statusCode);});req.end();});
  assert.equal(badHost,403);
  assert.equal((await post('/api/play',{action:'happy',tuning:defaultTuning},{...headers,Origin:'https://evil.invalid'})).status,403);
  assert.equal((await post('/api/play',{action:'happy',tuning:defaultTuning},{'Content-Type':'application/json',Origin:base})).status,403);
  assert.equal(calls.length,0);
  assert.equal((await post('/api/tuning',{action:'happy',tuning:{...defaultTuning,rollScale:2}})).status,400);
  assert.equal((await post('/api/tuning',{action:'happy',tuning:defaultTuning})).status,200);assert.equal(calls.length,0);
  assert.equal((await post('/api/play',{action:'happy',tuning:defaultTuning})).status,202);assert.deepEqual(calls,['happy']);
  director.phase='playing';
  assert.equal((await post('/api/play',{action:'water',tuning:defaultTuning})).status,409);assert.equal(calls.length,1);
  assert.equal((await post('/api/stop',{})).status,200);assert.equal(calls.at(-1),'user stopped');
  director.action=performances.get('happy');director.id='run';director.started=1000;director.tuning=defaultTuning;
  director.pose={id:'run',seq:1,roll:2,pitch:0,progress:.1};app.observe();
  const first=await(await fetch(base+'/api/state')).json();assert.equal(first.run.records.length,1);
  assert.equal(first.run.records[0].phase,'playing');
  const after=first.run.records.at(-1).seq;
  assert.equal((await(await fetch(base+`/api/state?run=run&after=${after}`)).json()).run.records.length,0);
  director.phase='returning';director.pose.seq++;clock+=50;director.lastSample=clock;app.observe();
  const second=await(await fetch(base+`/api/state?run=run&after=${after}`)).json();
  assert.equal(second.run.records[0].targetroll,null);assert.equal(second.run.records[0].phase,'returning');
});
