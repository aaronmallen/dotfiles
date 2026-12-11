#!/usr/bin/env bats

load helper
bats_require_minimum_version 1.5.0

@test "package profiles and platforms filter every generated list" {
  for os in darwin linux; do
    for profile in app dev personal rnr work; do
      overrides=$(data "$profile" "$os" brew | jq '. + {
        packages: {
          probe: {
            profiles: ["personal"],
            platforms: ["linux"],
            apt: "probe",
            aur: "probe",
            brew: {formula: "probe"},
            mise: {probe: "latest"}
          }
        }
      }')
      for file in \
        private_homebrew/private_Brewfile.tmpl \
        private_apt/private_aptfile.tmpl \
        private_aur/private_aurfile.tmpl \
        private_mise/private_config.toml.tmpl; do
        cm --override-data "$overrides" execute-template --file "$ROOT/home/private_dot_config/$file" >"$BATS_TEST_TMPDIR/packages"
        if [[ "$os:$profile" == linux:personal ]]; then
          grep -q probe "$BATS_TEST_TMPDIR/packages"
        else
          run ! grep -q probe "$BATS_TEST_TMPDIR/packages"
        fi
      done
    done
  done
}

@test "APT installs the Tailscale system package before the package list and skips repeated setup" {
  export PACKAGE_LOG="$BATS_TEST_TMPDIR/package-log"
  bin="$BATS_TEST_TMPDIR/package-bin"
  mkdir -p "$bin" "$HOME/.config/apt"
  printf 'tailscale\n' >"$HOME/.config/apt/aptfile"
  cat >"$bin/stub" <<'EOF'
#!/bin/sh
echo "${0##*/} $*" >>"$PACKAGE_LOG"
case "${0##*/}" in
  dpkg-query)
    if [ "${TAILSCALE_INSTALLED:-no}" = yes ]; then printf 'install ok installed'; else exit 1; fi
    ;;
  curl)
    test "$*" = "-fsSL https://tailscale.com/install.sh -o $4" || exit 1
    printf 'echo install-tailscale >>"$PACKAGE_LOG"\n' >"$4"
    ;;
  xargs)
    read -r package <"$2"
    shift 2
    "$@" "$package"
    ;;
  sudo|mise) ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$bin/stub"
  for command in dpkg-query curl sudo mise xargs; do
    ln -s stub "$bin/$command"
  done
  render app linux apt "$ROOT/home/.chezmoiscripts/run_onchange_after_install-packages.zsh.tmpl" \
    >"$BATS_TEST_TMPDIR/packages.sh"
  run env PATH="$bin:$PATH" zsh -f "$BATS_TEST_TMPDIR/packages.sh"
  [ "$status" -eq 0 ]
  grep -Fx install-tailscale "$PACKAGE_LOG"
  grep -Fx 'sudo apt-get install -y tailscale' "$PACKAGE_LOG"
  awk '/install-tailscale/ { installed = 1 } /sudo apt-get update/ { if (!installed) exit 1 }' "$PACKAGE_LOG"
  : >"$PACKAGE_LOG"
  run env PATH="$bin:$PATH" TAILSCALE_INSTALLED=yes zsh -f "$BATS_TEST_TMPDIR/packages.sh"
  [ "$status" -eq 0 ]
  run ! grep -q install-tailscale "$PACKAGE_LOG"
}

@test "APT selects Ghostty only on supported Ubuntu releases" {
  for release in ubuntu:24.04 ubuntu:26.04 debian:13; do
    overrides=$(data personal linux apt | jq --arg distro "${release%:*}" --arg version "${release#*:}" \
      '.chezmoi.osRelease = {id: $distro, versionID: $version}')
    cm --override-data "$overrides" execute-template --file "$ROOT/home/private_dot_config/private_apt/private_aptfile.tmpl" >"$BATS_TEST_TMPDIR/aptfile"
    if [[ "$release" == ubuntu:26.04 ]]; then
      grep -Fx ghostty "$BATS_TEST_TMPDIR/aptfile"
    else
      run ! grep -Fx ghostty "$BATS_TEST_TMPDIR/aptfile"
    fi
  done
}

