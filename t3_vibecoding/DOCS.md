# T3 Code + OpenCode

A **headless vibe coding** environment packaged as a local Home Assistant OS
add-on. It runs a **T3 Code** server (`t3`, web mode) with **OpenCode** as
the harness, as a **non-root** user `dev` (uid/gid 1000).

## Bundled components

- `git`, `gh` (GitHub CLI)
- `node` 22 + `npm`
- `ripgrep`, `fd`, `jq`, `less`, `vim`, `nano`, `sqlite3`
- `bash` as the default shell for `dev`, with a coloured prompt that shows the
  current git branch, `bash-completion` for tab completion and history kept in
  `/data/home`
- OpenCode TUI clipboard helpers: `xclip`, `xsel`, `wl-clipboard`, `xvfb`
  (headless Linux)
- `build-essential`, `python3` (with `pip` and PyYAML), `openssh-client`
- PDF tooling: `poppler-utils` (`pdftotext`, `pdfinfo`, `pdftoppm`,
  `pdfimages`), `python3-pil` (Pillow), `python3-pymupdf` (PyMuPDF) and
  `python3-reportlab` (ReportLab). They are Debian packages because the image's
  Python is externally managed: `pip install` fails without
  `--break-system-packages`. PyMuPDF extracts text and renders pages, including
  large scanned documents; Pillow saves the rendered images and ReportLab
  generates new PDFs. `qpdf`, Ghostscript and ImageMagick are intentionally not
  installed.
- Network diagnostics toolbox for LAN inventory and troubleshooting from the
  integrated terminal: `iproute2` (`ip`, `ss`), `iputils-ping`, `bind9-dnsutils`
  (`dig`, `nslookup`, `host`), `nmap`, `netcat-openbsd` (`nc`), `traceroute`,
  `tcpdump`, `whois`, `arp-scan`, `fping`, `sshpass`, `net-tools` (`netstat`,
  `route`, `arp`), `socat` and `python3-paramiko`. `/usr/sbin` is on the agent's
  `PATH`, and the raw-socket tools carry `cap_net_raw` so the non-root `dev`
  user can run them. mDNS discovery is left to `nmap`'s NSE scripts; the Avahi
  clients were left out because they need a running daemon. This is a white-hat
  toolbox, not an offensive distribution: no Metasploit, sqlmap or payload
  framework is installed.
- `@opencode/cli` 2.6.7 (OpenCode 2), `t3` 0.1.18,
  `@anthropic-ai/claude-code` 2.1.358 (Claude Code CLI),
  `@openai/codex` 0.180.0 (Codex CLI) and `@github/copilot` 1.0.129 (GitHub
  Copilot CLI): pinned stable versions, installed globally with npm. Claude Code
  and Codex back T3's `claudeAgent` and `codex` drivers; Copilot CLI is
  available in the integrated terminal.
- `cf` 1.4.0 (Cloudflare CLI; the npm package also installs the `cloudflare`
  command): pinned stable version installed globally with npm and available in
  the integrated terminal. Sign in with `cf auth login --no-browser` and
  approve the printed link from another device, or set `CLOUDFLARE_API_TOKEN`
  (and `CLOUDFLARE_ACCOUNT_ID` when the token reaches several accounts) through
  `env_vars` for unattended use. Profiles and configuration live under
  `/data/home`, so they persist across add-on updates; it does not reuse a
  Wrangler login and Wrangler is not installed.
- `tailscale` 1.106.6 (official static `tailscale` and `tailscaled` binaries,
  pinned with the `TAILSCALE_VERSION` build arg and SHA-256 verified at build
  time): an optional userspace tailnet node for "Open in VS Code". No SSH
  daemon is installed.
