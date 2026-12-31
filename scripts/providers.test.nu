use std/assert
use ../catalog.nu [load-catalog validate-catalog check-removals stack-catalog]
const file = path self ../runtime/catalog.toml
assert error { load-catalog ($file | path join missing) }
let actual = (load-catalog $file)
assert equal ($actual | to json -r | from json) $actual
let fixture_catalog = {
    version: 1, combos: [], deactivate: []
    providers: [
        {id: zylo-api, env: ZYLO_API_KEY, manualModels: true}
        {id: nara, env: NARAROUTER_API_KEY}
        {id: septor, env: SEPTOR_API_KEY}
        {id: openai-compatible-chat-gonka-broker, prefix: gonka-broker, baseUrl: 'https://proxy.gonkabroker.com/v1', env: GONKA_BROKER_API_KEY}
    ]
    models: {
        zylo-api: {
            'kimi-k3.1-pro': {context: 1048576, custom: {supportsVision: true}}
            'glm-5.3-flash': {context: 1048576, custom: {supportsVision: true}}
        }
        nara: {'glm-5.3-flash-free': {context: 256000}}
        gonka-broker: {'zai-org/GLM-5.3-Flash': {vision: false, efforts: [low high max], output: 8192}}
    }
}
for invalid in [
    {version: 2} {version: 1.0} {models: {}} {providers: []} {unexpected: true} {deactivate: [nara]}
    {models: {unknown: {x: {}}}} {models: {nara: {x: {output: 0}}}}
    {models: {nara: {x: {efforts: [invalid]}}}} {models: {nara: {x: {vision: 'false'}}}}
    {providers: ($fixture_catalog.providers | append $fixture_catalog.providers.0)}
    {providers: ($fixture_catalog.providers | update 0.env JWT_SECRET)}
    {providers: ($fixture_catalog.providers | update 0.env NARAROUTER_API_KEY)}
    {providers: ($fixture_catalog.providers | update 3.baseUrl 'https://invalid.example')}
] { assert error { validate-catalog ($fixture_catalog | merge $invalid) } }
def rejects [message: string, providers: list] {
    let err = (try { validate-catalog ($fixture_catalog | update providers $providers); null } catch {|e| $e.msg })
    assert equal $err $message
}
let base = $fixture_catalog.providers
let tokenrouter = {id: tokenrouter, env: TOKENROUTER_API_KEY, settings: {consoleApiKey: TOKENROUTER_MANAGEMENT_KEY}}
# Positive controls: each rejection below differs from one of these only by the field under test.
for valid in [
    [$tokenrouter]
    [{id: codex, oauth: codex}]
    [{id: nara, name: second, env: NARAROUTER_API_KEY_2}]
] { validate-catalog ($fixture_catalog | update providers ($base | append $valid)) | ignore }
rejects 'Reserved credential name' ($base | append {id: omniroute, env: OMNIROUTE_API_KEY})
rejects 'Credential reused across connections' ($base | append {id: nara, name: second, env: NARAROUTER_API_KEY})
rejects 'Unapproved compatible endpoint' ($base | update 3.env SEPTOR_API_KEY)
rejects 'Unapproved compatible endpoint' ($base | update 3.env GONKA_BROKER_API_KEY_2)
rejects 'Invalid provider settings binding' ($base | append ($tokenrouter | update settings.consoleApiKey OMNIROUTE_API_KEY))
rejects 'Invalid provider settings binding' ($base | append ($tokenrouter | update settings {consoleApiKey: TOKENROUTER_MANAGEMENT_KEY, extra: JWT_SECRET}))
rejects 'Invalid provider settings binding' ($base | append ($tokenrouter | update id tokenrouter-copy | update env TOKENROUTER_COPY_API_KEY))
rejects 'Invalid OAuth binding' ($base | append {id: other, oauth: codex})
rejects 'Invalid OAuth binding' ($base | append {id: codex, oauth: other})
rejects 'Invalid OAuth binding' ($base | append {id: codex, oauth: codex, env: CODEX_API_KEY})
let active = [{provider: old, isActive: true} {provider: disabled, isActive: false}]
assert error { check-removals $active [] [] [] }
check-removals $active [old] [] []
check-removals $active [] [old] []
check-removals $active [] [] [old]
$env.PROVISION_CATALOG = (validate-catalog $fixture_catalog | to json -r)
const config = path self ../.mise/config.app.toml
const module = path self ../catalog.nu
let run = (open $config | get tasks.provision.run | str replace '/app/catalog.nu' $module)
let definitions = ($run | split row 'def do-provision' | first)
let mock = '
def "http get" [--headers: record, url: string] {
    if ($url | str contains "provider-models?") { return {models: $env.EXISTING} }
    if ($url | str ends-with "model-capability-overrides") { return {overrides: $env.ROWS} }
    {nodes: $env.FIXTURE_NODES}
}
def --env "http patch" [--headers: record, --content-type: string, url: string, body: record] {
    let value = if $body.key == "reasoning_efforts" { $body.value | split row "," } else { $body.value }
    $env.ROWS = ($env.ROWS | where {|r| $r.target != $body.target or $r.key != $body.key} | append ($body | update value $value))
    $env.WRITES += 1
}
def "http delete" [--headers: record, ...args] { error make {msg: "unexpected override deletion"} }
def --env "http post" [--headers: record, --content-type: string, --full, --allow-errors, --redirect-mode: string, --max-time: duration, url: string, body: record] {
    if ($url | str ends-with "/sync-models?mode=import") { return $env.SYNC_RESPONSE }
    if ($url | str ends-with "provider-models") { $env.ADDED = ($env.ADDED | append $body); return }
    assert equal ($env.FIXTURE_NODES | length) 0
    {node: ($body | insert id $"openai-compatible-chat-($body.providerIdSuffix)")}
}
'
let fixture = ($definitions | str replace "def ensure-custom-models" "def --env ensure-custom-models" | str replace "def apply-overrides" "def --env apply-overrides")
let check = '
let conn = {provider: codex, id: fixture}
for status in [502 429 503 504] {
    $env.SYNC_RESPONSE = {status: $status, body: "PRIVATE_BODY"}
    assert not (sync-models fixture {} $conn)
}
for status in [null 200 400 401 403 404 500] {
    $env.SYNC_RESPONSE = {status: $status, body: {ok: false, error: "PRIVATE_BODY"}}
    assert error { sync-models fixture {} $conn }
}
for body in [{ok: true} {skipped: "curated-models-only"} {skipped: "search-provider"}] {
    $env.SYNC_RESPONSE = {status: 200, body: $body}
    assert (sync-models fixture {} $conn)
}
let mappings = [{id: anthropic, env: FIXTURE_KEY}]
let rows = [
    {id: keep, provider: anthropic, authType: apikey, name: auto}
    {id: stale, provider: anthropic, authType: apikey, name: auto-2}
    {id: manual, provider: other, authType: apikey, name: custom, isActive: false}
    {id: login, provider: codex, authType: oauth, name: user}
]
$env.FIXTURE_KEY = ""
assert error { stale-keys $rows $mappings }
$env.FIXTURE_KEY = "fixture"
assert equal (stale-keys $rows $mappings --require-all | get id) [stale manual]
assert equal (stale-keys $rows [] | get id) [keep stale manual]
assert error { stale-keys ($rows | skip 1) $mappings --require-all }
assert error { stale-keys ($rows | append $rows.0) $mappings }
let ids = (visibility-ids $VISIBLE_MODELS $MAPPING)
assert equal ($ids | uniq | length) 5
assert equal (visibility-ids $VISIBLE_MODELS [] | uniq | length) 4
for provider in [zylo-api nara septor] {
    let settings = (provider-settings ($MAPPING | where {|m| $m.id == $provider} | first))
    assert equal $settings.autoSync ($provider != "zylo-api")
    assert equal $settings.autoFetchModels $settings.autoSync
    $env.EXISTING = [{id: "kimi-k3.1-pro"}]
    $env.ADDED = []
    ensure-custom-models "fixture" {} $provider
    if $provider != "zylo-api" { assert equal $env.ADDED []; continue }
    assert equal ($env.ADDED | length) 1
    assert equal $env.ADDED.0.provider $provider
    assert equal $env.ADDED.0.modelId "glm-5.3-flash"
    assert $env.ADDED.0.supportsVision
}
let unrelated = [{target: "other/discovered", key: "context_length", value: 8192} {target: "other/manual", key: "vision", value: true}]
$env.ROWS = ($unrelated | append {target: "nara/glm-5.3-flash-free", key: "context_length", value: 1000000})
$env.WRITES = 0
for pass in 1..2 {
    apply-overrides "fixture" {}
    assert equal $env.WRITES 6
    assert equal ($env.ROWS | where key == vision | last | get value) false
    assert equal ($env.ROWS | where key == reasoning_efforts | get 0.value) [low high max]
    assert equal ($env.ROWS | first 2) $unrelated
    for model in ["nara/glm-5.3-flash-free" "zylo-api/kimi-k3.1-pro" "zylo-api/glm-5.3-flash"] {
        let expected = if ($model | str starts-with "nara/") { 256000 } else { 1048576 }
        assert equal ($env.ROWS | where {|r| $r.target == $model and $r.key == "context_length"} | get value) [$expected]
    }
}
let nodes = ($MAPPING | where {|m| ($m.prefix? | is-not-empty)})
assert equal $nodes.prefix [gonka-broker]
for m in $nodes {
    assert equal $m.id $"openai-compatible-chat-($m.prefix)"
    $env.FIXTURE_NODES = []
    ensure-node "fixture" {} $m null
    let psd = {prefix: $m.prefix, baseUrl: $m.baseUrl, apiType: "chat"}
    let node = ($psd | merge {id: $m.id, type: "openai-compatible"})
    $env.FIXTURE_NODES = [$node]
    ensure-node "fixture" {} $m {providerSpecificData: $psd}
    for conflict in [[($node | update baseUrl "https://invalid.example")] [$node $node]] {
        $env.FIXTURE_NODES = $conflict
        assert error { ensure-node "fixture" {} $m null }
    }
    let model = "zai-org/GLM-5.3-Flash"
    assert equal (visibility-ids {($m.prefix): {($model): {}}} $MAPPING) [$"($m.prefix)/($model)" $"($m.id)/($model)"]
}
'
let result = (^nu --no-config-file -c ("use std/assert" + (char nl) + $mock + $fixture + $check) | complete)
assert equal $result.exit_code 0 $result.stderr
assert ($result.stderr | str contains 'codex: model discovery deferred, HTTP 502')
assert not (($result.stdout + $result.stderr) | str contains 'PRIVATE_BODY')

