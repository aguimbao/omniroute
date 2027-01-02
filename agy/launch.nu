#!/usr/bin/env nu

export const version = '1.6.7'
const archive = '773d7e6bdcd48d5d522e09ffa100b56d3247a95d570f41ad72fe4ce4dd2f963b'
export const binary = '93a2c733b736b700109b4efe9455e553fd97727d69f3dd3974cda0229b899a57'
const agy = $"/cache/agy-($binary)"

def verified [digest: string, file: string]: nothing -> bool {
  (($file | path type) == 'file') and ((open --raw $file | hash sha256) == $digest)
}

def install [stage: string] {
  let tarball = ($stage | path join agy.tgz)
  let executable = ($stage | path join ($agy | path basename))
  ^curl -q --proto '=https' --proto-redir '=https' -fsSL --max-time 90 --max-filesize 130971707 $"https://github.com/google-antigravity/antigravity-cli/releases/download/($version)/agy_cli_linux_x64.tar.gz" -o $tarball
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