- `just` (the command runner, https://just.systems/): the Debian package, with
  its man page and shell completions. Agents and the integrated terminal can
  run the `justfile` recipes of the workspace.
- System libraries and fonts for T3's headless preview browser
  (Chromium/Playwright)

## Options

| Option | Default | Description |
|---|---|---|
| `workspace` | `/share/vibecoding` | Default working/project directory. |
| `lan_access` | `true` | Listen for T3 Code HTTP/WebSocket connections on the LAN (`0.0.0.0`). Set to `false` after setting up T3 Connect to bind T3 Code to loopback only. |
| `git_name` | *(empty)* | Global git `user.name` for `dev`. |
| `git_email` | *(empty)* | Global git `user.email` for `dev`. |
| `github_token` | *(empty)* | GitHub token for `gh auth login` (+ exports `GH_TOKEN`). |
| `env_vars` | `[]` | Environment variables passed to T3 Code. |
| `opencode_config_json` | *(empty)* | JSON → `~/.config/opencode/opencode.json`. |
| `opencode_auth_json` | *(empty)* | JSON → `~/.local/share/opencode/auth.json`. |
| `t3_settings_json` | *(empty)* | JSON merged into `<T3CODE_HOME>/userdata/settings.json`. |
| `tailscale_auth_key` | *(empty)* | Optional masked Tailscale auth key. When set, the add-on runs a userspace Tailscale node with Tailscale SSH; prefer a one-off key. |
| `tailscale_hostname` | *(empty)* | Tailscale node hostname; defaults to `t3-vibecoding` when empty. |
| `tailscale_force_reauth` | `false` | Temporary recovery switch: re-authenticate the Tailscale node with `tailscale_auth_key` on the next start, even when persisted state exists. Turn it back off once the node is up. |
| `tailscale_serve` | `false` | Serve T3 Code over Tailscale HTTPS at the node's MagicDNS name (`https://<hostname>.<tailnet>.ts.net/`) when `tailscale_auth_key` is set. Requires MagicDNS and HTTPS Certificates in the Tailscale admin console; ignored with no auth key. Disabling it clears the stale root HTTPS `443` Serve route. |

The **container port** is fixed: `4096` for T3 Code. To change the **host**
port, use the add-on network settings in Home Assistant; `webui` and the
watchdog follow that mapping. There is no port option to fill in.

### LAN HTTP access and T3 Connect

`lan_access` is enabled by default and keeps the historical behaviour: T3 Code
binds to `0.0.0.0`, and its web interface and API are reachable in plain HTTP
from the LAN at `http://<box-IP>:4096/` (T3 still requires a pairing token or
session for the API).

To remove that LAN surface after the initial setup:

1. Keep `lan_access` enabled and start the add-on.
2. Pair your client and turn on **T3 Connect** in T3 Code.
3. Set `lan_access` to `false` and restart the add-on.

With `lan_access: false`, T3 Code binds to `127.0.0.1` only. LAN clients can no
longer reach T3 Code over HTTP or WebSocket, and the **Open Web UI** button no
longer opens the interface (the startup pairing URL also points at
`127.0.0.1`). Remote access keeps working through T3 Connect, whose local
tunnel connects to the same loopback port, and no reinstall is needed: turn
`lan_access` back on to restore LAN HTTP access.

The Home Assistant watchdog still uses `tcp://[HOST]:[PORT:4096]`. While
`lan_access` is disabled, the add-on waits until T3 Code accepts connections on
`127.0.0.1:4096`, then runs a TCP-only listener on port `4096` on **each global
IPv4 address** of the container so it matches whichever address the Supervisor
probes. The listener accepts and immediately closes connections without
speaking HTTP, which satisfies the watchdog probe without exposing T3 Code. If
`ip` finds no global IPv4 address, or if the listener cannot bind or exits
early, the add-on logs a warning and the watchdog reports the add-on unhealthy.

Because the Supervisor's `tcp://` watchdog only verifies that a TCP connection
succeeds, this probe is **not a full T3 Code health check**. Once T3 Code is
listening, a T3 process that hangs while its loopback socket remains open can
leave the watchdog green; if T3 exits, the container exits and the Supervisor
restarts it. With `lan_access: true`, the watchdog probes T3 Code directly.

### Open in VS Code over Tailscale

T3 Code's **Open in VS Code** action can open the current project in a local
VS Code window through VS Code Remote-SSH over Tailscale. It is opt-in and adds
no SSH daemon or published LAN port. The endpoint is Tailscale SSH inside the
add-on container: authentication comes from tailnet identity and access is
governed by Tailscale ACLs, not by SSH keys distributed inside the add-on.

#### Setup

1. In the Tailscale admin console, generate an **auth key** (prefer a one-off
   key) and paste it into `tailscale_auth_key` (masked in the UI). A key tagged
   `tag:...` needs an explicit SSH ACL rule, as described below.
2. Optionally set `tailscale_hostname`; when empty the node uses
   `t3-vibecoding`.
3. Start the add-on. With an auth key configured, the add-on starts
   `tailscaled` as `dev` in userspace networking mode and brings the node up
   with Tailscale SSH enabled and `--accept-dns=false`. Node state and the
   `0600` auth key file live under `/data/tailscale`. When the node reports
   `Running`, later restarts reuse the persisted registration without resending
   the consumed one-off key; if it is not running (for example after a failed
   first authentication), the configured key is passed again.
4. Install Tailscale on the machine running VS Code (the client machine) and
   connect it to the same tailnet. The add-on is reached by its Tailscale
   MagicDNS name; a `~/.ssh/config` alias is not needed for the deep link to
   work. The client machine must be connected to Tailscale whenever it opens
   the project.
5. Use **Open in VS Code** in T3 Code. The target is the add-on's Tailscale
   MagicDNS name and the `dev` user, and VS Code opens the project path inside
   the add-on container.

The add-on's Tailscale node is **separate** from the official Home Assistant
Tailscale add-on node. Expect two devices in the tailnet: the Home Assistant
add-on runs its own daemon in its own container and filesystem and does not
make this add-on's project paths reachable, so this add-on runs its own
`tailscaled` inside its own container. No SSH server is installed and port 22
is not published on the LAN. Leave `tailscale_auth_key` empty to keep Tailscale
stopped and T3 Code launched exactly as before.

#### Tailscale SSH ACLs, check mode and tagged keys

Tailscale SSH authorization is defined in the tailnet policy file:

- **Default policy and check mode**: out of the box, a user's own devices
  (`autogroup:self`) use SSH `action: check`. Tailscale then asks the user to
  re-authenticate in the browser periodically when a connection is checked.
  VS Code Remote-SSH may report a failed connection or prompt for
  re-authentication when that check is due, because the browser flow is
  handled by the Tailscale client rather than by Remote-SSH. Complete the check
  in the Tailscale client (or browser), or — if you accept the trade-off for
  your own devices — change the SSH rule for your personal devices to
  `action: accept`. Keep `accept` scoped to `autogroup:self` or specific
  users/tags: an `accept` rule open to `*` removes the re-authentication check
  for every device the rule matches. Check mode is the safer default; `accept`
  is a convenience choice for a trusted personal tailnet.
- **Tagged auth keys (`tag:...`)**: a node enrolled with a tagged key is owned
  by the tag, not by a user, so the default own-device (`autogroup:self`) rule
  does not match it. Unless the policy file contains an explicit Tailscale SSH
  rule that includes that tag (for example a `ssh` rule with the tag in the
  `src` or `dst` selector and the desired user and `accept`/`check` action),
  Tailscale refuses SSH to the node and T3 Code may not offer it as an SSH
  target. Prefer an untagged, user-owned one-off key, or add the explicit SSH
  ACL rule for the tag before troubleshooting anything else.

#### Failures, logs and startup behavior

Tailscale never blocks T3 Code startup. The add-on starts `tailscaled` before
T3 Code is exec'd, then waits only briefly (5 seconds) for the daemon socket.
If the daemon is alive but slow to open it, a background worker keeps waiting
and runs `tailscale up` once the socket appears; `tailscale up` runs with a
30-second timeout. A slow, unavailable or hanging daemon, an invalid or expired
auth key, or a failed `tailscale up` therefore only produces a warning in the
add-on log:

- `Tailscale disabled: no auth key configured` — `tailscale_auth_key` is empty.
- `Tailscale enabled (hostname …)` and `Starting Tailscale daemon …` —
  bring-up started.
- `Tailscale up: hostname …` — the node came up with Tailscale SSH enabled.
- `Tailscale daemon exited before opening …` or `Tailscale daemon did not open
  … within Ns; continuing startup and waiting in the background` — the daemon
  failed or was slow to open its socket; T3 Code starts anyway, and a slow
  daemon is still brought up once its socket appears.
- `Tailscale up failed (exit N)` or `Tailscale up timed out after Ns` — the
  node is offline; T3 Code starts anyway.
- `Tailscale daemon exited; Tailscale is offline until the add-on restarts` —
  the daemon died after startup (or after a successful `tailscale up`). The
  add-on does not restart Tailscale automatically; restart the add-on to
  restart the daemon. Local T3 Code and T3 Connect keep working meanwhile.

The auth key is never printed or put in process arguments: it is stored in a
`0600` file owned by `dev` and passed to `tailscale` as
`--auth-key=file:/data/tailscale/auth-key`.

#### Troubleshooting: "Open in VS Code" reports no target

- **Check the add-on log first.** Bring-up runs in the background, so its
  messages appear shortly after startup. Look for `Tailscale disabled`,
  `Tailscale setup failed`, `did not open`, `Tailscale up failed`,
  `Tailscale up timed out` or `Tailscale daemon exited`. Warnings there do not
  stop T3 Code; they explain why the node or target is missing.
- **Client side**: make sure Tailscale is installed, running and connected to
  the same tailnet on the machine running VS Code, and that MagicDNS is enabled
  so the node's MagicDNS name resolves. The node must be online in the admin
  console.
- **ACLs, check mode and tags**: confirm the tailnet policy allows SSH to this
  node (see *Tailscale SSH ACLs, check mode and tagged keys* above). A tagged
  key without an explicit SSH rule, a failed check-mode re-authentication, or a
  policy that does not include the client user/devices all prevent a connection.
- **Stale target cache**: T3 Code discovers remote-open targets through a
  periodically refreshed cache (stale-while-revalidate). After enabling
  Tailscale or bringing the node up, wait briefly, then reconnect or reload the
  T3 Code client so it refreshes the target list; a freshly started node may
  not appear immediately.
- **Expired or lost node**: if the node shows as expired or offline in the
  admin console, follow *Recovering an expired or lost Tailscale node* below
  to re-authenticate with a new auth key and `tailscale_force_reauth`.

#### Recovering an expired or lost Tailscale node

A Tailscale node key expires (180 days by default) and can also be revoked from
the admin console. When that happens the add-on keeps reusing its persisted but
stale registration, so "Open in VS Code" stops working even though T3 Code
itself is fine. Recover the node without deleting state or rebuilding the
add-on:

1. In the Tailscale admin console, generate a **new one-off auth key** for this
   node. Optionally disable key expiry for the node instead, if you would rather
   not repeat this every 180 days.
2. Paste the new key into `tailscale_auth_key`, replacing the old one.
3. Turn on `tailscale_force_reauth` and start the add-on **once**. Bring-up then
   passes `--force-reauth` together with the configured key, so the node
   re-registers even though persisted state exists. A new (fresh) node also gets
   `--force-reauth`; it is harmless there.
4. Turn `tailscale_force_reauth` back **off** and restart the add-on. Normal
   restarts reuse the persisted state, do not re-authenticate and do not resend
   the consumed one-off key.

`tailscale_force_reauth` is a temporary recovery switch, not a permanent
setting, mirroring the Home Assistant Tailscale add-on's guidance. Leaving it on
re-authenticates on every start: a one-off key is consumed by the first of those
starts, so the next restart fails to re-authenticate and the node drops out of
the tailnet again. The key itself is never printed: it reaches `tailscale` as
`--auth-key=file:/data/tailscale/auth-key`, a `0600` file owned by `dev`.

### Tailscale HTTPS for T3 Code

`tailscale_serve` (default `false`) serves T3 Code over Tailscale HTTPS at the
node's MagicDNS URL (`https://<hostname>.<tailnet>.ts.net/`), using T3 Code's
native Tailscale Serve support. When the option is `true` **and**
`tailscale_auth_key` is configured, the add-on starts T3 Code with
`--tailscale-serve`: T3 Code asks the local userspace Tailscale daemon for
HTTPS capability, publishes its local port on HTTPS port `443` of the node's
MagicDNS name, and repairs its route on restart. When `tailscale_auth_key` is
empty the option is ignored and logged, and Tailscale does not start. A missing
or null value means `false`; a malformed value fails closed to `false` with a
warning.

The feature uses T3 Code's default HTTPS port `443` (there is no port option),
adds no published container port, no new package and no extra privilege, and
never enables Tailscale Funnel: the endpoint is reachable only from your
tailnet. T3 Code's local HTTP bind is unchanged, so Tailscale HTTPS works with
both `lan_access: true` (`0.0.0.0`) and `lan_access: false` (`127.0.0.1`); T3's
Serve integration maps the wildcard listener to loopback for its local
upstream.

#### Disabling Tailscale HTTPS and stale routes

Turning `tailscale_serve` off does not rely on T3 Code to remove the route it
published earlier. When a Tailscale auth key is configured and the option is
not effective (disabled, absent, `null` or malformed), the add-on makes a
best-effort cleanup call as `dev` with a bounded timeout:

```sh
tailscale serve --https=443 --set-path=/ off
```

Only the root HTTPS `443` route is cleared; other Serve routes on the node are
preserved. The add-on never runs `tailscale serve reset`, because that would
remove every Serve route. Cleanup runs in the background after the Tailscale
bring-up attempt, or as soon as the daemon fails to start, so it never blocks
T3 Code startup, and T3 Code is launched without `--tailscale-serve`. If the
call fails or times out, the add-on logs a warning and T3 Code starts normally.
With no auth key configured, the add-on does not invoke the Tailscale CLI and
creates no Tailscale state, so there is no route to clear.

#### Setup

1. In the Tailscale admin console, enable **MagicDNS** and **HTTPS
   Certificates** for your tailnet. Both are prerequisites; T3 Code logs a
   clear certificate error when HTTPS certificates are unavailable.
2. Configure `tailscale_auth_key` (and optionally `tailscale_hostname`), then
   enable `tailscale_serve` and restart the add-on.
3. On the client device (phone or laptop), install Tailscale and connect it to
   the same tailnet.
4. Open the node's MagicDNS HTTPS URL, for example
   `https://t3-vibecoding.<tailnet>.ts.net/`. With restrictive tailnet ACLs,
   allow TCP port `443` to the add-on node.
5. The first certificate can take a moment to be issued; a short initial delay
   or retry is expected.

Enabling Tailscale HTTPS publishes the node's MagicDNS hostname in public
Certificate Transparency logs. If the hostname is sensitive, choose a neutral
`tailscale_hostname` before enabling the option.

T3 Connect remains available and unchanged, and both paths can be enabled
together. Tailscale HTTPS does not replace T3 Connect's notification path:
phone notifications still require T3 Connect.

#### Logs and troubleshooting

- `Tailscale HTTPS enabled` — T3 Code was launched with `--tailscale-serve`.
- `Tailscale HTTPS disabled` — the option is off (or was malformed and failed
  closed); T3 Code starts without `--tailscale-serve`.
- `Tailscale HTTPS ignored: no auth key configured` — the option is on but
  `tailscale_auth_key` is empty; Tailscale is not started and T3 Code starts
  without `--tailscale-serve`.
- `Clearing stale Tailscale HTTPS root route` and `Tailscale HTTPS root route
  cleared` — debug-level messages logged only when debug logging is enabled;
  routine cleanup is not logged at info level on every start.
- `Tailscale HTTPS route cleanup failed (exit N)` or `Tailscale HTTPS route
  cleanup timed out after Ns` — cleanup did not complete. This is a warning:
  T3 Code still starts without `--tailscale-serve`. The persisted route may
  remain until a later start with Tailscale available clears it.
- **Certificate error in the T3 Code log**: enable **HTTPS Certificates** (and
  **MagicDNS**) in the Tailscale admin console, then restart the add-on.
- **The HTTPS route does not appear or the URL does not load**: confirm the
  add-on node is online in the admin console, the client device is connected
  to the same tailnet, restrictive ACLs allow TCP `443` to the node, and the
  add-on log shows no Tailscale bring-up warning. Wait briefly for the first
  certificate issuance, then reload. Tailscale is brought up in the background
  so T3 Code can start right away, and T3 Code probes the daemon at launch to
  publish the route; if the node was still coming up at that moment, T3 Code
  can miss the probe and the route stays unpublished. Restart the add-on once
  the node is Running in the admin console; the route is published on that
  start.
- **T3 Code is still served over HTTPS after disabling `tailscale_serve`**:
  check the add-on log for `Tailscale HTTPS route cleanup failed` or
  `Tailscale HTTPS route cleanup timed out`. Cleanup needs the userspace
  daemon socket and a working `tailscale` CLI; if either was unavailable at
  that start, the persisted route remains in the tailnet's Serve configuration
  until a later start clears it. Restart the add-on with Tailscale available;
  the warning disappears and the route is cleared (with debug logging enabled,
  `Tailscale HTTPS root route cleared` confirms it). Do not run
  `tailscale serve reset` to fix it unless you intend to remove every Serve
  route on the node. T3 Code starts without `--tailscale-serve` either way.

## Terminal and file editing

T3 Code already provides the shell and the file editor; the add-on ships no
separate web IDE.

- **Integrated terminal**: open it from the T3 Code toolbar or with
  `Ctrl+J` (`Cmd+J` on macOS). It is a real PTY on the add-on container, running
  as user `dev` with `HOME=/data/home` and the current project as working
  directory. The terminal is attached to a thread, so open or create a thread
  first.
- **Files panel**: browse and search the project tree, open a file from the
  panel or from a file link in the chat, and edit it in place. Saves are
  automatic. Markdown is previewed, and images, audio, video and PDF files are
  rendered in the same panel.
- **CLI editors**: `vim` and `nano` are installed for edits from the terminal.

Both surfaces are gated by the permissions of the **paired client**. The add-on
does not add a second password or port: the T3 Code session that grants the
terminal also grants file access when it is paired with the standard scopes.

### Shell and prompt

The integrated terminal runs **bash** as user `dev`, which is also the login
shell recorded for that user. Nothing has to be configured: the add-on appends
a short block to Debian's `/etc/bash.bashrc`, so a plain interactive shell gets
a coloured `user@host:cwd` prompt with the current git branch, tab completion
and persistent history.

- The prompt is a colour-only `PS1`: git's own prompt library
  (`/usr/lib/git-core/git-sh-prompt`, shipped by the `git` package) provides
  `__git_ps1`, and it prints nothing outside a repository. There is no theme,
  no wizard and no font to install.
- The block lives in the image. Add-on updates replace it, so it always matches
  the bundled packages, and it never writes to `/data/home`. A `~/.bashrc` you
  write yourself (`/data/home/.bashrc`) is read after `/etc/bash.bashrc` and
  can override the prompt.
- History is written to `/data/home/.bash_history` (5000 entries,
  `ignoreboth`, `histappend`), so it survives add-on updates. `bash-completion`
  is installed and loaded explicitly from the block, because Debian only loads
  it from `/etc/profile`, which the terminal never reads.
- T3 also runs `bash -ilc` without a TTY to read `PATH`; the block prints
  nothing, so that capture is unaffected (T3 reads the value between markers).
- `dash` remains `/bin/sh` and `zsh` is no longer installed. Removing the
  `zsh` package and powerlevel10k keeps one shell to document and maintain.

## Provider / API key configuration

T3 Code delegates authentication to its *drivers* (OpenCode, Codex, Claude,
Cursor, Grok). Credentials are therefore configured **upstream**, from the
add-on.

### 1. Environment variables (simplest)

`env_vars` field: a list of `name` / `value` pairs. Examples of keys recognised
by OpenCode:

```yaml
env_vars:
  - name: ANTHROPIC_API_KEY
    value: "sk-ant-..."
  - name: OPENAI_API_KEY
    value: "sk-..."
  - name: OPENROUTER_API_KEY
    value: "sk-or-..."
```

Values use the `password` type (masked in the UI).

`env_vars` and `GH_TOKEN` are passed to **T3 Code**, which runs the terminal and
file operations as user `dev`.

### 2. OpenCode config (JSON)

Paste the contents of `~/.config/opencode/opencode.json` (providers, models,
options) into `opencode_config_json`:

```json
{
  "$schema": "https://opencode.ai/config.json",
  "model": "anthropic/claude-sonnet-4-5",
  "provider": {
    "anthropic": { "options": { "apiKey": "sk-ant-..." } }
  }
}
```

### 3. OpenCode auth (JSON)

For credentials in the `opencode auth` format (api/oauth), paste the contents of
`~/.local/share/opencode/auth.json` into `opencode_auth_json`.

> JSON is validated with `jq` at startup, then written before T3 Code starts.
> Invalid JSON is ignored with a warning in the log.

### 4. T3 Code settings (`settings.json`)

By default **no driver is enabled** in T3 Code, and the default generation model
points at `codex` (unavailable here). To make the add-on usable out of the box,
set `t3_settings_json`. This JSON is **recursively merged** into
`<T3CODE_HOME>/userdata/settings.json`: your keys win, and the others (settings
made in the UI) are preserved.

Example: enable the OpenCode driver and start new threads on a free model.

```json
{
  "providers": {
    "opencode": { "enabled": true }
  },
  "textGenerationModelSelection": {
    "instanceId": "opencode",
    "model": "opencode/deepseek-v4.1-flash-free"
  }
}
```

Drivers available under `providers`: `opencode`, `codex`, `claudeAgent`,
`cursor`, `grok`, `antigravity` — each with an `enabled` field (default
`false`).

The `claudeAgent` and `codex` drivers run the bundled Claude Code and Codex
CLIs: authenticate them once from the integrated terminal (`claude`, then
`codex login`), or set `ANTHROPIC_API_KEY` / `OPENAI_API_KEY` through `env_vars`.
Their logins live under `/data/home`, so they survive add-on updates.

The GitHub Copilot CLI (`copilot`) is also on `PATH` for terminal use. It needs
a Copilot subscription; run `copilot` once to sign in, and its configuration is
kept under `/data/home` too.

The add-on does not route between models: there is no gateway in the image and
no automatic failover. When a free model is rate-limited, the turn fails and you
pick another model from the T3 Code selector, for example a paid one from your
own provider. Free models are free for a limited time and rotate; prefer the
zero-retention ones (`deepseek-v4.1-flash-free`, `glm-5.3-flash-free`) over
those that may use prompts for training.

> The file lives in `/data/t3code/userdata/settings.json` and survives add-on
> updates.

Before applying `t3_settings_json`, the add-on fills in one default of its own
on every start: `"keepAwakeWhileAgentsWork": false`. T3 Code's *Keep awake
while agents work* setting holds an OS sleep inhibitor through
`systemd-inhibit`, which needs `systemd-logind` on the system bus; the add-on
container runs s6-overlay with neither, so the command fails with `ENOENT` and
T3 Code retries it with an exponential backoff (5 seconds up to 10 minutes),
logging `keep-awake sleep inhibitor stopped` during every agent run. The
setting is useless here — Home Assistant OS does not suspend for an add-on, and
a sleep inhibitor belongs to the host — so it defaults to off. Only missing
keys are filled in: a value chosen in the T3 Code UI survives restarts, and
`"keepAwakeWhileAgentsWork": true` in `t3_settings_json` still wins.

### 5. GitHub CLI (`gh`)

Set `github_token` (classic PAT, `repo` scope): the add-on runs
`gh auth login --with-token` + `gh auth setup-git`, and exports `GH_TOKEN`. The
configuration persists in `/data/home/.config/gh`.

## Persistence

| Container path | Content | Persistent |
|---|---|---|
| `/data/home` | `dev`'s `HOME`, agent CLIs and `gh` config, secrets | yes (`/data`) |
| `/data/t3code` | `T3CODE_HOME`: userdata, caches, worktrees, logs | yes (`/data`) |
| `/data/tailscale` | Tailscale node state and `0600` auth key file (when configured) | yes (`/data`) |
| `/share/vibecoding` | Project source code | yes (`share` folder) |
| `/tmp/opencode` | Scratch directory T3 Code points agents at, owned by `dev` | no (container) |

## Installation

The add-on is published as a pre-built multi-architecture image
(`ghcr.io/ericcitaire/hass-t3-vibecoding`, `amd64` and `aarch64`). Home Assistant
pulls the image tagged with the add-on version; it no longer builds the image on
the device, so installation and updates only wait for the download.

1. **Settings → Add-ons → Add-on Store → ⋮ → Repositories**, add the repository
   URL.
2. The add-on appears under the repository name.
3. **Install**, fill in the options, **Start**.
4. **Log** tab: copy the pairing token printed by T3 Code on startup, then open
   `http://<box-IP>:4096/` (or the configured host port) and pair. The printed
   `Pairing URL` points at the **container IP**, which is not reachable from
   other LAN devices: keep the token and open the URL through the box IP
   instead. This step requires `lan_access` (the default); once T3 Connect is
   configured you can disable LAN HTTP access as described above.
5. Fine-tune in the T3 Code UI if needed (persisted in `/data`).

## Troubleshooting

- **The add-on does not start / `init: false`**: the Home Assistant base image
  ships s6-overlay v3; do not set `init: true`.
- **`gh auth login` fails**: invalid/expired token or insufficient scope
  (`repo`). Check the log.
- **JSON ignored**: an "invalid JSON" message appears in the log; fix the pasted
  content.
- **Port unreachable**: check that the add-on network mapping exposes container
  port `4096`. The Supervisor watchdog tests `tcp://host:4096`. With
  `lan_access: false`, T3 Code only listens on loopback and port `4096` does
  not serve HTTP on the LAN; use T3 Connect or set `lan_access: true` again to
  reach the web interface from the LAN.
- **Image pull fails (`manifest unknown`, `unauthorized`)**: the Supervisor pulls
  `ghcr.io/ericcitaire/hass-t3-vibecoding` with the tag matching the add-on
  `version`. Check the **Build add-on image** workflow published that version,
  and that the GHCR package is **public** (package settings → Change
  visibility): Home Assistant pulls it anonymously. Re-run the failed workflow
  after fixing it; no local rebuild is involved.
- **The Release workflow fails with `Resource not accessible by integration`**:
  the repository does not let workflows create pull requests. Enable **Settings
  → Actions → General → Workflow permissions → Allow GitHub Actions to create
  and approve pull requests**, then re-run the workflow. The release branch is
  pushed before that step, so a re-run reuses it.
- **"Option … does not exist in the schema" warning after an update**: the old
  `t3_port`, `t3_host` and `t3_version` options were removed because they were
  not (or only partially) honoured, and `code_server` / `code_server_password`
  were removed in 0.9.0. The Supervisor ignores them; the message is harmless
  and disappears after resetting the add-on configuration.
- **Files panel says "This connection cannot read host files"**: the client is
  paired with a session that lacks the `filesystem:read` and `filesystem:write`
  scopes. Scopes are fixed when the session is created, so re-pair the client:
  revoke the old connection in T3 Code's connection settings (or use a private
  browser window), then pair again with a fresh link. The startup `Pairing URL`
  in the add-on log grants full scopes, including file access, and
  `docker exec -it -u dev -e HOME=/data/home addon_local_t3_vibecoding t3 auth pairing create --base-url http://<box-IP>:4096`
  creates a fresh link with the standard scopes. The image sets
  `T3CODE_HOME=/data/t3code` by default, so the in-container CLI targets the
  running server's persistent home without `--base-dir`; an explicit
  `--base-dir` or `-e T3CODE_HOME=...` still overrides it. Update a T3 desktop
  client to the same 0.1.x release as the server before re-pairing.
