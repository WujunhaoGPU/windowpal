import test from 'node:test';
import assert from 'node:assert/strict';
import {decodeOM6Push} from './om6-push-decoder.mjs';
import {GimbalTelemetry} from './gimbal-telemetry.mjs';
const battery={type:'telemetry-packet',set:5,command:6,sender:7,senderIndex:1,receiver:2,flags:64,seq:1,length:40,payload:'4a34200000000000000000000000000035103e10000000000000000000000000b90b000000000000'};
test('captured OM6 battery layout separates candidate battery temperature from unknown motor temperature',()=>{
 const t=new GimbalTelemetry();t.consume(battery);const f=t.snapshot().fields;
 assert.equal(f.batteryTemperature.value,26.95);assert.equal(f.batteryTemperature.quality,'candidate');
 assert.equal(f.batteryVoltage.value,8244);assert.deepEqual(f.batteryCellVoltages.value,[4149,4158]);
 assert.equal(f.batteryRawPercent.value,74);assert.equal(f.temperature.value,null);assert.equal(f.motorCurrent.value,null);
 assert.equal(t.snapshot().thermalProtection.available,false);
 for(const change of [{senderIndex:0},{flags:128},{length:39},{payload:'00'.repeat(40)}])assert.deepEqual(decodeOM6Push({...battery,...change}),{});
});
test('captured manual joystick axes and centering, without interpreting ACK as input',()=>{
 const p={...battery,set:4,command:87,length:8,payload:'6cfd000001000000'};
 assert.deepEqual(decodeOM6Push(p).stick.value,{horizontal:-660,vertical:0,active:true});
 assert.equal(decodeOM6Push({...p,payload:'0000000001000000'}).stick.value.active,false);
 assert.deepEqual(decodeOM6Push({...p,length:1,payload:'00',flags:128}),{});
});
test('quaternion requires full observed shape and unit norm; no inferred screen coordinates',()=>{
 const p={...battery,set:4,command:5,sender:4,senderIndex:0,flags:0,length:49,payload:'04070000000084009fff000188c041007ed30000d300cc03743b183ff04817bfb817c3bec796c73e000000000100000000'};
 const out=decodeOM6Push(p);assert(Math.abs(out.gimbalQuaternion.value.norm-1)<1e-5);assert.equal(out.gimbalQuaternion.value.order,'wxyz');
 assert.deepEqual(out.gimbalEuler.value,{pitch:179.6,roll:0,yaw:0});
 const b=Buffer.from(p.payload,'hex');b.writeFloatLE(NaN,24);assert.equal(decodeOM6Push({...p,payload:b.toString('hex')}).gimbalQuaternion,undefined);
});
test('screen gravity is independent of BLE and per-action zero, stale on phone disconnect and face-up unobservable',()=>{
 let now=0;const t=new GimbalTelemetry(()=>now);
 t.consumePhone({gravity:{x:1,y:0,z:0},orientation:'landscapeLeft'});
 assert.equal(t.snapshot().fields.screenTilt.value,0);assert.equal(t.snapshot().fields.screenTilt.stale,false);
 t.consume({type:'exit'});assert.equal(t.snapshot().fields.screenTilt.stale,false);
 now=501;assert.equal(t.snapshot().fields.screenTilt.stale,true);
 t.consumePhone({gravity:{x:-Math.cos(.2),y:-Math.sin(.2),z:0},orientation:'landscapeRight'});
 assert(Math.abs(t.snapshot().fields.screenTilt.value-.2*180/Math.PI)<1e-8);
 t.phoneState(false);assert(t.snapshot().fields.screenTilt.stale);
 t.consumePhone({gravity:{x:0,y:0,z:1},orientation:'landscapeLeft'});assert.equal(t.snapshot().fields.screenTilt.value,null);
});
