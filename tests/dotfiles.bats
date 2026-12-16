#!/usr/bin/env bats

load helper
bats_require_minimum_version 1.5.0

@test "init keeps this checkout as sourceDir" {
  cm init
  source_dir=$(chezmoi --config "$BATS_TEST_TMPDIR/chezmoi.toml" dump-config --format json | jq -r .sourceDir)
  [ "$source_dir" = "$ROOT" ]
  hook=$(chezmoi --config "$BATS_TEST_TMPDIR/chezmoi.toml" dump-config --format json | jq -r '.hooks["read-source-state"].pre.args[0]')
  [ "$hook" = "$ROOT/home/.bootstrap.sh" ]
}

@test "init uses 1Password service mode even before the token reaches the shell" {
  unset OP_SERVICE_ACCOUNT_TOKEN
  cm init
  [ "$(chezmoi --config "$BATS_TEST_TMPDIR/chezmoi.toml" dump-config --format json | jq -r .onepassword.mode)" = service ]
  export OP_SERVICE_ACCOUNT_TOKEN=test-service-account-token
  cm init
  [ "$(chezmoi --config "$BATS_TEST_TMPDIR/chezmoi.toml" dump-config --format json | jq -r .onepassword.mode)" = service ]
}

@test "fresh init applies from a custom checkout and runs bootstrap before templates" {
  source="$BATS_TEST_TMPDIR/fork checkout"
  mkdir -p "$source/home"
  printf 'home\n' >"$source/.chezmoiroot"
  cp "$ROOT/home/.chezmoi.toml.tmpl" "$source/home/.chezmoi.toml.tmpl"
  cat >"$source/home/.bootstrap.sh" <<'EOF'
printf 'ready\n' >"$HOME/hook-ran"
EOF
  cat >"$source/home/dot_hook-test.tmpl" <<'EOF'
{{ output "cat" (joinPath .chezmoi.homeDir "hook-ran") }}
EOF
  cm --source "$source" init --apply
  [ "$(cat "$HOME/.hook-test")" = ready ]
  [ "$(chezmoi --config "$BATS_TEST_TMPDIR/chezmoi.toml" dump-config --format json | jq -r .sourceDir)" = "$source" ]
  rm "$HOME/hook-ran"
  cm --source "$source" data >/dev/null
  [ -f "$HOME/hook-ran" ]
}

@test "git and jj select signing by email" {
  for email in hello@aaronmallen.me aallen@creditninja.com test@example.com; do
    case "$email" in
    hello@aaronmallen.me) key=87133702D8F60DD8 ;;
    aallen@creditninja.com) key=35C4F5CC3932DF34 ;;
    *) key= ;;
    esac
    overrides=$(data dev linux apt | jq --arg email "$email" '. + {email: $email}')
    cm --override-data "$overrides" execute-template --file "$ROOT/home/private_dot_config/private_git/private_config.tmpl" >"$BATS_TEST_TMPDIR/gitconfig"
    cm --override-data "$overrides" execute-template --file "$ROOT/home/private_dot_config/private_jj/private_config.toml.tmpl" >"$BATS_TEST_TMPDIR/jj.toml"
    if [ -n "$key" ]; then
      [ "$(git config --file "$BATS_TEST_TMPDIR/gitconfig" commit.gpgsign)" = true ]
      [ "$(git config --file "$BATS_TEST_TMPDIR/gitconfig" user.signingkey)" = "$key" ]
      grep -Fx 'behavior = "own"' "$BATS_TEST_TMPDIR/jj.toml"
      grep -Fx "key = \"$key\"" "$BATS_TEST_TMPDIR/jj.toml"
    else
      [ "$(git config --file "$BATS_TEST_TMPDIR/gitconfig" commit.gpgsign)" = false ]
      run git config --file "$BATS_TEST_TMPDIR/gitconfig" user.signingkey
      [ "$status" -ne 0 ]
      grep -Fx 'behavior = "drop"' "$BATS_TEST_TMPDIR/jj.toml"
    fi
  done
}

@test "font URLs render offline with an invalid GitHub token" {
  export CHEZMOI_GITHUB_ACCESS_TOKEN=invalid-test-token
  export HTTPS_PROXY=http://127.0.0.1:1
  export NO_PROXY=""
  render personal linux apt "$ROOT/home/.chezmoiexternals/fonts.toml.tmpl" >"$BATS_TEST_TMPDIR/fonts.toml"
  grep -Fq 'https://github.com/ryanoasis/nerd-fonts/releases/latest/download/FiraCode.zip' "$BATS_TEST_TMPDIR/fonts.toml"
  grep -Fq '[".local/share/fonts/FiraCode Nerd Font"]' "$BATS_TEST_TMPDIR/fonts.toml"
}

