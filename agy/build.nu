use check.nu [stock base pr]
use prepare.nu

const router = path self ..

def build [engine: string, image: string, work: string, args: list<string>] {
  let repo = ($work | path join source)
  let context = ($work | path join build)
  ^git init -q $repo
  GIT_TERMINAL_PROMPT=0 ^git -C $repo fetch --no-tags --depth=1 https://github.com/cheaper-inference/OmniRoute.git $stock $base $pr
  prepare $repo $router $context
  cd $context
  ^$engine build ...$args --target runner-base --build-arg OMNIROUTE_USE_TURBOPACK=0 --build-arg OMNIROUTE_BUILD_WORKERS=2 -t localhost/omniroute-acp-base:local upstream
  ^$engine build ...$args -f router/Containerfile -t $image router
}

def --wrapped main [engine: string, image: string, ...args: string] {
  match $engine {
    'podman' => {
      # Buildah cache mounts can belong to mapped UIDs. Keep them outside the source cleanup.
      let cache = ($env.XDG_CACHE_HOME? | default --empty { $env.HOME | path join .cache })
      $env.TMPDIR = ($cache | path join omniroute | path expand)
      mkdir $env.TMPDIR
      let work = (mktemp --directory --tmpdir-path $env.TMPDIR 'agy-build-XXXXXXXX')
      try {
        build $engine $image $work $args
      } catch {|err|
        rm --permanent --recursive --force $work
        error make {msg: 'ACP image build failed', inner: [$err]}
      }
      rm --permanent --recursive --force $work
    }
    'docker' => {
      let work = ($env.AGY_BUILD_DIR? | default '')
      if not ($work | str starts-with '/') {
        error make {msg: 'Set AGY_BUILD_DIR to an absolute hosted build directory'}
      }
      build $engine $image $work $args
    }
    _ => { exit 64 }
  }
}
