import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import { AgyAcpProcess, shutdownAgyPool } from "./open-sse/services/agyCliAcp.ts";
import {
  agySpawnSpec,
  childEnv,
  findAgyBinary,
  inAccount,
} from "./open-sse/services/agyCliPlatform.ts";
import { ensureShimDir, resetShimDir } from "./open-sse/services/agyCliProtocol.ts";

Object.assign(process.env, {
  AGY_PATH: "/agy",
  AGY_CLI_ACCOUNTS_DIR: "/tmp/accounts",
  HOME: "/tmp/router",
  PATH: "/bin",
  JWT_SECRET: "synthetic",
  STORAGE_ENCRYPTION_KEY: "synthetic",
  API_KEY_SECRET: "synthetic",
  OMNIROUTE_API_KEY: "synthetic",
  OTHER: "synthetic",
});
fs.mkdirSync("/tmp/router");

assert.equal(findAgyBinary(), "/agy");
assert.equal(findAgyBinary({ PATH: "/" }), null);
assert.equal(findAgyBinary({ AGY_PATH: "/missing", PATH: "/" }), null);
for (const home of [null, "/tmp/accounts/abcdef12"])
  await inAccount(home, async () => {
    const env = childEnv();
    assert.ok(!Object.values(env).includes("synthetic"));
    assert.equal(env.HOME, home ?? "/tmp/accounts/default");
    const spec = agySpawnSpec("/agy", ["--version"]);
    assert.equal(spec.file, "/agy");
    assert.equal(spec.options.cwd, env.HOME);
    const result = spawnSync(spec.file, spec.args, { ...spec.options, env, encoding: "utf8" });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /1\.6\.1/);
  });
const binDir = await ensureShimDir();
const shim = spawnSync(binDir + "/nc", [], {
  env: childEnv(),
  encoding: "utf8",
  input: '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n',
});
assert.equal(shim.status, 0, shim.stderr);
assert.match(shim.stdout, /protocolVersion/);
for (const quotaPing of [false, true]) {
  const proc = new AgyAcpProcess(
    "fixture",
    { agyPath: "/agy", workDir: "/tmp/router", tools: [], quotaPing },
    () => {},
  );
  try {
    await proc.start();
    assert.equal(proc.version, "1.6.1");
    assert.equal(proc.systemAppendSupported, true);
    assert.equal(proc.options.workDir, proc.workspace);
    assert.notEqual(proc.workspace, "/tmp/router");
  } finally {
    proc.dispose("fixture done");
    await shutdownAgyPool();
    resetShimDir();
  }
}
console.log(
  "Native: dedicated homes, allowlist, fixed binary, PR nc and real CLI initialize passed",
);

const { getAgyCliUsage, isAgyGeminiPingDue } = await import("./open-sse/services/usage/agyCli.ts");
for (const version of ["unknown", "1.5.21", "1.6.1"]) {
  const calls = [];
  const run = async ({ args }) => {
    calls.push(args);
    return args[0] === "--version" ? version : "{}";
  };
  const usage = () => getAgyCliUsage({}, { binary: "/fixture-" + version, run });
  assert.match(
    (await usage()).message,
    version === "1.6.1" ? /Missing agy quota groups/ : /subcommand unavailable/,
  );
  assert.match((await usage()).message, /backoff/);
  assert.deepEqual(
    calls,
    version === "1.6.1" ? [["--version"], ["usage", "--output-format", "json"]] : [["--version"]],
  );
}
console.log("Quota: empty report backs off; legacy and unknown versions never send prompts");