@test "templates render and parse for each profile on macOS and Linux" {
  for os in darwin linux; do
    for profile in app dev personal rnr work; do
      for manager in brew apt paru yay; do
        [[ "$os:$manager" == darwin:brew || "$os" == linux ]] || continue
        while IFS= read -r -d '' file; do
          [[ "$file" == */.chezmoi.toml.tmpl ]] && continue
          echo "Checking $os/$profile/$manager: $file"
          render "$profile" "$os" "$manager" "$file" >"$BATS_TEST_TMPDIR/rendered"
          case "$file" in
          *.zsh.tmpl) zsh -n "$BATS_TEST_TMPDIR/rendered" ;;
          *.sh.tmpl) sh -n "$BATS_TEST_TMPDIR/rendered" ;;
          *.toml.tmpl) taplo lint --no-auto-config --no-schema - <"$BATS_TEST_TMPDIR/rendered" ;;
          *.json.tmpl) prettier --parser json <"$BATS_TEST_TMPDIR/rendered" >/dev/null ;;
          esac
        done < <(find "$ROOT/home" -type f -name '*.tmpl' -print0)
      done
    done
  done
}

@test "personal secrets and MCP servers stay in their profiles" {
  for profile in app dev personal rnr work; do
    render "$profile" linux apt "$ROOT/home/private_dot_config/private_fnox/private_config.toml.tmpl" >"$BATS_TEST_TMPDIR/fnox.toml"
    render "$profile" linux apt "$ROOT/home/private_dot_config/private_opencode/private_opencode.json.tmpl" >"$BATS_TEST_TMPDIR/opencode.json"
    for secret in CONTEXT7_API_KEY GITHUB_TOKEN GITHUB_MCP_TOKEN; do
      if [[ "$profile" == app || "$profile" == rnr ]]; then
        run ! grep -q "^$secret =" "$BATS_TEST_TMPDIR/fnox.toml"
      else
        grep -q "^$secret =" "$BATS_TEST_TMPDIR/fnox.toml"
      fi
    done
    if [ "$profile" = personal ]; then
      grep -q '^CARGO_REGISTRY_TOKEN' "$BATS_TEST_TMPDIR/fnox.toml"
      grep -q '^FONTAWESOME_PACKAGE_TOKEN' "$BATS_TEST_TMPDIR/fnox.toml"
      jq -e '.mcp.servers | has("linear-aaronmallen") and has("linear-complish")' "$BATS_TEST_TMPDIR/opencode.json"
    else
      ! grep -q '^CARGO_REGISTRY_TOKEN\|^FONTAWESOME_PACKAGE_TOKEN' "$BATS_TEST_TMPDIR/fnox.toml"
      jq -e '.mcp.servers | has("linear-aaronmallen") or has("linear-complish") | not' "$BATS_TEST_TMPDIR/opencode.json"
    fi
    if [ "$profile" = work ]; then
      jq -e '.mcp.servers | has("slack") and has("datadog") and has("everflow")' "$BATS_TEST_TMPDIR/opencode.json"
    else
      jq -e '.mcp.servers | has("slack") or has("datadog") or has("everflow") | not' "$BATS_TEST_TMPDIR/opencode.json"
    fi
  done
}

@test "platform and package manager ignores select the right targets" {
  for platform in darwin:brew linux:apt linux:paru linux:yay; do
    os=${platform%:*}
    manager=${platform#*:}
    cm --override-data "$(data work "$os" "$manager")" managed --exclude scripts,externals >"$BATS_TEST_TMPDIR/managed"
    if [ "$os" = darwin ]; then
      grep -q 'Library/LaunchAgents/com.aaron.session-env.plist' "$BATS_TEST_TMPDIR/managed"
      ! grep -q '.config/autostart/' "$BATS_TEST_TMPDIR/managed"
    else
      ! grep -q '^Library/' "$BATS_TEST_TMPDIR/managed"
      grep -q '.config/autostart/' "$BATS_TEST_TMPDIR/managed"
    fi
    for topic in apt aur homebrew; do
      case "$manager:$topic" in
      apt:apt | brew:homebrew | paru:aur | yay:aur) grep -q ".config/$topic/" "$BATS_TEST_TMPDIR/managed" ;;
      *) ! grep -q ".config/$topic/" "$BATS_TEST_TMPDIR/managed" ;;
      esac
    done
    ! grep -q 'README.md' "$BATS_TEST_TMPDIR/managed"
  done
}

