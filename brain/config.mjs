import { randomBytes } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

export const defaultPort = 18765;
export const brainURL = process.env.BRAIN_URL || `http://127.0.0.1:${defaultPort}`;
const runtime = new URL("../.runtime/", import.meta.url);
export const tokenPath = fileURLToPath(new URL("token", runtime));

export function getToken(create = false) {
  if (process.env.ROBOT_TOKEN) return process.env.ROBOT_TOKEN;
  if (create) {
    mkdirSync(runtime, { recursive: true, mode: 0o700 });
    try {
      writeFileSync(tokenPath, randomBytes(24).toString("hex") + "\n", { flag: "wx", mode: 0o600 });
    } catch (error) {
      if (error.code !== "EEXIST") throw error;
    }
  }
  const token = readFileSync(tokenPath, "utf8").trim();
  if (!token) throw new Error("Empty robot token");
  return token;
}
