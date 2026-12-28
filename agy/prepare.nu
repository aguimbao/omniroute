use ../catalog.nu [stack-catalog]
use check.nu
use launch.nu [binary]

const launcher = path self launch.nu
const base = 'node:26.15.1-trixie-slim'
const builder = 'sha256:a74d637856659a6f5bb7e8e815a0c9c0be1901711ae0d0279c1e8a53e8d0c27e'

export def main [repo: string, router: string, work: string] {
  if not ($work | str starts-with '/') or (($work | path dirname | path type) != 'dir') {
    error make {msg: 'Pass a new absolute work directory under an existing directory'}
  }
  let router = ($router | path expand --strict)
  let upstream = ($work | path join upstream)
  let context = ($work | path join router)
  let mise = ($context | path join .mise)
  mkdir --fail-if-exists $work
  check $repo $upstream

  cp ($router | path join scripts agy-state.mjs) ($router | path join scripts snapshot.mjs) ($router | path join agy restore.mjs) $upstream
  let boot = ($upstream | path join src instrumentation-node.ts)
  let original = (open --raw $boot)
  let anchor = '  await ensureDbReadyForBoot();'
  if ($original | split row $anchor | length) != 2 { error make {msg: 'Unexpected database boot hook'} }
  let hook = (open --raw ($router | path join agy snapshot-hook.ts))
  $original | str replace $anchor ($anchor + (char nl) + $hook) | save -f --raw $boot

  mkdir $mise
  cp ($router | path join .miserc.toml) ($router | path join entrypoint.nu) ($router | path join catalog.nu) (stack-catalog ($router | path join runtime)) $context
  cp ($upstream | path join src/shared/constants/providers/noauth.ts) $context
  cd ($router | path join .mise)
  let locks = (glob --no-dir 'mise*.lock')
  if ($locks | is-empty) { error make {msg: 'No mise lock files found'} }
  cp config.toml config.proton-pass.toml config.fnox.toml config.app.toml ...$locks $mise

  let dockerfile = ($upstream | path join Dockerfile)
  let base_line = $"FROM ($base) AS base"
  let stages = (open --raw $dockerfile | lines | take until {|line| $line =~ '^FROM runner-base AS runner-web' })
  if (not ($stages | any {|line| $line == $base_line })) or (not ($stages | any {|line| $line =~ '^FROM runtime-os AS runner-base' })) {
    error make {msg: 'Unexpected upstream Dockerfile stages'}
  }
  # Node needs a stable path to the MCP server outside the standalone bundle.
  $stages
  | each {|line| if $line == $base_line { $"FROM docker.io/library/($base)@($builder) AS base" } else { $line } }
  | append [
    'USER 0:0'
    'RUN apk add --no-cache curl=8.24.0-r0'
    'COPY --from=builder /app/open-sse/lib/agy-mcp-server.mjs /opt/agy-mcp-server.mjs'
    'USER 1000:1000'
    ''
  ]
  | str join (char nl)
  | save --raw --force $dockerfile

  if $binary !~ '^[0-9a-f]{64}$' { error make {msg: 'Invalid agy executable digest'} }
  cp $launcher ($context | path join setup-agy)
  let containerfile = ($context | path join Containerfile)
  cp ($router | path join Containerfile) $containerfile
  if not (open --raw $containerfile | lines | any {|line| $line == 'FROM localhost/omniroute-acp-base:local' }) {
    error make {msg: 'Missing local ACP base image stage'}
  }
  $"ENV AGY_PATH=/cache/agy-($binary) AGY_CLI_ACCOUNTS_DIR=/app/data/agy-homes AGY_CLI_TRANSPORT=acp AGY_BRIDGE_SYSTEM_APPEND=1\n"
  | save --raw --append $containerfile
  if (($upstream | path join open-sse/services/antigravityPromptCloak.ts | path type) != null) {
    error make {msg: 'Unexpected upstream Antigravity prompt cloaking'}
  }
}