@test "apply installs files, executable permissions and symlinks in an isolated home" {
  cm apply --parent-dirs --exclude scripts,externals "$HOME/.config/git/config" "$HOME/.config/bash" "$HOME/.bashrc" "$HOME/.local/bin/compress"
  [ "$(git config --file "$HOME/.config/git/config" user.email)" = test@example.com ]
  [ "$(git config --file "$HOME/.config/git/config" user.name)" = 'Dotfiles Test' ]
  [ -x "$HOME/.local/bin/compress" ]
  [ -L "$HOME/.bashrc" ]
  [ -f "$HOME/.bashrc" ]
  cm verify "$HOME/.config/git/config" "$HOME/.config/bash" "$HOME/.bashrc" "$HOME/.local/bin/compress"
}

@test "modify templates preserve user settings and are idempotent" {
  mkdir -p "$HOME/.config/codex" "$HOME/.local/share/serena"
  printf '%s\n' '{"custom":true,"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"custom-hook"}]}]}}' >"$HOME/.config/codex/hooks.json"
  printf 'projects:\n  - /example/project\ncustom: keep\n' >"$HOME/.local/share/serena/serena_config.yml"
  cm apply --exclude scripts,externals "$HOME/.config/codex/hooks.json" "$HOME/.local/share/serena/serena_config.yml"
  jq -e '.custom and ([.hooks.PreToolUse[].hooks[].command] | index("custom-hook") != null) and ([.hooks.PreToolUse[].hooks[].command] | any(startswith("serena-hooks")))' "$HOME/.config/codex/hooks.json"
  grep -q '/example/project' "$HOME/.local/share/serena/serena_config.yml"
  grep -q 'custom: keep' "$HOME/.local/share/serena/serena_config.yml"
  grep -q 'agent_interface: tools' "$HOME/.local/share/serena/serena_config.yml"
  cp "$HOME/.config/codex/hooks.json" "$BATS_TEST_TMPDIR/hooks.json"
  cp "$HOME/.local/share/serena/serena_config.yml" "$BATS_TEST_TMPDIR/serena.yml"
  cm apply --exclude scripts,externals "$HOME/.config/codex/hooks.json" "$HOME/.local/share/serena/serena_config.yml"
  cmp "$HOME/.config/codex/hooks.json" "$BATS_TEST_TMPDIR/hooks.json"
  cmp "$HOME/.local/share/serena/serena_config.yml" "$BATS_TEST_TMPDIR/serena.yml"
}

@test "only macOS installs Rex session hooks" {
  for os in darwin linux; do
    for target in "$HOME/.config/claude/settings.json" "$HOME/.config/codex/hooks.json"; do
      cm --override-data "$(data personal "$os" brew)" cat "$target" >"$BATS_TEST_TMPDIR/settings"
      jq -e --arg os "$os" '[.hooks.SessionStart[].hooks[].command | select(contains("rex __internal session-start"))] | length == (if $os == "darwin" then 1 else 0 end)' "$BATS_TEST_TMPDIR/settings"
    done
  done
}

@test "SSH prefers only key exchanges supported by the installed client" {
  mkdir "$BATS_TEST_TMPDIR/bin"
  cat >"$BATS_TEST_TMPDIR/bin/ssh" <<'EOF'
#!/bin/sh
[ "$*" = "-Q kex" ] || exit 1
printf '%s\n' curve25519-sha256
printf '%s' "$TEST_KEX" | tr ',' '\n'
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/ssh"
  for expected in \
    mlkem768x25519-sha256,sntrup761x25519-sha512,sntrup761x25519-sha512@openssh.com \
    sntrup761x25519-sha512@openssh.com \
    ""; do
    export TEST_KEX="$expected"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" render personal linux apt \
      "$ROOT/home/private_dot_ssh/private_config.tmpl" >"$BATS_TEST_TMPDIR/ssh"
    if [ -n "$expected" ]; then
      grep -Fx "  KexAlgorithms ^$expected" "$BATS_TEST_TMPDIR/ssh"
    else
      ! grep -q KexAlgorithms "$BATS_TEST_TMPDIR/ssh"
    fi
  done
}

