import assert from "node:assert/strict";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";

const phase = process.argv[2];
const data = "/app/data";
const credential = data + "/synthetic-key";
const connection = "conn1";
const marker = "offline-candidate";
const admin = process.env.OMNIROUTE_API_KEY;
if (["seed", "candidate", "mock", "rollback", "recovery"].includes(phase)) {
  const db = new DatabaseSync(data + "/storage.sqlite", { readOnly: true });
  try {
    const applied = db.prepare("SELECT 1 FROM _omniroute_migrations WHERE version = ?");
    const upgraded = phase === "candidate" || phase === "mock";
    for (const version of [
      "20261115232030",
      "20261116083713",
      "20261117112335",
      "20261203131002",
      "20261206123426",
      "20261216054543",
      "20261216101551",
      "20261216183000",
      "20261217172717",
      "20261219020800",
      "20261219162617",
      "20261221123643",
    ])
      assert.equal(Boolean(applied.get(version)), upgraded, version);
  } finally {
    db.close();
  }
}
async function request(path, method = "GET", body, key = admin, expected = 200) {
  assert.ok(key);
  const headers = { authorization: "Bearer " + key, "content-type": "application/json" };
  if (path === "/v1/chat/completions") {
    headers["x-omniroute-connection"] = connection;
    headers["x-opencode-session-id"] = "synthetic-c1";
  }
  const res = await fetch("http://127.0.0.1:20128" + path, {
    method,
    headers,
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    redirect: "error",
    signal: AbortSignal.timeout(45000),
  });
  if (res.status !== expected) {
    const { error } = await res.json().catch(() => ({}));
    const reason =
      error?.code === "AUTH_002"
        ? "client authentication"
        : error?.code === "provider_not_configured"
          ? "no eligible provider"
          : /authentication expired/.test(error?.message)
            ? "expired provider"
            : "unclassified";
    throw Error(`${method} ${path}: HTTP ${res.status}, expected ${expected} (${reason})`);
  }
  if (path === "/v1/chat/completions")
    assert.equal(res.headers.get("x-omniroute-selected-connection-id"), connection);
  return res.json();
}

