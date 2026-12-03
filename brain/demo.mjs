import { setTimeout as delay } from "node:timers/promises";
import { states } from "./behavior.mjs";
import { getToken, brainURL } from "./config.mjs";

async function main() {
  const headers = { authorization: "Bearer " + getToken(), "content-type": "application/json" };
  const sequence = process.argv.slice(2);
  if (!sequence.length) sequence.push("working", "attention", "working", "happy");
  if (!sequence.every(state => states.has(state))) throw new Error("States: " + [...states].join(", "));
  for (const [index, state] of sequence.entries()) {
    if (index) await delay(1600);
    const response = await fetch(new URL("/event", brainURL), {
      method: "POST", headers, body: JSON.stringify({ state }), signal: AbortSignal.timeout(3000),
    });
    if (!response.ok) throw new Error("Robot Brain HTTP " + response.status);
    const status = await response.json();
    console.log(`${state} · ${status.faceConnected ? "手机表情已连接" : "等待手机连接"} · ${status.adapter === "om6" ? "OM 6 " + status.motion.phase : "虚拟云台"}`);
  }
}

main().catch(error => {
  console.error("无法演示，请先启动 Robot Brain 并核对地址和配对码。", error.message);
  process.exitCode = 1;
});
