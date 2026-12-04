import test from 'node:test';
import assert from 'node:assert/strict';
import {screenRoll,balanceTarget} from './screen-balance.mjs';
import {performances,target} from './performance-catalog.mjs';
const close=(a,b)=>assert(Math.abs(a-b)<.001,`${a} != ${b}`);
test('walking moves weight across the screen and retains the side target at and beyond completion',()=>{
 for(const [id,end] of [['walk-right',8],['walk-left',-8],['walk-fast-right',8],['walk-fast-left',-8]]){
  const a=performances.get(id),b=a.screenBalance,origin=-end;
  close(balanceTarget(a,0,target(a,0,'roll'),origin).angle,0);
  const mid=(b.startMs+b.durationMs/2)/1000;
  close(origin+balanceTarget(a,mid,target(a,mid,'roll'),origin).angle,0);
  for(const seconds of [a.durationMs/1000-.01,a.durationMs/1000,a.durationMs/1000+.1]){
   close(origin+balanceTarget(a,seconds,target(a,seconds,'roll'),origin).angle,end);
  }
 }
});
test('right peek adds two degrees once, withdraws to eight, and does not stack after walking',()=>{
 const a=performances.get('hide-right'),peek=a.stages.find(s=>s.asset==='hide-right-rise'&&s.phase==='loop');
 close(8+balanceTarget(a,peek.atMs/1000,target(a,peek.atMs/1000,'roll'),8).angle,10);
 close(8+balanceTarget(a,a.durationMs/1000,target(a,a.durationMs/1000,'roll'),8).angle,8);
 assert.equal(Math.max(...a.roll.map(p=>p[1])),10);
 assert.equal(a.screenBalance.limitDeg,10.8);
});
test('screen gravity has explicit orientation and rejects unavailable or flat data',()=>{
 assert.equal(screenRoll({}),null);assert.equal(screenRoll({orientation:'landscapeRight',gravity:{x:0,y:0,z:1}}),null);
 close(screenRoll({orientation:'landscapeRight',gravity:{x:-Math.cos(.1),y:-Math.sin(.1),z:0}}),.1*180/Math.PI);
});