@test "SSH uses local keys without an agent for every profile and platform" {
  for os in darwin linux; do
    if [ "$os" = darwin ]; then
      agent="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
    else
      agent="$HOME/.1password/agent.sock"
    fi
    mkdir -p "$(dirname "$agent")"
    touch "$agent"
    for email in hello@aaronmallen.me aallen@creditninja.com test@example.com; do
      overrides=$(data dev "$os" apt | jq --arg email "$email" '.email = $email | .chezmoi.hostname = "unknown"')
      cm --override-data "$overrides" execute-template --file "$ROOT/home/private_dot_ssh/private_config.tmpl" >"$BATS_TEST_TMPDIR/ssh"
      ssh -G -F "$BATS_TEST_TMPDIR/ssh" example.com >"$BATS_TEST_TMPDIR/effective"
      grep -Fx 'identityagent none' "$BATS_TEST_TMPDIR/effective"
      grep -Fx 'addkeystoagent false' "$BATS_TEST_TMPDIR/effective"
      if [ "$email" != test@example.com ]; then
        grep -Fx "identityfile ~/.ssh/id_ed25519_$email" "$BATS_TEST_TMPDIR/effective"
        ! grep -q "identityfile .*\\.pub$" "$BATS_TEST_TMPDIR/effective"
      fi
    done
  done
}

@test "machine keys stay on their host and Git keeps its separate identity" {
  for host in aa-pc-01 aa-pc-02 aa-pc-03 aa-nas-01 aa-app-01 aa-app-02 aa-rnr-01 aa-dev-01 unknown; do
    overrides=$(data personal linux apt | jq --arg host "$host" '.email = "hello@aaronmallen.me" | .chezmoi.hostname = $host')
    key_type=ed25519
    [ "$host" != aa-app-02 ] || key_type=rsa
    for key_host in aa-pc-01 aa-pc-02 aa-pc-03 aa-nas-01 aa-app-01 aa-app-02 aa-rnr-01 aa-dev-01; do
      template_type=ed25519
      [ "$key_host" != aa-app-02 ] || template_type=rsa
      for suffix in "" .pub; do
        cm --override-data "$overrides" execute-template --file "$ROOT/home/private_dot_ssh/private_id_${template_type}_$key_host$suffix.tmpl" >"$BATS_TEST_TMPDIR/key"
        if [ "$host" = "$key_host" ]; then
          [ -s "$BATS_TEST_TMPDIR/key" ]
        else
          [ ! -s "$BATS_TEST_TMPDIR/key" ]
        fi
      done
    done
    [ "$host" != unknown ] || continue
    cm --override-data "$overrides" execute-template --file "$ROOT/home/private_dot_ssh/private_config.tmpl" >"$BATS_TEST_TMPDIR/ssh"
    ssh -G -o IgnoreUnknown=UseKeychain -F "$BATS_TEST_TMPDIR/ssh" aa-nas-01 >"$BATS_TEST_TMPDIR/effective"
    grep -Fx 'identityagent none' "$BATS_TEST_TMPDIR/effective"
    grep -Fx "identityfile ~/.ssh/id_${key_type}_$host" "$BATS_TEST_TMPDIR/effective"
    ! grep -q 'id_ed25519_hello@' "$BATS_TEST_TMPDIR/effective"
    for destination in aa-rnr-01 aa-rnr-01.local aa-dev-01 aa-dev-01.local; do
      ssh -G -F "$BATS_TEST_TMPDIR/ssh" "$destination" >"$BATS_TEST_TMPDIR/effective"
      grep -Fx "hostname ${destination%.local}.local" "$BATS_TEST_TMPDIR/effective"
      grep -Fx "identityfile ~/.ssh/id_${key_type}_$host" "$BATS_TEST_TMPDIR/effective"
      ! grep -q 'id_ed25519_hello@' "$BATS_TEST_TMPDIR/effective"
    done
    ssh -G -F "$BATS_TEST_TMPDIR/ssh" aa-app-02 >"$BATS_TEST_TMPDIR/effective"
    grep -Fx 'hostname aa-app-02.tailda772e.ts.net' "$BATS_TEST_TMPDIR/effective"
    grep -Fx "identityfile ~/.ssh/id_${key_type}_$host" "$BATS_TEST_TMPDIR/effective"
    ssh -G -F "$BATS_TEST_TMPDIR/ssh" github.com | grep -Fx 'identityfile ~/.ssh/id_ed25519_hello@aaronmallen.me'
  done
}

