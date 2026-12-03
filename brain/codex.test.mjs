import assert from 'node:assert/strict';
import { execFile, spawnSync } from 'node:child_process';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import http from 'node:http';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const execute = promisify(execFile);
const bridge = fileURLToPath(new URL('./codex.mjs', import.meta.url));

// A stdio App Server fixture checks the actual JSON sent by the bridge.
const protocolFixture = `#!/usr/bin/env node
const assert = require('node:assert/strict');
const readline = require('node:readline');
const output = value => console.log(JSON.stringify(value));
const threadId = 'test-thread';
const turn = { id: 'test-turn' };
let initialized = false;
readline.createInterface({ input: process.stdin }).on('line', line => {
  const { id, method, params, result } = JSON.parse(line);
  switch (method) {
    case 'initialize':
      assert.equal(process.env.ROBOT_TOKEN, undefined);
      output({ id, result: { userAgent: 'fixture' } }); break;
    case 'initialized': initialized = true; break;
    case 'thread/start':
      assert(initialized); assert.equal(params.sandbox, 'read-only');
      output({ id, result: { thread: { id: threadId } } }); break;
    case 'turn/start':
      assert.equal(params.threadId, threadId);
      output({ id, result: { turn } });
      output({ method: 'turn/started', params: { threadId, turn } });
      output({ method: 'turn/completed', params: { threadId: 'wrong', turn: { ...turn, status: 'failed' } } });
      output({ method: 'item/agentMessage/delta', params: { threadId, turnId: turn.id, delta: 'Only for the terminal' } });
      if (process.env.FIXTURE_OUTCOME === 'disconnect') process.exit(0);
      output({ id: 101, method: 'item/commandExecution/requestApproval', params: { threadId, turnId: turn.id, command: 'private' } });
      break;
    case undefined:
      assert.equal(id, 101);
      assert.deepEqual(result, { decision: process.env.FIXTURE_ANSWER === 'yes' ? 'accept' : 'decline' });
      output({ method: 'turn/completed', params: { threadId, turn: { ...turn, status: process.env.FIXTURE_OUTCOME } } });
      break;
    default: throw new Error('unexpected client message');
  }
});`;

const withApproval = ['working', 'attention', 'working'];
for (const [outcome, expected, answer] of [
  ['completed', [...withApproval, 'happy'], 'yes'],
  ['completed', [...withApproval, 'happy'], 'no'],
  ['completed', ['working', 'attention', 'working', 'happy']],
  ['failed', ['working', 'attention', 'working', 'error']],
  ['interrupted', ['working', 'attention', 'working', 'error']],
  ['disconnect', ['working', 'error']]
]) {
  test(`managed turn: ${outcome}, ${answer ?? 'noninteractive'}`, async (t) => {
    if (answer && spawnSync('expect', ['-v']).status !== 0) {
      t.skip('TTY checks require expect');
      return;
    }
    const dir = await mkdtemp(path.join(tmpdir(), 'om6-codex-'));
    t.after(() => rm(dir, { recursive: true, force: true }));
    await writeFile(path.join(dir, 'codex'), protocolFixture, { mode: 0o700 });
    const events = [];
    const server = http.createServer(async (req, res) => {
      if (req.method === 'GET' && req.url === '/status') return res.writeHead(200).end('{}');
      let text = '';
      for await (const chunk of req) text += chunk;
      events.push([req.method, req.url, req.headers.authorization, JSON.parse(text)]);
      res.writeHead(204).end();
    });
    await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
    t.after(() => server.close());
    const options = { timeout: 8000, env: {
      ...process.env, PATH: dir + path.delimiter + process.env.PATH,
      ROBOT_TOKEN: 'local-test-token', BRAIN_URL: 'http://127.0.0.1:' + server.address().port,
      FIXTURE_OUTCOME: outcome, FIXTURE_ANSWER: answer ?? '', BRIDGE_PATH: bridge
    } };
    const terminalScript = `
      set timeout 4
      spawn -noecho node $env(BRIDGE_PATH) run "private prompt"
      expect {
        "yes*" { send "$env(FIXTURE_ANSWER)\\r" }
        timeout { exit 3 }
        eof { exit 4 }
      }
      expect eof
      exit [lindex [wait] 3]
    `;
    const running = answer ? execute('expect', ['-c', terminalScript], options) :
      execute(process.execPath, [bridge, 'run', 'private prompt'], options);
    if (outcome === 'completed') assert.match((await running).stdout, /Only for the terminal/);
    else await assert.rejects(running, { code: 1 });
    assert.deepEqual(events, expected.map(state => ['POST', '/event', 'Bearer local-test-token', { state }]));
  });
}
