import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { createDecipheriv, scryptSync } from "node:crypto";
import { lstatSync } from "node:fs";

const PREFIX = "enc:v1:";
const secret = process.env.STORAGE_ENCRYPTION_KEY;
const key = secret ? scryptSync(secret, "omniroute-field-encryption-v1", 32) : null;

function decrypt(value) {
  if (typeof value !== "string" || !value.startsWith(PREFIX)) return value;
  if (!key) throw new Error("STORAGE_ENCRYPTION_KEY is required to decrypt credentials");
  const [iv, data, tag] = value.slice(PREFIX.length).split(":");
  const decipher = createDecipheriv("aes-256-gcm", key, Buffer.from(iv, "hex"), {
    authTagLength: 16,
  });
  decipher.setAuthTag(Buffer.from(tag, "hex"));
  return decipher.update(data, "hex", "utf8") + decipher.final("utf8");
}

const file = `${process.env.DATA_DIR ?? "/app/data"}/storage.sqlite`;
try {
  const { seal } = await import("./snapshot.mjs");
  const { exportAcp } = await import("./agy-state.mjs");
  const dir = process.env.DATA_DIR;
  if (!dir) throw Error();
  if (lstatSync(join(dir, ".provision-pending"), { throwIfNoEntry: false })) {
    console.error("OAuth restore incomplete");
    process.exit(1);
  }
  const db = new DatabaseSync(file, { readOnly: true });
  if (
    db
      .prepare(
        "SELECT 1 FROM provider_connections WHERE auth_type NOT IN ('oauth','apikey') OR auth_type IS NULL LIMIT 1",
      )
      .get()
  )
    throw Error();
  const rows = db
    .prepare(`SELECT * FROM provider_connections WHERE auth_type='oauth' ORDER BY priority`)
    .all();
  const agyAcp = exportAcp(db, dir);
  const codex = rows
    .filter((r) => r.provider === "codex")
    .map((r) => {
      const psd = JSON.parse(r.provider_specific_data || "{}") ?? {};
      if (![0, 1].includes(r.is_active)) throw Error();
      return {
        name: r.name || r.email,
        email: r.email,
        isActive: !!r.is_active,
        refreshToken: decrypt(r.refresh_token),
        accessToken: decrypt(r.access_token),
        idToken: decrypt(r.id_token),
        expiresAt: r.expires_at,
        workspaceId: psd.workspaceId ?? null,
        chatgptUserId: psd.chatgptUserId ?? null,
      };
    });
  db.close();
  if (rows.length !== codex.length + agyAcp.length) throw Error();
  process.stdout.write(seal({ version: 1, codex, agyAcp }, secret));
} catch {
  console.error("Incomplete or invalid OAuth export; vault unchanged");
  process.exitCode = 1;
}