@test "personal authorized keys contain only the ten device identities" {
  overrides=$(data personal linux apt | jq '.email = "hello@aaronmallen.me"')
  cm --override-data "$overrides" execute-template --file "$ROOT/home/private_dot_ssh/private_authorized_keys.tmpl" >"$BATS_TEST_TMPDIR/authorized_keys"
  [ "$(grep -c '^ssh-ed25519 ' "$BATS_TEST_TMPDIR/authorized_keys")" -eq 9 ]
  [ "$(grep -c '^ssh-rsa ' "$BATS_TEST_TMPDIR/authorized_keys")" -eq 1 ]
  for host in aa-pc-01 aa-pc-02 aa-pc-03 aa-nas-01 aa-app-01 aa-app-02 aa-phone-01 aa-tab-01 aa-rnr-01 aa-dev-01; do
    [ "$(grep -c " aaron@$host$" "$BATS_TEST_TMPDIR/authorized_keys")" -eq 1 ]
  done
  run grep -q 'hello@aaronmallen.me' "$BATS_TEST_TMPDIR/authorized_keys"
  [ "$status" -eq 1 ]
}

@test "NAS setup skips aa-app-02" {
  overrides=$(data app linux apt | jq '.chezmoi.hostname = "aa-app-02"')
  cm --override-data "$overrides" execute-template --file "$ROOT/home/.chezmoiscripts/run_onchange_after_setup-nas-smb.sh.tmpl" >"$BATS_TEST_TMPDIR/nas.sh"
  [ ! -s "$BATS_TEST_TMPDIR/nas.sh" ]
}

@test "NAS setup replaces duplicate shares, drops legacy GitLab and skips mounted shares" {
  export FSTAB_TEST="$BATS_TEST_TMPDIR/fstab"
  export NAS_LOG="$BATS_TEST_TMPDIR/nas.log"
  export NAS_MOUNTED="$BATS_TEST_TMPDIR/code-mounted"
  export NAS_CREDENTIALS="$BATS_TEST_TMPDIR/credentials"
  export OP_TEST_PASSWORD="test'\$(touch injected)"
  cat >"$FSTAB_TEST" <<'EOF'
UUID=root / ext4 defaults 0 1
//other/share /mnt/other cifs defaults 0 0
# TrueNAS SMB shares
//truenas.local/documents /mnt/truenas/documents cifs defaults 0 0
//truenas.local/documents /mnt/truenas/documents cifs defaults 0 0
//192.168.1.238/code /mnt/truenas/code cifs defaults 0 0
//truenas.local/gitlab /mnt/truenas/gitlab cifs defaults 0 0
# aa-nas-01 SMB shares
//aa-nas-01.local/code /mnt/aa-nas-01/code cifs defaults 0 0
//truenas.local/photos /mnt/photos cifs defaults 0 0
EOF
  mkdir "$BATS_TEST_TMPDIR/bin"
  cat >"$BATS_TEST_TMPDIR/bin/sudo" <<'EOF'
#!/bin/sh
case "$1" in
  awk|cmp|tee|sh) exec "$@" ;;
  mkdir) exit 0 ;;
  systemctl) echo "$*" >>"$NAS_LOG" ;;
  mount)
    [ "$2" = /mnt/aa-nas-01/code ] || exit 1
    echo "$*" >>"$NAS_LOG"
    touch "$NAS_MOUNTED"
    ;;
  *) exit 1 ;;
esac
EOF
  cat >"$BATS_TEST_TMPDIR/bin/mountpoint" <<'EOF'
#!/bin/sh
[ "$2" = /mnt/aa-nas-01/documents ] || [ -f "$NAS_MOUNTED" ]
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/"*
  render personal linux paru "$ROOT/home/.chezmoiscripts/run_onchange_after_setup-nas-smb.sh.tmpl" |
    sed -e "s|FSTAB=\"/etc/fstab\"|FSTAB=\"$FSTAB_TEST\"|" \
      -e "s|/etc/smbcredentials-aa-nas-01|$NAS_CREDENTIALS|g" >"$BATS_TEST_TMPDIR/nas.sh"
  env PATH="$BATS_TEST_TMPDIR/bin:$PATH" sh "$BATS_TEST_TMPDIR/nas.sh"
  python3 - <<'PY'
