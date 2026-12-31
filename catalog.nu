use std/assert

def fields [row: record, allowed: list] {
  assert ($row | columns | all {|k| $k in $allowed }) 'Unknown catalog field'
}

def slug [id: string] {
  assert ($id =~ '^[a-z0-9][a-z0-9-]*$') 'Invalid provider or connection name'
}

# Credentials and destinations must be trusted independently of catalog selections.
def check-binding [p: record] {
  let aliases = {nvidia: NVIDIA_NIM, kilo-gateway: KILO, zylo-api: ZYLO, nara: NARAROUTER}
  let stem = ($aliases | get -o $p.id | default ($p.id | str uppercase | str replace --all '-' '_'))
  if ('prefix' in $p) or ('baseUrl' in $p) or ($p.id | str starts-with 'openai-compatible-') {
    assert ($p.id == 'openai-compatible-chat-gonka-broker' and $p.prefix == 'gonka-broker' and $p.baseUrl == 'https://proxy.gonkabroker.com/v1' and $p.env == 'GONKA_BROKER_API_KEY') 'Unapproved compatible endpoint'
  } else if 'env' in $p {
    assert ($stem not-in [OMNIROUTE GONKA_BROKER NVIDIA_NIM KILO ZYLO NARAROUTER] or $p.id in $aliases) 'Reserved credential name'
    assert ($p.env =~ ('^' + $stem + '_API_KEY(_[0-9]+)?$')) 'Invalid provider credential binding'
  }
  if 'settings' in $p {
    assert ($p.id == 'tokenrouter' and $p.settings == {consoleApiKey: TOKENROUTER_MANAGEMENT_KEY}) 'Invalid provider settings binding'
  }
  if 'oauth' in $p { assert ($p.oauth == 'codex' and $p.id == 'codex' and 'env' not-in $p) 'Invalid OAuth binding' }
}

