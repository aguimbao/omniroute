import { execFileSync } from "node:child_process";

execFileSync(process.execPath, ["--experimental-transform-types", "restore.test.mjs"], {
  stdio: "inherit",
});
execFileSync(process.execPath, ["--experimental-transform-types", "native.mjs"], {
  stdio: "inherit",
});
execFileSync(process.execPath, ["--experimental-transform-types", "tool-check.mjs"], {
  env: { ...process.env, TOOL_CHECK_ROLE: "router", MODE: "fixed" },
  stdio: "inherit",
});
