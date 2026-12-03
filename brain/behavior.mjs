// Coordinates arrive in screen space (right/down). The virtual gimbal uses right/up.
export const states = new Set(["idle", "working", "happy", "attention", "error"]);
const clamp = (value, limit) => Math.min(limit, Math.max(-limit, value));
const round = (value) => Math.round(value * 100) / 100;

export class Robot {
  constructor(emit = () => {}) {
    this.emit = emit;
    this.state = "idle";
    this.pose = { yaw: 0, pitch: 0 };
    this.faceConnected = false;
    this.target = null;
    this.gesture = null;
    this.moving = false;
    this.lastTick = null;
    this.happyUntil = null;
  }

  status() {
    return { state: this.state, faceConnected: this.faceConnected, adapter: "simulator", ...this.pose };
  }

  attach() {
    this.detach();
    this.faceConnected = true;
  }

  detach() {
    this.faceConnected = false;
    this.target = null;
    this.gesture = null;
    this.lastTick = null;
    this.stop();
  }

  stop() {
    if (this.moving) this.emit({ type: "motion", action: "stop", ...this.pose });
    this.moving = false;
  }

  setState(state, now) {
    if (!states.has(state)) throw new Error("Unknown robot state");
    if (state === this.state) return;
    this.gesture = null;
    this.stop();
    this.state = state;
    this.happyUntil = state === "happy" ? now + 3500 : null;
    this.emit({ type: "state", state });
    if (!this.faceConnected) return;

    const { yaw, pitch } = this.pose;
    let apex;
    if (state === "happy") apex = { yaw, pitch: pitch - 3 };
    if (state === "error") apex = { yaw: yaw + 2, pitch };
    if (state === "attention" && this.target && now - this.target.time < 650) {
      apex = { yaw: yaw + this.target.x * 4, pitch: pitch - this.target.y * 3 };
    }
    if (apex) this.gesture = { start: now, base: this.pose, apex, state };
  }

  see(message, now) {
    if (message?.type !== "face" || !this.faceConnected) return false;
    if (message.visible === false) {
      this.target = null;
      if (!this.gesture) this.stop();
      return true;
    }
    const { x, y } = message;
    if (![x, y].every(v => Number.isFinite(v) && Math.abs(v) <= 1)) return false;
    this.target = { x, y, time: now };
    return true;
  }

  tick(now) {
    const seconds = this.lastTick === null ? 0 : Math.max(0, Math.min((now - this.lastTick) / 1000, 0.15));
    this.lastTick = now;
    if (this.happyUntil !== null && now >= this.happyUntil) this.setState("idle", now);
    if (!this.faceConnected || !seconds) return;

    if (this.gesture) {
      const { start, base, apex, state } = this.gesture;
      const elapsed = now - start;
      if (elapsed < 1000) {
        const target = elapsed < 500 || state === "attention" ? apex : base;
        this.approach(target, seconds * 8, state);
        return;
      }
      this.gesture = null;
      this.stop();
    }

    if (!this.target || now - this.target.time >= 650) {
      this.stop();
      return;
    }
    const speed = (v) => Math.abs(v) < 0.15 ? 0 : v * 6;
    this.approach({
      yaw: this.pose.yaw + speed(this.target.x) * seconds,
      pitch: this.pose.pitch - speed(this.target.y) * seconds,
    }, seconds * 6, "follow");
  }

  approach(target, step, cause) {
    const advance = (axis, limit) =>
      round(clamp(this.pose[axis] + clamp(target[axis] - this.pose[axis], step), limit));
    const yaw = advance("yaw", 12);
    const pitch = advance("pitch", 8);
    if (yaw === this.pose.yaw && pitch === this.pose.pitch) return this.stop();
    this.pose = { yaw, pitch };
    this.moving = true;
    this.emit({ type: "motion", action: cause, ...this.pose });
  }
}
