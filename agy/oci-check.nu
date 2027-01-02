#!/usr/bin/env nu

use launch.nu binary

const HERE = path self .
const REPO = path self ..

def main [source: string, executable: string] {
  let src = ($source | path expand --strict)
  let bin = ($executable | path expand --strict)
  if ($executable | path type) != 'file' or (open --raw $bin | hash sha256) != $binary {
    error make {msg: 'Invalid agy qualification binary'}
  }
  let bases = (open --raw ($src | path join Dockerfile) | lines
    | parse -r '^FROM (?<image>\S+) AS runtime-os$')
  if ($bases | length) != 1 or $bases.0.image !~ '^[^@]+@sha256:[a-f0-9]{64}$' {
    error make {msg: 'Expected one digest-pinned runtime-os image in upstream Dockerfile'}
  }

  let work = (mktemp -d -p $REPO '.native-XXXXXXXX')
  try {
    let upstream = ($src | path join open-sse)
    let fixture = ($work | path join src open-sse)
    let files = {
      services: [agyAcpConnection agyAgentText agyCliAcp agyCliLogin agyCliModels antigravityQuotaFamily agyCliPlatform agyCliProtocol agyMcpBridge agyPromptRender agyTransport antigravityIdentity antigravity429Engine]
      'services/usage': [agyCli antigravityWeeklyQuota quota scalars]
      config: [antigravityUpstream]
      'vendor/agy-cli': [toolSchema]
      executors: [agyCliExecutor]
      utils: [registeredDataDir registeredConnectionStore]
    }
    for group in ($files | transpose dir names) {
      let dest = ($fixture | path join $group.dir)
      mkdir $dest
      for name in $group.names {
        cp ($upstream | path join $group.dir $"($name).ts") $dest
      }
    }
    cp ($upstream | path join lib agy-mcp-server.mjs) $work
    cp ($REPO | path join scripts snapshot.mjs) ($REPO | path join scripts agy-state.mjs) ($REPO | path join scripts export-connections.mjs) ($work | path join src)
    cp ($src | path join src lib oauth utils agyAcpAccounts.ts) ($work | path join src)
    for name in [native.mjs tool-check.mjs oci-runner.mjs restore.mjs restore.test.mjs] {
      cp ($HERE | path join $name) ($work | path join src)
    }

    'export function createAntigravityCliFetch() { throw Error("HTTP disabled") }' | save --raw ($fixture | path join utils antigravityGoFetch.ts)
    'export function getAntigravityContentHeaders() { throw Error("HTTP disabled") }' | save --raw ($fixture | path join services antigravityHeaders.ts)
    'export function buildErrorBody(status,message) { return {error:{status,message}} }' | save --raw ($fixture | path join utils error.ts)
    'export const ANTIGRAVITY_DEFAULT_SYSTEM="default"' | save --raw ($fixture | path join config constants.ts)
    'export function markConnectionQuotaExhausted() { throw Error("unexpected quota mutation") }' | save --raw ($fixture | path join executors antigravity.ts)
    'export const estimateTokens = text => Math.ceil(JSON.stringify(text ?? "").length / 4)' | save --raw ($fixture | path join services contextManager.ts)

    [
      $"FROM ($bases.0.image)"
      'RUN apk add --no-cache nodejs-24=24.22.3-r2 ca-certificates-bundle=20261118-r0'
      'COPY --chown=1000:1000 src/ /src/'
      'COPY --chmod=0444 agy-mcp-server.mjs /opt/agy-mcp-server.mjs'
      'USER 1000:1000'
      'WORKDIR /src'
      'ENTRYPOINT ["node", "oci-runner.mjs"]'
      ''
    ] | str join (char nl) | save --raw ($work | path join Dockerfile)
    ^docker build --tag agy-qualification:local $work
    ^docker run --rm --network none --read-only --tmpfs /tmp:exec --cap-drop ALL --security-opt no-new-privileges -v $"($bin):/agy:ro" agy-qualification:local
  } finally {
    rm --recursive --force $work
  }
}
