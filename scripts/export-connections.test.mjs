import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createCipheriv, randomBytes, scryptSync } from "node:crypto";
import { mkdtempSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { unseal } from "./snapshot.mjs";
import { test } from "node:test";

const secret = "test-key";
const enc = (value) => {
  const iv = randomBytes(16);
  const cipher = createCipheriv(
    "aes-256-gcm",
    scryptSync(secret, "omniroute-field-encryption-v1", 32),
    iv,
  );
  const data = cipher.update(value, "utf8", "hex") + cipher.final("hex");
  return `enc:v1:${iv.toString("hex")}:${data}:${cipher.getAuthTag().toString("hex")}`;
};

test("exports encrypted Codex credentials and explicit empty ACP membership", () => {
  const dir = mkdtempSync(join(tmpdir(), "export-connections-"));
  const db = new DatabaseSync(join(dir, "storage.sqlite"));
  db.exec(`CREATE TABLE provider_connections (
    provider TEXT, auth_type TEXT, email TEXT, access_token TEXT, refresh_token TEXT,
    id_token TEXT, expires_at TEXT, priority INTEGER, name TEXT, provider_specific_data TEXT, is_active INTEGER, test_status TEXT)`);
  const insert = db.prepare(
    "INSERT INTO provider_connections VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, 1, NULL)",
  );
  insert.run("codex", "oauth", "a@b.c", enc("at"), enc("rt"), enc("it"), "2030-01-01", 1);
  insert.run("openrouter", "apikey", null, null, null, null, null, 1);
  db.close();

  const out = execFileSync(process.execPath, ["--no-warnings", "scripts/export-connections.mjs"], {
    env: { ...process.env, DATA_DIR: dir, STORAGE_ENCRYPTION_KEY: secret },
  });
  const saved = unseal(out.toString(), secret);
  assert.deepEqual(saved.agyAcp, []);
  assert.equal(saved.codex.length, 1);
  assert.equal(saved.codex[0].accessToken, "at");
  assert.equal(saved.codex[0].refreshToken, "rt");
  assert.equal(saved.codex[0].idToken, "it");
});