@test "Chrome installs on dev without changing desktop package lists" {
  for profile in app dev personal rnr work; do
    render "$profile" linux apt "$ROOT/home/private_dot_config/private_apt/private_aptfile.tmpl" >"$BATS_TEST_TMPDIR/aptfile"
    render "$profile" linux yay "$ROOT/home/private_dot_config/private_aur/private_aurfile.tmpl" >"$BATS_TEST_TMPDIR/aurfile"
    render "$profile" darwin brew "$ROOT/home/private_dot_config/private_homebrew/private_Brewfile.tmpl" >"$BATS_TEST_TMPDIR/Brewfile"
    if [[ "$profile" == dev ]]; then
      grep -Fx google-chrome-stable "$BATS_TEST_TMPDIR/aptfile"
    else
      run ! grep -q google-chrome "$BATS_TEST_TMPDIR/aptfile"
    fi
    case "$profile" in
    dev | personal | work)
      grep -Fx google-chrome "$BATS_TEST_TMPDIR/aurfile"
      grep -Fx 'cask "google-chrome"' "$BATS_TEST_TMPDIR/Brewfile"
      ;;
    *)
      run ! grep -q google-chrome "$BATS_TEST_TMPDIR/aurfile"
      run ! grep -q google-chrome "$BATS_TEST_TMPDIR/Brewfile"
      ;;
    esac
    render "$profile" linux apt "$ROOT/home/.chezmoiscripts/run_onchange_after_install-packages.zsh.tmpl" >"$BATS_TEST_TMPDIR/hook"
    if [[ "$profile" == dev ]]; then
      grep -q dl.google.com "$BATS_TEST_TMPDIR/hook"
    else
      run ! grep -q dl.google.com "$BATS_TEST_TMPDIR/hook"
    fi
  done
}

@test "APT configures Chrome before installing and skips an existing repository" {
  export CHROME_LOG="$BATS_TEST_TMPDIR/chrome-log"
  bin="$BATS_TEST_TMPDIR/package-bin"
  mkdir -p "$bin" "$HOME/.config/apt" "$BATS_TEST_TMPDIR/keyrings" "$BATS_TEST_TMPDIR/sources"
  printf 'google-chrome-stable\n' >"$HOME/.config/apt/aptfile"
  cat >"$bin/stub" <<'EOF'
#!/bin/sh
echo "${0##*/} $*" >>"$CHROME_LOG"
case "${0##*/}" in
  dpkg) printf '%s\n' "${CHROME_ARCH:-amd64}" ;;
  dpkg-query) printf 'install ok installed' ;;
  curl)
    test "$2" = https://dl.google.com/linux/linux_signing_key.pub || exit 1
    test "${CURL_FAIL:-no}" = no || exit 22
    printf 'test signing key\n' >"$4"
    ;;
  gpg) cp "$6" "$5" ;;
  sudo)
    case "$1" in
      install) "$@" ;;
      apt-get) ;;
      *) exit 1 ;;
    esac
    ;;
  xargs)
    read -r package <"$2"
    shift 2
    "$@" "$package"
    ;;
  mise) ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$bin/stub"
  for command in dpkg dpkg-query curl gpg sudo xargs mise; do
    ln -s stub "$bin/$command"
  done
  render dev linux apt "$ROOT/home/.chezmoiscripts/run_onchange_after_install-packages.zsh.tmpl" |
    sed -e "s|/usr/share/keyrings|$BATS_TEST_TMPDIR/keyrings|g" \
      -e "s|/etc/apt/sources.list.d|$BATS_TEST_TMPDIR/sources|g" >"$BATS_TEST_TMPDIR/packages.sh"
  run env PATH="$bin:$PATH" CHROME_ARCH=arm64 zsh -f "$BATS_TEST_TMPDIR/packages.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"requires amd64"* ]]
  run ! grep -q '^sudo ' "$CHROME_LOG"
  : >"$CHROME_LOG"
  run env PATH="$bin:$PATH" CURL_FAIL=yes zsh -f "$BATS_TEST_TMPDIR/packages.sh"
  [ "$status" -ne 0 ]
  run ! grep -q '^sudo ' "$CHROME_LOG"
  : >"$CHROME_LOG"
  run env PATH="$bin:$PATH" zsh -f "$BATS_TEST_TMPDIR/packages.sh"
  [ "$status" -eq 0 ]
  [ -s "$BATS_TEST_TMPDIR/keyrings/google-chrome.gpg" ]
  grep -Fx "deb [arch=amd64 signed-by=$BATS_TEST_TMPDIR/keyrings/google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main" \
    "$BATS_TEST_TMPDIR/sources/google-chrome.list"
  grep -Fx 'sudo apt-get install -y google-chrome-stable' "$CHROME_LOG"
  awk '/sudo install.*google-chrome.list/ { configured = 1 } /sudo apt-get/ { if (!configured) exit 1 }' "$CHROME_LOG"
  : >"$CHROME_LOG"
  run env PATH="$bin:$PATH" zsh -f "$BATS_TEST_TMPDIR/packages.sh"
  [ "$status" -eq 0 ]
  run ! grep -E '^(curl|gpg|sudo install) ' "$CHROME_LOG"
  grep -Fx 'sudo apt-get install -y google-chrome-stable' "$CHROME_LOG"
}