- **"Open in VS Code" offers no Tailscale target, or the node shows as expired
  or offline in the admin console**: follow *Troubleshooting: "Open in VS Code"
  reports no target* above, starting with the add-on log (`Tailscale disabled`,
  `did not open`, `Tailscale up failed`, `Tailscale up timed out`, `Tailscale
  daemon exited`). If the node's key expired or its auth state was lost, follow
  *Recovering an expired or lost Tailscale node* above: create a new one-off
  auth key, paste it into `tailscale_auth_key`, enable `tailscale_force_reauth`
  for one start, then turn it back off. A tagged key also needs an explicit SSH
  ACL rule before the node is offered as a target; a freshly started node may
  need a short wait or reconnect for T3 Code's target cache to refresh.
- **Tailscale HTTPS URL does not load or the route does not appear**: follow
  the *Logs and troubleshooting* list under *Tailscale HTTPS for T3 Code*.
  Tailscale is brought up in the background after T3 Code starts, so T3 Code
  may probe before the node is Running and not publish the route until the next
  start; restart the add-on once the node is online. A missing certificate,
  restrictive ACLs or a cleanup timeout are also covered there.
- **Tailscale re-authentication fails**: read the add-on log. `Tailscale force
  re-authentication requested` confirms `--force-reauth` was passed, then
  `Tailscale up failed (exit N)` or `Tailscale up timed out after 30s` gives the
  outcome. A `Tailscale daemon exited` warning means the daemon died after
  starting; restart the add-on to restart it. The usual causes of an up failure
  are a one-off key that was already used, an expired or revoked key, or a key
  generated in a different tailnet. Generate a fresh key and start again. T3
  Code still starts when Tailscale fails and bring-up runs in the background, so
  the log is the only place the outcome appears; the key is never printed.
