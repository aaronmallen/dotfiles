#!/usr/bin/env bats

load helper
bats_require_minimum_version 1.5.0

boot_fixture() {
  export BOOT_LOG="$BATS_TEST_TMPDIR/commands"
  export BOOT_STATE="$BATS_TEST_TMPDIR/boot-state"
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BOOT_STATE"
  touch "$BOOT_LOG"
  cat >"$BATS_TEST_TMPDIR/bin/stub" <<'EOF'
#!/bin/sh
set -eu
name=${0##*/}
echo "$name $*" >>"$BOOT_LOG"
case "$name:$*" in
  sudo:*)
    [ "${DENY_SUDO:-no}" != yes ] || exit 1
    exec "$@"
    ;;
  systemctl:"show --property=Version --value")
    [ "${NO_SYSTEMD:-no}" != yes ] || exit 1
    echo 257
    ;;
  systemctl:"show tailscaled.service"*)
    echo "${TAILSCALED_LOAD:-loaded}"
    ;;
  systemctl:"show avahi-daemon.service"*)
    echo "${AVAHI_LOAD:-loaded}"
    ;;
  systemctl:"enable --now avahi-daemon.service")
    touch "$BOOT_STATE/avahi"
    ;;
  systemctl:"--user show-environment")
    [ "${NO_USER_MANAGER:-no}" != yes ]
    ;;
  systemctl:"--user show "*)
    echo "${REX_LOAD:-loaded}"
    ;;
  systemctl:"enable --now tailscaled.service")
    touch "$BOOT_STATE/tailscaled"
    ;;
  tailscale:up)
    [ "${FAIL_TAILSCALE_LOGIN:-no}" != yes ] || exit 1
    touch "$BOOT_STATE/tailscale-connected"
    ;;
  defaults:write*)
    touch "$BOOT_STATE/tailscale-login"
    ;;
  open:"-a Tailscale") ;;
  systemctl:"--user daemon-reload") ;;
  systemctl:"--user enable rex.service rex.socket")
    touch "$BOOT_STATE/rex-enabled"
    ;;
  loginctl:show-user*)
    if [ -f "$BOOT_STATE/linger" ]; then echo yes; else echo no; fi
    ;;
  loginctl:enable-linger*) touch "$BOOT_STATE/linger" ;;
  *) echo "Unexpected command: $name $*" >&2; exit 99 ;;
esac
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/stub"
  for command in systemctl loginctl sudo rex tailscale defaults open; do
    ln -s stub "$BATS_TEST_TMPDIR/bin/$command"
  done
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  render "${1:-personal}" linux apt "$ROOT/home/.chezmoiscripts/run_after_setup-boot-services.sh.tmpl" \
    >"$BATS_TEST_TMPDIR/rendered.sh"
  # Redirect only the absolute binary check to the fixture; never run live services.
  sed "s|/usr/bin/rex|$BATS_TEST_TMPDIR/bin/rex|g" "$BATS_TEST_TMPDIR/rendered.sh" \
    >"$BATS_TEST_TMPDIR/boot.sh"
}

@test "boot setup skips unsupported systems and Linux without systemd" {
  hook="$ROOT/home/.chezmoiscripts/run_after_setup-boot-services.sh.tmpl"
  run render personal freebsd brew "$hook"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run render personal freebsd brew "$ROOT/home/.chezmoiignore"
  [[ "$output" == *".config/systemd/user/rex.service.d/zz-dotfiles-tailscale.conf"* ]]
  boot_fixture
  sh -n "$BATS_TEST_TMPDIR/rendered.sh"
  shellcheck "$BATS_TEST_TMPDIR/rendered.sh"
  export NO_SYSTEMD=yes
  run sh "$BATS_TEST_TMPDIR/boot.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"systemd is unavailable"* ]]
  [ ! -e "$BOOT_STATE/tailscaled" ]
  [ ! -e "$BOOT_STATE/rex-enabled" ]
}

@test "work skips Tailscale installation and setup but enables Rex on Linux" {
  boot_fixture work
  run sh "$BATS_TEST_TMPDIR/boot.sh"
  [ "$status" -eq 0 ]
  [ -f "$BOOT_STATE/rex-enabled" ]
  run ! grep -i tailscale "$BOOT_LOG"
  run render work linux apt "$ROOT/home/.chezmoiscripts/run_onchange_after_install-packages.zsh.tmpl"
  [ "$status" -eq 0 ]
  [[ "$output" != *tailscale* ]]
  run render work darwin brew "$ROOT/home/.chezmoiscripts/run_after_setup-boot-services.sh.tmpl"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run render work linux apt "$ROOT/home/.chezmoiignore"
  [ "$status" -eq 0 ]
  [[ "$output" == *".config/systemd/user/rex.service.d/zz-dotfiles-tailscale.conf"* ]]
}

@test "repeated boot setup enables both Rex units without touching an existing server" {
  boot_fixture
  echo "detached server with active sessions owns the socket" >"$BOOT_STATE/server"
  cp "$BOOT_STATE/server" "$BATS_TEST_TMPDIR/server-before"
  for _ in 1 2; do
    run sh "$BATS_TEST_TMPDIR/boot.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Rex handover pending"* ]]
    [ -f "$BOOT_STATE/tailscaled" ]
    [ -f "$BOOT_STATE/tailscale-connected" ]
    [ -f "$BOOT_STATE/rex-enabled" ]
    [ -f "$BOOT_STATE/linger" ]
    cmp "$BATS_TEST_TMPDIR/server-before" "$BOOT_STATE/server"
  done
  [ "$(grep -c '^sudo loginctl enable-linger ' "$BOOT_LOG")" -eq 1 ]
  [ "$(grep -c '^systemctl --user enable rex.service rex.socket$' "$BOOT_LOG")" -eq 2 ]
  run ! grep -E '(^rex |--user .*--now| (stop|start|restart|kill) )' "$BOOT_LOG"
}

