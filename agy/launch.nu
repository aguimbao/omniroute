#!/usr/bin/env nu

export const version = '1.6.1'
const archive = '0e5b22d92b4b1198aa5d04c480c29af2e63c5b40a5db51ce23a854e5e6cf89d8'
export const binary = 'e869e05af550c882eae13572921ede9384eb605f48c91e2ff8921cec91991237'
const agy = $"/cache/agy-($binary)"

def verified [digest: string, file: string]: nothing -> bool {
  (($file | path type) == 'file') and ((open --raw $file | hash sha256) == $digest)
}

def install [stage: string] {
  let tarball = ($stage | path join agy.tgz)
  let executable = ($stage | path join ($agy | path basename))
  ^curl -q --proto '=https' --proto-redir '=https' -fsSL --max-time 90 --max-filesize 122875495 $"https://github.com/google-antigravity/antigravity-cli/releases/download/($version)/agy_cli_linux_x64_musl.tar.gz" -o $tarball
  if not (verified $archive $tarball) { error make {msg: 'Invalid agy archive'} }
  ^tar -xOzf $tarball antigravity out> $executable
  if not (verified $binary $executable) { error make {msg: 'Invalid agy executable'} }
  ^chmod 500 $executable
  # With the final basename already set, ln refuses a collision rather than following it.
  ^ln $executable /cache
}

def --wrapped main [...args: string] {
  umask rwx------ | ignore
  if (uname | get machine) != 'x86_64' or ($args | length) != 1 { exit 64 }
  match $args.0 {
    'verify' => {
      if $env.AGY_PATH? != $agy or not (verified $binary $agy) or (^test -x $agy | complete).exit_code != 0 {
        error make {msg: 'Invalid agy cache'}
      }
    }
    'setup' => {
      if ($agy | path type) != null {
        if not (verified $binary $agy) { error make {msg: 'Invalid agy cache'} }
        ^test -x $agy
        return
      }
      let stage = (mktemp --directory --tmpdir-path /cache '.setup.XXXXXXXX')
      try {
        install $stage
      } catch {|err|
        rm --permanent --recursive --force $stage
        error make {msg: 'agy setup failed', inner: [$err]}
      }
      rm --permanent --recursive --force $stage
    }
    _ => { exit 64 }
  }
}
