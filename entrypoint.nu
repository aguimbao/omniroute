#!/usr/bin/env nu

use catalog.nu [load-catalog]

def begin-restore [dir: path, disposable: bool] {
  let pending = ($dir | path join .provision-pending)
  let receipt = ($dir | path join .oauth-saved)
  if ($pending | path type) != null {
    error make {msg: 'Previous restore incomplete; preserve the volume and review recovery'}
  }
  if $disposable or (ls --all --short-names $dir | is-empty) {
    '' | save --raw $pending
    return
  }
  if ($receipt | path type) != 'file' or ($dir | path join storage.sqlite | path type) != 'file' {
    error make {msg: 'Unsaved OAuth state; review local changes before running down or restoring a backup'}
  }
  if (open --raw $receipt) != ($env.OMNIROUTE_CONNECTIONS | hash sha256) {
    error make {msg: 'Vault snapshot changed since down; preserve both copies and review recovery'}
  }
  # Consume the receipt before the first database write, even if the process is killed.
  mv $receipt $pending
}

def --wrapped main [...cmd] {
  rm --force /tmp/oauth-restored /tmp/provision.done /tmp/provision.failed /tmp/provision.degraded
  ^/usr/local/bin/setup-agy verify
  let catalog = (load-catalog ($env.OMNIROUTE_CATALOG? | default /opt/catalog.toml))
  let disposable = ($env.OMNIROUTE_DISPOSABLE? == 'true')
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

  if $env.OMNIROUTE_RESTORE_CONNECTIONS? == 'true' {
    for mapping in ($catalog.providers | where {|m| 'env' in $m}) {
      let value = ($env | get -o $mapping.env | default '' | str trim)
      if ($value | is-empty) or $value =~ '(?i)(pass://|\{\{|^placeholder|^replace_with|^change_me)' {
        error make {msg: 'Missing configured provider key; refusing reconciliation'}
      }
    }
    if ($env.OMNIROUTE_CONNECTIONS? | default '') !~ '^connections:v1:[\w-]+$' {
      error make {msg: 'Run the snapshot-capable down before starting this image'}
    }
    begin-restore /app/data $disposable
  }

  let flags = ($catalog.featureFlags? | default {})
  $flags | items {|k, v| {($k): ($v | into string)} } | into record | load-env
  if 'codex' in ($catalog.settings?.cliCompatProviders? | default []) { $env.CLI_COMPAT_CODEX = '1' }
  $env.OMNIROUTE_AGY_PING_ACCOUNTS = ($catalog.settings?.agyPingAccounts? | default [] | str join ',')
  with-env {PROVISION_CATALOG: ($catalog | to json -r)} { ^sh -c 'mise run provision &' }

  if $env.OMNIROUTE_RESTORE_CONNECTIONS? != 'true' { hide-env --ignore-errors OMNIROUTE_CONNECTIONS }
  exec ...$cmd
}
