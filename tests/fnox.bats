#!/usr/bin/env bats

setup() {
  ROOT=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_CONFIG_HOME="$HOME/custom-config"
  export XDG_DATA_HOME="$HOME/.local/share"
  export XDG_CACHE_HOME="$HOME/.cache"
  unset BASH_ENV OP_SERVICE_ACCOUNT_TOKEN FNOX_AGE_KEY FNOX_AGE_KEY_FILE FNOX_CONFIG_DIR FNOX_PROFILE
  mkdir -p "$HOME" "$BATS_TEST_TMPDIR/bin"
  cat >"$BATS_TEST_TMPDIR/bin/op" <<'EOF'
#!/bin/sh
test "${OP_SERVICE_ACCOUNT_TOKEN:-}" = bootstrap-test-token || exit 1
case "$*" in
  whoami) exit 0 ;;
  *read*) printf 'test-public-value' ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/op"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "bootstrap encrypts the token with a local key and reuses both files" {
  run env OP_SERVICE_ACCOUNT_TOKEN=bootstrap-test-token bash "$ROOT/home/.setup-fnox.sh"
  [ "$status" -eq 0 ]
  [[ "$output" != *bootstrap-test-token* ]]
  config="$XDG_CONFIG_HOME/fnox/age.toml"
  key="$XDG_CONFIG_HOME/fnox/age.txt"
  run grep -q bootstrap-test-token "$config"
  [ "$status" -eq 1 ]
  [ "$(fnox --no-daemon -c "$config" get OP_SERVICE_ACCOUNT_TOKEN)" = bootstrap-test-token ]
  cp "$config" "$BATS_TEST_TMPDIR/config"
  cp "$key" "$BATS_TEST_TMPDIR/key"
  run bash "$ROOT/home/.setup-fnox.sh"
  [ "$status" -eq 0 ]
  cmp "$config" "$BATS_TEST_TMPDIR/config"
  cmp "$key" "$BATS_TEST_TMPDIR/key"
  python3 - "$config" "$key" <<'PY'
import os, sys
for path in sys.argv[1:]:
    assert os.stat(path).st_mode & 0o777 == 0o600
PY
}

@test "bootstrap preserves an unused post-quantum key and creates a compatible identity" {
  mkdir -p "$XDG_CONFIG_HOME/fnox"
  age-keygen -o "$XDG_CONFIG_HOME/fnox/age.txt" 2>/dev/null
  cp "$XDG_CONFIG_HOME/fnox/age.txt" "$BATS_TEST_TMPDIR/original-key"
  run env OP_SERVICE_ACCOUNT_TOKEN=bootstrap-test-token bash "$ROOT/home/.setup-fnox.sh"
  [ "$status" -eq 0 ]
  cmp "$BATS_TEST_TMPDIR/original-key" "$XDG_CONFIG_HOME"/fnox/age.txt.pq.*
  [ "$(fnox --no-daemon -c "$XDG_CONFIG_HOME/fnox/age.toml" get OP_SERVICE_ACCOUNT_TOKEN)" = bootstrap-test-token ]
}

@test "bootstrap reads the token from a terminal without echoing it" {
  python3 - "$ROOT/home/.setup-fnox.sh" <<'PY'
import errno, os, pty, select, signal, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", sys.argv[1]])
output = b""
sent = False
deadline = time.monotonic() + 15
try:
    while time.monotonic() < deadline:
        if not select.select([fd], [], [], 0.1)[0]:
            continue
        try:
            chunk = os.read(fd, 4096)
        except OSError as error:
            if error.errno == errno.EIO:
                break
            raise
        if not chunk:
            break
        output += chunk
        if not sent and b"OP_SERVICE_ACCOUNT_TOKEN: " in output:
            os.write(fd, b"bootstrap-test-token\n")
            sent = True
    else:
        raise AssertionError("bootstrap did not finish")
    _, status = os.waitpid(pid, 0)
    pid = None
    assert status == 0, output
    assert sent
    assert b"bootstrap-test-token" not in output
finally:
    os.close(fd)
    if pid is not None:
        os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
PY
}

