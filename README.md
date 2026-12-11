# My Personal Dotfiles

My macOS and Linux setup, managed with [chezmoi]. It includes shell configuration, editors, development tools,
desktop settings, and scripts for keeping machines up to date.

## What's here

- **Shell:** Zsh and Bash, with shared environment variables and aliases, per-tool startup files, completions,
  Atuin history, Starship prompts, fzf, and zoxide.
- **Editors and terminals:** Neovim, Vim, Zed, Rex, Ghostty, and tmux. Monokai Pro themes cover several of these tools.
- **Development:** Git and Jujutsu, language runtimes and CLI tools through mise, plus Homebrew, APT,
  and AUR package lists.
- **AI tools:** Claude Code, Codex, OpenCode, and Serena. Shared MCP server and plugin definitions live in
  `home/.chezmoitemplates/ai.yml.tmpl`; agent instructions and skills live under
  `home/private_dot_config/private_agents/`.
- **Machine setup:** SSH and GnuPG, 1Password-backed secrets through fnox, fonts, desktop launchers, macOS settings,
  and session environment setup for GUI apps.

The commands in `home/private_dot_local/private_bin/` include `compress`, `extract`, `session-env`, and update helpers
for mise and the system package managers.

## Layout

```text
home/
  .chezmoi.toml.tmpl    Initial config: identity, profile, package manager, sourceDir
  .chezmoidata/        Shared template data for packages, AI tools, and fonts
  .chezmoiexternals/   Downloaded fonts and Zsh plugins
  .chezmoiscripts/     Setup hooks
  .chezmoiignore       Platform and package-manager exclusions
  .chezmoiremove       Paths to remove from the home directory
  private_dot_config/ Per-tool configuration
  private_dot_local/  User commands and application data
  private_dot_ssh/    SSH config and public-key template
  Library/            macOS LaunchAgent
.config/              Repo tools and lint/format settings
scripts/              Mise tasks
tests/                Bats tests and command stubs
.forgejo/workflows/   CI
```

`.chezmoiroot` selects `home/` as the source of managed files. The config template sets `sourceDir` to the
checkout root, so chezmoi uses this repo directly.

The `read-source-state.pre` hook runs `home/.bootstrap.sh` before reading templates.
It installs missing prerequisites, mise, jq, age, fnox, and the 1Password CLI.
On first use, it asks for a 1Password service-account token with input hidden.
It encrypts the token with a machine-local age key.
Only `personal` and `work` also install the 1Password app.
Run `chezmoi init` again in an existing checkout to add the hook to your config.

Chezmoi names describe how to install a file. For example, `private_dot_config` becomes `~/.config`,
`private_executable_compress` becomes an executable named `compress`, and `symlink_dot_bashrc` defines `~/.bashrc`.
Files ending in `.tmpl` render from template data. The `modify_` templates merge settings into files
that apps also edit.

### Shell topics

Each tool has a directory under `home/private_dot_config/`. A shell topic can provide:

- `private_env.sh`: environment variables shared by Bash and Zsh.
- `private_aliases.sh`: shared aliases.
- `private_init.bash` and `private_init.zsh`: shell-specific startup code.

The shell startup files discover these topics. Each topic declares which environment files, aliases, and dependencies
it needs; the loaders avoid loading a topic twice.

## Profiles and platforms

The initial config asks for a name, email address, and profile:

| Profile | Purpose |
| --- | --- |
| `app` | Headless shell and admin tools. Deploy services separately. |
| `dev` | Headless development, including jj, AI clients, and their Node and Python dependencies. |
| `personal` | Personal packages, secrets, MCP servers, and NAS setup. |
| `rnr` | Headless shell and admin tools. Register the CI runner separately. |
| `work` | Work packages and integrations, including Slack, Datadog, and Everflow. |

macOS uses Homebrew. Linux offers APT, Homebrew, paru, or yay. The ignore rules select files for the chosen OS and
package manager. If you used the retired `container` profile, run `chezmoi init` to choose its replacement.

`home/.chezmoidata/packages.yml` holds system packages and mise tools in alphabetical order.
Each entry must list its `profiles`. Use `default` for a package every profile needs. It is not a selectable profile.
Optional `platforms` narrow that list by OS. Write lists with one `-` item per line.
Docker belongs to `default`; every profile includes it.
The package templates generate sorted Brewfile, APT, AUR, and mise lists from this data.
APT entries can restrict the distribution and minimum release, as Ghostty does for Ubuntu 26.04.
Keep mise settings in its config template and bootstrap prerequisites in `home/.bootstrap.sh`.

## Bootstrap a machine

On macOS, Debian/Ubuntu, or Arch/CachyOS, run bootstrap as your normal user:

```sh
bash <(curl -fsSL https://aaronmallen.dev/aaron/dotfiles/raw/branch/main/bootstrap)
```