@test "missing Tailscale fails setup and missing Rex retries later" {
  boot_fixture
  export TAILSCALED_LOAD=not-found
  rm "$BATS_TEST_TMPDIR/bin/rex"
  run sh "$BATS_TEST_TMPDIR/boot.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"tailscaled is missing"* ]]
  [ ! -e "$BOOT_STATE/tailscaled" ]
  [ ! -e "$BOOT_STATE/rex-enabled" ]

  unset TAILSCALED_LOAD
  run sh "$BATS_TEST_TMPDIR/boot.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"skipping Rex"* ]]
  [ -e "$BOOT_STATE/tailscale-connected" ]
  ln -s stub "$BATS_TEST_TMPDIR/bin/rex"
  run sh "$BATS_TEST_TMPDIR/boot.sh"
  [ "$status" -eq 0 ]
  [ -e "$BOOT_STATE/rex-enabled" ]
  [ -e "$BOOT_STATE/tailscaled" ]
}

@test "unavailable user manager and missing units leave Rex setup pending" {
  boot_fixture
  export NO_USER_MANAGER=yes
  run sh "$BATS_TEST_TMPDIR/boot.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"user manager is unavailable"* ]]
  [ -f "$BOOT_STATE/tailscaled" ]
  [ ! -e "$BOOT_STATE/rex-enabled" ]
  unset NO_USER_MANAGER
  for state in not-found masked; do
    export REX_LOAD="$state"
    run sh "$BATS_TEST_TMPDIR/boot.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"missing or masked"* ]]
    [ ! -e "$BOOT_STATE/rex-enabled" ]
  done
}

@test "sudo failure stops boot setup before connecting Tailscale" {
  boot_fixture
  export DENY_SUDO=yes
  run sh "$BATS_TEST_TMPDIR/boot.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"could not enable/start tailscaled"* ]]
  [ ! -e "$BOOT_STATE/tailscale-connected" ]
  [ ! -e "$BOOT_STATE/rex-enabled" ]
}

@test "dev enables Avahi before checking for Rex and reports failures" {
  boot_fixture dev
  rm "$BATS_TEST_TMPDIR/bin/rex"
  run sh "$BATS_TEST_TMPDIR/boot.sh"
  [ "$status" -eq 0 ]
  [ -f "$BOOT_STATE/avahi" ]

  export AVAHI_LOAD=not-found
  run sh "$BATS_TEST_TMPDIR/boot.sh"
  [[ "$output" == *"skipping Avahi"* ]]

  for profile in app personal rnr work; do
    run render "$profile" linux apt "$ROOT/home/.chezmoiscripts/run_after_setup-boot-services.sh.tmpl"
    [ "$status" -eq 0 ]
    [[ "$output" != *avahi-daemon* ]]
  done
}

@test "Tailscale login failures stop setup instead of silently skipping sign-in" {
  boot_fixture
  run env FAIL_TAILSCALE_LOGIN=yes sh "$BATS_TEST_TMPDIR/boot.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"sign-in is needed"* ]]
  [ ! -e "$BOOT_STATE/rex-enabled" ]
}

@test "macOS enables Tailscale at login and connects using the app CLI" {
  boot_fixture
  render personal darwin brew "$ROOT/home/.chezmoiscripts/run_after_setup-boot-services.sh.tmpl" \
    >"$BATS_TEST_TMPDIR/mac.sh"
  sed "s|/Applications/Tailscale.app/Contents/MacOS/Tailscale|$BATS_TEST_TMPDIR/bin/tailscale|g" \
    "$BATS_TEST_TMPDIR/mac.sh" >"$BATS_TEST_TMPDIR/mac-test.sh"
  shellcheck "$BATS_TEST_TMPDIR/mac.sh"
  run sh "$BATS_TEST_TMPDIR/mac-test.sh"
  [ "$status" -eq 0 ]
  [ -e "$BOOT_STATE/tailscale-login" ]
  [ -e "$BOOT_STATE/tailscale-connected" ]
  grep -F 'TailscaleStartOnLogin -bool true' "$BOOT_LOG"
  grep -Fx 'open -a Tailscale' "$BOOT_LOG"
  run ! grep -E 'systemctl|^sudo ' "$BOOT_LOG"
}

@test "Rex drop-in applies repeatedly without overwriting existing overrides" {
  dropins="$HOME/.config/systemd/user/rex.service.d"
  mkdir -p "$dropins"
  printf '[Service]\nEnvironment=KEEP_ME=yes\nExecStart=\nExecStart=/usr/bin/rex server run\n' >"$dropins/override.conf"
  printf '[Service]\nExecStart=\nExecStart=/usr/bin/rex server run --tailscale\n' >"$dropins/10-tailscale.conf"
  cp "$dropins/override.conf" "$BATS_TEST_TMPDIR/override.conf"
  cp "$dropins/10-tailscale.conf" "$BATS_TEST_TMPDIR/10-tailscale.conf"
  for _ in 1 2; do
    cm --override-data "$(data personal linux apt)" apply --parent-dirs --exclude scripts,externals \
      "$dropins/zz-dotfiles-tailscale.conf"
    cmp "$dropins/zz-dotfiles-tailscale.conf" \
      "$ROOT/home/private_dot_config/systemd/user/rex.service.d/zz-dotfiles-tailscale.conf"
    cmp "$dropins/override.conf" "$BATS_TEST_TMPDIR/override.conf"
    cmp "$dropins/10-tailscale.conf" "$BATS_TEST_TMPDIR/10-tailscale.conf"
  done
}