- **Old code-server data**: 0.9.0 removed code-server. Settings and extensions
  left behind are inert; reclaim the space with
  `rm -rf /data/home/.config/code-server /data/home/.local/share/code-server`.
- **Shell access when T3 is down**: install the official **Terminal & SSH**
  add-on, disable its protection mode, then run
  `docker exec -it addon_local_t3_vibecoding bash` (or find the container with
  `docker ps --filter name=t3_vibecoding`). This is a break-glass path, not a
  second web terminal.
- **`OpenCode CLI version probe timed out after 4 seconds`**: the OpenCode
  binary can take more than 4 seconds to start on some machines, while T3 Code
  enforces that timeout on `opencode --version`. The add-on installs a wrapper
  that answers `--version` immediately; other commands are forwarded to the real
  binary. If the message persists, check that no custom `binaryPath` points
  directly at `opencode.real`.
- **Preview unavailable**: if T3 reports "This host is missing libraries T3's
  browser needs (…)" or "inline preview unavailable on this host", the headless
  browser libraries are missing from the image. They are normally installed by
  the `Dockerfile`: check that the add-on was **rebuilt** (not just restarted).
  The browser itself (`chrome-headless-shell`, ~115 MiB) is downloaded by T3 on
  first use into `/data/t3code/tools`: that first run needs network access to
  `storage.googleapis.com`, then the binary persists in `/data`.