if (phase === "fixture") {
  assert.ok(existsSync(data + "/storage.sqlite"));
  writeFileSync(
    data + "/db.json",
    JSON.stringify({
      providerConnections: [
        {
          id: connection,
          provider: "agy",
          authType: "oauth",
          name: "Synthetic ACP",
          isActive: true,
          testStatus: "active",
          providerSpecificData: {
            transport: "acp",
            clientProfile: "cli",
            autoSync: false,
            quotaPreflightEnabled: false,
          },
        },
      ],
    }),
    { flag: "wx", mode: 0o600 },
  );
} else if (phase === "mock") {
  assert.ok(existsSync(data + "/db.json.migrated"));
  const settings = await request("/api/settings");
  assert.ok(settings.blockedProviders.includes(marker));
  assert.equal(settings.fallbackStrategy, "fill-first");
  assert.equal(settings.sessionAffinityTtlMs, 86400000);
  const { connections } = await request("/api/providers?provider=agy");
  const row = connections.find((c) => c.id === connection);
  assert.ok(
    row?.isActive && row.providerSpecificData?.transport === "acp",
    "Missing active synthetic ACP connection",
  );
  assert.ok(
    row.errorCode !== "no_refresh_token",
    "OAuth sweep expired the tokenless ACP connection",
  );
  assert.equal(row.testStatus, "active");
  assert.equal(process.env.OMNIROUTE_EMERGENCY_FALLBACK, "false");
  await request("/api/settings", "PATCH", {
    modelVisibilityAllowlist: ["agy/gemini-4-hydrogen-low", "agy/gemini-4-carbon-low"],
  });
  await request("/api/providers/" + connection + "/sync-models?mode=import", "POST", {});
  const catalog = await request("/v1/models");
  assert.ok(catalog.data.some((row) => row.id === "agy/gemini-4-hydrogen-low"));
  await request("/api/v1/files");
  console.log("PASS client authentication, active ACP row and native model discovery");
  const body = {
    model: "agy/gemini-4-hydrogen-low",
    stream: false,
    messages: [
      { role: "system", content: "Synthetic system instructions" },
      { role: "user", content: "synthetic bundled @@call:read" },
    ],
    tools: [
      {
        type: "function",
        function: {
          name: "read",
          description: "fixture",
          parameters: {
            type: "object",
            additionalProperties: false,
            properties: {
              limit: { type: "integer", exclusiveMinimum: 0 },
              paths: { type: "array", minItems: 1, items: { type: "string", minLength: 1 } },
            },
          },
        },
      },
    ],
  };
  const chat = () => request("/v1/chat/completions", "POST", body);
  const { tool_calls } = (await chat()).choices[0].message;
  assert.equal(tool_calls.length, 1);
  assert.equal(tool_calls[0].function.name, "read");
  const id = tool_calls[0].id;
  assert.ok(id);
  body.messages.push(
    { role: "assistant", tool_calls },
    { role: "tool", tool_call_id: id, content: "synthetic-proof" },
  );
  const answer = (await chat()).choices[0].message;
  assert.match(answer.content, /working/);
  assert.ok(!answer.tool_calls?.length);
  const logs = readFileSync(data + "/agy-homes/default/agent.log", "utf8")
    .trim()
    .split("\n");
  assert.equal(logs.length, 2);
  const [log, continuation] = logs.map((line) => JSON.parse(line));
  assert.equal(continuation.pid, log.pid);
  assert.ok(continuation.text.includes(`[tool result id=${id}]`));
  assert.match(continuation.text, /synthetic-proof/);
  assert.doesNotMatch(continuation.text, /synthetic bundled/);
  assert.equal(log.inherited, false);
  assert.equal(log.appended, body.messages[0].content);
  assert.equal(log.text, body.messages[1].content);
  assert.deepEqual(
    log.seen.find((tool) => tool.name === "read")?.inputSchema,
    body.tools[0].function.parameters,
  );
} else if (phase === "seed") {
  await request("/api/model-capability-overrides", "PATCH", {
    target: "nvidia/offline-unmanaged",
    key: "context_length",
    value: 8192,
  });
  await request("/api/settings", "PATCH", {
    blockedProviders: ["offline-stock", "agy"],
    cliCompatProviders: ["github"],
    hiddenSidebarItems: ["changelog"],
    sidebarActivePreset: "minimal",
    fallbackStrategy: "round-robin",
    sessionAffinityTtlMs: 0,
  });
  assert.ok((await request("/api/settings")).blockedProviders.includes("agy"));
  const { id, key } = await request("/api/keys", "POST", { name: "redis-ci" }, admin, 201);
  assert.ok(id && key);
  await request("/api/keys/" + id, "PATCH", { rateLimits: [{ limit: 2, window: 1000000000 }] });
  writeFileSync(credential, key, { flag: "wx", mode: 0o600 });
  await request("/api/v1/files", "GET", undefined, key);
} else {
  assert.ok(["candidate", "rollback", "recovery"].includes(phase));
  const settings = await request("/api/settings");
  assert.ok(!(settings.blockedProviders ?? []).includes(marker));
  assert.ok(settings.blockedProviders.includes("offline-stock"));
  const { overrides } = await request("/api/model-capability-overrides");
  assert.ok(
    overrides.some(
      (o) =>
        o.target === "nvidia/offline-unmanaged" && o.key === "context_length" && o.value === 8192,
    ),
  );
  if (phase === "recovery") {
    assert.ok(settings.blockedProviders.includes("agy"));
    assert.ok(!overrides.some((o) => o.target === "nara/glm-5.3-flash-free"));
  } else {
    assert.ok(!settings.blockedProviders.includes("agy"));
    for (const id of ["auggie", "zcode"]) assert.ok(settings.blockedProviders.includes(id), id);
    for (const [target, value] of [
      ["nara/glm-5.3-flash-free", 256000],
      ["zylo-api/glm-5.3-flash", 1048576],
      ["zylo-api/kimi-k3.1-pro", 1048576],
    ]) {
      assert.ok(
        overrides.some(
          (o) => o.target === target && o.key === "context_length" && o.value === value,
        ),
        target,
      );
    }
    assert.ok(
      overrides.some(
        (o) =>
          o.target === "codex/gpt-6.2-sol" && o.key === "max_output_tokens" && o.value === 128000,
      ),
    );
    assert.equal(settings.hideAutoCombos, true);
    assert.equal(settings.hideNoThinkVariants, true);
    assert.equal(settings.leanCatalog, false);
    assert.equal(settings.modelVisibilityAllowlist.length, 5);
    assert.ok(settings.modelVisibilityAllowlist.includes("agy/gemini-4-hydrogen-low"));
  }
  if (phase === "candidate") {
    const db = new DatabaseSync(data + "/storage.sqlite", { readOnly: true });
    try {
      const rows = db
        .prepare(`SELECT provider, is_active, provider_specific_data,
        refresh_token LIKE 'enc:v1:%' AS encrypted FROM provider_connections
        WHERE auth_type='oauth' ORDER BY provider`)
        .all();
      assert.deepEqual(
        rows.map((row) => [row.provider, row.is_active]),
        [
          ["agy", 0],
          ["codex", 0],
        ],
      );
      assert.equal(rows[1].encrypted, 1);
      const { agyHome, agyAccountId } = JSON.parse(rows[0].provider_specific_data);
      assert.equal(agyAccountId, "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa");
      assert.match(agyHome, /^[a-f0-9]{16}$/);
      const file = `${data}/agy-homes/${agyHome}/.gemini/antigravity-cli/antigravity-oauth-token`;
      assert.equal(JSON.parse(readFileSync(file, "utf8")).id_token_email, "acp@example.invalid");
      assert.ok(!existsSync(data + "/.provision-pending"));
    } finally {
      db.close();
    }
    for (const provider of ["agy", "antigravity"]) {
      for (const action of [
        "authorize",
        "exchange",
        "import-token",
        "paste-credentials",
        "import-export",
      ]) {
        const method = action === "authorize" ? "GET" : "POST";
        const result = await request(
          `/api/oauth/${provider}/${action}`,
          method,
          method === "GET" ? undefined : {},
          admin,
          409,
        );
        assert.match(result.error, /Use CLI sign-in/);
      }
    }
    for (const action of ["apply-local", "import", "import-bulk"]) {
      const result = await request(`/api/providers/agy-auth/${action}`, "POST", {}, admin, 409);
      assert.match(result.error, /Use CLI sign-in/);
    }
    assert.equal(settings.sidebarActivePreset, "all");
    assert.equal(settings.fallbackStrategy, "fill-first");
    assert.equal(settings.sessionAffinityTtlMs, 86400000);
    assert.deepEqual(settings.hiddenSidebarItems, []);
    assert.deepEqual(settings.cliCompatProviders, ["github", "codex"]);
    assert.equal(settings.radarEnabled, false);
    const { flags } = await request("/api/settings/feature-flags");
    for (const [key, value] of Object.entries({
      DISABLE_CONTEXT_WINDOW_CHECKS: "true",
      RADAR_ENABLED: "false",
    })) {
      const flag = flags.find((row) => row.key === key);
      assert.equal(flag?.effectiveValue, value, key);
      assert.equal(flag?.source, "env", key);
    }
    await request("/api/settings", "PATCH", { blockedProviders: [marker] });
  } else {
    assert.equal(settings.sidebarActivePreset, "minimal");
    assert.equal(settings.fallbackStrategy, "round-robin");
    assert.equal(settings.sessionAffinityTtlMs, 0);
    assert.deepEqual(settings.cliCompatProviders, ["github"]);
    assert.deepEqual(settings.hiddenSidebarItems, ["changelog"]);
    assert.ok(!existsSync(data + "/agy-homes/default/agent.log"));
    assert.ok(!existsSync(data + "/db.json.migrated"));
  }
  const key = readFileSync(credential, "utf8");
  await request("/api/v1/files", "GET", undefined, key);
  const denied = await request("/api/v1/files", "GET", undefined, key, 429);
  assert.equal(denied.error.code, "rate_limit_exceeded");
}
console.log("PASS", phase);
