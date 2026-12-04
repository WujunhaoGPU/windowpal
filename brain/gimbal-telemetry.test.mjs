import test from 'node:test';
import assert from 'node:assert/strict';
import {GimbalTelemetry} from './gimbal-telemetry.mjs';
const packet=extra=>({type:'telemetry-packet',set:4,command:2,sender:4,senderIndex:0,receiver:2,flags:128,seq:7,length:6,payload:'6400ceff1e00',query:'position',...extra});
test('position candidate is distinct from phone pose, rejects ACKs, and expires',()=>{
  let now=100;const t=new GimbalTelemetry(()=>now);
  t.consume(packet({length:2,payload:'0000'}));assert.equal(t.snapshot().fields.position.quality,'unknown');
  t.consume(packet());assert.deepEqual(t.snapshot().fields.position.value,{yaw:10,roll:-5,pitch:3});
  assert.equal(t.snapshot().fields.position.quality,'candidate');
  now+=3001;assert(t.snapshot().fields.position.stale);
  t.consume({type:'exit'});assert.equal(t.snapshot().connected,false);
});
test('temperature replies remain unknown units; missing data never means cool or healthy',()=>{
  const t=new GimbalTelemetry();
  assert.equal(t.snapshot().fields.temperature.value,null);
  t.consume(packet({command:69,query:'temperature',length:2,payload:'0000'}));
  assert.equal(t.snapshot().queries.temperature.state,'responded');
  assert.equal(t.snapshot().fields.temperature.value,null);
  assert.equal(t.snapshot().fields.temperature.quality,'unparsed');
  assert.equal(t.snapshot().thermalProtection.available,false);
  assert.equal(t.snapshot().fields.motorLoad.value,null);
});

test('standard battery data takes precedence over an unverified DUML candidate',()=>{
  const t=new GimbalTelemetry();t.consume({type:'telemetry-battery',percent:64});
  t.consume(packet({set:5,command:6,query:'battery',length:1,payload:'00'}));
  assert.equal(t.snapshot().fields.battery.value,64);
  assert.equal(t.snapshot().fields.battery.quality,'measured');
});
test('uncorrelated replies, wrong senders, invalid payloads do not create measurements; retention bounded',()=>{
  for(const change of [{query:undefined},{sender:7},{senderIndex:1},{payload:'zz'},{length:2},{receiver:7}]){
    const t=new GimbalTelemetry();t.consume(packet(change));assert.equal(t.snapshot().fields.position.value,null);
  }
  const t=new GimbalTelemetry();for(let i=0;i<1000;i++)t.consume(packet({command:87,query:undefined}));
  assert.equal(t.snapshot(true).packets.length,256);assert.equal(t.snapshot().counts.stick,1000);
  t.consume({type:'telemetry-query',name:'temperature',state:'unanswered'});
  assert.equal(t.snapshot().queries.temperature.state,'unanswered');
});
