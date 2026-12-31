if (process.env.OMNIROUTE_RESTORE_CONNECTIONS === "true") {
  const value = process.env.OMNIROUTE_CONNECTIONS;
  delete process.env.OMNIROUTE_CONNECTIONS;
  try {
    const { restoreSnapshot } = await import("../restore.mjs");
    const providers = await import("@/lib/db/providers");
    const { deleteProviderConnection } = await import("@/lib/db/providers/deletion");
    const { persistAgyAcpConnection } = await import("@/lib/oauth/utils/agyAcpAccounts");
    await restoreSnapshot(value, process.env.STORAGE_ENCRYPTION_KEY, {
      getProviderConnections: providers.getProviderConnections,
      createProviderConnection: providers.createProviderConnection,
      updateProviderConnection: providers.updateProviderConnection,
      deleteProviderConnection,
      persistAgyAcpConnection,
    });
    const { unlinkSync, writeFileSync } = await import("node:fs");
    unlinkSync("/app/data/.provision-pending");
    writeFileSync("/tmp/oauth-restored", "", { flag: "wx", mode: 0o600 });
  } catch {
    throw Error("OAuth snapshot missing, invalid or not fully restored");
  }
}
