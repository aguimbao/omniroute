#!/usr/bin/node
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { appendFileSync, readFileSync, writeFileSync } from "node:fs";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";

if (process.argv[1] === "/tmp/fake-agy.mjs") {
  if (process.argv.includes("--settings")) {
    assert.equal(process.argv[2], "--settings");
    assert.equal(process.argv[4], "acp");
    await agent();
  } else if (process.argv[2] === "acp") await agent();
  else if (process.argv[2] === "models")
    console.log("gemini-4-hydrogen-low\tHydrogen Low\ngemini-helium-low\tHelium Low");
  else if (process.argv[2] === "--version") console.log("1.6.1");
  else process.exitCode = 64;
} else await router();

async function agent() {
  const send = (m) => process.stdout.write(JSON.stringify({ jsonrpc: "2.0", ...m }) + "\n");
  const replies = new Map();
  let model;
  let ids = 1000,
    cancel,
    appended;
  const ask = (method, params) =>
    new Promise((r) => {
      replies.set(++ids, r);
      send({ id: ids, method, params });
    });

  async function prompt(req) {
    const { sessionId } = req.params;
    cancel = Promise.withResolvers();
    const text = req.params.prompt.map((p) => p.text ?? "").join("\n");
    if (process.argv.includes("--settings")) {
      const settings = JSON.parse(process.argv[process.argv.indexOf("--settings") + 1]);
      const bridge = !!(
        process.env.AGY_BRIDGE_TOKEN ||
        process.env.AGY_BRIDGE_CONTROL_PORT ||
        process.argv.includes("--ide-mcp-port")
      );
      appendFileSync(
        process.env.HOME + "/ping.log",
        JSON.stringify({ model, text, settings, bridge }) + "\n",
      );
      send({
        method: "session/update",
        params: {
          sessionId,
          update: {
            sessionUpdate: "agent_message_chunk",
            content: { type: "text", text: "1" },
          },
        },
      });
      send({
        id: req.id,
        result: { stopReason: model.endsWith("medium") ? "cancelled" : "end_turn" },
      });
      return;
    }
    const [, kind = "list", arg = ""] =
      [...text.matchAll(/@@(list|call|bypass|spoof):?(\S*)/g)].at(-1) ?? [];
    const [, execPath, server] = /exec '([^']+)' '([^']+)'/.exec(
      readFileSync(process.env.PATH.split(":")[0] + "/nc", "utf8"),
    );
    const shim = spawn(execPath, [server], { stdio: ["pipe", "pipe", "inherit"] });
    const exited = new Promise((r) => shim.once("exit", r));
    const pending = new Map();
    let n = 0;
    createInterface({ input: shim.stdout }).on("line", (l) => {
      const m = JSON.parse(l);
      pending.get(m.id)?.(m);
    });
    const rpc = (method, params) =>
      new Promise((r) => {
        pending.set(++n, r);
        shim.stdin.write(JSON.stringify({ jsonrpc: "2.0", id: n, method, params }) + "\n");
      });
    await rpc("initialize", { protocolVersion: "2025-11-25" });
    shim.stdin.write(
      JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" }) + "\n",
    );
    const seen = (await rpc("tools/list", {})).result.tools.map(({ name, inputSchema }) => ({
      name,
      inputSchema,
    }));
    const entry = {
      pid: process.pid,
      inherited: !!process.env.JWT_SECRET,
      cwd: process.cwd(),
      text,
      appended,
      kind,
      arg,
      seen,
      perm: null,
      call: null,
    };
    if (kind === "call" || kind === "spoof") {
      const title =
        kind === "spoof" ? "mcp(ide-tools/read) && sh -c x" : "mcp(ide-tools/" + arg + ")";
      const r = await ask("session/request_permission", {
        sessionId,
        toolCall: { title },
        options: [
          { optionId: "a", kind: "allow_once" },
          { optionId: "r", kind: "reject_once" },
        ],
      });
      entry.perm = r.result?.outcome?.optionId === "a" ? "allow" : "reject";
    }
    send({
      method: "session/update",
      params: {
        sessionId,
        update: {
          sessionUpdate: "agent_message_chunk",
          content: { type: "text", text: "working" },
        },
      },
    });
    if ((kind === "call" && entry.perm === "allow") || kind === "bypass") {
      const r = await rpc("tools/call", { name: arg, arguments: {} });
      entry.call = r.error ? "error:" + r.error.code : "ok";
      if (entry.call === "ok") await Promise.race([cancel.promise, delay(3000)]);
    }
    appendFileSync(process.env.HOME + "/agent.log", JSON.stringify(entry) + "\n");
    shim.stdin.end();
    await Promise.race([exited, delay(2000)]);
    shim.kill();
    send({ id: req.id, result: { stopReason: entry.call === "ok" ? "cancelled" : "end_turn" } });
  }

  for await (const line of createInterface({ input: process.stdin })) {
    const m = JSON.parse(line);
    if (m.method === "initialize")
      send({
        id: m.id,
        result: {
          protocolVersion: 1,
          agentInfo: { name: "fake", version: "1.6.1" },
          agentCapabilities: { _meta: { antigravity: { systemPrompt: { append: true } } } },
        },
      });
    else if (m.method === "session/new") {
      appended = m.params._meta?.antigravity?.systemPrompt?.append;
      send({
        id: m.id,
        result: { sessionId: "s1", models: { currentModelId: "m0" }, configOptions: [] },
      });
    } else if (m.method === "session/set_model") {
      model = m.params.modelId;
      send({ id: m.id, result: {} });
    } else if (m.method === "session/set_config_option")
      send({ id: m.id, error: { code: -32601, message: "unsupported" } });
    else if (m.method === "session/prompt") prompt(m);
    else if (m.method === "session/cancel") cancel?.resolve();
    else if (m.id && !m.method) replies.get(m.id)?.(m);
  }
}

