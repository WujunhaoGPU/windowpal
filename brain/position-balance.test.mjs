import test from 'node:test';
import assert from 'node:assert/strict';
import {performances} from './performance-catalog.mjs';
import {positionLoad,anchorX,positionBalanceTarget,validPositionContext} from './position-balance.mjs';
const tuning={rollScale:1,pitchScale:1,offsetMs:0};
const near=(a,b)=>assert(Math.abs(a-b)<1e-6,`${a} != ${b}`);
const ctx={width:800,height:328,originX:400,dropX:.5};
test('continuous load maps actual usable floor to -8, 0, 8 and clamps beyond the wall',()=>{
 for(const width of [700,800,900]) {
  const c={...ctx,width};const edge=anchorX('right-ground',c);
  near(positionLoad(width/2,c),0);near(positionLoad(edge,c),8);
  near(positionLoad((width/2+edge)/2,c),4);near(positionLoad(width-edge,c),-8);
  near(positionLoad(width*2,c),8);
 }
 assert(!validPositionContext({...ctx,height:1000}));assert(!validPositionContext({...ctx,dropX:NaN}));
});
test('left and right landings converge to actual fall anchors, independently of previous tilt',()=>{
 for(const id of ['climb-left','climb-right','climb-top-left','climb-top-right','fall-left','fall-right','boundary-tour']) {
  const a=performances.get(id),b=a.positionBalance.at(-1);
  for(const origin of [-8,0,8]) {
   const r=positionBalanceTarget(a,a.durationMs/1000,ctx,origin,0,tuning);
   near(origin+r.angle,positionLoad(anchorX(b.end,ctx),ctx));
   assert(Math.abs(origin+r.angle)<8,'Landing is inward from the walking edge');
  }
 }
});
test('drop positions vary continuously, hold current tilt in air, and do not accumulate over repeated drops',()=>{
 const a=performances.get('put-down'),b=a.positionBalance[0];
 for(const dropX of [.2,.35,.5,.65,.8])for(const origin of [-7,0,7]) {
  const c={...ctx,dropX};
  near(positionBalanceTarget(a,(b.startMs-1)/1000,c,origin,0,tuning).angle,0);
  const final=positionLoad(dropX*c.width,c);
  near(origin+positionBalanceTarget(a,a.durationMs/1000,c,origin,0,tuning).angle,final);
  near(final+positionBalanceTarget(a,a.durationMs/1000,c,final,0,tuning).angle,final);
 }
});
test('walk to center unloads either side smoothly, including shifted review timing',()=>{
 const a=performances.get('walk-center'),b=a.positionBalance[0];
 for(const side of ['left-ground','right-ground'])for(const offsetMs of [-200,0,200]) {
  const c={...ctx,originX:anchorX(side,ctx)},origin=positionLoad(c.originX,c),t={...tuning,offsetMs};
  near(positionBalanceTarget(a,0,c,origin,0,t).angle,0);
  near(origin+positionBalanceTarget(a,(b.startMs+b.durationMs/2-offsetMs)/1000,c,origin,0,t).angle,origin/2);
  near(origin+positionBalanceTarget(a,a.durationMs/1000,c,origin,0,t).angle,0);
 }
});
test('reached-edge peek does not add a second eight degrees and retains two-degree playful gesture',()=>{
 const a=performances.get('hide-right'),c={...ctx,originX:anchorX('right-ground',ctx)};
 const peek=a.stages.find(s=>s.asset==='hide-right-rise'&&s.phase==='loop');
 near(positionBalanceTarget(a,a.approach.endMs/1000,c,8,a.approach.endMs,tuning).angle,0);
 near(positionBalanceTarget(a,peek.atMs/1000,c,8,a.approach.endMs,tuning).angle,2);
 near(positionBalanceTarget(a,a.durationMs/1000,c,8,a.approach.endMs,tuning).angle,0);
});

test('landing loads in 250ms but unloading toward center retains the slower recovery',()=>{
 const a=performances.get('put-down'),b=a.positionBalance[0];
 const edge={...ctx,dropX:.8},end=positionLoad(edge.dropX*edge.width,edge);
 near(positionBalanceTarget(a,(b.startMs+250)/1000,edge,0,0,tuning).angle,end);
 const center={...ctx,dropX:.5};
 const recovering=8+positionBalanceTarget(a,(b.startMs+250)/1000,center,8,0,tuning).angle;
 assert(recovering>0.1,'Recovery must not snap flat within 250ms');
 near(8+positionBalanceTarget(a,(b.startMs+b.recoveryMs)/1000,center,8,0,tuning).angle,0);
});
