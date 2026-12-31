#!/usr/bin/env nu

const HERE = path self .
const PITCHFORK = path self ../pitchfork.toml
const COMMON = [--pull=never --user '1000:1000' --cap-drop ALL --security-opt no-new-privileges]

def init-volume [volume: string, stock: string] {
  # Populate the new volume with the image's UID 1000 data-directory ownership.
  ^docker run --rm ...$COMMON --network none -v $"($volume):/app/data" --entrypoint node $stock -e 'const fs = require("node:fs"); fs.accessSync("/app/data", fs.constants.W_OK); require("node:assert/strict").deepEqual(fs.readdirSync("/app/data"), []);'
}

def --wrapped redis-cli [cache: string, ...args: string] {
  ^docker exec $cache redis-cli --raw ...$args
}

def start [mode: string, app: string, cache: string, stock: string, redis: string, av: string, rv: string, work: string] {
  print $"Starting ($mode)"
  ^docker run -d ...$COMMON --network none --name $cache --mount $"type=volume,source=($rv),target=/data,volume-nocopy" $redis redis-server --save 60 1 --loglevel warning out> /dev/null
  for i in 1..20 {
    let ping = (redis-cli $cache ping | complete)
    if $ping.exit_code == 0 and ($ping.stdout | str trim) == 'PONG' { break }
    sleep 1sec
  }
  if (redis-cli $cache ping | str trim) != 'PONG' {
    error make {msg: 'Redis did not become ready'}
  }

  let restore = ($mode == "entrypoint")
  let args = [--init --network $"container:($cache)" --name $app --stop-timeout 40 -v $"($av):/app/data" -e REDIS_URL=redis://127.0.0.1:6379 -e $"OMNIROUTE_RESTORE_CONNECTIONS=($restore)" -e OMNIROUTE_DISPOSABLE=true]
  let mode_args = (match $mode {
    'previous' => [--env-file app.env --entrypoint node $stock dev/run-standalone.mjs]
    'entrypoint' | 'rollback' => {
      let image = (if $mode == 'rollback' { $stock } else { 'acp-check:local' })
      [-e OMNIROUTE_CATALOG=/app/catalog.toml -v $"($env.PWD)/($mode).toml:/app/catalog.toml:ro" -v $"($work)/cache:/cache:ro" -v $"($env.PWD)/fnox.toml:/app/fnox.toml:ro" $image]
    }
    'mock' => [--env-file app.env -v $"($HERE)/tool-check.mjs:/tmp/fake-agy.mjs:ro" -e AGY_PATH=/tmp/fake-agy.mjs --entrypoint node acp-check:local dev/run-standalone.mjs]
    _ => { error make {msg: $"Unknown integration mode: ($mode)"} }
  })
  ^docker run -d ...$COMMON ...$args ...$mode_args out> /dev/null
  for i in 1..300 {
    if (^docker inspect -f '{{.State.Running}}' $app | str trim) != 'true' {
      error make {msg: $"($mode) app stopped before becoming healthy"}
    }
    if $mode in ['entrypoint' 'rollback'] {
      let provision = (^docker exec $app node -e 'const { existsSync } = require("node:fs"); console.log(existsSync("/tmp/provision.failed") ? "failed" : existsSync("/tmp/provision.done") ? "done" : "waiting");' | str trim)
      if $provision == 'failed' { error make {msg: 'Provisioning failed'} }
      if $provision != 'done' { sleep 1sec; continue }
    }
    let health = (^docker exec $app node healthcheck.mjs | complete)
    if $health.exit_code == 0 { return }
    sleep 1sec
  }
  error make {msg: $"($mode) app did not become healthy"}
}

def stop [app: string, cache: string] {
  ^docker stop $app out> /dev/null
  let status = (^docker inspect -f '{{.State.OOMKilled}}:{{.State.ExitCode}}' $app | str trim)
  if $status not-in ['false:0', 'false:143'] {
    error make {msg: 'Unclean app shutdown'}
  }
  if (redis-cli $cache SAVE | str trim) != 'OK' {
    error make {msg: 'Redis snapshot failed'}
  }
  ^docker stop $cache out> /dev/null
  if (^docker inspect -f '{{.State.ExitCode}}' $cache | str trim) != '0' {
    error make {msg: 'Unclean Redis shutdown'}
  }
  ^docker rm $app $cache out> /dev/null
}

def probe [app: string, phase: string] {
  open --raw ($HERE | path join probe.mjs) | ^docker exec -i --env-file app.env $app node --input-type=module - $phase
}

def check-count [cache: string, expected: string] {
  let keys = (redis-cli $cache --scan --pattern 'omniroute:rl:api_key:*:1000000000:*' | lines)
  if ($keys | length) != 1 or ($keys.0 | is-empty) {
    error make {msg: 'Expected one Redis application counter key'}
  }
  if (redis-cli $cache GET $keys.0 | str trim) != $expected or (redis-cli $cache TTL $keys.0 | str trim | into int) <= 0 {
    error make {msg: $"Expected a Redis application counter of ($expected) with positive TTL"}
  }
  print $"Redis application counter = ($expected)"
}

def diagnostics [app: string, cache: string] {
  let status = (^docker inspect -f '{{.Name}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}}' $app $cache | complete)
  print -e --no-newline $status.stdout
  let logs = (^docker logs $app | complete)
  let events = ([$logs.stdout $logs.stderr] | parse -r '(?<event>FATAL: fnox export failed|Invalid agy cache|ERR_[A-Z_]+|SQLITE_[A-Z_]+|ENOENT|EACCES|EAGAIN|ECONNREFUSED|ETIMEDOUT|\[provision\] (?:healthcheck passed|completed successfully|failed|could not list))')
  if ($events | is-not-empty) {
    $events | get event | sort | uniq --count | first 30 | print -e
  }
}

def main [dir: string, stock: string] {
  if $env.GITHUB_ACTIONS? != 'true' {
    error make {msg: 'Integration qualification requires a GitHub Actions runner'}
  }
  let run = ($env.GITHUB_RUN_ID? | default '')
  let attempt = ($env.GITHUB_RUN_ATTEMPT? | default '')
  if $run !~ '^[0-9]+$' or $attempt !~ '^[0-9]+$' {
    error make {msg: 'Numeric GITHUB_RUN_ID and GITHUB_RUN_ATTEMPT are required'}
  }
  if $stock !~ '^docker\.io/cheaperinference/omniroute:[^\s@]+@sha256:[a-f0-9]{64}$' {
    error make {msg: 'Expected a digest-pinned stock fixture image'}
  }
  let work = ($dir | path expand --strict)
  let redis_pins = (open $PITCHFORK | get daemons | select omniroute-redis omniroute-test-redis | values
    | each {|daemon| $daemon.run | split row --regex '\s+' | where {|arg| $arg starts-with 'docker.io/library/redis:' } }
    | flatten | uniq)
  if ($redis_pins | length) != 1 or $redis_pins.0 !~ '^docker\.io/library/redis:alpine@sha256:[a-f0-9]{64}$' {
    error make {msg: 'Expected one shared digest-pinned Redis image in pitchfork.toml'}
  }
  let redis = $redis_pins.0
  ^docker pull $redis out> /dev/null
  ^docker pull $stock out> /dev/null
  let previous = 'ghcr.io/aguimbao/omniroute:2.1.0@sha256:1a6dd4228dcb09f2e69d7237a80fdc24d2417a40ea12205376af0ecca240aad5'
  ^docker pull $previous out> /dev/null

  let app = $"acp-($run)-($attempt)-app"
  let cache = $"acp-($run)-($attempt)-cache"
  let scratch = (mktemp -d -p $work '.integration-XXXXXXXX')
  mut volumes = []
  let failure = (try {
    cd $scratch
    umask rwx------ | ignore
    let credentials = ([JWT_SECRET STORAGE_ENCRYPTION_KEY API_KEY_SECRET OMNIROUTE_API_KEY] | reduce --fold {} {|name, acc|
      let value = (^openssl rand -hex 32 | str trim)
      if $value !~ '^[a-f0-9]{64}$' { error make {msg: 'Invalid synthetic credential output'} }
      $acc | insert $name $value
    })
    let snapshot = (with-env $credentials {
      cd ($HERE | path join ../scripts)
      ^node --input-type=module -e '
        import { seal } from "./snapshot.mjs";
        const email = "acp@example.invalid";
        const cliState = Buffer.from(JSON.stringify({id_token_email: email, token: {refresh_token: "synthetic"}})).toString("base64");
        process.stdout.write(seal({
          version: 1,
          agyAcp: [{version: 1, accountId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", email, name: "Offline ACP", cliState, isActive: false}],
          codex: [{email: "codex@example.invalid", name: "Offline Codex", isActive: false,
            accessToken: "synthetic-access", refreshToken: "synthetic-refresh", idToken: null,
            expiresAt: null, workspaceId: null, chatgptUserId: null}],
        }, process.env.STORAGE_ENCRYPTION_KEY));'
    })
    $credentials | transpose name value | each {|row| $"($row.name)=($row.value)(char nl)" } | str join | save --raw app.env
    {
      secrets: { PROTON_PASS_CREDENTIALS: { default: 'false' } }
      profiles: { omniroute: { secrets: ($credentials | insert OMNIROUTE_CONNECTIONS $snapshot | items {|name, value| { $name: { default: $value } }} | into record) } }
    } | to toml | save --raw fnox.toml
    # Exercise the mounted override independently of the release-time provider selection.
    let selection = {
      version: 1, combos: [], deactivate: []
      providers: [{id: agy} {id: codex, oauth: codex} {id: nara} {id: zylo-api}]
      models: {
        agy: {'gemini-4-hydrogen-low': {}}
        codex: {'gpt-6.2-sol': {output: 128000}}
        nara: {'glm-5.3-flash-free': {context: 256000}}
        zylo-api: {'glm-5.3-flash': {context: 1048576}, 'kimi-k3.1-pro': {context: 1048576}}
      }
    }
    $selection | to toml | save --raw rollback.toml
    $selection | merge (open ($HERE | path join policy.toml)) | to toml | save --raw entrypoint.toml
    ^chmod 0444 fnox.toml rollback.toml entrypoint.toml
    let packaged = (^docker run --rm ...$COMMON --network none --entrypoint sha256sum acp-check:local /opt/catalog.toml | split row ' ' | first)
    if $packaged != (open --raw ($HERE | path join ../runtime/catalog.toml) | hash sha256) {
      error make {msg: 'Packaged catalog does not match the release snapshot'}
    }

    for i in 1..2 {
      let volume = (^docker volume create | str trim)
      $volumes = ($volumes | append $volume)
      init-volume $volume $stock
    }
    let av = $volumes.0
    let rv = $volumes.1
    start previous $app $cache $previous $redis $av $rv $work
    ^docker exec $cache redis-server --version
    probe $app seed
    check-count $cache 1
    stop $app $cache
    for v in [$av $rv] {
      ^docker run --rm ...$COMMON --network none -v $"($v):/app/data:ro" --entrypoint tar $stock -C /app/data -cf - . out> $"($v).tar"
    }
    ^sha256sum $"($av).tar" $"($rv).tar" out> pair.sha256

    start entrypoint $app $cache $stock $redis $av $rv $work
    check-count $cache 1
    probe $app candidate
    check-count $cache 2
    stop $app $cache
    print 'PASS Nu, synthetic fnox, provisioning, Redis enforcement'
    open --raw ($HERE | path join probe.mjs)
      | ^docker run --rm -i ...$COMMON --network none -v $"($av):/app/data" --entrypoint node acp-check:local --input-type=module - fixture
    start mock $app $cache $stock $redis $av $rv $work
    check-count $cache 2
    probe $app mock
    stop $app $cache
    print 'PASS bundled ACP and candidate recreation'

    ^sha256sum --check pair.sha256
    for v in [$av $rv] {
      let volume = (^docker volume create | str trim)
      $volumes = ($volumes | append $volume)
      init-volume $volume $stock
      open --raw $"($v).tar"
        | ^docker run --rm -i ...$COMMON --network none -v $"($volume):/app/data" --entrypoint tar $stock -C /app/data -xf -
    }
    # The retired musl CLI is available only in the separate local entrypoint rehearsal.
    start previous $app $cache $previous $redis $volumes.2 $volumes.3 $work
    check-count $cache 1
    probe $app recovery
    check-count $cache 2
    stop $app $cache
    print 'PASS 2.1.0 standalone data recovery on fresh application and Redis volumes'
    null
  } catch {|err| $err })

  if $failure != null {
    let code = ($failure.exit_code? | default 1)
    print -e $"Integration failed \(exit ($code)\): ($failure.msg)"
    try { diagnostics $app $cache } catch {|err| print -e $"Integration diagnostics failed: ($err.msg)" }
  }
  let created = $volumes
  let cleanup_failure = (try {
    try {
      let stopped = (^docker rm -f $app $cache | complete)
      let errors = ($stopped.stderr | lines | where {|line| $line !~ '^Error response from daemon: No such container: ' })
      if $stopped.exit_code != 0 and (($errors | is-not-empty) or ($stopped.stderr | is-empty)) {
        error make {msg: 'Could not remove integration containers'}
      }
    } finally {
      try {
        if ($created | is-not-empty) { ^docker volume rm ...$created out> /dev/null }
      } finally {
        cd $work
        rm --recursive --force $scratch
      }
    }
    null
  } catch {|err| $err })
  if $failure != null {
    if $cleanup_failure != null { print -e $"Integration cleanup failed: ($cleanup_failure.msg)" }
    error make $failure
  }
  if $cleanup_failure != null { error make $cleanup_failure }
}
