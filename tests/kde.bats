#!/usr/bin/env bats

load helper

plasma_fixture() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  ln -s "$(command -v sh)" "$BATS_TEST_TMPDIR/bin/plasmashell"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "KDE setup renders only for Linux desktop profiles" {
  plasma_fixture
  hook="$ROOT/home/.chezmoiscripts/run_after_setup-kde.sh.tmpl"
  for profile in app dev rnr; do
    run render "$profile" linux apt "$hook"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  run render personal darwin brew "$hook"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "KDE setup applies preferences only in KDE and reports failures" {
  plasma_fixture
  render personal linux apt "$ROOT/home/.chezmoiscripts/run_after_setup-kde.sh.tmpl" \
    >"$BATS_TEST_TMPDIR/kde.sh"
  shellcheck "$BATS_TEST_TMPDIR/kde.sh"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat >"$BATS_TEST_TMPDIR/bin/plasma-apply-colorscheme" <<'EOF'
#!/bin/sh
echo "$*"
exit "${APPLY_STATUS:-0}"
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/plasma-apply-colorscheme"
  for command in kwriteconfig6 qdbus6; do
    cat >"$BATS_TEST_TMPDIR/bin/$command" <<'EOF'
#!/bin/sh
if [ "${3:-}" = org.kde.PlasmaShell.evaluateScript ]; then
  echo "${0##*/} $1 $2 $3" >&2
else
  echo "${0##*/} $*"
fi
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/$command"
  done
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  for desktop in "" GNOME; do
    run env XDG_CURRENT_DESKTOP="$desktop" sh "$BATS_TEST_TMPDIR/kde.sh"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  run env XDG_CURRENT_DESKTOP=KDE sh "$BATS_TEST_TMPDIR/kde.sh"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = BreezeDark ]
  [ "${lines[1]}" = "kwriteconfig6 --file kdeglobals --group Icons --key Theme --notify YAMIS" ]
  [ "${lines[2]}" = "kwriteconfig6 --file kwinrc --group Plugins --key zoomEnabled --type bool false" ]
  [ "${lines[3]}" = "qdbus6 org.kde.KWin /Effects org.kde.kwin.Effects.unloadEffect zoom" ]
  [ "${lines[4]}" = "qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript" ]
  run env XDG_CURRENT_DESKTOP=KDE:Other APPLY_STATUS=1 sh "$BATS_TEST_TMPDIR/kde.sh"
  [ "$status" -eq 1 ]
  [ "$output" = BreezeDark ]
}

@test "KDE setup and icon download require an installed Plasma shell" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  for command in chezmoi jq; do
    ln -s "$(command -v "$command")" "$BATS_TEST_TMPDIR/bin/$command"
  done
  for template in .chezmoiscripts/run_after_setup-kde.sh.tmpl .chezmoiexternals/kde.toml.tmpl; do
    PATH="$BATS_TEST_TMPDIR/bin" run render personal linux apt "$ROOT/home/$template"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  plasma_fixture
  run render personal linux apt "$ROOT/home/.chezmoiexternals/kde.toml.tmpl"
  [ "$status" -eq 0 ]
  [[ "$output" == *'[".local/share/icons/YAMIS"]'* ]]
}

@test "KDE panels preserve widget settings and repeat cleanly on one or three screens" {
  run node "$ROOT/tests/kde-panels.js"
  [ "$status" -eq 0 ]
}