const now = Date.parse("2026-12-26T00:00:00Z");
const check = (session, weekly, edit = () => {}) => {
  const buckets = ["5h", "weekly"].map((window, i) => ({
    id: `gemini-${window}`,
    window,
    remaining_fraction: i ? weekly : session,
    reset_time: "2026-12-26T04:00:00Z",
  }));
  const groups = [
    { name: "Gemini Models", buckets },
    { name: "Claude and GPT models", buckets: [] },
  ];
  const report = { status: "SUCCESS", command: { name: "usage", data: { groups } } };
  edit(report, buckets, groups);
  return isAgyGeminiPingDue(JSON.stringify(report), now);
};
assert.deepEqual(
  [
    [1, 1],
    [1, 1],
    [1, 0.4],
    [0.8, 1],
    [0.99999, 0.997],
  ].map(([s, w]) => check(s, w)),
  [true, true, true, true, false],
);
for (const bad of [0, -1, 1.01, "1", null, undefined]) {
  assert.equal(check(1, bad), false);
  assert.equal(check(bad, 1), false);
}
for (const edit of [
  (r) => {
    r.status = "ERROR";
  },
  (_, b) => {
    b[0].disabled = true;
  },
  (_, b) => {
    delete b[0].reset_time;
  },
  (_, b) => {
    b[0].reset_time = "2026-12-26T00:00:00Z";
  },
  (_, b) => {
    b[1].reset_time = "bad";
  },
  (_, b) => b.pop(),
  (_, b) => {
    b[0] = b[1];
  },
  (_, b, g) => g.push(g[0]),
])
  assert.equal(check(1, 1, edit), false);
assert.equal(isAgyGeminiPingDue("not JSON"), false);
console.log("Quota: stateless Gemini 5h OR weekly full, finite and usable pair required");

const { createAgyPingCheck } = await import("./open-sse/services/agyCliModels.ts");
const { currentHome } = await import("./open-sse/services/agyCliPlatform.ts");
const accounts = ["aaaaaaaa", "bbbbbbbb"].map((id, i) => ({
  id,
  provider: i ? "antigravity" : "agy",
  isActive: true,
  authType: "oauth",
  providerSpecificData: { transport: "acp", agyHome: id },
}));
const selected = ["gemini-4-carbon-low", "gemini-4-hydrogen-low", "gemini-helium-medium"];
let clock = now;
let reads = 0;
let discoveries = 0;
const tick = createAgyPingCheck();
const run = async ({ args }) => {
  if (args[0] === "--version") return "1.6.1";
  const first = currentHome().endsWith("/aaaaaaaa");
  if (args[0] === "models") {
    discoveries++;
    return `gemini-4-carbon-low\tCarbon\n${selected[first ? 1 : 2]}\tGemini`;
  }
  assert.deepEqual(args, ["usage", "--output-format", "json"]);
  reads++;
  const buckets = ["5h", "weekly"].map((window, i) => ({
    id: `gemini-${window}`,
    window,
    remaining_fraction: first === (i === 0) ? 1 : 0.3,
    reset_time: "2026-12-26T04:00:00Z",
  }));
  return JSON.stringify({
    status: "SUCCESS",
    command: { name: "usage", data: { groups: [{ name: "Gemini Models", buckets }] } },
  });
};
const options = { binary: "/fixture-tick", now: () => clock, run };
const poll = () => tick([...accounts, { ...accounts[0], isActive: false }], selected, options);
const firstCheck = poll();
assert.deepEqual(await poll(), []);
const expected = accounts.map(({ id }, i) => [id, selected[i + 1]]);
assert.deepEqual(
  (await firstCheck).map(({ id, model }) => [id, model]),
  expected,
);
clock += 299999;
assert.deepEqual(await poll(), []);
clock++;
assert.deepEqual(
  (await poll()).map(({ id, model }) => [id, model]),
  expected,
);
assert.deepEqual([reads, discoveries], [4, 4]);
for (const bad of [
  accounts[0],
  { ...accounts[1], providerSpecificData: accounts[0].providerSpecificData },
  { ...accounts[1], providerSpecificData: { transport: "acp" } },
]) {
  await assert.rejects(createAgyPingCheck()([accounts[0], bad], selected, options), /Ambiguous/);
}
assert.deepEqual(await createAgyPingCheck()(accounts, ["gemini-unavailable"], options), []);
assert.deepEqual(
  await createAgyPingCheck()(accounts, selected, {
    ...options,
    run: async (req) => {
      const result = await run(req);
      if (req.args[0] === "models") clock += 300000;
      return result;
    },
  }),
  [],
);
console.log(
  "Quota: five-minute cadence, non-overlap, isolated discovery, stale and ambiguous refusals",
);
