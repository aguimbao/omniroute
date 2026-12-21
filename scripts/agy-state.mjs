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

export function exportAcp(db, dataDir) {
  const rows = db
    .prepare(`SELECT email, name, provider_specific_data, is_active, test_status,
    coalesce(access_token,'') || coalesce(refresh_token,'') || coalesce(id_token,'') <> '' AS has_tokens
    FROM provider_connections WHERE provider='agy' AND auth_type='oauth' ORDER BY priority`)
    .all();
  const accounts = [];
  for (const row of rows) {
    const psd = JSON.parse(row.provider_specific_data || "{}") ?? {};
    if (psd.transport !== "acp" && psd.authMethod !== "acp-login") continue;
    check(psd.transport === "acp" && psd.authMethod === "acp-login" && psd.clientProfile === "cli");
    check(
      !row.has_tokens && row.is_active === 1 && !["expired", "banned"].includes(row.test_status),
    );
    const cliState = readSignIn(join(dataDir, "agy-homes"), psd.agyHome, row.email);
    accounts.push({ version: 1, email: row.email, name: row.name || row.email, cliState });
  }
  validate(accounts);
  return accounts;
}

export function validate(accounts) {
  check(Array.isArray(accounts));
  const seen = new Set();
  return accounts.map(({ version, email, name, cliState }) => {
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
    return { email, name, raw };
  });
}

export function mergeConnections(saved, fresh) {
  for (const data of [saved, fresh]) {
    check(data && typeof data === "object" && !Array.isArray(data));
    if (Object.hasOwn(data, "agyAcp")) validate(data.agyAcp);
  }
  const merged = { ...saved, ...fresh };
  if (Object.hasOwn(saved, "agy")) merged.agy = saved.agy;
  if (fresh.agyAcp) {
    const accounts = new Map();
    for (const entry of [...(saved.agyAcp ?? []), ...fresh.agyAcp]) {
      accounts.set(entry.email.toLowerCase(), entry);
    }
    merged.agyAcp = [...accounts.values()];
  }
  return merged;
}