The script is standalone; no checkout is needed. It installs mise, then chezmoi through mise, then fnox
and its age tools. It prompts for the token and encrypts it before fetching any dotfiles.
Finally, it runs `chezmoi init --apply` through `fnox exec` to fetch and apply the repo with the token available.
Pass your fork's clone URL as an argument if needed. Have your sudo password ready.
On Arch, the hook installs yay if neither yay nor paru is available; choose yay when prompted on a fresh machine.

Have a service-account token with access to the Headless vault ready. Bootstrap asks for it once, or uses
`OP_SERVICE_ACCOUNT_TOKEN` if it is already set. It generates
`~/.config/fnox/age.txt`, and writes the encrypted token to `~/.config/fnox/age.toml`.
These files stay on the machine with owner-only permissions; they are not part of the repo.
With `XDG_CONFIG_HOME` set, they live under that directory instead.
Later runs reuse the encrypted token. fnox exports it for every profile, and chezmoi uses it for secret reads.
An unreadable token stops bootstrap rather than replacing its key or ciphertext.

`app`, `dev`, and `rnr` skip desktop setup. `dev` imports the signing key from Headless.
`app` and `rnr` skip the automatic signing-key import; provide a key separately if you sign commits.
On `dev`, fnox supplies `CONTEXT7_API_KEY`, `GITHUB_TOKEN`, and `GITHUB_MCP_TOKEN` from Headless.

Setup installs the Tailscale system package on APT hosts, enables its service on Linux, and enables the Mac app
at login. It connects Tailscale and prompts for sign-in when needed. Open the login URL on any device; on a fresh
Mac, also complete the app's system approval prompts. Setup waits for sign-in to finish.
It runs `tailscale up` without flags to preserve existing connection settings.
The `work` profile skips Tailscale packages, setup, and Rex's Tailscale config.

From an existing checkout, run `./bootstrap --source "$PWD"`.
Apply processes `.chezmoiremove` and runs the package hooks, including upgrades and package cleanup.

## Working with the dotfiles

From this checkout, initialize chezmoi and preview changes:

```sh
fnox exec -- chezmoi init --source "$PWD"
chezmoi diff
```

Edit the source files under `home/`, then run `chezmoi apply` to install the changes.
Apply also runs setup hooks for packages, fonts, shell completions, AI tools, and platform settings.
The personal profile includes NAS setup; some templates read from 1Password.
Chezmoi also processes the paths listed in `home/.chezmoiremove`.

The generated config enables Git auto-commit and auto-push for chezmoi commands that change the source state.

### Linux boot services

On Linux with systemd, each apply enables and starts an installed `tailscaled.service`, except on `work`.
With the Rex package installed at `/usr/bin/rex` and its user units available, it also enables lingering for the
current user and enables `rex.service` and `rex.socket` for boot. Sudo uses the usual password prompt.
Missing tools or an unavailable user manager produce a notice; a later apply retries setup.

The managed `~/.config/systemd/user/rex.service.d/zz-dotfiles-tailscale.conf` sets Rex's startup flags to enable
its embedded Tailscale endpoint as `%H-rex`. It sorts after older `10-tailscale.conf` and `override.conf` files,
replacing their `ExecStart` while preserving their other settings. Keep later drop-ins from overriding `ExecStart`.

Apply never starts, stops, or restarts Rex or its socket, even if a detached server owns the socket.
It reports the pending handover. Finish your sessions, then reboot when ready for systemd to take over.
Socket activation alone does not start the embedded endpoint at boot, so both units must be enabled.

Authorize the host interactively with `sudo tailscale up`. Rex is a separate Tailscale node; follow its login URL
in `journalctl --user -u rex.service` after startup. Credentials and node state stay on the machine, outside dotfiles.

## Checks

Install Zsh and [mise], then run:

```sh
mise install
mise run lint
mise run test
```

Run `mise run format` to format files. Zsh files get syntax checks only.

Lint covers shell, Lua, JSON, TOML, YAML, Markdown, and EditorConfig rules.
Individual tasks include `mise run lint:shell`, `mise run lint:toml`, and `mise run format:lua`.
Language formatters skip chezmoi templates; tests check the rendered output.

The [Bats] tests render templates for macOS and Linux across all profiles and package managers.
They apply selected files in a temporary home and use fake 1Password responses.
They also check profile-specific settings, SSH agent selection, executable permissions, symlinks,
modifier idempotence, and archive round-trips.
Setup hooks and external downloads do not run during tests.

Forgejo runs `mise run lint` and `mise run test` on pushes and pull requests.

[bats]: https://bats-core.readthedocs.io/
[chezmoi]: https://www.chezmoi.io/
[mise]: https://mise.jdx.dev/