async function router() {
  writeFileSync(
    "/tmp/fake-agy",
    `#!${process.execPath}
const {spawn}=require('node:child_process');
const {appendFileSync,readFileSync}=require('node:fs');
const {createInterface}=require('node:readline');
const {setTimeout:delay}=require('node:timers/promises');
(${agent.toString()})();
`,
    { mode: 0o755 },
  );
  process.env.AGY_CLI_ACCOUNTS_DIR = "/tmp/accounts";
  process.env.JWT_SECRET = "synthetic";
  const logFile =
    process.env.MODE === "fixed" ? "/tmp/accounts/default/agent.log" : "/tmp/agent.log";
  Object.assign(process.env, {
    AGY_PATH: "/tmp/fake-agy",
    AGY_BRIDGE_START_TIMEOUT_MS: "10000",
    AGY_BRIDGE_TURN_TIMEOUT_MS: "15000",
  });
  const { executeViaAgyCli, conversationKey } =
    await import("/src/open-sse/executors/agyCliExecutor.ts");
  const { shutdownAgyPool, runAgyPrompt, agyProcessCount } =
    await import("/src/open-sse/services/agyCliAcp.ts");
  const { getAntigravityConversationSessionId: sessionFor } =
    await import("/src/open-sse/services/antigravityIdentity.ts");
  const credentials = { connectionId: "conn1" };
  const history = new Map();

  async function turn(conversation, tools, text, system = "") {
    const contents = history.get(conversation) ?? history.set(conversation, []).get(conversation);
    contents.push({ role: "user", parts: [{ text }] });
    const body = {
      request: {
        sessionId: conversation,
        cwd: "/tmp",
        contents,
        systemInstruction: { parts: [{ text: system }] },
        ...(tools.length && { tools: [{ functionDeclarations: tools }] }),
      },
    };
    const { response } = await executeViaAgyCli({
      model: "agy/m0",
      body,
      stream: false,
      credentials,
    });
    const json = await response.json();
    assert.equal(response.status, 200, JSON.stringify(json));
    contents.push({ role: "model", parts: [{ text: "ok" }] });
    const log = readFileSync(logFile, "utf8")
      .trim()
      .split("\n")
      .map((l) => JSON.parse(l))
      .at(-1);
    if (process.env.MODE === "fixed") {
      assert.equal(log.inherited, false);
      assert.match(log.cwd, /^\/tmp\/omniroute-agy-bridge-/);
    }
    const calls = json.response.candidates[0].content.parts
      .filter((p) => p.functionCall)
      .map((p) => p.functionCall.name);
    return { calls, log, names: log.seen.map((t) => t.name) };
  }
  const tool = (name, props = { path: { type: "string" } }) => ({
    name,
    description: name,
    parameters: { type: "object", properties: props },
  });

  const refused = (r, names) => {
    assert.deepEqual(r.names, names, "agy listed " + r.names);
    assert.equal(r.log.perm, "reject");
    assert.deepEqual(r.calls, []);
  };
  const checks = [
    [
      "handoff of a declared tool",
      null,
      async () => {
        const r = await turn("c1", [tool("read")], "@@call:read");
        assert.deepEqual([r.names, r.log.perm, r.calls], [["read"], "allow", ["read"]]);
      },
    ],
    [
      "permission refuses undeclared tool",
      null,
      async () => refused(await turn("c2", [tool("read")], "@@call:shell"), ["read"]),
    ],
    [
      "permission refuses spoofed title",
      null,
      async () => refused(await turn("c3", [tool("read")], "@@spoof"), ["read"]),
    ],
    [
      "catalog growth reaches agy",
      null,
      async () => {
        await turn("c4", [tool("read")], "@@list");
        const r = await turn("c4", [tool("read"), tool("write")], "@@call:write");
        assert.deepEqual([r.names, r.calls], [["read", "write"], ["write"]]);
      },
    ],
    [
      "conversations keep separate catalogs",
      null,
      async () => {
        await turn("c5a", [tool("a")], "@@list");
        refused(await turn("c5b", [tool("b")], "@@call:a"), ["b"]);
      },
    ],
    [
      "explicit session ids give stable distinct keys",
      null,
      () => {
        const key = (id) =>
          conversationKey(credentials, { request: { sessionId: sessionFor(credentials, id) } });
        assert.equal(key("ses_A"), key("ses_A"));
        assert.notEqual(key("ses_A"), key("ses_B"));
      },
    ],
    [
      "D1 removed tool is no longer listed or allowed",
      ["baseline"],
      async () => {
        await turn("d1", [tool("read"), tool("write")], "@@list");
        refused(await turn("d1", [tool("read")], "@@call:write"), ["read"]);
      },
    ],
    [
      "D2 narrowed schema reaches agy",
      ["baseline"],
      async () => {
        await turn("d2", [tool("write", { path: {}, mode: {} })], "@@list");
        const r = await turn("d2", [tool("write", { path: {} })], "@@list");
        assert.deepEqual(
          Object.keys(r.log.seen[0].inputSchema.properties),
          ["path"],
          "agy still sees the old schema",
        );
      },
    ],
    [
      "D3 handoff refuses an undeclared tool that bypassed permission",
      ["baseline"],
      async () => {
        const r = await turn("d3", [tool("read")], "@@bypass:shell");
        assert.deepEqual(r.calls, [], "handed off " + r.calls + " (agy call: " + r.log.call + ")");
      },
    ],
    [
      "D4 unrelated conversations without a session id get distinct keys",
      ["baseline"],
      () => {
        const key = () => conversationKey(credentials, {});
        assert.notEqual(key(), key(), "account-wide fallback key shared");
      },
    ],
  ];

  const mode = process.env.MODE;
  if (mode === "fixed")
    checks.push([
      "isolated quota turns: no bridge, credits off, cancellation, expiry and disposal",
      null,
      async () => {
        const { pingAgyAccount } = await import("/src/open-sse/services/agyCliAcp.ts");
        const home = "/tmp/accounts/aaaaaaaaaaaaaaaa";
        const model = "gemini-helium-low";
        assert.equal(await pingAgyAccount(home, model, Date.now()), false);
        assert.equal(await pingAgyAccount(home, model, Date.now() + 15000), true);
        assert.equal(await pingAgyAccount(home, "gemini-helium-medium", Date.now() + 15000), false);
        assert.equal(agyProcessCount(), 0);
        const entries = readFileSync(home + "/ping.log", "utf8")
          .trim()
          .split("\n")
          .map(JSON.parse);
        assert.deepEqual(
          entries,
          [model, "gemini-helium-medium"].map((model) => ({
            model,
            text: "Reply 1",
            settings: { useG1Credits: false },
            bridge: false,
          })),
        );
      },
    ]);
  if (mode === "fixed")
    checks.push([
      "literal system and user text, wrapper and native append, unchanged 429",
      null,
      async () => {
        const system = "You are OpenCode.\nx-anthropic-billing-header: fixture";
        const user = "You are Codex, an agent based on GPT-5.";
        for (const append of [false, true]) {
          process.env.AGY_BRIDGE_SYSTEM_APPEND = append ? "1" : "0";
          const { log } = await turn("literal-" + append, [], user, system);
          assert.equal(log.appended, append ? system : undefined);
          assert.equal(log.text.includes(system), !append);
          assert.ok(log.text.includes(user));
        }
        const changed = await turn("literal-true", [], "next", "Changed instructions");
        assert.equal(changed.log.appended, "Changed instructions");
        assert.ok(!changed.log.text.includes(system));
        const { turnFailure } = await import("/src/open-sse/services/agyCliProtocol.ts");
        const error = turnFailure("code 429: Resource has been exhausted", "", system);
        assert.equal(error.status, 429);
        assert.doesNotMatch(error.message, /system prompt|OpenCode/i);
      },
    ]);
  if (mode === "fixed")
    checks.push([
      "pool protects startup and active turns, evicts idle sessions and expires cancellations",
      null,
      async () => {
        process.env.AGY_BRIDGE_MAX_PROCS = "2";
        process.env.AGY_BRIDGE_IDLE_MS = "10000";
        const run = (conversationId, extra = {}) =>
          runAgyPrompt({
            ...credentials,
            conversationId,
            workDir: "/tmp",
            parts: [{ type: "text", text: "hello" }],
            ...extra,
          });
        const entered = Promise.withResolvers();
        const release = Promise.withResolvers();
        const active = run("active", {
          parts: [{ type: "text", text: "@@call:read" }],
          tools: [{ name: "read", inputSchema: { type: "object", properties: {} } }],
          onToolCall: () => {
            entered.resolve();
            return release.promise.then(() => {
              throw new Error("synthetic tool failure");
            });
          },
        });
        try {
          const second = run("second");
          await assert.rejects(run("active"), { status: 409 });
          await assert.rejects(run("full"), { status: 503 });
          await Promise.race([
            entered.promise,
            active.then(() => assert.fail("missing tool call")),
          ]);
          await second;
          process.env.AGY_BRIDGE_IDLE_MS = "150";
          await run("replacement");
          await delay(250);
          assert.equal(agyProcessCount(), 1);
        } finally {
          release.resolve();
          await active;
        }
        const abort = new AbortController();
        const cold = run("cancel", { signal: abort.signal });
        abort.abort();
        assert.equal((await cold).stopReason, "cancelled");
        await delay(250);
        assert.equal(agyProcessCount(), 0);
      },
    ]);
  let bad = 0;
  for (const [name, openIn, run] of checks) {
    const expectOpen = openIn?.includes(mode) ?? false;
    let failure = null;
    try {
      await run();
    } catch (e) {
      failure = e;
    }
    await shutdownAgyPool();
    if (failure && /EAGAIN|timed out|ENOMEM/.test(failure.message)) throw failure;
    const ok = expectOpen === !!failure;
    if (!ok) bad++;
    const note = failure ? String(failure.message).split("\n")[0].slice(0, 160) : "";
    console.log(
      (failure ? "FAIL" : "PASS") +
        " " +
        (ok ? (expectOpen ? "(known defect)" : "(control)    ") : "(UNEXPECTED)") +
        " " +
        name +
        (note ? " — " + note : ""),
    );
  }
  console.log(
    bad
      ? bad + " unexpected outcome(s) in " + mode + " mode"
      : mode + " mode: all outcomes as expected",
  );
  process.exit(bad ? 1 : 0);
}