- **PDF tools missing** (`pdftotext: command not found`,
  `ModuleNotFoundError: No module named 'pymupdf'`): the running image predates
  the bundled PDF stack. Pull or rebuild the add-on instead of running
  `pip install`: the image's Python is externally managed and pip refuses
  without `--break-system-packages`.
- **`keep-awake sleep inhibitor stopped` in the log**: T3 Code's *Keep awake
  while agents work* setting spawns `systemd-inhibit`, which needs
  `systemd-logind` over D-Bus; the add-on container has neither, so the command
  fails with `ENOENT` and T3 Code retries it with an exponential backoff (up to
  10 minutes). The add-on disables the setting by default; if the message
  persists, `keepAwakeWhileAgentsWork` is set to `true` in
  `/data/t3code/userdata/settings.json` or `t3_settings_json`. Agent runs are
  unaffected.
- **Headless keyring**: `@napi-rs/keyring` may not find a Secret Service; check
  the file fallback in the logs.
- **Network security**: with the default `lan_access: true`, port `4096` is
  bound to `0.0.0.0` in the container and the T3 Code web interface is exposed
  to the LAN; rely on T3 auth and avoid direct Internet exposure (prefer
  Tailscale or T3 Connect). Set `lan_access: false` after configuring T3
  Connect to bind T3 Code to loopback only and close LAN HTTP access. Malformed
  `lan_access` values fail closed (LAN HTTP disabled with a warning).

