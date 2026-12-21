#!/usr/bin/env nu

use launch.nu [binary version]

const HERE = path self .
const CONTAINERFILE = path self ../Containerfile

def main [] {
  if $env.GITHUB_ACTIONS? != 'true' or $env.RUNNER_ARCH? != 'X64' {
    error make {msg: 'Hosted qualification requires an X64 GitHub Actions runner'}
  }
  if ($env.RUNNER_TEMP? | is-empty) {
    error make {msg: 'RUNNER_TEMP is required'}
  }
  $env.TMPDIR = ($env.RUNNER_TEMP | path expand --strict)
  ^df -h / $env.TMPDIR
  let memory = (open --raw /proc/meminfo | lines | parse -r '^MemAvailable:\s+(?<kib>\d+) kB$')
  if ($memory | length) != 1 or ($memory.0.kib | into int) < (12 * 1024 * 1024) {
    error make {msg: 'Need 12 GiB available for webpack and BuildKit'}
  }
  print $"MemAvailable: ($memory.0.kib) kB"

  let stock = (open --raw $CONTAINERFILE | lines
    | parse -r '^# FROM (?<image>docker\.io/cheaperinference/omniroute:.*)$')
  if ($stock | length) != 1 or $stock.0.image !~ '^docker\.io/cheaperinference/omniroute:[^\s@]+@sha256:[a-f0-9]{64}$' {
    error make {msg: 'Expected one digest-pinned stock rollback image in Containerfile'}
  }

  let work = (mktemp -d -p $env.TMPDIR 'acp-XXXXXXXX')
  try {
    AGY_BUILD_DIR=$work ^nu --no-config-file ($HERE | path join build.nu) docker acp-check:local
    let cache = ($work | path join cache)
    mkdir $cache
    let bin = ($cache | path join $"agy-($binary)")
    # Keep mise and setup under the image UID; the runner owns the exported file.
    ^docker run --rm --user 1000:1000 --tmpfs /cache:uid=1000,gid=1000,mode=0700,exec,size=1g --cap-drop ALL --security-opt no-new-privileges --entrypoint nu acp-check:local --no-config-file -c '^/usr/local/bin/setup-agy setup; ^cat $env.AGY_PATH' out> $bin
    if (open --raw $bin | hash sha256) != $binary { error make {msg: 'Invalid exported agy executable'} }
    ^chmod 0555 $bin
    open --raw ($HERE | path join hosted-check.mjs)
      | ^timeout 30s docker run --rm -i --network none --read-only --tmpfs /tmp:uid=1000,gid=1000,mode=0700 --cap-drop ALL --security-opt no-new-privileges -e HOME=/tmp -v $"($cache):/cache:ro" --entrypoint node acp-check:local --input-type=module - $binary $version
    ^nu --no-config-file ($HERE | path join oci-check.nu) ($work | path join build upstream) $bin
    ^nu --no-config-file ($HERE | path join integration.nu) $work $stock.0.image
  } finally {
    rm --recursive --force $work
  }
}
