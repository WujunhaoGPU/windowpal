import assert from "node:assert/strict";
import test from "node:test";
import { once } from "node:events";
import { WebSocket } from "ws";
import { Robot } from "./behavior.mjs";
import { createBrain } from "./server.mjs";

test("following honors dead zone, axis signs and limits; stale observations stop motion", () => {
  const events = [];
  const robot = new Robot(event => events.push(event));
  robot.attach();
  robot.tick(0);
  robot.see({ type: "face", x: 0.1, y: 0.1 }, 0);
  robot.tick(100);
  assert.deepEqual(robot.pose, { yaw: 0, pitch: 0 });
  for (let t = 200; t <= 3000; t += 100) {
    robot.see({ type: "face", x: 1, y: 1 }, t);
    robot.tick(t);
  }
  assert.deepEqual(robot.pose, { yaw: 12, pitch: -8 });
  robot.see({ type: "face", x: -1, y: -1 }, 3000);
  robot.tick(3100);
  const previous = robot.pose;
  robot.tick(3650);
  assert.deepEqual(robot.pose, previous);
  assert.equal(events.at(-1).action, "stop");
  assert.equal(robot.see({ type: "face", x: null, y: 0 }, 3650), false);
  assert.equal(robot.see({ type: "face", x: 1.1, y: 0 }, 3650), false);
});

test("completion preempts following, nods once, then accepts fresh gaze", () => {
  const robot = new Robot();
  robot.attach();
  robot.tick(0);
  robot.setState("happy", 0);
  for (let t = 100; t <= 900; t += 100) {
    robot.see({ type: "face", x: 1, y: 0 }, t);
    robot.setState("happy", t);
    robot.tick(t);
    assert.equal(robot.pose.yaw, 0);
    if (t === 400) assert.equal(robot.pose.pitch, -3);
  }
  assert.equal(robot.pose.pitch, 0);
  robot.tick(1000);
  assert.ok(robot.pose.yaw > 0);
  robot.tick(3500);
  assert.equal(robot.state, "idle");
  robot.see({ type: "face", visible: false }, 3600);
  assert.equal(robot.target, null);
  robot.detach();
  assert.equal(robot.see({ type: "face", x: 1, y: 1 }, 3700), false);
});

test("approval looks toward a recent face; losing the phone cancels its gesture", () => {
  const robot = new Robot();
  robot.attach();
  robot.tick(0);
  robot.see({ type: "face", x: -1, y: -1 }, 0);
  robot.setState("attention", 50);
  robot.tick(100);
  assert.deepEqual(robot.pose, { yaw: -0.8, pitch: 0.8 });
  const previous = robot.pose;
  robot.detach();
  robot.tick(300);
  assert.deepEqual(robot.pose, previous);
  robot.attach();
  robot.tick(500);
  robot.tick(600);
  assert.deepEqual(robot.pose, previous);
});

test("WebSocket phone receives Codex states, reconnect snapshot and coordinate validation", async t => {
  const brain = createBrain("unit-token", () => {});
  brain.server.listen(0, "127.0.0.1");
  await once(brain.server, "listening");
  t.after(() => brain.close());
  const host = "127.0.0.1:" + brain.server.address().port;
  const headers = { authorization: "Bearer unit-token" };
  const post = (body, auth = headers) => fetch("http://" + host + "/event", {
    method: "POST", headers: auth, body: JSON.stringify(body),
  });
  assert.equal((await post({ state: "happy" }, {})).status, 401);
  assert.equal((await post({ state: "spin" })).status, 400);
  const connect = () => new WebSocket("ws://" + host + "/face", { headers });
  const first = connect();
  assert.deepEqual(JSON.parse((await once(first, "message"))[0]), { type: "state", state: "idle" });
  const change = once(first, "message");
  assert.equal((await post({ state: "working" })).status, 200);
  assert.equal(JSON.parse((await change)[0]).state, "working");
  const busy = connect();
  assert.match((await once(busy, "error"))[0].message, /409/);
  const disconnected = once(first, "close");
  first.close();
  await disconnected;
  const second = connect();
  assert.equal(JSON.parse((await once(second, "message"))[0]).state, "working");
  second.send(JSON.stringify({ type: "face", x: 0.3, y: -0.7 }));
  second.send(JSON.stringify({ type: "face", visible: false }));
  second.send(JSON.stringify({ type: "face", x: 2, y: 0 }));
  assert.equal((await once(second, "close"))[0], 1008);
  // Poll the server's close callback; client and server callbacks run independently.
  let status;
  for (let i = 0; i < 10; i++) {
    status = await (await fetch("http://" + host + "/status", { headers })).json();
    if (!status.faceConnected) break;
  }
  assert.equal(status.faceConnected, false);
});