## Updates

The add-on pins six npm components in the `Dockerfile`, as build args:
`@opencode/cli` (`OPENCODE_VERSION`), `t3` (`T3_VERSION`),
`@anthropic-ai/claude-code` (`CLAUDE_CODE_VERSION`), `@openai/codex`
(`CODEX_VERSION`), `@github/copilot` (`COPILOT_VERSION`) and `cf`
(`CF_VERSION`). The `TAILSCALE_VERSION` build arg pins the checksum-verified
Tailscale static binaries separately; it is not part of the npm dependency
sweep. The versions bundled in a given image are listed under **Bundled
components** above and stamped at build time into
`/etc/t3-vibecoding/versions.json`.

A **release workflow** keeps them current; you do not bump versions by hand:

- **Weekly** (Monday, 06:00 UTC) it compares the pinned versions with the
  versions published upstream: the npm `latest` dist-tag for `@opencode/cli`,
  `t3`, `@anthropic-ai/claude-code`, `@openai/codex`, `@github/copilot` and
  `cf`. The `preview` and `nightly` channels are ignored. It also reads the
  `## Unreleased` section of `CHANGELOG.md`.
- When a version moved or `Unreleased` has content, it opens — or refreshes in
  place on the existing `chore/dependency-sweep` branch — one **release PR**
  carrying everything in a single commit: the build args, `version` in
  `config.yaml`, the new `CHANGELOG.md` entry and the versions quoted in this
  file. The staged `Unreleased` bullets are folded into the new entry, followed
  by the component bullets under `### Bundled components`.
