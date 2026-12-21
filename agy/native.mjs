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
const proc = new AgyAcpProcess(
  "fixture",
  { agyPath: "/agy", workDir: "/tmp/router", tools: [] },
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
console.log(
  "Native: dedicated homes, allowlist, fixed binary, PR nc and real CLI initialize passed",
);

const { getAgyCliUsage } = await import("./open-sse/services/usage/agyCli.ts");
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
