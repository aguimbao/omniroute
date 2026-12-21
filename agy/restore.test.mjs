import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { registerHooks } from "node:module";
import { DatabaseSync } from "node:sqlite";
import {
  chmodSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { mergeConnections } from "./agy-state.mjs";

// Exercise the pinned PR's real account creator and cleanup without starting a router.
const rows = [];
globalThis.insertFixture = (row) => rows.push(row);
const stubs = new Map([
  [
    "@/lib/db/providers",
    "export const createProviderConnection = row => globalThis.insertFixture(row)",
  ],
  [
    "./agyAuthImport",
    "export class AgyAuthFileError extends Error {}; export const findExistingAgyConnection = () => null",
  ],
  ["@omniroute/open-sse/services/agyTransport.ts", "export const isAgyAcpConnection = () => false"],
]);
registerHooks({
  resolve(specifier, context, next) {
    if (stubs.has(specifier))
      return {
        shortCircuit: true,
        url: "data:text/javascript," + encodeURIComponent(stubs.get(specifier)),
      };
    if (specifier.startsWith("@omniroute/"))
      return next(specifier.replace("@omniroute/", "./"), context);
    return next(specifier, context);
  },
});
const { restoreAcp } = await import("./restore.mjs");
const { persistAgyAcpConnection } = await import("./agyAcpAccounts.ts");
const dir = mkdtempSync(join(tmpdir(), "agy-recovery-"));
try {
  const id = "0123456789abcdef";
  const email = "fixture@example.invalid";
  const psd = { transport: "acp", clientProfile: "cli", authMethod: "acp-login", agyHome: id };
  const file = (root, home) => join(root, home, ".gemini/antigravity-cli/antigravity-oauth-token");
  const src = join(dir, "agy-homes");
  const dest = join(dir, "fresh");
  process.env.AGY_CLI_ACCOUNTS_DIR = dest;
  const raw =
    JSON.stringify({ id_token_email: email, token: { refresh_token: "synthetic" } }) + "\n";
  mkdirSync(join(src, id, ".gemini/antigravity-cli"), { recursive: true, mode: 0o700 });
  writeFileSync(file(src, id), raw, { mode: 0o600 });
  const db = new DatabaseSync(join(dir, "storage.sqlite"));
  db.exec(`CREATE TABLE provider_connections (provider, auth_type, name, email, provider_specific_data, is_active, test_status, access_token, refresh_token, id_token, expires_at, priority);
    INSERT INTO provider_connections VALUES ('codex','oauth','Codex','test@example.invalid',null,1,null,'fixture','synthetic',null,null,1)`);
  db.prepare(
    "INSERT INTO provider_connections VALUES ('agy','oauth','Fixture',?,?,1,null,null,null,null,null,1)",
  ).run(email, JSON.stringify(psd));
  db.close();
  const exporter = fileURLToPath(new URL("./export-connections.mjs", import.meta.url));
  const run = (...args) =>
    JSON.parse(
      execFileSync(process.execPath, ["--no-warnings", exporter, ...args], {
        env: { DATA_DIR: dir },
        stdio: ["ignore", "pipe", "pipe"],
      }),
    );
  assert.equal(run().agyAcp, undefined);
  const fresh = run("--include-acp");
  const legacy = { agy: [{ refreshToken: "legacy" }] };
  const merged = mergeConnections(legacy, fresh);
  assert.deepEqual(merged.agy, legacy.agy);
  assert.deepEqual(mergeConnections(legacy, { ...fresh, agy: [] }).agy, legacy.agy);
  assert.deepEqual(merged.codex, fresh.codex);
  assert.deepEqual(mergeConnections(merged, fresh), merged);
  const [account] = merged.agyAcp;
  assert.deepEqual(account, {
    version: 1,
    name: "Fixture",
    email,
    cliState: Buffer.from(raw).toString("base64"),
  });
  const restore = (accounts, local = rows) => restoreAcp(accounts, local, persistAgyAcpConnection);
  for (const bad of [{ version: 2 }, { cliState: "%%%" }, { email: "other@example.invalid" }]) {
    await assert.rejects(restore([{ ...account, ...bad }]));
  }
  await assert.rejects(restore([account, account]));
  await assert.rejects(restore([account], [{ email, provider: "agy" }]));
  globalThis.insertFixture = () => {
    throw Error("Synthetic database failure");
  };
  await assert.rejects(restore([account]), /Synthetic database failure/);
  assert.deepEqual(readdirSync(dest), []);
  globalThis.insertFixture = (row) => rows.push(row);
  assert.equal(await restore([account]), 1);
  const [row] = rows;
  const home = row.providerSpecificData.agyHome;
  assert.notEqual(home, id);
  assert.equal(row.providerSpecificData.transport, "acp");
  assert.equal(row.providerSpecificData.autoSync, true);
  assert.equal(row.providerSpecificData.autoFetchModels, true);
  assert.equal(row.refreshToken, undefined);
  assert.equal(statSync(join(dest, home)).mode & 0o777, 0o700);
  const restored = file(dest, home);
  assert.equal(statSync(restored).mode & 0o777, 0o600);
  assert.equal(readFileSync(restored, "utf8"), raw);
  row.isActive = false;
  row.testStatus = "expired";
  const newer = raw.replace("synthetic", "newer");
  writeFileSync(restored, newer);
  assert.equal(await restore([account]), 0);
  assert.equal(readFileSync(restored, "utf8"), newer);
  assert.equal(row.isActive, false);
  rmSync(restored);
  await assert.rejects(restore([account]));
  chmodSync(file(src, id), 0o644);
  assert.throws(() => run("--include-acp"));
  rmSync(file(src, id));
  symlinkSync(exporter, file(src, id));
  assert.throws(() => run("--include-acp"));
  console.log("PASS synthetic ACP export, merge, PR registration, cleanup and restore guards");
} finally {
  rmSync(dir, { recursive: true, force: true });
}