import os
import stat
from pathlib import Path

credentials = Path(os.environ["NAS_CREDENTIALS"])
assert credentials.read_text() == f'username=test\npassword={os.environ["OP_TEST_PASSWORD"]}\n'
assert stat.S_IMODE(credentials.stat().st_mode) == 0o600
PY
  [ ! -e injected ]
  [ "$(grep -c '^//aa-nas-01.local/documents ' "$FSTAB_TEST")" -eq 1 ]
  [ "$(grep -c '^//aa-nas-01.local/code ' "$FSTAB_TEST")" -eq 1 ]
  run grep -q 'gitlab\|192.168.1.238' "$FSTAB_TEST"
  [ "$status" -eq 1 ]
  grep -q '^UUID=root / ext4 defaults 0 1$' "$FSTAB_TEST"
  grep -q '^//other/share /mnt/other cifs defaults 0 0$' "$FSTAB_TEST"
  grep -q '^//truenas.local/photos /mnt/photos cifs defaults 0 0$' "$FSTAB_TEST"
  [ "$(grep -c '^# aa-nas-01 SMB shares$' "$FSTAB_TEST")" -eq 1 ]
  run ! grep -q '/mnt/truenas\|# TrueNAS' "$FSTAB_TEST"
  grep -q '^//aa-nas-01.local/documents /mnt/aa-nas-01/documents cifs ' "$FSTAB_TEST"
  grep -q '^//aa-nas-01.local/code /mnt/aa-nas-01/code cifs ' "$FSTAB_TEST"
  cp "$FSTAB_TEST" "$BATS_TEST_TMPDIR/first-fstab"
  export OP_TEST_PASSWORD="replacement password"
  render personal linux paru "$ROOT/home/.chezmoiscripts/run_onchange_after_setup-nas-smb.sh.tmpl" |
    sed -e "s|FSTAB=\"/etc/fstab\"|FSTAB=\"$FSTAB_TEST\"|" \
      -e "s|/etc/smbcredentials-aa-nas-01|$NAS_CREDENTIALS|g" >"$BATS_TEST_TMPDIR/nas.sh"
  env PATH="$BATS_TEST_TMPDIR/bin:$PATH" sh "$BATS_TEST_TMPDIR/nas.sh"
  python3 - <<'PY'
import os
import stat
from pathlib import Path

credentials = Path(os.environ["NAS_CREDENTIALS"])
assert credentials.read_text() == f'username=test\npassword={os.environ["OP_TEST_PASSWORD"]}\n'
assert stat.S_IMODE(credentials.stat().st_mode) == 0o600
assert not list(credentials.parent.glob("credentials.*"))
PY
  cmp "$FSTAB_TEST" "$BATS_TEST_TMPDIR/first-fstab"
  [ "$(grep -c '^mount /mnt/aa-nas-01/code$' "$NAS_LOG")" -eq 1 ]
  [ "$(grep -c '^systemctl daemon-reload$' "$NAS_LOG")" -eq 1 ]
  cat >"$BATS_TEST_TMPDIR/bin/cat" <<'EOF'
#!/bin/sh
printf 'partial write'
exit 1
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/cat"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" sh "$BATS_TEST_TMPDIR/nas.sh"
  [ "$status" -ne 0 ]
  python3 - <<'PY'
import os
import stat
from pathlib import Path

credentials = Path(os.environ["NAS_CREDENTIALS"])
assert credentials.read_text() == f'username=test\npassword={os.environ["OP_TEST_PASSWORD"]}\n'
assert stat.S_IMODE(credentials.stat().st_mode) == 0o600
assert not list(credentials.parent.glob("credentials.*"))
PY
}

