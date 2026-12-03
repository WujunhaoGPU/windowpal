import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {happyCurve,ropeCurve} from './performance-curve.mjs';
const source=JSON.parse(readFileSync(new URL('../previews/window-performance/assets/manifest.json',import.meta.url)));
const calibration=JSON.parse(readFileSync(new URL('../previews/window-performance/calibration.json',import.meta.url)));
test('physical target matches original Happy frame boundaries and repeats without drift',()=>{
 const frames=source.clips.find(x=>x.id==='happy').frames;
 let time=0;
 for(let i=0;i<frames.length;i++){
  for(let cycle=0;cycle<3;cycle++)assert(Math.abs(happyCurve(time/1000+cycle*1.875).angle-calibration.happy.headPoseAngles[i])<1e-8);
  time+=frames[i].durationMs;
 }
 assert.equal(time,1875);assert.equal(happyCurve(5.625).angle,0);
 for(let ms=0;ms<5625;ms++){const v=happyCurve(ms/1000);assert(v.angle>=-9.420001&&v.angle<=10.400001);assert(Number.isFinite(v.velocity))}
});
test('landing impulses use original A/B/C events and never occur before the first landing',()=>{
 for(let ms=0;ms<1125;ms++)assert.equal(ropeCurve(ms/1000).angle,0);
 for(const t of [1.125,1.75,2.25,2.625,3.25,3.75,4.125,4.75,5.625]){
  assert.equal(ropeCurve(t).angle,0);assert(Math.abs(ropeCurve(t+.12).angle-3)<1e-8);
 }
 assert.equal(ropeCurve(6).angle,0);
});
