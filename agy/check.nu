export const stock = '07315b10ac3293c54187b125a8041b097937bd19'
export const base = 'bacce96f586325dcfd8a0b0b4b44f97c9ee83795'
export const pr = 'e25a1cc756b446dfdb323ba0eb9b76cce403db2e'
const pin = 'docker.io/cheaperinference/omniroute:3.8.55@sha256:92329fb56a0bc7f938e6919e53c678f925e88f6f2933de96b8a36373104d1ac1'
const containerfile = path self ../Containerfile
const dispatch = path self dispatch.patch
const native_patch = path self native.patch

def checkout [repo: string, dest: string, scratch: string] {
  cd $repo
  $env.GIT_CONFIG_GLOBAL = '/dev/null'
  $env.GIT_INDEX_FILE = ($scratch | path join index)
  $env.GIT_NO_LAZY_FETCH = '1'
  let pr_patch = ($scratch | path join pr.patch)
  let scoped = ($scratch | path join scoped.patch)

  ^git diff --binary --full-index --no-renames $base $pr out> $pr_patch
  if (open --raw $pr_patch | hash sha256) != '50be39a1af54313e23b6f668e2519c9e36818bfd1d7c4d2cb95b60d1ab4f15d2' {
    error make {msg: 'Upstream PR diff checksum mismatch'}
  }
  ^git read-tree $stock
  ^git apply --cached --exclude=open-sse/executors/antigravity.ts $pr_patch
  (^git restore $"--source=($stock)" --staged -- open-sse/config/antigravityUpstream.ts
    open-sse/executors/antigravity/executeAttempt.ts open-sse/executors/antigravityUpstreamError.ts
    open-sse/services/antigravityProjectBootstrap.ts open-sse/services/antigravityPromptCloak.ts
    tests/unit/antigravity-discovery-bootstrap.test.ts tests/unit/antigravity-generation-endpoint.test.ts
    tests/unit/antigravity-onboard-lro-polling.test.ts tests/unit/antigravity-prompt-cloak.test.ts
    tests/unit/antigravity-prompt-cloak-integration.test.ts)
  ^git apply --cached $dispatch $native_patch
  let candidate = (^git write-tree | str trim)
  print $"Scoped candidate ($candidate)"
  if $candidate != 'f96d4ef3704c53d7f29c61ae8dfdf01c5b5e09ed' {
    error make {msg: 'Scoped candidate tree mismatch'}
  }
  ^git diff --binary --full-index --no-renames --cached $stock out> $scoped
  ^git apply --cached --reverse $scoped
  if (^git write-tree | str trim) != (^git rev-parse $"($stock)^{tree}" | str trim) {
    error make {msg: 'Reverse patch did not restore the stock tree'}
  }
  ^git apply --cached $scoped
  if (^git write-tree | str trim) != $candidate {
    error make {msg: 'Reapplying the scoped patch did not restore the candidate'}
  }
  mkdir --fail-if-exists $dest
  ^git checkout-index --all $"--prefix=($dest)/"
}

export def main [repo: string, dest: string] {
  if not ($dest | str starts-with '/') or (($dest | path dirname | path type) != 'dir') {
    error make {msg: 'Pass a new absolute destination under an existing directory'}
  }
  if (open --raw $containerfile | lines | any {|line| $line == $"# FROM ($pin)" }) == false {
    error make {msg: 'Review changed image and source provenance'}
  }
  let tmp = ($env.TMPDIR? | default --empty '/tmp' | path expand --strict)
  let scratch = (mktemp --directory --tmpdir-path $tmp 'acp.XXXXXXXX')
  try {
    checkout ($repo | path expand --strict) $dest $scratch
  } catch {|err|
    rm --permanent --recursive --force $scratch
    error make {msg: 'Source verification failed', inner: [$err]}
  }
  rm --permanent --recursive --force $scratch
}
