import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter, once} from 'node:events';
import {PassThrough} from 'node:stream';
import {WebSocket} from 'ws';
import {createPerformanceServer} from './performance.mjs';
import {catalog} from './performance-catalog.mjs';

// Exercise the real HTTP/WebSocket adapter with a pipe transport. Never spawn BLE.
test('authenticated HTTP/phone requests share one lease and reject malformed or stale input', async t => {
  const driver = Object.assign(new EventEmitter(), {
    stdin: new PassThrough(), stdout: new PassThrough(), stderr: new PassThrough(), exitCode: null
  });
  const commands = [];
  driver.stdin.on('data', bytes => {
    for (const line of bytes.toString().trim().split('\n')) commands.push(JSON.parse(line));
  });
  const app = createPerformanceServer({token:'isolated-test', driver});
  app.server.listen(0,'127.0.0.1'); await once(app.server,'listening');
  t.after(() => app.close());
  const base = `http://127.0.0.1:${app.server.address().port}`;
  const headers = {Authorization:'Bearer isolated-test'};
  assert.equal((await fetch(base+'/status')).status,401);
  assert.equal((await fetch(base+'/play/%ZZ',{method:'POST',headers})).status,400);
  assert.equal((await fetch(base+'/actions',{headers})).status,200);
  assert.equal((await fetch(base+'/telemetry')).status,401);
  driver.stdout.write(JSON.stringify({type:'telemetry-battery',percent:64})+'\n');
  const telemetry=await(await fetch(base+'/telemetry',{headers})).json();
  assert.equal(telemetry.fields.battery.value,64);
  assert.equal(telemetry.fields.battery.source,'GATT 180F/2A19');
  assert.equal(telemetry.fields.temperature.value,null);
  assert.equal((await fetch(base+'/play/%invalid',{method:'POST',headers})).status,400);
  driver.stdout.write(JSON.stringify({type:'stopped',id:''})+'\n');
  const phone = new WebSocket(base.replace('http:','ws:')+'/face',{headers});
  const hello = once(phone,'message'); await once(phone,'open');
  assert.equal(JSON.parse((await hello)[0]).revision,catalog.revision);
  t.after(() => phone.terminate());
  assert.equal((await fetch(base+'/play/%ZZ',{method:'POST',headers})).status,400);
  const events = [];
  phone.on('message',bytes=>events.push(JSON.parse(bytes)));
  let seq=0;
  const pose = (id='') => ({type:'pose',id,seq:++seq,time:performance.now()/1000,
    sampleTime:performance.now()/1000-0.001,revision:catalog.revision,roll:0,pitch:0,
    progress:0,targetRoll:0,targetPitch:0,renderAge:0,flat:false,activity:'idle',state:'idle'});
  phone.send(JSON.stringify({...pose(),gravity:{x:1,y:0,z:0},orientation:'landscapeLeft'}));
  await new Promise(resolve=>setTimeout(resolve,20));
  const tilt=await(await fetch(base+'/telemetry',{headers})).json();
  assert.equal(tilt.fields.screenTilt.value,0);
  assert.equal(tilt.fields.screenTilt.stale,false);
  phone.send(JSON.stringify({type:'request',action:'water',requestID:'request-1'}));
  await new Promise(resolve=>setTimeout(resolve,60));
  assert(events.some(e=>e.op==='request-result'&&e.accepted));
  const prepared = events.find(e=>e.op==='prepare'); assert(prepared);
  phone.send(JSON.stringify(pose(prepared.id)));
  await new Promise(resolve=>setTimeout(resolve,60));
  assert(commands.some(c=>c.op==='arm'&&c.id===prepared.id));
  phone.send(JSON.stringify({type:'request',action:'water',requestID:'request-1'}));
  await new Promise(resolve=>setTimeout(resolve,30));
  assert(events.some(e=>e.op==='request-result'&&e.reason==='duplicate request'));
  phone.send(JSON.stringify({type:'cancel',id:'old-id'}));
  await new Promise(resolve=>setTimeout(resolve,30));
  assert.equal(app.director.phase,'arming');
  const stopped = await fetch(base+'/stop',{method:'POST',headers}); assert.equal(stopped.status,200);
  assert.equal(app.director.phase,'stopping');
  driver.stdout.write(JSON.stringify({type:'stopped',id:'old-id'})+'\n');
  assert.equal(app.director.phase,'stopping');
  driver.stdout.write(JSON.stringify({type:'stopped',id:prepared.id})+'\n');
  assert.equal(app.director.phase,'idle');
  phone.send(JSON.stringify({...pose(),revision:'wrong'}));
  await new Promise(resolve=>setTimeout(resolve,30));
  assert.equal(app.director.last.reason,'phone catalog mismatch');
});