@test "macOS NAS setup passes the password through stdin and stops on keychain errors" {
  export NAS_INPUT="$BATS_TEST_TMPDIR/security-input"
  export NAS_AUTOMOUNT="$BATS_TEST_TMPDIR/automount"
  export NAS_MASTER="$BATS_TEST_TMPDIR/auto_master"
  export NAS_MAP="$BATS_TEST_TMPDIR/auto_smb_aa-nas-01"
  cat >"$NAS_MASTER" <<'EOF'
/net -hosts -nobrowse,hidefromfinder,nosuid
/Volumes/nas auto_smb_truenas
/Volumes/nas /etc/auto_smb_truenas
/Volumes/aa-nas-01 auto_smb_aa-nas-01
/Volumes/nas-other auto_smb_truenas
/Volumes/other auto_other
EOF
  OP_TEST_PASSWORD=$(printf '%s\n%s' "quotes'\"\\ spaces" "\$(touch injected)")
  export OP_TEST_PASSWORD
  mkdir "$BATS_TEST_TMPDIR/bin"
  cat >"$BATS_TEST_TMPDIR/bin/sudo" <<'EOF'
#!/bin/sh
case "$1" in
  security)
    [ "$#" -eq 2 ] && [ "$2" = -i ] || exit 2
    cat >"$NAS_INPUT"
    exit "${SECURITY_FAIL:-0}"
    ;;
  tee|awk|cmp|chmod) exec "$@" ;;
  mkdir) [ "$2" = -p ] && [ "$3" = /Volumes/aa-nas-01 ] ;;
  automount) touch "$NAS_AUTOMOUNT" ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
  render personal darwin brew "$ROOT/home/.chezmoiscripts/run_onchange_after_setup-nas-smb.sh.tmpl" |
    sed -e "s|AUTO_MASTER=\"/etc/auto_master\"|AUTO_MASTER=\"$NAS_MASTER\"|" \
      -e "s|AUTO_MAP=\"/etc/auto_smb_aa-nas-01\"|AUTO_MAP=\"$NAS_MAP\"|" >"$BATS_TEST_TMPDIR/nas.sh"
  env PATH="$BATS_TEST_TMPDIR/bin:$PATH" sh "$BATS_TEST_TMPDIR/nas.sh"
  python3 - <<'PY'
import os
import shlex
from pathlib import Path

command = Path(os.environ["NAS_INPUT"]).read_text()
assert len(command.splitlines()) == 1
args = shlex.split(command)
assert args[:9] == ["add-internet-password", "-U", "-a", "aaron", "-s", "aa-nas-01.local", "-D", "Network Password", "-r"]
assert args[9:11] == ["smb ", "-X"]
assert bytes.fromhex(args[11]).decode() == os.environ["OP_TEST_PASSWORD"]
assert args[12:] == ["/Library/Keychains/System.keychain"]
PY
  [ -f "$NAS_AUTOMOUNT" ]
  [ "$(grep -c '^/Volumes/aa-nas-01[[:space:]]auto_smb_aa-nas-01$' "$NAS_MASTER")" -eq 1 ]
  run ! grep -q '^/Volumes/nas[[:space:]]' "$NAS_MASTER"
  grep -Fx '/net -hosts -nobrowse,hidefromfinder,nosuid' "$NAS_MASTER"
  grep -Fx '/Volumes/nas-other auto_smb_truenas' "$NAS_MASTER"
  grep -Fx '/Volumes/other auto_other' "$NAS_MASTER"
  grep -Fx 'documents -fstype=smbfs ://aaron@aa-nas-01.local/documents' "$NAS_MAP"
  cp "$NAS_MASTER" "$BATS_TEST_TMPDIR/first-master"
  env PATH="$BATS_TEST_TMPDIR/bin:$PATH" sh "$BATS_TEST_TMPDIR/nas.sh"
  cmp "$NAS_MASTER" "$BATS_TEST_TMPDIR/first-master"
  [ ! -e injected ]
  rm "$NAS_AUTOMOUNT"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" SECURITY_FAIL=42 sh "$BATS_TEST_TMPDIR/nas.sh"
  [ "$status" -eq 42 ]
  [ ! -e "$NAS_AUTOMOUNT" ]
}

@test "compress and extract round-trip spaced paths without overwriting existing files" {
  cd "$BATS_TEST_TMPDIR"
  mkdir 'sample folder'
  printf 'keep this\n' >'sample folder/file name.txt'
  sh "$ROOT/home/private_dot_local/private_bin/private_executable_compress" archive.tar.gz 'sample folder'
  sh "$ROOT/home/private_dot_local/private_bin/private_executable_extract" archive.tar.gz
  cmp 'sample folder/file name.txt' 'sample folder-1/file name.txt'
  run sh "$ROOT/home/private_dot_local/private_bin/private_executable_compress" archive.tar.gz 'sample folder'
  [ "$status" -ne 0 ]
  cmp 'sample folder/file name.txt' 'sample folder-1/file name.txt'
}

