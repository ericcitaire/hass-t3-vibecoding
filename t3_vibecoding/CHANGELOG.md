# Changelog

## Unreleased

## 0.27.0

### Added

- Add the Cloudflare CLI (`cf`, also installed as `cloudflare`) to the bundled
  tooling, pinned as `cf` 1.4.0 (`CF_VERSION`) and included in the build-time
  version stamp and startup log. Sign in with `cf auth login --no-browser` or
  provide `CLOUDFLARE_API_TOKEN` through `env_vars`; profiles persist under
  `/data/home`.

### Bundled components

- Update `@opencode/cli` from 2.6.7 to **2.7.0** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.7.0

## 0.26.0

### Changed

- Set `T3CODE_HOME=/data/t3code` in the add-on image so in-container `t3` CLI
  commands such as `t3 auth pairing create` default to the server's persistent
  home without `--base-dir`; explicit `--base-dir` and `T3CODE_HOME` overrides
  still win.

### Bundled components

- Update `@opencode/cli` from 2.6.6 to **2.6.7** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.6.7
- Update `t3` from 0.1.17 to **0.1.18** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.18
- Update `@anthropic-ai/claude-code` from 2.1.355 to **2.1.358** (the
  `CLAUDE_CODE_VERSION` build arg default). Release notes:
  https://www.npmjs.com/package/@anthropic-ai/claude-code/v/2.1.358
