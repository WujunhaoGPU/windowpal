import test from 'node:test';
import assert from 'node:assert/strict';
import {quaternionAttitude,screenTiltFromAttitude} from './om6-attitude.mjs';
const close=(a,b)=>assert(Math.abs(a-b)<1e-6,`${a} != ${b}`);
test('known independent axis rotations, quaternion double-cover and mounting wrap',()=>{
 const s=Math.sin(Math.PI/12),c=Math.cos(Math.PI/12);
 close(quaternionAttitude([c,s,0,0]).roll,30);
 close(quaternionAttitude([c,0,s,0]).pitch,30);
 close(quaternionAttitude([c,0,0,s]).yaw,30);
 for(const axis of ['roll','pitch','yaw'])close(quaternionAttitude([c,s,0,0])[axis],quaternionAttitude([-c,-s,0,0])[axis]);
 close(screenTiltFromAttitude(quaternionAttitude([Math.sin(Math.PI/36),-Math.cos(Math.PI/36),0,0]),180),10);
 assert.equal(screenTiltFromAttitude(quaternionAttitude([1,0,0,0]),null),null);
});
test('reject corrupt and non-unit quaternions; Euler singularity does not invent roll/yaw',()=>{
 for(const q of [[0,0,0,0],[1,1,1,1],[NaN,0,0,0],[1,0,0]])assert.equal(quaternionAttitude(q),null);
 const a=quaternionAttitude([Math.SQRT1_2,0,Math.SQRT1_2,0]);assert(a.nearSingularity);assert.equal(a.roll,null);assert.equal(a.yaw,null);assert.equal(screenTiltFromAttitude(a,180),null);
});

test('actual OM6 captures preserve joystick axis directions and independently observed screen signs',async()=>{
 const {readFileSync}=await import('node:fs');
 const {samples}=JSON.parse(readFileSync(new URL('./fixtures/om6-attitude.json',import.meta.url),'utf8'));
 const [before,left,right,up,down,screenRight,screenLeft]=samples.map(s=>quaternionAttitude(s.quaternion));
 assert(left.yaw<before.yaw-15);assert(right.yaw>left.yaw+20);
 assert(up.pitch>right.pitch+15);assert(down.pitch<up.pitch-20);
 assert(Math.abs(screenTiltFromAttitude(screenRight,180)-18.8894)<1.5);
 assert(Math.abs(screenTiltFromAttitude(screenLeft,180)-(-9.5985))<1.5);
});

test('telemetry emits independent OM6 tilt only with explicit mounting and expires on BLE loss',async()=>{
 const {GimbalTelemetry}=await import('./gimbal-telemetry.mjs');
 const {readFileSync}=await import('node:fs');
 const {samples}=JSON.parse(readFileSync(new URL('./fixtures/om6-attitude.json',import.meta.url),'utf8'));
 const b=Buffer.alloc(49);samples[5].quaternion.forEach((v,i)=>b.writeFloatLE(v,24+4*i));
 const packet={type:'telemetry-packet',set:4,command:5,sender:4,senderIndex:0,receiver:2,flags:0,seq:3,length:49,payload:b.toString('hex')};
 const model=new GimbalTelemetry(undefined,{screenRollOffsetDeg:180});model.consume(packet);
 assert(model.snapshot().fields.gimbalScreenTilt.value>15);
 assert.equal(model.snapshot().fields.screenTilt.value,null);
 model.consume({type:'exit'});assert(model.snapshot().fields.gimbalScreenTilt.stale);
 const unmounted=new GimbalTelemetry();unmounted.consume(packet);
 assert.equal(unmounted.snapshot().fields.gimbalScreenTilt.value,null);
 assert(unmounted.snapshot().fields.gimbalAttitude.value.roll<0);
});
