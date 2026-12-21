use std/assert
use ../catalog.nu [load-catalog validate-catalog check-removals]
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
let definitions = ($run | split row 'def restore-oauth' | first)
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
def "http delete" [...args] { error make {msg: "unexpected override deletion"} }
def --env "http post" [--headers: record, --content-type: string, url: string, body: record] {
    if ($url | str ends-with "provider-models") { $env.ADDED = ($env.ADDED | append $body); return }
    assert equal ($env.FIXTURE_NODES | length) 0
    {node: ($body | insert id $"openai-compatible-chat-($body.providerIdSuffix)")}
}
'
let fixture = ($definitions | str replace "def ensure-custom-models" "def --env ensure-custom-models" | str replace "def apply-overrides" "def --env apply-overrides")
let check = '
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

let removal_mock = '
def "http get" [--headers: record, url: string] {
    if ($url | str ends-with "/api/providers") { return {connections: [{id: "c1", provider: "stranger", isActive: true}]} }
    error make {msg: "unexpected read"}
}
def "http put" [--headers: record, --content-type: string, url: string, body?: record] { "put\n" | save --append $env.WRITE_LOG }
def "http post" [--headers: record, --content-type: string, url: string, body?: record] { "post\n" | save --append $env.WRITE_LOG }
def "http patch" [--headers: record, --content-type: string, url: string, body?: record] { "patch\n" | save --append $env.WRITE_LOG }
def "http delete" [...args] { "delete\n" | save --append $env.WRITE_LOG }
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