@test "generated lists stay sorted and retain installer options" {
  for file in \
    private_homebrew/private_Brewfile.tmpl \
    private_apt/private_aptfile.tmpl \
    private_aur/private_aurfile.tmpl; do
    render personal linux brew "$ROOT/home/private_dot_config/$file" >"$BATS_TEST_TMPDIR/packages"
    LC_ALL=C sort -cu "$BATS_TEST_TMPDIR/packages"
  done
  render personal darwin brew "$ROOT/home/private_dot_config/private_homebrew/private_Brewfile.tmpl" >"$BATS_TEST_TMPDIR/Brewfile"
  grep -Fx 'brew "floatpane/matcha/matcha", trusted: true' "$BATS_TEST_TMPDIR/Brewfile"
  grep -Fx 'mas "Xcode", id: 497799835' "$BATS_TEST_TMPDIR/Brewfile"

  cm execute-template '{{ includeTemplate "private_dot_config/private_mise/private_config.toml.tmpl" . | fromToml | toJson }}' >"$BATS_TEST_TMPDIR/mise.json"
  jq -e '.tools.postgres == "18" and
    .tools.claude.minimum_release_age == "0d" and
    .tools["pypi:serena-agent"].python == "3.13"' "$BATS_TEST_TMPDIR/mise.json"
}

@test "package changes and profile switches change the install hook" {
  hook="$ROOT/home/.chezmoiscripts/run_onchange_after_install-packages.zsh.tmpl"
  render dev linux apt "$hook" >"$BATS_TEST_TMPDIR/before"
  render personal linux apt "$hook" >"$BATS_TEST_TMPDIR/personal"
  run ! cmp -s "$BATS_TEST_TMPDIR/before" "$BATS_TEST_TMPDIR/personal"
  overrides=$(data dev linux apt | jq '. + {packages: {probe: {profiles: ["default"], apt: "probe"}}}')
  cm --override-data "$overrides" execute-template --file "$hook" >"$BATS_TEST_TMPDIR/after"
  run ! cmp -s "$BATS_TEST_TMPDIR/before" "$BATS_TEST_TMPDIR/after"
}