@test "bootstrap without a token or terminal fails without saving anything" {
  run python3 -c 'import subprocess, sys; sys.exit(subprocess.call(["bash", sys.argv[1]], start_new_session=True))' "$ROOT/home/.setup-fnox.sh"
  [ "$status" -ne 0 ]
  [ ! -e "$XDG_CONFIG_HOME/fnox/age.toml" ]
  [[ "$output" == *"Run bootstrap in a terminal"* ]]
}

@test "bootstrap preserves existing ciphertext when its key is missing" {
  env OP_SERVICE_ACCOUNT_TOKEN=bootstrap-test-token bash "$ROOT/home/.setup-fnox.sh"
  cp "$XDG_CONFIG_HOME/fnox/age.toml" "$BATS_TEST_TMPDIR/config"
  rm "$XDG_CONFIG_HOME/fnox/age.txt"
  run env OP_SERVICE_ACCOUNT_TOKEN=bootstrap-test-token bash "$ROOT/home/.setup-fnox.sh"
  [ "$status" -ne 0 ]
  cmp "$XDG_CONFIG_HOME/fnox/age.toml" "$BATS_TEST_TMPDIR/config"
  [ ! -e "$XDG_CONFIG_HOME/fnox/age.txt" ]
}

@test "every profile imports the machine-local token" {
  env OP_SERVICE_ACCOUNT_TOKEN=bootstrap-test-token bash "$ROOT/home/.setup-fnox.sh"
  for profile in app dev personal rnr work; do
    chezmoi --source "$ROOT" --cache "$BATS_TEST_TMPDIR/cache" --persistent-state "$BATS_TEST_TMPDIR/state.boltdb" \
      --override-data "{\"profile\":\"$profile\"}" execute-template \
      --file "$ROOT/home/private_dot_config/private_fnox/private_config.toml.tmpl" >"$XDG_CONFIG_HOME/fnox/config.toml"
    [ "$(fnox --no-daemon -c "$XDG_CONFIG_HOME/fnox/config.toml" get OP_SERVICE_ACCOUNT_TOKEN)" = bootstrap-test-token ]
  done
}

@test "chezmoi reads secrets before shell activation with the encrypted token" {
  env OP_SERVICE_ACCOUNT_TOKEN=bootstrap-test-token bash "$ROOT/home/.setup-fnox.sh"
  cat >"$BATS_TEST_TMPDIR/chezmoi.toml" <<EOF
[onepassword]
mode = "service"
command = "$ROOT/home/.onepassword.sh"
EOF
  run fnox --no-daemon -c "$XDG_CONFIG_HOME/fnox/age.toml" exec -- \
    chezmoi --config "$BATS_TEST_TMPDIR/chezmoi.toml" --cache "$BATS_TEST_TMPDIR/cache" \
    --persistent-state "$BATS_TEST_TMPDIR/state.boltdb" execute-template '{{ onepasswordRead "op://Headless/test/public key" }}'
  [ "$status" -eq 0 ]
  [ "$output" = test-public-value ]
}

@test "a standalone copy of bootstrap encrypts the token before running chezmoi" {
  if [[ $EUID -eq 0 ]]; then
    skip 'Bootstrap runs as a normal user'
  fi
  cp "$ROOT/bootstrap" "$BATS_TEST_TMPDIR/standalone"
  cat >"$BATS_TEST_TMPDIR/bin/mise" <<'EOF'
#!/bin/sh
if [ "$1" = install ]; then exit 0; fi
while [ "$1" != -- ]; do shift; done
shift
exec "$@"
EOF
  cat >"$BATS_TEST_TMPDIR/bin/chezmoi" <<'EOF'
#!/bin/sh
test "$OP_SERVICE_ACCOUNT_TOKEN" = bootstrap-test-token || exit 1
test "$*" = "init --apply https://aaronmallen.dev/aaron/dotfiles.git" || exit 1
test -f "$XDG_CONFIG_HOME/fnox/age.toml" || exit 1
printf 'initialized'
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/mise" "$BATS_TEST_TMPDIR/bin/chezmoi"
  run env OP_SERVICE_ACCOUNT_TOKEN=bootstrap-test-token bash "$BATS_TEST_TMPDIR/standalone"
  [ "$status" -eq 0 ]
  [ "$output" = initialized ]
}
