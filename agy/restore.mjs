import { mkdirSync, realpathSync } from "node:fs";
import { readSignIn, validate } from "./agy-state.mjs";
import {
  accountsDir,
  discardAccountHome,
  newHome,
  writeAccountToken,
} from "./open-sse/services/agyCliPlatform.ts";
import { parseAgySignIn } from "./open-sse/services/agyCliLogin.ts";

export async function restoreAcp(accounts, existing, persistAgyAcpConnection) {
  const root = accountsDir();
  const pending = [];
  for (const account of validate(accounts)) {
    const key = account.email.toLowerCase();
    if (parseAgySignIn(account.raw)?.email.toLowerCase() !== key)
      throw Error("Invalid CLI identity");
    const matches = existing.filter(
      (c) => ["agy", "antigravity"].includes(c.provider) && c.email?.trim().toLowerCase() === key,
    );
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
    readSignIn(root, psd.agyHome, key);
  }
  if (!pending.length) return 0;
  mkdirSync(root, { recursive: true, mode: 0o700 });
  if (realpathSync(root) !== root) throw Error("Invalid account directory");
  for (const { email, name, raw } of pending) {
    const { id, home } = newHome();
    try {
      writeAccountToken(home, raw);
      readSignIn(root, id, email);
    } catch {
      discardAccountHome(id);
      throw Error("Failed to restore CLI state");
    }
    // The PR owns cleanup on failed registration, never remove a committed home here.
    await persistAgyAcpConnection({ homeId: id, email, name });
  }
  return pending.length;
}