const entrypoint = path self ../entrypoint.nu
let guard = (open --raw $entrypoint | split row 'def --wrapped main' | first | str replace 'use catalog.nu [load-catalog]' 'use std/assert')
let restart = (^nu --no-config-file -c ($guard + '
let volume = (mktemp -d)
try {
    let pending = ($volume | path join .provision-pending)
    let receipt = ($volume | path join .oauth-saved)
    $env.OMNIROUTE_CONNECTIONS = "connections:v1:fixture"
    begin-restore $volume false
    touch ($volume | path join storage.sqlite)
    assert error { begin-restore $volume false }
    rm $pending
    assert error { begin-restore $volume false }
    "other" | hash sha256 | save --raw $receipt
    assert error { begin-restore $volume false }
    assert not ($pending | path exists)
    $env.OMNIROUTE_CONNECTIONS | hash sha256 | save --force --raw $receipt
    begin-restore $volume false
    assert ($pending | path exists)
    assert not ($receipt | path exists)
    rm $pending
    assert error { begin-restore $volume false }
    begin-restore $volume true
    assert ($pending | path exists)
} finally { rm --recursive --force $volume }
') | complete)
assert equal $restart.exit_code 0 $restart.stderr

let removal_mock = '
def "http get" [--headers: record, url: string] {
    if ($url | str ends-with "/api/providers") { return {total: 1, connections: [{id: "c1", provider: "stranger", isActive: true}]} }
    error make {msg: "unexpected read"}
}
def "http put" [--headers: record, --content-type: string, url: string, body?: record] { "put\n" | save --append $env.WRITE_LOG }
def "http post" [--headers: record, --content-type: string, --full, --allow-errors, --redirect-mode: string, --max-time: duration, url: string, body?: record] { "post\n" | save --append $env.WRITE_LOG }
def "http patch" [--headers: record, --content-type: string, url: string, body?: record] { "patch\n" | save --append $env.WRITE_LOG }
def "http delete" [--headers: record, ...args] { "delete\n" | save --append $env.WRITE_LOG }
'
let removal_run = ($run | str replace '(open /opt/noauth-providers.json)' '[]' | split row 'mut healthy = false' | first)
let removal_check = '
$env.WRITE_LOG = (mktemp)
$env.OMNIROUTE_API_KEY = "fixture-key"
$env.BLOCK_FREE_PROVIDERS = "true"
let err = (try { do-provision; null } catch {|e| $e.msg })
assert equal $err "Refusing to deactivate stranger; review catalog.deactivate"
assert equal (open --raw $env.WRITE_LOG) ""
rm $env.WRITE_LOG
'
let removal = (^nu --no-config-file -c ("use std/assert" + (char nl) + $removal_mock + $removal_run + $removal_check) | complete)
assert equal $removal.exit_code 0 $removal.stderr

const policy_file = path self ../agy/policy.toml
let candidate = (validate-catalog ($actual | merge (open $policy_file)))
let runtime = (mktemp -d)
try {
    let public = ($runtime | path join catalog.toml)
    let private = ($runtime | path join private catalog.toml)
    cp $file $public
    assert equal (stack-catalog $runtime --production) $public
    mkdir ($private | path dirname)
    ^chmod 0700 ($private | path dirname)
    assert error { stack-catalog $runtime --production }
    let enrolled = ($actual | upsert settings (($actual.settings? | default {}) | insert agyPingAccounts [aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa]))
    $enrolled | to toml | save --raw $private
    assert equal (stack-catalog $runtime --production) $private
    assert equal (stack-catalog $runtime) $public
    $enrolled | update deactivate [stale] | to toml | save --raw --force $private
    assert error { stack-catalog $runtime --production }
    $enrolled | to toml | save --raw --force $public
    assert error { stack-catalog $runtime }
} finally { rm --recursive --force $runtime }
for bad in [{featureFlags: {RADAR_ENABLED: 'false'}} {featureFlags: {UNSUPPORTED: true}}] {
    assert error { validate-catalog ($fixture_catalog | merge $bad) }
}
for bad in [
    {sidebarActivePreset: custom} {cliCompatProviders: [other]} {codexAutoPing: scheduled}
    {agyPingHomes: [aaaaaaaaaaaaaaaa]} {agyPingAccounts: [aaaaaaaaaaaaaaaa]}
    {agyPingAccounts: default} {agyPingAccounts: []} {agyPingAccounts: [default]}
    {agyPingAccounts: [aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa]}
    {fallbackStrategy: random} {sessionAffinityTtlMs: 86400001} {sessionAffinityTtlMs: 86400000.0}
    {sessionAffinityTtlMs: '86400000'}
] { assert error { validate-catalog ($candidate | update settings ($candidate.settings | merge $bad)) } }
const entrypoint = path self ../entrypoint.nu
let env_setup = (open --raw $entrypoint | split row '  let flags = ' | last | split row '  with-env {PROVISION_CATALOG:' | first)
$env.PROVISION_CATALOG = ($candidate | to json -r)
^nu --no-config-file -c ('use std/assert; let catalog = ($env.PROVISION_CATALOG | from json); let flags = ' + $env_setup + '
    assert equal $env.DISABLE_CONTEXT_WINDOW_CHECKS "true"
    assert equal $env.RADAR_ENABLED "false"
    assert equal $env.CLI_COMPAT_CODEX "1"
    assert equal $env.OMNIROUTE_AGY_PING_ACCOUNTS "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
')
let policy_mock = '
def "http get" [--headers: record, url: string] {
    if $url == "fixture/api/settings/feature-flags" { return {flags: $env.FLAGS} }
    assert equal $url "fixture/api/settings"
    $env.CURRENT
}
def --env "http put" [--headers: record, --content-type: string, url: string, body: record] {
    assert equal $url "fixture/api/settings/feature-flags"
    assert equal $body {key: RADAR_ENABLED, value: "false"}
    $env.FLAGS = ($env.FLAGS | each {|f| if $f.key == $body.key { $f | update effectiveValue $body.value } else { $f } })
    $env.PUTS += 1
    $env.FLAGS | where key == RADAR_ENABLED | first
}
def --env "http patch" [--headers: record, --content-type: string, url: string, body: record] {
    assert equal $url "fixture/api/settings"
    assert equal $body.expectedRevision $env.CURRENT.settingsRevision
    assert (($body | columns | any {|k| $k in [unmanaged password providerStrategies antigravityAutoPing]}) == false)
    for key in [fallbackStrategy sessionAffinityTtlMs] {
        assert equal ($key in $body) (($env.CURRENT | get $key) != ($env.PROVISION_CATALOG | from json | get settings | get $key))
    }
    if $env.FAIL == "conflict" { error make {msg: "409"} }
    if $env.FAIL == "ignored" { return {ignoredKeys: [cliCompatProviders]} }
    $env.WRITES += 1
    $env.CURRENT = ($env.CURRENT | merge ($body | reject expectedRevision) | update settingsRevision ($body.expectedRevision + 1))
    if $env.FAIL == "drift" { $env.CURRENT.sessionAffinityTtlMs = 0 }
    $env.CURRENT
}
'
let policy_check = '
let rows = [
    {id: first, provider: codex, authType: oauth, isActive: true, apiKey: "masked"}
    {id: second, provider: codex, authType: oauth, isActive: false}
    {id: other, provider: codex, authType: access_token, isActive: true}
    {id: google, provider: agy, authType: oauth, isActive: true, providerSpecificData: {transport: acp}}
]
check-connections $rows
assert error { check-connections ($rows | append $rows.0) }
assert error { check-connections ($rows | update 3.providerSpecificData.transport http) }
assert error { check-connections ($rows | append ($rows.3 | update id another)) }
let duplicate = {provider: x, name: auto, authType: apikey}
assert error { find-auto [$duplicate $duplicate] x auto }
$env.CURRENT = {
    settingsRevision: 42, unmanaged: keep, password: "masked", radarEnabled: false
    fallbackStrategy: round-robin, sessionAffinityTtlMs: 0, providerStrategies: {other: {strategy: random}}
    cliCompatProviders: [github claude], codexAutoPing: {connections: {first: false, removed: false}}
    hiddenSidebarItems: [foo], hiddenSidebarSections: [bar], sidebarItemOrder: {bar: [foo]}, blockedProviders: [old agy]
}
$env.FLAGS = ({OMNIROUTE_EMERGENCY_FALLBACK: false, MODELS_CATALOG_PREFIX_MODE: canonical, OMNIROUTE_DISABLE_THINKING_LEVEL_VARIANTS: true} | merge $catalog.featureFlags | items {|k, v|
    {key: $k, type: (if $k == "MODELS_CATALOG_PREFIX_MODE" { "enum" } else { "boolean" }), envOnly: false, requiresRestart: false, source: (if $k == "RADAR_ENABLED" { "db" } else { "env" }), effectiveValue: (if $k == "RADAR_ENABLED" { "true" } else { $v | into string })}
})
$env.FAIL = ""
$env.PUTS = 0
$env.WRITES = 0
for pass in 1..2 {
    check-flags fixture {} --apply
    check-flags fixture {}
    reconcile-settings fixture {} $rows [new] [agy] true
    assert equal $env.PUTS 1
    assert equal $env.WRITES 1
    assert equal $env.CURRENT.settingsRevision 43
    assert equal $env.CURRENT.fallbackStrategy fill-first
    assert equal $env.CURRENT.sessionAffinityTtlMs 86400000
    assert equal $env.CURRENT.providerStrategies {other: {strategy: random}}
    assert equal $env.CURRENT.cliCompatProviders [github claude codex]
    assert equal $env.CURRENT.codexAutoPing.connections {first: true, removed: false, second: true}
    assert equal $env.CURRENT.hiddenSidebarItems []
    assert equal $env.CURRENT.sidebarItemOrder {}
    assert equal $env.CURRENT.sidebarActivePreset all
    assert equal $env.CURRENT.blockedProviders [old new]
    assert equal ($env.CURRENT.modelVisibilityAllowlist | length) 40
}
let added = ($rows | append ($rows.0 | update id future))
reconcile-settings fixture {} $added [new] [agy] true
assert $env.CURRENT.codexAutoPing.connections.future
assert equal $env.WRITES 2
$env.CURRENT.cliCompatProviders = [github]
for fail in [conflict ignored drift] {
    $env.FAIL = $fail
    assert error { reconcile-settings fixture {} $added [new] [agy] true }
}
let empty = ($env.CURRENT | update codexAutoPing {connections: {}} | reject cliCompatProviders)
$env.CURRENT = $empty
$env.FAIL = ""
reconcile-settings fixture {} [] [new] [agy] true
assert equal $env.CURRENT.cliCompatProviders [codex]
assert equal $env.CURRENT.codexAutoPing {connections: {}}
$env.CURRENT.cliCompatProviders = [github]
reconcile-settings fixture {} $rows [new] [agy] true
assert equal $env.CURRENT.cliCompatProviders [github codex]
assert equal $env.CURRENT.codexAutoPing.connections {first: true, second: true}
$env.FLAGS = ($env.FLAGS | where key != DISABLE_CONTEXT_WINDOW_CHECKS)
assert error { check-flags fixture {} --apply }
'
let policy_defs = ($definitions | str replace 'def check-flags' 'def --env check-flags' | str replace 'def reconcile-settings' 'def --env reconcile-settings')
let policy = (^nu --no-config-file -c ('use std/assert' + (char nl) + $policy_mock + $policy_defs + $policy_check) | complete)
assert equal $policy.exit_code 0 $policy.stderr
