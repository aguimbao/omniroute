import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

const [digest, version] = process.argv.slice(2);
const cli = process.env.AGY_PATH;
assert.equal(process.getuid(), 1000);
assert.equal(process.versions.node.split(".")[0], "26");
assert.equal(cli, `/cache/agy-${digest}`);
const opts = { encoding: "utf8", timeout: 8000 };
assert.equal(execFileSync("sha256sum", [cli], opts).split(" ")[0], digest);
assert.equal(execFileSync(cli, ["--version"], opts).match(/\b\d+\.\d+\.\d+\b/)?.[0], version);
const input = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n';
const reply = JSON.parse(
  execFileSync(process.execPath, ["/opt/agy-mcp-server.mjs"], { ...opts, input }),
);
assert.equal(reply.jsonrpc, "2.0");
assert.equal(reply.id, 1);
assert.equal(reply.error, undefined);
assert.match(reply.result.protocolVersion, /^\d{4}-\d{2}-\d{2}$/);
console.log(
  "Node",
  process.version,
  "agy",
  version,
  "MCP initialize",
  reply.result.protocolVersion,
);
