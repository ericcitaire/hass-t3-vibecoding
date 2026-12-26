# T3 Code add-on

Home Assistant add-on that runs a headless T3 Code server with OpenCode.

## Language

**Inline preview**:
HTML rendered directly inside the conversation for the reader.
_Avoid_: Preview, browser preview

**Server browser**:
Browser run by the T3 server for live preview tabs and page inspection.
_Avoid_: Browser, Chrome, Playwright

**Agent browser access**:
T3 setting that lets an agent session use the server browser's tools.
_Avoid_: Browser mode, preview access

**Network diagnostics toolbox**:
The Debian network tools bundled for LAN inventory and troubleshooting from the
integrated terminal; deliberately not an offensive distribution.
_Avoid_: Hacking tools, pentest distro

**Integrated terminal**:
Terminal opened from the T3 Code UI and attached to a thread, running in the
add-on container as `dev`.
_Avoid_: Web terminal, shell add-on

**Files panel**:
T3 Code surface for browsing the project and editing workspace files in place.
_Avoid_: File explorer, web editor

**Web IDE**:
Full browser-based IDE served by the add-on itself, as code-server was; the
add-on does not provide one.
_Avoid_: Files panel, editor

**Userspace Tailscale**:
Tailscale daemon running as `dev` inside the add-on container with
`--tun=userspace-networking`, without root, a TUN device, `NET_ADMIN` or host
networking.
_Avoid_: Host Tailscale, privileged Tailscale

**Tailscale SSH**:
SSH access to the add-on container authenticated by tailnet identity and
governed by Tailscale ACLs, with no SSH daemon or LAN port; it backs VS Code
Remote-SSH.
_Avoid_: sshd, LAN SSH, SSH server

**Cloudflare CLI**:
The bundled `cf` command from the npm `cf` package, which also installs
`cloudflare`; pinned in the image for use from the integrated terminal.
_Avoid_: Wrangler, cloudflared

**Tailscale auth key**:
Authentication key generated in the Tailscale admin console and stored in
`tailscale_auth_key`; prefer one-off keys. It reaches `tailscale` through a
`0600` file, never process arguments or logs.
_Avoid_: Tailscale password, OAuth secret

**Tailscale HTTPS**:
T3 Code served over Tailscale Serve at the node's MagicDNS HTTPS URL
(`https://<hostname>.<tailnet>.ts.net/`), enabled opt-in by `tailscale_serve`
when an auth key is configured; reachable only from the tailnet, with no Funnel
and no published port.
_Avoid_: Tailscale tunnel, Funnel, Serve proxy

**Stale Serve route**:
Root Tailscale HTTPS `443` Serve route persisted on the node from an earlier
start when `tailscale_serve` was enabled, cleared with
`tailscale serve --https=443 --set-path=/ off` when the option is not
effective.
_Avoid_: Serve reset, global reset

**Open in VS Code**:
T3 Code action that offers a `vscode-remote` target for the add-on's Tailscale
MagicDNS name and opens the project path over Tailscale SSH.
_Avoid_: code-server, browser IDE, remote tunnel

**Model gateway**:
Service between the agent and the model providers that chooses which upstream
serves a request; the add-on does not provide one.
_Avoid_: Router, model router, proxy, CLIProxyAPI

**Pairing**:
One-time exchange that links a client to the T3 Code server.
_Avoid_: Login, sign-in

**Pre-built image**:
Multi-architecture add-on image published to GHCR by CI and pulled by the
Supervisor, instead of being built on the device.
_Avoid_: Docker image, container

**Scope**:
Permission granted to a paired client for the lifetime of its session.
_Avoid_: Role, permission level

**Add-on version**:
The version of the packaged add-on, which is also the tag of its published
image.
_Avoid_: Image tag, build number

**Release surface**:
One of the four files that must agree for a release: the Dockerfile build args,
`version` in `config.yaml`, the top `CHANGELOG.md` entry, and the component
versions quoted in `DOCS.md`.
_Avoid_: Release file, metadata file

**Release workflow**:
Scheduled workflow that compares the component versions pinned in the image
with the versions published upstream, folds the CHANGELOG's `## Unreleased`
section into a version entry, and opens the release PR.
_Avoid_: Dependency sweep, update check, bump bot

**Release PR**:
Pull request whose merge publishes one add-on version.
_Avoid_: Bump PR, update PR
