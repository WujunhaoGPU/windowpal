// Run the installed Codex CLI through a complete offline turn using fixed Responses events.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import WebSocket from 'ws';
import { createBrain } from '../brain/server.mjs';

const token = randomBytes(24).toString('hex');
const stateEvents = [];
const robot = createBrain(token, line => {
  const event = JSON.parse(line);
  if (event.type === 'state') stateEvents.push(event.state);
});
const reply = 'LOCAL-PROTOCOL-OK';
const item = { id: 'msg_local', type: 'message', role: 'assistant', status: 'completed',
  content: [{ type: 'output_text', text: reply, annotations: [] }] };
const response = { id: 'resp_local', object: 'response', created_at: 1, model: 'gpt-5.2' };
let requests = 0;
const provider = createServer(async (req, res) => {
  if (req.method !== 'POST' || req.url !== '/v1/responses') return res.writeHead(404).end();
  for await (const _chunk of req) { /* Discard prompt and system context. */ }
  requests++;
  res.writeHead(200, { 'content-type': 'text/event-stream' });
  const events = [
    { type: 'response.created', response: { ...response, status: 'in_progress', output: [] } },
    { type: 'response.output_item.added', item: { ...item, status: 'in_progress', content: [] } },
    { type: 'response.content_part.added', part: { ...item.content[0], text: '' } },
    { type: 'response.output_text.delta', delta: reply },
    { type: 'response.output_text.done', text: reply },
    { type: 'response.output_item.done', item },
    { type: 'response.completed', response: { ...response, status: 'completed', output: [item] } }
  ];
  events.forEach((event, sequence_number) => {
    res.write('data: ' + JSON.stringify({ sequence_number, item_id: item.id,
      output_index: 0, content_index: 0, ...event }) + '\n\n');
  });
  res.end();
});

const codeHome = await mkdtemp(join(tmpdir(), 'om6-loopback-'));
const listen = server => new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
let face;
try {
  await Promise.all([listen(provider), listen(robot.server)]);
  face = new WebSocket('ws://127.0.0.1:' + robot.server.address().port + '/face', {
    headers: { Authorization: 'Bearer ' + token }
  });
  const received = [];
  face.on('message', bytes => received.push(JSON.parse(bytes.toString())));
  await once(face, 'open');
  await writeFile(join(codeHome, 'config.toml'), `
model = "gpt-5.2"
model_provider = "loopback"
check_for_update_on_startup = false
web_search = "disabled"
[analytics]
enabled = false
[model_providers.loopback]
name = "OM6 local protocol check"
base_url = "http://127.0.0.1:${provider.address().port}/v1"
env_key = "OM6_FIXTURE_API_KEY"
wire_api = "responses"
supports_websockets = false
request_max_retries = 0
stream_max_retries = 0
stream_idle_timeout_ms = 5000
`);
  const bridge = fileURLToPath(new URL('../brain/codex.mjs', import.meta.url));
  const { stdout } = await promisify(execFile)(process.execPath, [bridge, 'run', 'Run the local protocol check.'], {
    timeout: 45000, cwd: codeHome, env: { ...process.env, CODEX_HOME: codeHome,
      OM6_FIXTURE_API_KEY: 'local-only', ROBOT_TOKEN: token,
      BRAIN_URL: 'http://127.0.0.1:' + robot.server.address().port }
  });
  assert.equal(requests, 1);
  assert.equal(stdout.trim(), reply);
  assert.deepEqual(stateEvents, ['working', 'happy']);
  // Brain writes to the socket before it acknowledges the local HTTP event.
  while (received.at(-1)?.state !== 'happy') {
    await once(face, 'message', { signal: AbortSignal.timeout(3000) });
  }
  assert.deepEqual(received, ['idle', 'working', 'happy'].map(state => ({ type: 'state', state })));
  console.log('本机 Responses 固定回包 1 次。真实 App Server 完成一轮任务，Brain 及表情 WebSocket 收到 working → happy。');
} finally {
  face?.terminate();
  await robot.close();
  await new Promise(resolve => provider.close(resolve));
  await rm(codeHome, { recursive: true, force: true });
}
