const config = path self ../.mise/config.app.toml
let run = (open $config | get tasks.provision.run)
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
assert equal ($ids | length) 37
assert equal ($ids | where {|id| $id | str starts-with "agy/"} | length) 8
assert equal (visibility-ids $VISIBLE_MODELS [] | length) 36
assert equal $VISIBLE_MODELS.gonka-broker."zai-org/GLM-5.3-Flash".vision false
assert ("vision" in $OVERRIDE_KEYS.key)
assert ("kilo-gateway/prime-intellect/intellect-4:free" in $ids)
assert ("septor/deepseek-v4.1-flash-free" in $ids and "septor/glm-5.3-flash-free" in $ids)
assert equal ($MAPPING | where provider == kilo-gateway | get 0.env) KILO_API_KEY
for provider in [zylo-api nara septor] {
    let settings = (provider-settings ($MAPPING | where {|m| $m.provider == $provider} | first))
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
    assert equal $env.WRITES 32
    assert equal ($env.ROWS | first 2) $unrelated
    for model in ["nara/glm-5.3-flash-free" "zylo-api/kimi-k3.1-pro" "zylo-api/glm-5.3-flash"] {
        let expected = if ($model | str starts-with "nara/") { 256000 } else { 1048576 }
        assert equal ($env.ROWS | where {|r| $r.target == $model and $r.key == "context_length"} | get value) [$expected]
    }
}
let nodes = ($MAPPING | where {|m| ($m.prefix? | is-not-empty)})
assert equal $nodes.prefix [gonka-broker]
for m in $nodes {
    assert equal $m.provider $"openai-compatible-chat-($m.prefix)"
    $env.FIXTURE_NODES = []
    ensure-node "fixture" {} $m null
    let psd = {prefix: $m.prefix, baseUrl: $m.baseUrl, apiType: "chat"}
    let node = ($psd | merge {id: $m.provider, type: "openai-compatible"})
    $env.FIXTURE_NODES = [$node]
    ensure-node "fixture" {} $m {providerSpecificData: $psd}
    for conflict in [[($node | update baseUrl "https://invalid.example")] [$node $node]] {
        $env.FIXTURE_NODES = $conflict
        assert error { ensure-node "fixture" {} $m null }
    }
    let model = "zai-org/GLM-5.3-Flash"
    assert equal (visibility-ids {($m.prefix): {($model): {}}} $MAPPING) [$"($m.prefix)/($model)" $"($m.provider)/($model)"]
}
'
^nu --no-config-file -c ("use std/assert" + (char nl) + $mock + $fixture + $check)