export def validate-catalog [c: record] {
  fields $c [version providers models combos deactivate settings featureFlags]
  let settings = ($c.settings? | default {})
  fields $settings [sidebarActivePreset cliCompatProviders codexAutoPing agyPingAccounts fallbackStrategy sessionAffinityTtlMs]
  if 'agyPingAccounts' in $settings {
    let ids = $settings.agyPingAccounts
    assert equal ($ids | describe --detailed | get type) list
    assert (($ids | is-not-empty) and ($ids | uniq | length) == ($ids | length)) 'Expected distinct ACP account IDs'
    assert ($ids | all {|h| ($h | describe) == 'string' and $h =~ '^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$' }) 'Invalid ACP account ID'
    assert ('agy' in $c.models) 'Missing agy models'
  }
  if 'fallbackStrategy' in $settings { assert equal $settings.fallbackStrategy 'fill-first' }
  if 'sessionAffinityTtlMs' in $settings {
    assert equal ($settings.sessionAffinityTtlMs | describe) int
    assert equal $settings.sessionAffinityTtlMs 86400000
  }
  if 'sidebarActivePreset' in $settings { assert equal $settings.sidebarActivePreset 'all' }
  if 'cliCompatProviders' in $settings { assert equal $settings.cliCompatProviders [codex] }
  if 'codexAutoPing' in $settings {
    assert equal $settings.codexAutoPing 'all-oauth'
    assert ($c.providers | any {|p| $p.id == 'codex' and $p.oauth? == 'codex'}) 'Missing Codex OAuth declaration'
  }
  let flags = ($c.featureFlags? | default {})
  fields $flags [DISABLE_CONTEXT_WINDOW_CHECKS RADAR_ENABLED]
  for value in ($flags | values) { assert equal ($value | describe) bool }
  assert equal ($c.version | describe) int
  assert equal $c.version 1
  for rows in [$c.providers $c.combos $c.deactivate] { assert (($rows | describe --detailed | get type) in [list table]) 'Expected array' }
  assert ($c.providers | is-not-empty) 'Empty provider list'
  mut owners = {}
  mut connections = []
  mut credentials = []
  for p in $c.providers {
    fields $p [id name env oauth prefix baseUrl manualModels settings]
    slug $p.id
    let name = ($p.name? | default auto)
    slug $name
    let identity = $"($p.id)/($name)"
    assert ($identity not-in $connections) 'Duplicate connection'
    $connections = ($connections | append $identity)
    check-binding $p
    if 'env' in $p {
      assert ($p.env not-in $credentials) 'Credential reused across connections'
      $credentials = ($credentials | append $p.env)
    }
    let prefix = ($p.prefix? | default $p.id)
    let manual = ($p.manualModels? | default false)
    assert equal ($manual | describe) bool
    let spec = {id: $p.id, manual: $manual, settings: $p.settings?}
    if $prefix in $owners {
      assert (($owners | get $prefix) == $spec) 'Conflicting provider prefix or settings'
    } else { $owners = ($owners | insert $prefix $spec) }
  }
  for id in $c.deactivate {
    slug $id
    assert ($id not-in $c.providers.id) 'Cannot deactivate a configured provider'
  }
  assert equal ($c.models | describe --detailed | get type) record
  mut selected = []
  for group in ($c.models | transpose prefix models) {
    assert ($group.prefix in $owners) 'Undeclared model provider'
    assert equal ($group.models | describe --detailed | get type) record
    for row in ($group.models | transpose id meta) {
      assert ($row.id =~ '^[a-zA-Z0-9][a-zA-Z0-9._:/@+-]*$') 'Invalid model ID'
      $selected = ($selected | append $"($group.prefix)/($row.id)")
      let m = $row.meta
      fields $m [context output efforts vision custom]
      for key in [context output] {
        if $key in $m {
          let limit = ($m | get $key)
          assert (($limit | describe) == 'int' and $limit > 0) 'Invalid model limit'
        }
      }
      if 'vision' in $m { assert equal ($m.vision | describe) bool }
      if 'custom' in $m {
        fields $m.custom [supportsVision]
        assert equal ($m.custom.supportsVision | describe) bool
      }
      if 'efforts' in $m {
        assert equal ($m.efforts | describe --detailed | get type) list
        assert ($m.efforts | is-not-empty)
        assert equal ($m.efforts | uniq) $m.efforts
        assert ($m.efforts | all {|e| $e in [none minimal low medium high xhigh max ultra] }) 'Invalid effort'
      }
    }
  }
  assert ($selected | is-not-empty) 'Refusing unrestricted empty model allowlist'
  mut names = []
  for combo in $c.combos {
    fields $combo [name target]
    slug $combo.name
    assert ($combo.target in $selected and $combo.name not-in $names) 'Invalid combo'
    $names = ($names | append $combo.name)
  }
  $c
}

export def load-catalog [file: path] {
  if ($file | path type) != file { error make {msg: "Missing catalog file"} }
  let raw = (open --raw $file)
  let parsed = (try { $raw | from toml } catch { error make {msg: 'Invalid catalog TOML'} })
  let c = (validate-catalog $parsed)
  print $"[catalog] sha256=($raw | hash sha256) connections=($c.providers | length) models=($c.models | values | each {columns | length} | math sum)"
  $c
}

export def stack-catalog [runtime: path, --production] {
  let public = ($runtime | path join catalog.toml)
  let base = (load-catalog $public)
  assert ('agyPingAccounts' not-in ($base.settings? | default {})) 'Never put agy account IDs in the public catalog'
  let private = ($runtime | path join private)
  if not $production or ($private | path type) == null { return $public }
  assert (($private | path type) == dir) 'Expected a private catalog directory'
  assert ((^stat -c '%a:%u' $private | str trim) == $"700:(^id -u | str trim)") 'Private catalog directory must be owned by this user with mode 0700'
  let file = ($private | path join catalog.toml)
  let enrolled = (load-catalog $file)
  assert ('agyPingAccounts' in ($enrolled.settings? | default {})) 'Missing private agy enrollment'
  assert (($enrolled | reject settings.agyPingAccounts) == $base) 'Private catalog differs from public policy'
  $file
}

export def check-removals [connections: list, allowed: list, noauth: list, confirmed: list] {
  for conn in $connections {
    if $conn.isActive? == true and $conn.provider not-in $allowed and $conn.provider not-in $noauth and $conn.provider not-in $confirmed {
      error make {msg: $"Refusing to deactivate ($conn.provider); review catalog.deactivate"}
    }
  }
}
