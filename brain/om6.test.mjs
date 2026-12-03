import assert from 'node:assert/strict';
import test from 'node:test';
import { EventEmitter, once } from 'node:events';
import { PassThrough } from 'node:stream';
import { setTimeout as delay } from 'node:timers/promises';
import { WebSocket } from 'ws';
import { OM6Actuator } from './om6.mjs';
import { createBrain } from './server.mjs';

const device = '00000000-0000-4000-8000-000000000001';
function fakeProcess() {
  const child = new EventEmitter();
  child.stdout = new PassThrough();
  child.stderr = new PassThrough();
  child.signals = [];
  child.kill = signal => { child.signals.push(signal); return true; };
  child.complete = (code = 0) => {
    child.stdout.end(); child.stderr.end(); child.emit('close', code, null);
  };
  return child;
}

test('one nod owns one subprocess; duplicate calls do not queue more motion', () => {
  const child = fakeProcess();
  const calls = [];
  const actuator = new OM6Actuator(device, () => {}, (...args) => { calls.push(args); return child; });
  assert.equal(actuator.celebrate(), true);
  assert.equal(actuator.celebrate(), false);
  assert.equal(calls.length, 1);
  assert.deepEqual(calls[0][1], ['tilt-30', device]);
  assert.equal(calls[0][2].env.ROBOT_TOKEN, undefined);
  assert.equal(actuator.status().phase, 'performing');
  child.stdout.write('2026-12-03T04:00:00Z log /tmp/nod.log\n');
  child.complete();
  assert.equal(actuator.status().phase, 'idle');
  assert.equal(actuator.status().last.outcome, 'acknowledged');
  assert.equal(actuator.status().last.logFile, '/tmp/nod.log');
});

test('disconnect cancellation interrupts the existing probe and cannot report a completed nod', async () => {
  const child = fakeProcess();
  const actuator = new OM6Actuator(device, () => {}, () => child);
  actuator.celebrate();
  const done = actuator.cancel('phone disconnected');
  actuator.cancel('repeat');
  assert.deepEqual(child.signals, ['SIGTERM']);
  assert.equal(actuator.celebrate(), false);
  child.complete();
  await done;
  assert.equal(actuator.status().last.outcome, 'cancelled');
});

test('invalid targets and process failures never become successful motion', () => {
  assert.throws(() => new OM6Actuator('all'), /UUID/);
  const child = fakeProcess();
  const actuator = new OM6Actuator(device, () => {}, () => child);
  actuator.celebrate();
  child.emit('error', new Error('probe failed'));
  assert.equal(actuator.status().last.outcome, 'failed');
  assert.equal(actuator.status().phase, 'idle');
  child.complete(0);
  assert.equal(actuator.status().last.outcome, 'failed');
});

test('task completion reaches phone and invokes a single real adapter nod, never virtual follow samples', async t => {
  const actions = [];
  const actuator = {
    celebrate: () => actions.push('nod'),
    cancel: reason => actions.push(`cancel:${reason}`),
    status: () => ({ phase: 'idle' }),
    close: () => actions.push('close'),
  };
  const brain = createBrain('unit-token', () => {}, { actuator });
  brain.server.listen(0, '127.0.0.1');
  await once(brain.server, 'listening');
  t.after(() => brain.close());
  const base = `http://127.0.0.1:${brain.server.address().port}`;
  const headers = { authorization: 'Bearer unit-token' };
  const post = state => fetch(`${base}/event`, { method: 'POST', headers, body: JSON.stringify({ state }) });
  await post('happy');
  assert.equal(actions.includes('nod'), false, 'no phone means no physical gesture');
  const phone = new WebSocket(base.replace('http:', 'ws:') + '/face', { headers });
  await once(phone, 'message');
  assert.equal(actions.includes('nod'), false, 'reconnect does not replay an old completion');
  let next = once(phone, 'message');
  await post('working');
  assert.equal(JSON.parse((await next)[0]).state, 'working');
  next = once(phone, 'message');
  const response = await post('happy');
  const status = await response.json();
  assert.equal(JSON.parse((await next)[0]).state, 'happy');
  assert.equal(status.adapter, 'om6');
  assert.equal('yaw' in status, false, 'planned simulator angles must not be labeled as physical telemetry');
  await post('happy');
  phone.send(JSON.stringify({ type: 'face', x: 1, y: 1 }));
  assert.equal(actions.filter(a => a === 'nod').length, 1);
  const closed = once(phone, 'close');
  phone.close();
  await closed;
  for (let i = 0; i < 20; i++) {
    const snapshot = await (await fetch(`${base}/status`, { headers })).json();
    if (!snapshot.faceConnected) break;
  }
  assert.ok(actions.includes('cancel:phone disconnected'));
});

test('automatic idle waits for a slow nod; a subsequent task still cancels it', async t => {
  let finish;
  const done = new Promise(resolve => { finish = resolve; });
  const actions = [];
  const actuator = {
    celebrate: () => { actions.push('nod'); return true; },
    wait: () => done,
    cancel: reason => actions.push(`cancel:${reason}`),
    status: () => ({ phase: 'nodding' }), close: () => {},
  };
  const brain = createBrain('unit-token', () => {}, { actuator });
  brain.server.listen(0, '127.0.0.1');
  await once(brain.server, 'listening');
  t.after(() => brain.close());
  const base = `http://127.0.0.1:${brain.server.address().port}`;
  const headers = { authorization: 'Bearer unit-token' };
  const post = state => fetch(`${base}/event`, { method: 'POST', headers, body: JSON.stringify({ state }) });
  const phone = new WebSocket(base.replace('http:', 'ws:') + '/face', { headers });
  await once(phone, 'message');
  await post('happy');
  await delay(3650);
  const status = await (await fetch(`${base}/status`, { headers })).json();
  assert.equal(status.state, 'happy');
  assert.deepEqual(actions, ['nod']);
  await post('working');
  assert.ok(actions.includes('cancel:task state changed'));
  finish();
  await delay(150);
  assert.equal((await (await fetch(`${base}/status`, { headers })).json()).state, 'working');
  phone.terminate();
});

test('a newer completion waits for the cancelled gesture to exit and runs once', async t => {
  const children = [];
  const actuator = new OM6Actuator(device, () => {}, () => {
    const child = fakeProcess(); children.push(child); return child;
  });
  const brain = createBrain('unit-token', () => {}, { actuator });
  brain.server.listen(0, '127.0.0.1');
  await once(brain.server, 'listening');
  t.after(async () => { children.forEach(child => child.complete(130)); await brain.close(); });
  const base = `http://127.0.0.1:${brain.server.address().port}`;
  const headers = { authorization: 'Bearer unit-token' };
  const post = state => fetch(`${base}/event`, { method: 'POST', headers, body: JSON.stringify({ state }) });
  const phone = new WebSocket(base.replace('http:', 'ws:') + '/face', { headers });
  await once(phone, 'message');
  await post('happy');
  await post('working');
  assert.deepEqual(children[0].signals, ['SIGTERM']);
  await post('happy');
  await post('happy');
  assert.equal(children.length, 1);
  children[0].complete(130);
  await delay(10);
  assert.equal(children.length, 2);
  assert.equal(actuator.status().phase, 'performing');
  const closed = once(phone, 'close');
  phone.close(); await closed;
  for (let i = 0; i < 20 && !children[1].signals.length; i++) await delay(5);
  assert.deepEqual(children[1].signals, ['SIGTERM']);
  children[1].complete(130);
});