@test "compress rejects duplicate names in ZIP archives" {
  cd "$BATS_TEST_TMPDIR"
  mkdir a b
  printf first >a/same
  printf second >b/same
  run sh "$ROOT/home/private_dot_local/private_bin/private_executable_compress" archive.zip a/same b/same
  [ "$status" -ne 0 ]
  [[ "$output" == *"duplicate name: same"* ]]
  [ ! -e archive.zip ]
}

@test "compress handles nested inputs with CDPATH set" {
  cd "$BATS_TEST_TMPDIR"
  mkdir nested
  printf content >nested/file
  run env CDPATH=. sh "$ROOT/home/private_dot_local/private_bin/private_executable_compress" archive.tar nested/file
  [ "$status" -eq 0 ]
  tar -tf archive.tar | grep -Fx file
}

@test "package hook reports failed mise installs" {
  mkdir "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nexit 0\n' >"$BATS_TEST_TMPDIR/bin/brew"
  cat >"$BATS_TEST_TMPDIR/bin/mise" <<'EOF'
#!/bin/sh
exit "${MISE_FAIL:-0}"
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/brew" "$BATS_TEST_TMPDIR/bin/mise"
  render dev linux brew "$ROOT/home/.chezmoiscripts/run_onchange_after_install-packages.zsh.tmpl" >"$BATS_TEST_TMPDIR/packages.zsh"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" zsh "$BATS_TEST_TMPDIR/packages.zsh"
  [ "$status" -eq 0 ]
  run env MISE_FAIL=42 PATH="$BATS_TEST_TMPDIR/bin:$PATH" zsh "$BATS_TEST_TMPDIR/packages.zsh"
  [ "$status" -eq 42 ]
}

@test "package hook secures pipx install parents under a group-writable umask" {
  mkdir "$BATS_TEST_TMPDIR/bin"
  export MISE_DATA_DIR="$BATS_TEST_TMPDIR/mise"
  mkdir -p "$MISE_DATA_DIR/installs/copier"
  chmod 775 "$MISE_DATA_DIR" "$MISE_DATA_DIR/installs" "$MISE_DATA_DIR/installs/copier"
  printf '#!/bin/sh\nexit 0\n' >"$BATS_TEST_TMPDIR/bin/brew"
  cat >"$BATS_TEST_TMPDIR/bin/mise" <<'EOF'
#!/bin/sh
set -e
mkdir "$MISE_DATA_DIR/installs/copier/new"
test "$(find "$MISE_DATA_DIR" -type d -perm -020 | wc -l | tr -d ' ')" = 0
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/brew" "$BATS_TEST_TMPDIR/bin/mise"
  render dev linux brew "$ROOT/home/.chezmoiscripts/run_onchange_after_install-packages.zsh.tmpl" >"$BATS_TEST_TMPDIR/packages.zsh"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" zsh -c 'umask 002; source "$1"' zsh "$BATS_TEST_TMPDIR/packages.zsh"
  [ "$status" -eq 0 ]
}

@test "all-up stops when an update fails" {
  mkdir "$BATS_TEST_TMPDIR/bin"
  cat >"$BATS_TEST_TMPDIR/bin/stub" <<'EOF'
#!/bin/sh
name=${0##*/}
printf '%s\n' "$name" >>"$UPDATE_LOG"
[ "$name" != "${FAIL_UPDATE:-}" ]
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/stub"
  for tool in chezmoi apt-up mise-up; do
    ln -s stub "$BATS_TEST_TMPDIR/bin/$tool"
  done
  render dev linux apt "$ROOT/home/private_dot_local/private_bin/private_executable_all-up.tmpl" >"$BATS_TEST_TMPDIR/all-up"
  export UPDATE_LOG="$BATS_TEST_TMPDIR/updates"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" sh "$BATS_TEST_TMPDIR/all-up"
  [ "$status" -eq 0 ]
  grep -Fx mise-up "$UPDATE_LOG"
  : >"$UPDATE_LOG"
  run env FAIL_UPDATE=apt-up PATH="$BATS_TEST_TMPDIR/bin:$PATH" sh "$BATS_TEST_TMPDIR/all-up"
  [ "$status" -ne 0 ]
  grep -Fx apt-up "$UPDATE_LOG"
  run grep -Fx mise-up "$UPDATE_LOG"
  [ "$status" -ne 0 ]
}