@test "packages without profiles fail with their name" {
  overrides=$(data app linux apt | jq '.packages.probe = {apt: "probe"}')
  run cm --override-data "$overrides" execute-template '{{ includeTemplate "packages" . }}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"package probe needs a non-empty profiles list"* ]]
}

@test "completions skip an unselected jj shim but run it on dev" {
  bin="$BATS_TEST_TMPDIR/bin"
  mkdir "$bin"
  ln -s "$(command -v mkdir)" "$bin/mkdir"
  cat >"$bin/jj" <<'EOF'
#!/bin/sh
echo "$0 $*"
EOF
  chmod +x "$bin/jj"
  ln -s jj "$bin/rg"
  for profile in app dev; do
    hook="$BATS_TEST_TMPDIR/completions"
    render "$profile" linux apt "$ROOT/home/.chezmoiscripts/run_after_setup-completions.zsh.tmpl" >"$hook"
    env PATH="$bin" "$(command -v zsh)" -f "$hook"
    grep -Fx "$bin/rg --generate complete-zsh" "$XDG_CONFIG_HOME/ripgrep/_rg"
    if [[ "$profile" == app ]]; then
      [ ! -e "$XDG_CONFIG_HOME/jj/_jj" ]
    else
      grep -Fx "$bin/jj util completion zsh" "$XDG_CONFIG_HOME/jj/_jj"
    fi
  done
}

@test "box profiles install the shell and admin tools plus their role packages" {
  for profile in app dev rnr; do
    cm --override-data "$(data "$profile" linux apt)" execute-template '{{ includeTemplate "packages" . }}' >"$BATS_TEST_TMPDIR/list"
    jq -e --arg profile "$profile" 'has("atuin") and has("1password-cli") and has("cloudflared") and
      has("docker") and (has("jj") == ($profile == "dev")) and
      (has("1password") or has("discord") or has("ruby") | not)' "$BATS_TEST_TMPDIR/list"
    cm --override-data "$(data "$profile" linux apt)" managed --include scripts >"$BATS_TEST_TMPDIR/scripts"
    grep -q 'install-packages.zsh' "$BATS_TEST_TMPDIR/scripts"
    run ! grep -E 'install-fonts|store-op-headless' "$BATS_TEST_TMPDIR/scripts"
    if [[ "$profile" == dev ]]; then
      grep -q 'import-gpg-keys.sh' "$BATS_TEST_TMPDIR/scripts"
      grep -q 'setup-ai-harness' "$BATS_TEST_TMPDIR/scripts"
    else
      run ! grep -q 'import-gpg-keys.sh' "$BATS_TEST_TMPDIR/scripts"
      run ! grep -q 'setup-ai-harness' "$BATS_TEST_TMPDIR/scripts"
    fi
  done
}

@test "package profiles stay sorted and include dependencies in the same profile" {
  cm execute-template '{{ .packages | toJson }}' | jq -e 'all(.[]; .profiles == (.profiles | unique))'
  for os in darwin linux; do
    for profile in app dev personal rnr work; do
      cm --override-data "$(data "$profile" "$os" brew)" execute-template '{{ includeTemplate "packages" . }}' |
        jq -e --arg os "$os" --arg profile "$profile" 'def needs($tool; $deps): . as $p | (has($tool) | not) or all($deps[]; . as $dep | $p | has($dep));
          (has("tailscale") == ($profile != "work")) and (has("tailscale-cli") == ($os == "linux" and $profile != "work")) and
          needs("bat-extras"; ["bat", "ripgrep"]) and needs("fnox"; ["1password-cli", "age"]) and
          needs("asciinema"; ["pipx", "python"]) and needs("copier"; ["python"]) and
          needs("opencode"; ["node", "serena"]) and needs("serena"; ["python"]) and
          needs("neovim"; ["curl", "git", "tree-sitter"]) and
          needs("kubectx"; ["kubectl"]) and needs("docker-compose"; ["docker"])'
    done
  done
}
