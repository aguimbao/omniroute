#!/usr/bin/env nu

use catalog.nu [load-catalog]

def --wrapped main [...cmd] {
  rm --force /tmp/provision.done /tmp/provision.failed
  ^/usr/local/bin/setup-agy verify
  let catalog = (load-catalog ($env.OMNIROUTE_CATALOG? | default /opt/catalog.toml))
  let creds = (fnox get PROTON_PASS_CREDENTIALS | complete)
  if $creds.exit_code == 0 and ($creds.stdout | str trim) == "true" {
    $env.PROTON_PASS_KEY_PROVIDER = "fs"
    mise run setup-pass-cli
  }

  let exported = (fnox export --all --format json | complete)
  if $exported.exit_code != 0 {
    print -e "FATAL: fnox export failed"
    exit 1
  }
  $exported.stdout | from json | get -o secrets | default {} | load-env

  for v in [JWT_SECRET STORAGE_ENCRYPTION_KEY API_KEY_SECRET OMNIROUTE_API_KEY] {
    let val = $env | get -o $v | default ""
    if ($val | is-empty) {
      print -e $"FATAL: ($v) is not set after env resolution"
      exit 1
    }
    if ($val =~ '(?i)(pass://|\{\{|replace_with|change_me)') {
      print -e $"FATAL: ($v) looks unresolved (placeholder/reference left) — check fnox.toml / vault grants"
      exit 1
    }
  }

  let flags = ($catalog.featureFlags? | default {})
  $flags | items {|k, v| {($k): ($v | into string)} } | into record | load-env
  if 'codex' in ($catalog.settings?.cliCompatProviders? | default []) { $env.CLI_COMPAT_CODEX = '1' }
  $env.OMNIROUTE_AGY_PING_HOMES = ($catalog.settings?.agyPingHomes? | default [] | str join ',')
  with-env {PROVISION_CATALOG: ($catalog | to json -r)} { ^sh -c 'mise run provision &' }

  hide-env --ignore-errors OMNIROUTE_CONNECTIONS
  exec ...$cmd
}
