import { unseal } from "./snapshot.mjs";
import { mkdirSync, realpathSync } from "node:fs";
import { acpId, readSignIn, validate } from "./agy-state.mjs";
import {
  accountsDir,
  discardAccountHome,
  newHome,
  writeAccountToken,
} from "./open-sse/services/agyCliPlatform.ts";
import { parseAgySignIn } from "./open-sse/services/agyCliLogin.ts";

export async function restoreAcp(accounts, existing, persistAgyAcpConnection, update) {
  const root = accountsDir();
  const pending = [];
  const owners = new Map();
  for (const row of existing) {
    if (row.provider !== "agy" || row.providerSpecificData?.transport !== "acp") continue;
    const id = acpId(row);
    requireState(!owners.has(id));
    owners.set(id, row);
  }
  for (const account of validate(accounts)) {
    const key = account.email.toLowerCase();
    if (parseAgySignIn(account.raw)?.email.toLowerCase() !== key)
      throw Error("Invalid CLI identity");
    const matches = existing.filter(
      (c) => ["agy", "antigravity"].includes(c.provider) && c.email?.trim().toLowerCase() === key,
    );
    if (account.accountId !== undefined) requireState(owners.get(account.accountId) === matches[0]);
    if (!matches.length) {
      pending.push(account);
      continue;
    }
    const [row] = matches;
    const psd = row.providerSpecificData;
    if (
      matches.length !== 1 ||
      row.provider !== "agy" ||
      row.authType !== "oauth" ||
      psd?.transport !== "acp" ||
      psd.authMethod !== "acp-login" ||
      psd.clientProfile !== "cli"
    ) {
      throw Error("Conflicting Google connection; manual review required");
    }
    let current;
    try {
      current = readSignIn(root, psd.agyHome, key);
    } catch (error) {
      if (error.code !== "ENOENT") throw error;
    }
    if (current !== Buffer.from(account.raw).toString("base64")) pending.push({ ...account, row });
    else if (row.name !== account.name || row.isActive !== account.isActive) {
      pending.push({ ...account, row, unchanged: true });
    }
  }
  if (!pending.length) return 0;
  mkdirSync(root, { recursive: true, mode: 0o700 });
  if (realpathSync(root) !== root) throw Error("Invalid account directory");
  for (const { email, name, raw, row, isActive, unchanged, accountId } of pending) {
    if (unchanged) {
      requireState(await update(row.id, { name, isActive }));
      continue;
    }
    const { id, home } = newHome();
    try {
      writeAccountToken(home, raw);
      readSignIn(root, id, email);
    } catch {
      discardAccountHome(id);
      throw Error("Failed to restore CLI state");
    }
    // The PR owns cleanup on failed registration, never remove a committed home here.
    if (row) {
      requireState(
        await update(row.id, {
          name,
          isActive,
          providerSpecificData: { ...row.providerSpecificData, agyHome: id },
        }),
      );
    } else {
      const added = await persistAgyAcpConnection({ homeId: id, email, name, accountId });
      if (!isActive) requireState(await update(added.id, { isActive: false }));
    }
  }
  return pending.length;
}

function requireState(ok) {
  if (!ok) throw Error("OAuth reconciliation failed");
}

export async function restoreSnapshot(value, secret, db) {
  const saved = unseal(value, secret);
  const list = () => db.getProviderConnections({ authType: "oauth" });
  const rows = await list();
  const wanted = new Map();
  const identity = (provider, email) => `${provider}:${email.toLowerCase()}`;
  for (const [provider, entries] of [
    ["agy", saved.agyAcp],
    ["codex", saved.codex],
  ]) {
    for (const entry of entries) wanted.set(identity(provider, entry.email), entry);
  }
  const existing = new Map();
  const homes = new Set();
  for (const row of rows) {
    requireState(["codex", "agy"].includes(row.provider) && row.id && row.email);
    const k = identity(row.provider, row.email);
    requireState(!existing.has(k));
    existing.set(k, row);
    if (row.provider === "agy") {
      const p = row.providerSpecificData;
      requireState(
        p?.transport === "acp" && p.authMethod === "acp-login" && p.clientProfile === "cli",
      );
      requireState(!row.accessToken && !row.refreshToken && !row.idToken && !row.apiKey);
      requireState(/^[a-f0-9]{16}$/.test(p.agyHome) && !homes.has(p.agyHome));
      homes.add(p.agyHome);
    }
  }
  await restoreAcp(saved.agyAcp, rows, db.persistAgyAcpConnection, db.updateProviderConnection);
  for (const e of saved.codex) {
    const row = existing.get(identity("codex", e.email));
    const fields = {
      email: e.email,
      name: e.name,
      isActive: e.isActive,
      accessToken: e.accessToken,
      refreshToken: e.refreshToken,
      idToken: e.idToken,
      expiresAt: e.expiresAt,
      tokenExpiresAt: e.expiresAt,
      providerSpecificData: {
        ...row?.providerSpecificData,
        workspaceId: e.workspaceId,
        chatgptUserId: e.chatgptUserId,
      },
    };
    requireState(
      row
        ? await db.updateProviderConnection(row.id, fields)
        : await db.createProviderConnection({ provider: "codex", authType: "oauth", ...fields }),
    );
  }
  const verified = new Set();
  const stale = [];
  for (const row of await list()) {
    const k = identity(row.provider, row.email);
    const e = wanted.get(k);
    if (!e) {
      requireState(existing.get(k)?.id === row.id);
      stale.push(row.id);
      continue;
    }
    requireState(!verified.has(k) && row.isActive === e.isActive);
    if (row.provider === "agy") {
      requireState(e.accountId === undefined || acpId(row) === e.accountId);
      requireState(
        readSignIn(accountsDir(), row.providerSpecificData.agyHome, e.email) === e.cliState,
      );
    } else {
      requireState(row.refreshToken === e.refreshToken && row.accessToken === e.accessToken);
    }
    verified.add(k);
  }
  requireState(verified.size === wanted.size);
  for (const id of stale) requireState(await db.deleteProviderConnection(id));
  const final = await list();
  requireState(final.length === wanted.size);
  for (const row of final) requireState(wanted.delete(identity(row.provider, row.email)));
}
