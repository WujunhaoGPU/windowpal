import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const executable = fileURLToPath(new URL('../tools/om6/run', import.meta.url));
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// One complete gesture owns one BLE connection and the probe's process lock.
// Timing and stop handling stay in Swift, independent of HTTP/Node event delivery.
export class OM6Actuator {
  constructor(device, log = () => {}, launch = spawn, gesture = 'tilt-30') {
    if (!uuid.test(device ?? '')) throw new Error('OM6_DEVICE must be a specific CoreBluetooth UUID');
    if (!['nod', 'tilt-30'].includes(gesture)) throw new Error('Unsupported OM 6 gesture');
    this.device = device;
    this.log = log;
    this.launch = launch;
    this.gesture = gesture;
    this.current = null;
    this.last = null;
  }

  status() {
    return { device: this.device, gesture: this.gesture, phase: this.current ? (this.current.cancelled ? 'stopping' : 'performing') : 'idle', last: this.last };
  }

  celebrate() {
    if (this.current) return false;
    const env = { ...process.env, CLANG_MODULE_CACHE_PATH: `${root}.build/ble-discovery-cache` };
    delete env.ROBOT_TOKEN;
    const trial = { cancelled: false, logFile: null, child: null };
    this.current = trial;
    let resolve;
    trial.done = new Promise(done => { resolve = done; });
    let finished = false;
    let deadline, force;
    const finish = (code, signal, error) => {
      if (finished) return;
      finished = true;
      clearTimeout(deadline);
      clearTimeout(force);
      this.last = {
        action: this.gesture, outcome: trial.cancelled ? 'cancelled' : code === 0 && !error ? 'acknowledged' : 'failed',
        code, signal, logFile: trial.logFile, endedAt: new Date().toISOString(),
        ...(error ? { error: error.message } : {}),
      };
      if (this.current === trial) this.current = null;
      this.log({ type: 'gimbal-result', ...this.last });
      resolve(this.last);
    };
    trial.cancel = reason => {
      if (trial.cancelled || finished) return;
      trial.cancelled = true;
      this.log({ type: 'gimbal-cancel', reason });
      trial.child?.kill('SIGTERM');
      // The Swift probe first attempts a zero-speed frame. A hung process is
      // reported as cancelled/unknown physical outcome, never a successful nod.
      force = setTimeout(() => trial.child?.kill('SIGKILL'), 4000);
    };
    try {
      trial.child = this.launch(executable, [this.gesture, this.device], { cwd: root, env, stdio: ['ignore', 'pipe', 'pipe'] });
      for (const stream of [trial.child.stdout, trial.child.stderr]) {
        const lines = createInterface({ input: stream });
        lines.on('line', line => {
          const path = line.match(/\blog (\/.*\.log)$/)?.[1];
          if (path) trial.logFile = path;
          this.log({ type: 'gimbal-log', message: line });
        });
      }
      trial.child.once('error', error => finish(null, null, error));
      trial.child.once('close', (code, signal) => finish(code, signal));
      deadline = setTimeout(() => trial.cancel('gesture deadline'), 45000);
      this.log({ type: 'gimbal-start', action: this.gesture, device: this.device });
      return true;
    } catch (error) {
      finish(null, null, error);
      return false;
    }
  }

  cancel(reason = 'cancelled') {
    const trial = this.current;
    if (!trial) return Promise.resolve();
    trial.cancel(reason);
    return trial.done;
  }

  close() { return this.cancel('Brain shutting down'); }
  wait() { return this.current?.done ?? Promise.resolve(this.last); }
}
