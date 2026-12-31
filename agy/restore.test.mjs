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
import { seal, unseal } from "./snapshot.mjs";
import { acpId, enrolledAcp } from "./agy-state.mjs";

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
const { restoreAcp, restoreSnapshot } = await import("./restore.mjs");
const { persistAgyAcpConnection } = await import("./agyAcpAccounts.ts");
const dir = mkdtempSync(join(tmpdir(), "agy-recovery-"));
try {
  const id = "0123456789abcdef";
  const accountId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const replacementId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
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
  db.exec(`CREATE TABLE provider_connections (provider, auth_type, name, email, provider_specific_data, is_active, id, access_token, refresh_token, id_token, expires_at, priority);
    INSERT INTO provider_connections VALUES ('codex','oauth','Codex','test@example.invalid',null,1,null,'fixture','synthetic',null,null,1)`);
  db.prepare(
    "INSERT INTO provider_connections VALUES ('agy','oauth','Fixture',?,?,1,?,null,null,null,null,1)",
  ).run(email, JSON.stringify(psd), accountId);
  db.close();
  const exporter = fileURLToPath(new URL("./export-connections.mjs", import.meta.url));
  const exportSnapshot = () =>
    execFileSync(process.execPath, ["--no-warnings", exporter], {
      env: { DATA_DIR: dir, STORAGE_ENCRYPTION_KEY: "fixture" },
      stdio: ["ignore", "pipe", "pipe"],
      encoding: "utf8",
    });
  const value = exportSnapshot();
  assert.ok(!value.includes("synthetic"));
  const saved = unseal(value, "fixture");
  const [account] = saved.agyAcp;
  const recovered = new DatabaseSync(join(dir, "storage.sqlite"));
  recovered
    .prepare("UPDATE provider_connections SET id=?, provider_specific_data=? WHERE provider='agy'")
    .run(replacementId, JSON.stringify({ ...psd, agyAccountId: accountId }));
  recovered.close();
  assert.deepEqual(unseal(exportSnapshot(), "fixture").agyAcp, [account]);
  const sealed = seal({ version: 1, ...saved, codex: [] }, "fixture");
  assert.deepEqual(unseal(sealed, "fixture").agyAcp, [account]);
  assert.throws(() => unseal(sealed, "wrong"));
  assert.throws(() => unseal(sealed.slice(0, -4), "fixture"));
  assert.deepEqual(account, {
    version: 1,
    accountId,
    name: "Fixture",
    isActive: true,
    email,
    cliState: Buffer.from(raw).toString("base64"),
  });
  const restore = (accounts, local = rows) =>
    restoreAcp(accounts, local, persistAgyAcpConnection, (_, fields) =>
      Object.assign(local[0], fields),
    );
  for (const bad of [
    { version: 2 },
    { cliState: "%%%" },
    { email: "other@example.invalid" },
    { accountId: id },
    { accountId: null },
  ]) {
    await assert.rejects(restore([{ ...account, ...bad }]));
  }
  await assert.rejects(restore([account, account]));
  const other = {
    ...account,
    email: "other@example.invalid",
    cliState: Buffer.from(raw.replace(email, "other@example.invalid")).toString("base64"),
  };
  await assert.rejects(restore([account, other]));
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
  const eligible = (list) => enrolledAcp(list, new Set([accountId]), dest);
  assert.equal(acpId(row), accountId);
  assert.deepEqual(eligible(rows), [row]);
  assert.throws(() => eligible([row, { ...row, isActive: false }]));
  assert.throws(() => eligible([{ ...row, email: other.email }]));
  await assert.rejects(restore([other]));
  await assert.rejects(restore([{ ...account, accountId: replacementId }]));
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
  assert.deepEqual(eligible(rows), []);
  row.testStatus = "expired";
  const newer = raw.replace("synthetic", "newer");
  writeFileSync(restored, newer);
  assert.equal(await restore([account]), 1);
  assert.equal(readFileSync(restored, "utf8"), newer);
  assert.notEqual(row.providerSpecificData.agyHome, home);
  assert.deepEqual(eligible(rows), [row]);
  assert.equal(row.isActive, true);
  rmSync(file(dest, row.providerSpecificData.agyHome));
  assert.equal(await restore([account]), 1);
  assert.equal(readFileSync(file(dest, row.providerSpecificData.agyHome), "utf8"), raw);
  assert.equal(saved.codex.length, 1);
  assert.deepEqual(saved.agyAcp, [account]);
  const pending = join(dir, ".provision-pending");
  writeFileSync(pending, "");
  assert.throws(exportSnapshot);
  rmSync(pending);
  const connections = new Map();
  const store = {
    getProviderConnections: async () => [...connections.values()],
    createProviderConnection: (data) => {
      const row = { ...data, id: String(connections.size + 1) };
      connections.set(row.id, row);
      return row;
    },
    updateProviderConnection: (id, fields) => Object.assign(connections.get(id), fields),
    deleteProviderConnection: (id) => connections.delete(id),
    persistAgyAcpConnection,
  };
  globalThis.insertFixture = store.createProviderConnection;
  const sync = (v) => restoreSnapshot(v, "fixture", store);
  await sync(value);
  assert.equal(connections.size, 2);
  const agy = connections.get("1");
  const homeBefore = agy.providerSpecificData.agyHome;
  connections.get("2").refreshToken = "rotated";
  await sync(value);
  assert.equal(connections.get("2").refreshToken, "synthetic");
  assert.equal(agy.providerSpecificData.agyHome, homeBefore);
  await assert.rejects(sync("{}"));
  assert.equal(connections.size, 2);
  await sync(seal({ version: 1, codex: [], agyAcp: [] }, "fixture"));
  assert.equal(connections.size, 0);
  assert.deepEqual(eligible([...connections.values()]), []);
  const relogin = { ...row, id: replacementId, providerSpecificData: { ...psd, agyHome: home } };
  assert.deepEqual(eligible([relogin]), []);
  assert.throws(() =>
    eligible([
      relogin,
      {
        ...row,
        providerSpecificData: { ...relogin.providerSpecificData, agyAccountId: accountId },
      },
    ]),
  );
  const legacy = { ...account };
  delete legacy.accountId;
  await restore([legacy], [relogin]);
  assert.deepEqual(eligible([relogin]), []);
  assert.equal(readFileSync(file(dest, homeBefore), "utf8"), raw);
  chmodSync(file(src, id), 0o644);
  assert.throws(exportSnapshot);
  rmSync(file(src, id));
  symlinkSync(exporter, file(src, id));
  assert.throws(exportSnapshot);
  console.log("PASS synthetic ACP export, seal, PR registration, cleanup and restore guards");
} finally {
  rmSync(dir, { recursive: true, force: true });
}
