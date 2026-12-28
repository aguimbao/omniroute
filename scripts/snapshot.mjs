import { createCipheriv, createDecipheriv, randomBytes, scryptSync } from "node:crypto";
import { validate } from "./agy-state.mjs";

function check(ok) {
  if (!ok) throw Error("Invalid connection snapshot");
}

export function snapshot(data) {
  check(data?.version === 1 && Object.keys(data).length === 3 && Array.isArray(data.codex));
  validate(data.agyAcp);
  const seen = new Set();
  for (const row of data.codex) {
    check(typeof row.email === "string" && /^[^\s@]+@[^\s@]+$/.test(row.email));
    const email = row.email.toLowerCase();
    check(!seen.has(email));
    seen.add(email);
    for (const value of [row.accessToken, row.refreshToken]) {
      check(typeof value === "string" && value.trim() && !value.startsWith("enc:v1:"));
    }
    check(typeof row.name === "string" && typeof row.isActive === "boolean");
    for (const v of [row.idToken, row.expiresAt, row.workspaceId, row.chatgptUserId]) {
      check(v === null || typeof v === "string");
    }
  }
  for (const row of data.agyAcp) check(typeof row.isActive === "boolean");
  return data;
}

function key(secret) {
  check(typeof secret === "string" && secret.trim());
  return scryptSync(secret, "omniroute-connections-v1", 32);
}

export function seal(data, secret) {
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", key(secret), iv);
  const bytes = cipher.update(JSON.stringify(snapshot(data)));
  const value = Buffer.concat([iv, bytes, cipher.final(), cipher.getAuthTag()]);
  return "connections:v1:" + value.toString("base64url");
}

export function unseal(value, secret) {
  check(typeof value === "string" && /^connections:v1:[\w-]+$/.test(value));
  const raw = Buffer.from(value.slice(15), "base64url");
  check(raw.toString("base64url") === value.slice(15) && raw.length > 28);
  const cipher = createDecipheriv("aes-256-gcm", key(secret), raw.subarray(0, 12));
  cipher.setAuthTag(raw.subarray(-16));
  const plain = Buffer.concat([cipher.update(raw.subarray(12, -16)), cipher.final()]);
  return snapshot(JSON.parse(plain.toString()));
}