- **Monthly** (1st, 06:00 UTC) it also publishes a patch release that changes no
  component, so Debian and `apt` security fixes reach the image. It stands down
  when a release was published in the previous seven days.

Every user-visible change adds a bullet under `## Unreleased` in `CHANGELOG.md`,
grouped under `### Added`, `### Changed` or `### Fixed`. The bump follows those
sections: anything under `Added` or `Changed` opens a **minor** release, a
`Fixed`-only release is a **patch**, and a dependency-only release follows the
upstream bump as before. The `changelog` CI job fails a pull request that
touches a user-visible file without a new bullet; add the `skip-changelog`
label when the change is internal. Documentation-, CI- and test-only pull
requests are exempt, and so is the release PR, which drains `## Unreleased`.

Reviewing the release PR is the only manual step: merging it is the release.
Before that, the workflow runs the whole `Verify add-on` suite on its branch,
including `scripts/verify-versions.py`, which fails when `config.yaml`, the top
`CHANGELOG.md` entry, the `DOCS.md` quotes and the `Dockerfile` build args
disagree, when the CHANGELOG stops decreasing, when `Unreleased` contains an
unknown section or a placeholder, or when a `TODO` survives into a releasable
entry.

Run it by hand from **Actions → Release → Run workflow**: `release_now` cuts a
release even when nothing moved and `Unreleased` is empty (a package refresh),
and `kind` forces `patch` or `minor` instead of deriving it from the staged
sections. Merging to `main` is not how a version is released: `version` is
bumped only inside a release PR.

