// A single managed turn on a private App Server stdio connection.
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { brainURL, getToken } from './config.mjs';

const [mode, ...words] = process.argv.slice(2);
if (!['check', 'run'].includes(mode) || (mode === 'run') !== Boolean(words.join(' ').trim())) {
  console.error('用法：node brain/codex.mjs check | run "任务内容"');
  process.exit(64);
}

async function connectBrain() {
  const token = getToken();
  const url = new URL(brainURL);
  if (url.protocol !== 'http:' || !['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname)) {
    throw new Error('BRAIN_URL 需要指向本机 Robot Brain。');
  }
  let previous;
  const request = async (route, options = {}) => {
    const response = await fetch(new URL(route, url), {
      ...options, headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
      signal: AbortSignal.timeout(3000), redirect: 'error'
    });
    await response.body?.cancel();
    if (!response.ok) throw new Error(`Robot Brain 返回 HTTP ${response.status}。`);
  };
  await request('/status');
  return async (state) => {
    if (state === previous) return;
    await request('/event', { method: 'POST', body: JSON.stringify({ state }) });
    previous = state;
  };
}

function decline(method) {
  switch (method) {
    case 'item/commandExecution/requestApproval':
    case 'item/fileChange/requestApproval':
      return { decision: 'decline' };
    case 'item/permissions/requestApproval':
      return { permissions: {}, scope: 'turn' };
    case 'execCommandApproval':
    case 'applyPatchApproval':
      return { decision: 'abort' };
    case 'mcpServer/elicitation/request':
      return { action: 'decline' };
    case 'item/tool/requestUserInput':
      return { answers: {} };
  }
}

function askOnce(params, signal) {
  const show = (value) => JSON.stringify(value ?? null).replace(
    /[\u007f-\u009f\u202a-\u202e\u2066-\u2069]/gu,
    char => '\\u' + char.charCodeAt(0).toString(16).padStart(4, '0')
  );
  console.error(`\nCodex 请求执行命令\n  命令  ${show(params.command)}\n  目录  ${show(params.cwd)}\n  理由  ${show(params.reason)}`);
  if (params.environmentId) console.error(`  环境  ${show(params.environmentId)}`);
  if (params.networkApprovalContext) console.error(`  网络  ${show(params.networkApprovalContext)}`);
  const terminal = createInterface({ input: process.stdin, output: process.stderr, terminal: true });
  return new Promise(resolve => {
    const close = () => terminal.close();
    terminal.once('close', () => {
      signal.removeEventListener('abort', close);
      resolve(false);
    });
    terminal.once('SIGINT', close);
    signal.addEventListener('abort', close, { once: true });
    if (signal.aborted) return close();
    terminal.question('仅本次允许？输入 yes 确认，回车拒绝：', answer => {
      resolve(answer.trim() === 'yes');
      close();
    });
  });
}

async function run() {
  const report = await connectBrain();
  const env = { ...process.env };
  delete env.ROBOT_TOKEN;
  delete env.BRAIN_URL;
  const child = spawn('codex', ['app-server', '--listen', 'stdio://'], {
    env, stdio: ['pipe', 'pipe', 'ignore']
  });
  const lines = createInterface({ input: child.stdout, crlfDelay: Infinity });
  const terminalWait = new AbortController();
  child.once('exit', () => terminalWait.abort());
  let fault;
  function stop() {
    terminalWait.abort();
    child.kill('SIGTERM');
    const forceKill = setTimeout(() => child.kill('SIGKILL'), 1500);
    forceKill.unref();
  }
  function abort(message) {
    fault ??= new Error(message);
    stop();
  }
  child.once('error', () => abort('无法启动 codex app-server，请检查 codex 命令。'));
  child.stdin.on('error', () => abort('App Server 的输入连接已关闭。'));
  const onSignal = () => abort('用户中断任务。');
  process.on('SIGINT', onSignal);
  process.on('SIGTERM', onSignal);
  const startupTimer = setTimeout(() => abort('App Server 启动超时。'), 30000);
  const send = (message) => child.stdin.write(JSON.stringify(message) + '\n');
  let threadId;
  let turnId;
  let turnRequested = false;
  try {
    send({ id: 1, method: 'initialize', params: {
      clientInfo: { name: 'om6_robot', version: '0.1.0' }, capabilities: {}
    } });
    for await (const line of lines) {
      if (fault) throw fault;
      const message = JSON.parse(line);
      const { id, method, params, result } = message;
      if (method && id != null) {
        let reply = decline(method);
        if (reply) {
          const ours = turnRequested && params?.threadId === threadId && (!turnId || params.turnId === turnId);
          if (ours) await report('attention');
          if (ours && method === 'item/commandExecution/requestApproval' &&
              (params.kind ?? 'command') === 'command' && typeof params.command === 'string' &&
              params.command.trim() && process.stdin.isTTY && process.stderr.isTTY) {
            if (await askOnce(params, terminalWait.signal)) reply = { decision: 'accept' };
          }
          send({ id, result: reply });
          console.error(reply.decision === 'accept' ? '已允许本次命令。' : '审批或输入请求已拒绝／留空。');
          if (ours) await report('working');
        } else {
          send({ id, error: { code: -32601, message: 'Unsupported client request' } });
        }
      } else if (method) {
        if (!turnRequested || params?.threadId !== threadId) continue;
        const notifiedTurnId = params.turn?.id ?? params.turnId;
        if (turnId && notifiedTurnId !== turnId) continue;
        if (method === 'turn/started') {
          turnId = params.turn.id;
          await report('working');
        } else if (method === 'item/agentMessage/delta') {
          process.stdout.write(params.delta);
        } else if (method === 'turn/completed') {
          process.stdout.write('\n');
          if (params.turn.status !== 'completed') throw new Error(`Codex 回合已结束（${params.turn.status}）。`);
          await report('happy');
          return;
        }
      } else if (message.error) {
        throw new Error(`App Server 请求 ${id} 失败（错误码 ${message.error.code}）。`);
      } else if (id === 1) {
        if (!result?.userAgent) throw new Error('App Server 握手返回不完整。');
        send({ method: 'initialized' });
        if (mode === 'check') {
          send({ id: 4, method: 'thread/loaded/list', params: { limit: 1 } });
          continue;
        }
        send({ id: 2, method: 'thread/start', params: {
          cwd: process.cwd(), sandbox: 'read-only', approvalPolicy: 'on-request'
        } });
      } else if (id === 2) {
        threadId = result.thread.id;
        turnRequested = true;
        send({ id: 3, method: 'turn/start', params: {
          threadId, input: [{ type: 'text', text: words.join(' ') }]
        } });
      } else if (id === 3) {
        turnId = result.turn.id;
        clearTimeout(startupTimer);
        await report('working');
      } else if (id === 4 && mode === 'check') {
        if (!Array.isArray(result?.data)) throw new Error('App Server 探测响应不完整。');
        console.log('Robot Brain 鉴权通过；已完成本机 Codex App Server 握手及 thread/loaded/list 往返请求。');
        return;
      }
    }
    throw fault || new Error('App Server 在完成前关闭了连接。');
  } catch (error) {
    if (turnRequested) {
      try { await report('error'); } catch { /* Preserve the original error. */ }
    }
    throw error;
  } finally {
    clearTimeout(startupTimer);
    process.off('SIGINT', onSignal);
    process.off('SIGTERM', onSignal);
    lines.close();
    child.stdin.end();
    stop();
  }
}

run().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
