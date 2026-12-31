import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createCipheriv, randomBytes, scryptSync } from "node:crypto";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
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

test("exports verified OAuth membership, not partial restores or deleted logins", (t) => {
  const dir = mkdtempSync(join(tmpdir(), "export-connections-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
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

  const exportSnapshot = () =>
    execFileSync(process.execPath, ["--no-warnings", "scripts/export-connections.mjs"], {
      env: { DATA_DIR: dir, STORAGE_ENCRYPTION_KEY: secret },
      stdio: "pipe",
      encoding: "utf8",
    });
  const pending = join(dir, ".provision-pending");
  writeFileSync(pending, "");
  assert.throws(
    exportSnapshot,
    (e) => e.stdout === "" && e.stderr.trim() === "OAuth restore incomplete",
  );
  rmSync(pending);
  const saved = unseal(exportSnapshot(), secret);
  assert.deepEqual(saved.agyAcp, []);
  assert.equal(saved.codex.length, 1);
  assert.equal(saved.codex[0].accessToken, "at");
  assert.equal(saved.codex[0].refreshToken, "rt");
  assert.equal(saved.codex[0].idToken, "it");
  const edited = new DatabaseSync(join(dir, "storage.sqlite"));
  edited.exec("DELETE FROM provider_connections WHERE provider='codex'");
  edited.close();
  assert.deepEqual(unseal(exportSnapshot(), secret).codex, []);
});