- Update `@openai/codex` from 0.179.0 to **0.180.0** (the `CODEX_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@openai/codex/v/0.180.0

## 0.25.0

### Changed

- Include Tailscale in the build-time version stamp (`versions.json`) and the
  startup version log, so the running image reports every bundled component
  alongside OpenCode, T3, Claude Code, Codex and Copilot.

### Fixed

- Restrict T3 Code secrets (the configured GitHub token and `env_vars`) to the
  T3 Code server process so they no longer reach `gh`, `git`, `socat`,
  `tailscaled` or `tailscale` child processes.

### Bundled components

- Update `@anthropic-ai/claude-code` from 2.1.353 to **2.1.355** (the
  `CLAUDE_CODE_VERSION` build arg default). Release notes:
  https://www.npmjs.com/package/@anthropic-ai/claude-code/v/2.1.355

## 0.24.0

### Added

- Add a `tailscale_serve` option (default `false`) to serve T3 Code over
  Tailscale HTTPS at the node's MagicDNS URL through T3 Code's native
  `--tailscale-serve` flag when a Tailscale auth key is configured. It adds no
  port, package or privilege and never enables Funnel; malformed values fail
  closed, and the option is ignored with a log message when no auth key is set.
  When the option is disabled, absent, null, malformed or ineffective, the
  add-on makes a best-effort background cleanup call as `dev` with a bounded
  timeout, `tailscale serve --https=443 --set-path=/ off`, to clear a stale
  root HTTPS `443` Serve route; it preserves unrelated Serve routes instead of
  resetting Serve, logs a warning on failure or timeout, and never blocks T3
  Code startup. With no auth key configured, no Tailscale CLI command runs and
  no Tailscale state is created.

## 0.23.0

### Added

- Add a `lan_access` option, enabled by default, to turn off T3 Code's HTTP
  listener on the LAN. Disable it after setting up T3 Connect: T3 Code then
  binds to `127.0.0.1` only, remote access keeps working through T3 Connect,
  and the Home Assistant watchdog is answered by a TCP-only probe on every
  global IPv4 address once T3 listens on loopback. Malformed values fail
  closed, probe failures are logged, and the documentation states that this
  probe does not report full T3 health.
- Add optional Tailscale support for T3 Code's "Open in VS Code": set the
  masked `tailscale_auth_key` option to run a userspace `tailscaled` as `dev`
  and bring the node up with Tailscale SSH, and optionally set
  `tailscale_hostname` (default `t3-vibecoding`). The image pins
  SHA-256-verified Tailscale 1.106.6 static binaries for `amd64` and `arm64`;
  state and a `0600` auth key file persist under `/data/tailscale`, no SSH
  daemon or port 22 is added, and an empty auth key keeps Tailscale stopped
  and T3 Code unchanged. The `tailscale_force_reauth` recovery switch (default
  `false`) re-authenticates the node with the configured key on one start when
  its key expired or its auth state was lost; normal restarts reuse persisted
  state, and a node that is not running is brought up with the configured key
  again.

### Fixed

- Keep T3 Code startup non-blocking when Tailscale is slow or unavailable: a
  slow daemon is awaited in the background, `tailscale up` runs with a bounded
  30-second timeout, and daemon startup or bring-up failures/timeouts plus a
  later daemon exit are logged as warnings without stopping T3 Code.
- Fix the add-on image build: apply `cap_net_raw` to each raw-socket network
  tool with its own `setcap` call, since Debian trixie's `setcap` requires the
  capability before every filename.

### Bundled components

- Update `@opencode/cli` from 2.6.3 to **2.6.6** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.6.6
- Update `t3` from 0.1.16 to **0.1.17** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.17
- Update `@anthropic-ai/claude-code` from 2.1.352 to **2.1.353** (the
  `CLAUDE_CODE_VERSION` build arg default). Release notes:
  https://www.npmjs.com/package/@anthropic-ai/claude-code/v/2.1.353
- Update `@openai/codex` from 0.178.0 to **0.179.0** (the `CODEX_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@openai/codex/v/0.179.0
- Update `@github/copilot` from 1.0.128 to **1.0.129** (the `COPILOT_VERSION`
  build arg default). Release notes:
  https://www.npmjs.com/package/@github/copilot/v/1.0.129

## 0.22.0

### Added

- Bundle a white-hat network toolbox so agents can inventory and diagnose the
  LAN from the integrated terminal: `iproute2` (`ip`, `ss`), `iputils-ping`,
  `bind9-dnsutils` (`dig`, `nslookup`, `host`), `nmap`, `netcat-openbsd`
  (`nc`), `traceroute`, `tcpdump`, `whois`, `arp-scan`, `fping`, `sshpass`,
  `net-tools` (`netstat`, `route`, `arp`), `socat` and `python3-paramiko`.
  `/usr/sbin` is now on the agent's `PATH`, and the raw-socket tools get
  `cap_net_raw` so the non-root `dev` user can run them. No offensive framework
  is included.

### Bundled components

- Update `@opencode/cli` from 2.5.1 to **2.6.3** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.6.3
- Update `t3` from 0.1.15 to **0.1.16** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.16
- Update `@anthropic-ai/claude-code` from 2.1.337 to **2.1.352** (the
  `CLAUDE_CODE_VERSION` build arg default). Release notes:
  https://www.npmjs.com/package/@anthropic-ai/claude-code/v/2.1.352
- Update `@openai/codex` from 0.175.0 to **0.178.0** (the `CODEX_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@openai/codex/v/0.178.0
- Update `@github/copilot` from 1.0.124 to **1.0.128** (the `COPILOT_VERSION`
  build arg default). Release notes:
  https://www.npmjs.com/package/@github/copilot/v/1.0.128

## 0.21.0

### Added

- Bundle `just` (the command runner, https://just.systems/) from Debian, so
  agents and the integrated terminal can run a workspace's `justfile` recipes.
  It is not version-tracked: like `make` or `gcc`, it follows the base image.

### Bundled components

- Update `@opencode/cli` from 2.4.5 to **2.5.1** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.5.1
- Update `t3` from 0.1.14 to **0.1.15** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.15
- Update `@openai/codex` from 0.174.0 to **0.175.0** (the `CODEX_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@openai/codex/v/0.175.0
- Update `@github/copilot` from 1.0.122 to **1.0.124** (the `COPILOT_VERSION`
  build arg default). Release notes:
  https://www.npmjs.com/package/@github/copilot/v/1.0.124

## 0.20.0

### Fixed

- Disable T3 Code's *Keep awake while agents work* setting by default. Its
  `systemd-inhibit` helper needs `systemd-logind`, which the add-on container
  does not run, so T3 Code retried it with an exponential backoff and logged
  `keep-awake sleep inhibitor stopped` during every agent run. A value chosen in
  the T3 Code UI or through `t3_settings_json` still wins.

### Bundled components

- Update `@opencode/cli` from 2.4.2 to **2.4.5** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.4.5
- Update `t3` from 0.1.13 to **0.1.14** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.14
- Update `@anthropic-ai/claude-code` from 2.1.332 to **2.1.337** (the
  `CLAUDE_CODE_VERSION` build arg default). Release notes:
  https://www.npmjs.com/package/@anthropic-ai/claude-code/v/2.1.337
- Update `@openai/codex` from 0.172.0 to **0.174.0** (the `CODEX_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@openai/codex/v/0.174.0
- Update `@github/copilot` from 1.0.117 to **1.0.122** (the `COPILOT_VERSION`
  build arg default). Release notes:
  https://www.npmjs.com/package/@github/copilot/v/1.0.122

## 0.19.2

### Bundled components

- Update `@opencode/cli` from 2.4.1 to **2.4.2** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.4.2
- Update `t3` from 0.1.11 to **0.1.13** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.13
- Update `@anthropic-ai/claude-code` from 2.1.331 to **2.1.332** (the
  `CLAUDE_CODE_VERSION` build arg default). Release notes:
  https://www.npmjs.com/package/@anthropic-ai/claude-code/v/2.1.332
- Update `@github/copilot` from 1.0.115 to **1.0.117** (the `COPILOT_VERSION`
  build arg default). Release notes:
  https://www.npmjs.com/package/@github/copilot/v/1.0.117

## 0.19.1

### Fixed

- Start T3 Code through the default `t3` command instead of `t3 serve`: since
  t3 0.1.11 `serve` no longer accepts `--auto-bootstrap-project-from-cwd`, so
  the add-on exited at startup with `Unrecognized flag` and the workspace
  project was never created. The workspace is bootstrapped again on first
  launch.

## 0.19.0

### Changed

- Make `bash` the default shell of the integrated terminal again and drop
  `zsh` and `powerlevel10k`. The prompt is now a short block appended to
  `/etc/bash.bashrc` (colour, current git branch, 5000-entry history in
  `/data/home`, `bash-completion`); no file is written to the persistent home,
  and powerlevel10k is no longer a tracked component.

### Added

- Bundle the Claude Code CLI (`@anthropic-ai/claude-code` 2.1.331) so T3's
  `claudeAgent` driver runs out of the box, and track it in the dependency
  sweep through the `CLAUDE_CODE_VERSION` build arg.
- Bundle the OpenAI Codex CLI (`@openai/codex` 0.172.0) for T3's `codex` driver
  and the GitHub Copilot CLI (`@github/copilot` 1.0.115) for the integrated
  terminal, tracked through the `CODEX_VERSION` and `COPILOT_VERSION` build
  args.

### Bundled components

- Update `@opencode/cli` from 2.3.0 to **2.4.1** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.4.1
- Update `t3` from 0.1.9 to **0.1.11** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.11

## 0.18.0

### Bundled components

- Update `@opencode/cli` from 2.2.6 to **2.3.0** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.3.0
- Update `t3` from 0.1.8 to **0.1.9** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.9

## 0.17.0

### Added

- Ship `python3-reportlab` (ReportLab) so agents can generate new PDFs, not
  just read them.

### Bundled components

- Update `t3` from 0.1.7 to **0.1.8** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.8

## 0.16.0

### Added

- Ship PDF tooling for real documents: `poppler-utils` (`pdftotext`, `pdfinfo`,
  `pdftoppm`, `pdfimages`), `python3-pymupdf` for fast text extraction and page
  rendering, and `python3-pil` to save rendered pages.
  [#13](https://github.com/ericcitaire/hass-t3-vibecoding/pull/13)

### Bundled components

- Update `@opencode/cli` from 2.2.5 to **2.2.6** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.2.6
- Update `t3` from 0.1.6 to **0.1.7** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.7

## 0.15.1

- Update `@opencode/cli` from 2.2.0 to **2.2.5** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.2.5
- Update `t3` from 0.1.3 to **0.1.6** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.6

## 0.15.0

- Update `@opencode/cli` from 2.1.3 to **2.2.0** (the `OPENCODE_VERSION` build
  arg default). Release notes:
  https://www.npmjs.com/package/@opencode/cli/v/2.2.0
- Update `t3` from 0.1.0 to **0.1.3** (the `T3_VERSION` build arg default).
  Release notes: https://www.npmjs.com/package/t3/v/0.1.3

## 0.14.1

- Fix the prompt of the integrated terminal: the **first** prompt was drawn by
  the shell's previous prompt and powerlevel10k only appeared from the second
  one. The theme was sourced from `/etc/zsh/zshrc`, which zsh reads before
  `~/.zshrc`, so it ran before the user's `compinit`; powerlevel10k skips its
  first paint in that case, and paints nothing at all when the instant-prompt
  cache does not exist yet. The theme is now sourced by a short managed block
  kept at the end of `~/.zshrc` (created with only that block when the file is
  missing, re-added on start if removed), and the block falls back to the
  synchronous path when the wizard's instant-prompt cache is absent. The
  system file keeps `compinit` and the history settings. `~/.p10k.zsh` is still
  never created or overwritten by the add-on. A CI test now drives a real PTY
  and asserts that the first prompt is powerlevel10k's.

## 0.14.0

- Install `powerlevel10k` v1.20.0 (the `POWERLEVEL10K_VERSION` build arg
  default) and make `zsh` the default shell of the integrated terminal, so the
  prompt is styled without users installing anything. The theme is unpacked
  from the pinned upstream tarball into `/usr/share/powerlevel10k` and loaded
  from `/etc/zsh/zshrc`; loading is skipped when the shell has no TTY, because
  T3 reads `PATH` through `zsh -ilc` at startup and the configuration wizard
  must not run there. The wizard writes `~/.p10k.zsh` on first use: that file
  stays a user file and is never seeded by the add-on. `SHELL=/bin/zsh` is
  exported to `dev` (that is how T3 chooses the terminal shell), and `bash`
  remains installed for users who prefer it.

## 0.13.1

- Update `@opencode/cli` from 2.1.2 to **2.1.3** (the
  `OPENCODE_VERSION` build arg default). No configuration or compatibility
  change expected; T3 Code keeps probing the CLI through the same `--version`
  wrapper. The version is bumped separately from 0.13.0 because that image tag
  was already published: the build workflow skips tags that exist, so the
  rebuilt image was never pushed.

## 0.13.0

- Add `zsh` to the image alongside `bash`, `vim` and `nano`, so users can
  switch their interactive shell without installing anything.

## 0.12.0

- Shrink the pre-built image. The npm install, the OpenCode `--version`
  wrapper and the cleanup now run in a single layer, dropping the npm cache
  (`/root/.npm`), the unused OpenCode baseline platform package
  (`@opencode/cli-linux-*-baseline`, never selected by the postinstall) and the
  duplicate left by the wrapper's `mv`. The wrapper still answers
  `opencode --version` from `package.json` and forwards every other argument to
  `opencode.real`.

## 0.11.0

- Update OpenCode from `opencode-ai` 1.19.3 to **OpenCode 2** (`@opencode/cli`
  2.1.2). T3 Code 0.1.0 reports limited compatibility with OpenCode 1.x and
  needs `>=2.0.18`; OpenCode 2 is published under the new `@opencode/cli`
  package, so the image install and the version-probe wrapper path change with
  it. Config and auth still live in `~/.config/opencode` and
  `~/.local/share/opencode`.
- Keep the `--version` wrapper (answers instantly from `package.json`, forwards
  everything else to the real binary) because T3 probes the CLI with a 4 second
  timeout.

## 0.10.0

- Publish the add-on as a **pre-built multi-architecture image**
  (`ghcr.io/ericcitaire/hass-t3-vibecoding`, `amd64` and `aarch64`) and point
  `config.yaml` at it. Installation and updates now download the image tagged
  with the add-on version instead of building it on the Home Assistant device,
  which removes the long install time.
- Add `.github/workflows/build.yml`: builds both architectures on native GitHub
  runners, publishes the version and `latest` tags to GHCR, creates the
  multi-arch manifest and signs it with Cosign.
- `scripts/verify-options.py` now checks that `config.yaml` names the
  multi-arch image, without a tag or `{arch}` placeholder, and that the name
  matches the build workflow.
- Document the release flow, GHCR package visibility and image-pull
  troubleshooting.

## 0.9.0

- **Breaking**: remove the bundled **code-server** web IDE. T3 Code 0.1.0
  already provides an integrated terminal and an editable Files panel, so the
  second port, password, s6 service and VS Code image were unused weight.
- Drop the `code_server` and `code_server_password` options and the `8081`
  container port. Existing values are ignored by the Supervisor and can be
  reset; remove `/data/home/.config/code-server` and
  `/data/home/.local/share/code-server` to reclaim disk space.
- Remove the code-server download from the image, the `CODE_SERVER_VERSION`
  build arg, its `versions.json` entry, the s6 service, `lib/code-server.sh`,
  tests and CI steps.
- Document the integrated terminal, the Files panel and how to re-pair a client
  that reports "This connection cannot read host files". File and terminal
  access are scoped at pairing time; sessions persist across add-on updates.
- Add tools OpenCode uses or documents that the image was missing: `sqlite3`
  for the `opencode db` shell, and `xclip`, `xsel`, `wl-clipboard` and `xvfb`
  for TUI copy/paste, including headless Linux.

## 0.8.2

- Install the system libraries and fonts required by T3 Code's headless preview
  browser (`chrome-headless-shell`) in the image. Fixes "This host is missing
  libraries T3's browser needs" / "inline preview unavailable on this host".
- The browser itself is still downloaded by T3 on first use into
  `/data/t3code/tools`, so it persists and adds no image cost.
- Move the browser package list to `browser-packages.txt`; a CI job compares it
  with the `DEBIAN_PACKAGES` list embedded in T3 Code.
- Ship `python3-pip` and `python3-yaml` so `scripts/verify-options.py` runs in
  the add-on container without bootstrapping pip.
- Add ShellCheck and Hadolint CI jobs.
- All Markdown documentation is now in English; shell log messages and the
  add-on description follow the same rule.

## 0.8.1

- Bundled versions (`opencode`, `t3`, `code-server`, add-on version) are written
  at build time into `/etc/t3-vibecoding/versions.json`.
- Startup reads that file instead of probing three binaries (`--version`), which
  removes three subprocesses and code-server's temporary XDG tree.
- The CI checker ensures the stamp exists and that no runtime `--version` probe
  creeps back in.

## 0.8.0

- Credential and configuration intake is centralised in `lib/credentials.sh`:
  JSON validation, atomic writes, permissions, `gh auth`, T3 settings merge, and
  environment construction.
- T3 Code and code-server now receive exactly the same environment (`GH_TOKEN`,
  `env_vars`).
- A `gh auth setup-git` failure is logged instead of being silent.
- Log a summary of the applied credentials/configuration, without any secret
  values.
- Add `tests/test-credentials.sh` and factor the tests into `tests/helpers.sh`.

## 0.7.0

- **code-server** becomes a supervised **s6** service
  (`services/code-server/run`) instead of a `while true` loop in `run.sh`. s6
  handles startup, restart and clean shutdown alongside T3 Code.
- code-server preparation (password, `config.yaml`, permissions) lives in
  `lib/code-server.sh` and is no longer run by the entry script.
- code-server now receives the same environment as T3 Code (`GH_TOKEN`,
  `env_vars`).
- Add `tests/test-code-server.sh`, run by CI.

## 0.6.1

- Extract a startup module (`lib/startup.sh`): option loading, `HOME`
  preparation, atomic JSON writes, `dev` environment construction, and T3 Code
  launch. `run.sh` is now limited to orchestration.
- Add `tests/test-startup.sh` (4 tests without a container), run by CI.

## 0.6.0

- Remove misleading options: `t3_port`, `t3_host` and `t3_version` were not (or
  only partially) honoured. The T3 Code container port is fixed at `4096`,
  listening on `0.0.0.0`, and only the **host** port is configured in the
  add-on network settings.
- Remove dead surfaces: the `config` mount (deprecated and unused),
  `panel_icon`/`panel_title` (no ingress) and `ports_description` (duplicate of
  the translations).
- Add `scripts/verify-options.py` and a GitHub Action that check option / schema
  / translation / `DOCS.md` / port / `run.sh` consistency.
- Delete `PLAN.md`, an obsolete and contradictory implementation plan.

## 0.5.1

- Fix the T3 Code OpenCode health check: `opencode --version` could exceed the
  4-second timeout (`OpenCode CLI version probe timed out after 4 seconds`)
  because of the compiled binary's startup time.
- A lightweight wrapper answers `opencode --version` immediately; all other
  commands are forwarded to the real `opencode.real` binary.

## 0.5.0

- Add **code-server 4.141.0** (VS Code in the browser), installed from the
  official GitHub release and pinned through `CODE_SERVER_VERSION`.
- New `code_server` (disabled by default) and `code_server_password` options to
  enable and protect the web editor from the Home Assistant configuration UI.
- Dedicated port `8081` (T3 Code stays on `4096`); code-server runs as user
  `dev`, alongside `t3 serve`, and restarts automatically if it stops.
- code-server configuration and extensions persist in `/data/home`.
- `en`/`fr` translations and documentation updated.

## 0.4.0

- Update bundled applications: **OpenCode 1.19.3** and **T3 Code 0.1.0** (latest
  stable versions published on npm).
- Versions are pinned through the `OPENCODE_VERSION` and `T3_VERSION` build
  args: the Docker cache for the npm layer is invalidated when a version
  changes, ensuring the rebuilt image really contains the new version.
- Log the `opencode` and `t3` versions at add-on startup.

## 0.3.0

- `t3_settings_json` option: JSON recursively merged into
  `<T3CODE_HOME>/userdata/settings.json` to enable drivers and define default
  behaviour (generation model). Makes it possible to enable the OpenCode harness
  without going through the UI.
- JSON validation with `jq`; merge without overwriting settings made in the UI.
- Translate the new option (`en`/`fr`).

## 0.2.0

- `github_token` option: `gh auth login --with-token` + `gh auth setup-git`, and
  export `GH_TOKEN`.
- `env_vars` option (name/value list): environment variables passed to T3 Code
  (provider API keys).
- `opencode_config_json` option: writes `~/.config/opencode/opencode.json`.
- `opencode_auth_json` option: writes `~/.local/share/opencode/auth.json`.
- JSON validation with `jq` (invalid JSON ignored with a warning).
- New translations for the added options.

## 0.1.0

- Initialise the local "T3 Code + OpenCode" add-on.
- Debian (glibc) image with developer tooling: git, gh, node 22, npm, ripgrep,
  fd, jq, build-essential, python3, openssh-client.
- Global installation of `opencode-ai` and `t3`.
- Non-root `dev` user (uid/gid 1000).
- `run.sh`: prepare persistent directories, configure git, then `exec t3 serve`
  (web mode) as `dev`.
- Persistence in `/data/home` and `/data/t3code`, workspace on
  `/share/vibecoding`.
- `en`/`fr` translations.
