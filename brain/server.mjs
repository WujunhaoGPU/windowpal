import { createServer } from "node:http";
import { timingSafeEqual } from "node:crypto";
import { pathToFileURL } from "node:url";
import { WebSocket, WebSocketServer } from "ws";
import { Robot, states } from "./behavior.mjs";
import { defaultPort, getToken, tokenPath } from "./config.mjs";
import { OM6Actuator } from "./om6.mjs";

export function createBrain(token, log = console.log, { actuator } = {}) {
  if (!token) throw new Error("A robot token is required");
  const credential = Buffer.from("Bearer " + token);
  const authorized = (req) => {
    const value = Buffer.from(req.headers.authorization || "");
    return value.length === credential.length && timingSafeEqual(value, credential);
  };
  const local = (req) => ["127.0.0.1", "::1", "::ffff:127.0.0.1"].includes(req.socket.remoteAddress);
  const ws = new WebSocketServer({ noServer: true, maxPayload: 1024 });
  let phone;
  let lastPong = 0;
  let stateRevision = 0;
  const robot = new Robot(event => {
    if (event.type === "motion" && actuator) return; // Virtual follow poses are not physical telemetry.
    log(JSON.stringify({ ...event, adapter: actuator ? "om6" : "simulator" }));
    if (event.type === "state" && phone?.readyState === WebSocket.OPEN) phone.send(JSON.stringify(event));
    if (event.type === "state" && actuator) {
      const revision = ++stateRevision;
      if (event.state === "happy" && robot.faceConnected && phone?.readyState === WebSocket.OPEN) {
        const startedAt = performance.now();
        const recipient = phone;
        if (actuator.wait) {
          // Connecting can exceed the face's 3.5 s display time. Finish the
          // gesture before its automatic idle transition, unless a new task intervenes.
          robot.happyUntil = null;
          void (async () => {
            try {
              if (!actuator.celebrate()) {
                log(JSON.stringify({ type: "gimbal-wait", reason: "previous gesture stopping" }));
                await actuator.wait();
                if (stateRevision !== revision || robot.state !== "happy" || phone !== recipient ||
                    recipient.readyState !== WebSocket.OPEN) return;
                if (!actuator.celebrate()) throw new Error("OM 6 remained busy after the previous gesture ended");
              }
              await actuator.wait();
            } catch (error) {
              log(JSON.stringify({ type: "gimbal-error", message: error.message }));
            } finally {
              if (stateRevision === revision && robot.state === "happy") {
                robot.happyUntil = Math.max(performance.now(), startedAt + 3500);
              }
            }
          })();
        } else actuator.celebrate();
      } else void actuator.cancel("task state changed");
    }
  });
  const status = () => {
    const { yaw, pitch, ...state } = robot.status();
    return actuator ? { ...state, adapter: "om6", motion: actuator.status() } : { ...state, yaw, pitch };
  };
  const server = createServer({ requestTimeout: 5000, headersTimeout: 5000 }, async (req, res) => {
    const reply = (code, data) => {
      res.writeHead(code, { "Content-Type": "application/json", "Cache-Control": "no-store" });
      res.end(JSON.stringify(data) + "\n");
    };
    if (!authorized(req)) return reply(401, { error: "Unauthorized" });
    if (req.url === "/status" && req.method === "GET") return reply(200, status());
    if (req.url !== "/event" || req.method !== "POST") return reply(404, { error: "Unknown endpoint" });
    if (!local(req)) return reply(403, { error: "Send task events from the Mac" });
    try {
      const chunks = [];
      let size = 0;
      for await (const chunk of req) {
        size += chunk.length;
        if (size > 1024) return reply(413, { error: "Event too large" });
        chunks.push(chunk);
      }
      const event = JSON.parse(Buffer.concat(chunks).toString());
      if (!states.has(event?.state)) return reply(400, { error: "Unknown state" });
      robot.setState(event.state, performance.now());
      reply(200, status());
    } catch {
      if (!res.headersSent) reply(400, { error: "Invalid event" });
    }
  });
  server.on("upgrade", (req, socket, head) => {
    if (req.url !== "/face" || !authorized(req)) {
      socket.end("HTTP/1.1 401 Unauthorized\r\nConnection: close\r\n\r\n");
      return;
    }
    // A second phone retries after the active phone disconnects.
    if (phone) {
      socket.end("HTTP/1.1 409 Conflict\r\nConnection: close\r\n\r\n");
      return;
    }
    ws.handleUpgrade(req, socket, head, client => {
      phone = client;
      lastPong = performance.now();
      robot.attach();
      log(JSON.stringify({ type: "phone-connected" }));
      client.send(JSON.stringify({ type: "state", state: robot.state }));
      client.on("pong", () => { if (phone === client) lastPong = performance.now(); });
      client.on("message", (bytes, binary) => {
        if (phone !== client) return;
        try {
          if (!binary && robot.see(JSON.parse(bytes.toString()), performance.now())) return;
        } catch { /* Reject a malformed envelope. */ }
        client.close(1008, "Invalid face coordinates");
      });
      client.on("error", () => client.terminate());
      client.on("close", () => {
        if (phone === client) {
          phone = undefined;
          robot.detach();
          void actuator?.cancel("phone disconnected");
          log(JSON.stringify({ type: "phone-disconnected" }));
        }
      });
    });
  });
  const tick = setInterval(() => robot.tick(performance.now()), 100);
  const ping = setInterval(() => {
    if (phone?.readyState !== WebSocket.OPEN) return;
    if (performance.now() - lastPong > 9000) phone.terminate();
    else phone.ping();
  }, 3000);
  return {
    server,
    async close() {
      clearInterval(tick);
      clearInterval(ping);
      phone?.terminate();
      robot.detach();
      ws.close();
      await Promise.all([actuator?.close(), new Promise(resolve => server.close(resolve))]);
    },
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const port = Number(process.env.ROBOT_PORT || defaultPort);
  const host = process.env.ROBOT_HOST || "127.0.0.1";
  const mode = process.env.ROBOT_GIMBAL || "simulator";
  if (!["simulator", "om6"].includes(mode)) throw new Error("ROBOT_GIMBAL must be simulator or om6");
  const actuator = mode === "om6" ? new OM6Actuator(process.env.OM6_DEVICE, event => console.log(JSON.stringify(event))) : undefined;
  const brain = createBrain(getToken(true), console.log, { actuator });
  brain.server.on("error", error => { console.error(error.message); process.exit(1); });
  brain.server.listen(port, host, () => {
    console.log(`Robot Brain listening on ${host}:${port} (${mode} gimbal)`);
    if (!process.env.ROBOT_TOKEN) console.log(`Face pairing token file: ${tokenPath}`);
  });
  for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) process.once(signal, () => void brain.close());
}