> **One-time repository setting**: the release workflow opens its PR with the
> `GITHUB_TOKEN`, so **Settings → Actions → General → Workflow permissions** must
> allow **Allow GitHub Actions to create and approve pull requests**. Without it
> the run fails at the last step; the branch is already pushed and will be
> reused on the next run.

The **Build add-on image** workflow then extracts `version` from `config.yaml`,
builds `amd64` and `aarch64` on native runners, and publishes the version and
`latest` tags to GHCR as one multi-arch manifest. The Supervisor pulls
`ghcr.io/ericcitaire/hass-t3-vibecoding:<version>`. Once the manifest is
published and the push bumped `version`, the workflow creates the annotated tag
`v<version>` on the release commit and a GitHub Release whose body is the
`CHANGELOG.md` entry for that version. A version that was already published is
rebuilt but not overwritten, so every release needs a version bump; an existing
tag or Release is left alone.

The versions actually bundled are written at build time into
`/etc/t3-vibecoding/versions.json` and logged at startup. No binary is probed at
runtime.

Changing an `ARG` value invalidates the Docker cache of the affected layers, so
the new version is really installed (unlike a rebuild with an unchanged
`Dockerfile`). Avoid `t3 update` inside the container: the update would be lost
on the next image build and is less reproducible.

When bumping `T3_VERSION`, the browser package list (`browser-packages.txt`) is
checked against T3's own `DEBIAN_PACKAGES` by CI. Update it if that check fails.
