import { lstatSync, realpathSync, readFileSync } from "node:fs";
import { join } from "node:path";

function check(ok) {
  if (!ok) throw Error("Invalid ACP connection or CLI state");
}

function identity(raw) {
  let doc;
  try {
    doc = JSON.parse(raw);
  } catch {
    throw Error("Malformed CLI state");
  }
  const email = doc?.id_token_email ?? doc?.email;
  const refresh = (doc?.token ?? doc)?.refresh_token;
  check(typeof email === "string" && /^[^\s@]+@[^\s@]+$/.test(email));
  check(typeof refresh === "string" && refresh.trim());
  return email.toLowerCase();
}

export function readSignIn(root, id, email) {
  check(typeof id === "string" && /^[a-f0-9]{16}$/.test(id));
  const home = join(root, id);
  const file = join(home, ".gemini/antigravity-cli/antigravity-oauth-token");
  check(realpathSync(file) === file);
  const dir = lstatSync(home);
  const stat = lstatSync(file);
  check(dir.uid === process.getuid() && (dir.mode & 0o777) === 0o700);
  check(stat.isFile() && stat.nlink === 1 && stat.uid === dir.uid && (stat.mode & 0o777) === 0o600);
  check(stat.size > 0 && stat.size <= 16384);
  const bytes = readFileSync(file);
  check(
    identity(new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes)) ===
      email.toLowerCase(),
  );
  return bytes.toString("base64");
}

function accountId(id) {
  check(
    typeof id === "string" &&
      /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(id),
  );
  return id;
}

// The original connection UUID survives a fresh-volume restore under a new database row.
export function acpId(row) {
  const data = row.providerSpecificData;
  return accountId(Object.hasOwn(data, "agyAccountId") ? data.agyAccountId : row.id);
}

export function enrolledAcp(rows, enabled, root) {
  const targets = [];
  const ids = new Set();
  const homes = new Set();
  for (const row of rows) {
    const data = row.providerSpecificData;
    if (!data?.agyHome && data?.transport !== "acp" && data?.authMethod !== "acp-login") continue;
    const id = acpId(row);
    check(!ids.has(id) && !homes.has(data.agyHome));
    ids.add(id);
    homes.add(data.agyHome);
    if (!enabled.has(id) || row.isActive !== true) continue;
    check(
      row.provider === "agy" &&
        row.authType === "oauth" &&
        data.transport === "acp" &&
        data.authMethod === "acp-login" &&
        data.clientProfile === "cli" &&
        !row.accessToken &&
        !row.refreshToken &&
        !row.idToken &&
        !row.apiKey,
    );
    readSignIn(root, data.agyHome, row.email);
    targets.push(row);
  }
  return targets;
}

export function exportAcp(db, dataDir) {
  const rows = db
    .prepare(`SELECT id, email, name, provider_specific_data, is_active,
    coalesce(access_token,'') || coalesce(refresh_token,'') || coalesce(id_token,'') <> '' AS has_tokens
    FROM provider_connections WHERE provider='agy' AND auth_type='oauth' ORDER BY priority`)
    .all();
  const accounts = [];
  for (const row of rows) {
    const psd = JSON.parse(row.provider_specific_data || "{}") ?? {};
    if (psd.transport !== "acp" && psd.authMethod !== "acp-login") continue;
    check(psd.transport === "acp" && psd.authMethod === "acp-login" && psd.clientProfile === "cli");
    check(!row.has_tokens && [0, 1].includes(row.is_active));
    const cliState = readSignIn(join(dataDir, "agy-homes"), psd.agyHome, row.email);
    accounts.push({
      version: 1,
      accountId: acpId({ id: row.id, providerSpecificData: psd }),
      email: row.email,
      name: row.name || row.email,
      isActive: !!row.is_active,
      cliState,
    });
  }
  validate(accounts);
  return accounts;
}

export function validate(accounts) {
  check(Array.isArray(accounts));
  const seen = new Set();
  const ids = new Set();
  return accounts.map(({ version, email, name, cliState, isActive, accountId: id }) => {
    if (id !== undefined) {
      check(!ids.has(accountId(id)));
      ids.add(id);
    }
    check(
      version === 1 && typeof email === "string" && typeof name === "string" && name.length <= 256,
    );
    check(typeof cliState === "string" && cliState.length <= 21848);
    const bytes = Buffer.from(cliState, "base64");
    check(bytes.length <= 16384 && bytes.toString("base64") === cliState);
    const raw = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
    const key = identity(raw);
    check(key === email.toLowerCase() && !seen.has(key));
    seen.add(key);
    return { email, name, raw, isActive, accountId: id };
  });
}
