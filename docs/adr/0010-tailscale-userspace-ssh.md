# Run userspace Tailscale with Tailscale SSH and HTTPS Serve for T3 Code

Status: accepted; amended in place for Tailscale HTTPS Serve

T3 Code's **Open in VS Code** action needs to find a Tailscale node and an SSH
route inside the add-on container before it can build a VS Code Remote-SSH deep
link. The official Home Assistant Tailscale add-on does not satisfy that: it
runs in a different container with its own socket, node identity and filesystem,
and its node cannot reach this add-on's project paths. Publishing a regular SSH
daemon would add a second credential and a LAN entry point, which the add-on
deliberately does not have (see ADR 0002).

T3 Code can also serve itself over Tailscale HTTPS through its native Tailscale
Serve support. That gives a browser-trusted MagicDNS endpoint on the tailnet
without a reverse proxy, a new LAN port or a T3 account. It is opt-in and must
not weaken the userspace, tailnet-only posture of this decision.

## Decision

The add-on image installs pinned, SHA-256-verified Tailscale static binaries
and runs them entirely without privileges when `tailscale_auth_key` is set:

- `tailscaled` runs as `dev` with `--tun=userspace-networking`, persistent state
  under `/data/tailscale`, and the default socket path
  `/var/run/tailscale/tailscaled.sock` so T3 Code's plain `tailscale status`
  and `tailscale debug prefs` probes work. No `sshd` is installed, no port 22 is
  published, and the container gets no `NET_ADMIN`, `/dev/net/tun`,
  `--privileged`, extra capabilities or host networking.
- Bring-up runs `tailscale up --ssh` with the configured hostname and
  `--accept-dns=false`. Authentication keys are stored in a `0600` file owned by
  `dev` and passed with Tailscale's `file:` form, so key material never appears
  in process arguments or logs. A `tailscale_force_reauth` recovery switch
  passes `--force-reauth` with the configured key once to recover an expired or
  revoked node without deleting state.
- Bring-up is failure-safe and non-blocking. The daemon starts before T3 Code is
  exec'd, the socket is awaited only briefly before T3 Code starts, and a slow
  daemon is awaited in a background worker that runs `tailscale up` with a
  bounded timeout once the socket appears. A failed or hanging daemon or
  `tailscale up` is logged as a warning and never delays or blocks T3 Code
  startup. A daemon that exits later is logged; restarting the add-on restarts
  it.
- Access is authenticated by Tailscale identity and governed by tailnet ACLs.
  Tailscale SSH replaces per-container SSH keys; the documentation explains the
  default check-mode policy (`autogroup:self`), the tagged-key requirement for
  an explicit SSH ACL rule, and when an owner may choose `action: accept` for
  personal devices.

Tailscale HTTPS is a second, independent use of the same userspace node:

- A single opt-in boolean, `tailscale_serve` (default `false`), enables it. A
  missing or `null` value means `false`, and a malformed value fails closed to
  `false` with a warning. The option is effective only when
  `tailscale_auth_key` is configured; otherwise it is ignored with a log
  message, Tailscale is not started and T3 Code is launched unchanged.
- When effective, T3 Code is launched with its native `--tailscale-serve` flag.
  T3 Code owns the Serve route: it probes HTTPS capability through the local
  daemon, publishes its local port on HTTPS port `443` of the node's MagicDNS
  name, logs a clear certificate error when HTTPS certificates are unavailable,
  and repairs the route on restart. The add-on runs no competing Serve proxy,
  reverse proxy, TLS terminator or certificate manager, and adds no
  `--tailscale-serve-port` option.
- T3 Code's HTTP bind decision is unchanged: `0.0.0.0` with `lan_access: true`
  and `127.0.0.1` with `lan_access: false`. T3's Serve integration maps the
  wildcard listener to loopback for its local upstream, so Tailscale HTTPS works
  in both modes.
- Disabling the option does not rely on T3 Code to remove the route it
  published earlier. When an auth key is configured and `tailscale_serve` is not
  effective, the add-on makes a best-effort cleanup call as `dev` with a bounded
  timeout: `tailscale serve --https=443 --set-path=/ off`. Only the root HTTPS
  `443` route is cleared. A global `tailscale serve reset` is never used because
  it would remove unrelated Serve routes. Cleanup runs in the background after
  the bring-up attempt, or as soon as the daemon fails to start, so it never
  blocks T3 Code startup; a failure or timeout is a warning and T3 Code still
  starts without `--tailscale-serve`. With no auth key configured, the add-on
  does not invoke the Tailscale CLI and creates no Tailscale state.
- Tailscale Funnel is never enabled and no Funnel flag is passed: the endpoint
  is reachable only from the tailnet. The feature adds no published container
  port (the only port remains `4096/tcp`), no package, no T3 Code version bump
  and no privilege, TUN device, `NET_ADMIN` or host networking. The auth key
  keeps its existing `0600` file handoff and never appears in argv or logs.
- MagicDNS and HTTPS Certificates are user-managed prerequisites in the
  Tailscale admin console, as are ACLs that must allow TCP `443` when
  restrictive. The first certificate may take a moment to be issued. Enabling
  HTTPS publishes the node's MagicDNS hostname in public Certificate
  Transparency logs, so a sensitive name needs a neutral
  `tailscale_hostname`. T3 Connect remains available and coexists with
  Tailscale HTTPS; phone notifications still require T3 Connect.

## Relationship to ADR 0002

ADR 0002 removed code-server and rejected a generic SSH daemon as a second
editing entry point: T3 Code's integrated terminal and Files panel are the
supported editing surfaces inside the add-on. This decision keeps that
boundary. The Tailscale SSH endpoint is not a LAN service, carries no password
or distributed SSH key, is reachable only from the tailnet, and exists to back
T3 Code's "Open in VS Code" deep link so a user can edit the same container
files in local VS Code. It does not replace the integrated terminal or Files
panel, does not add a bundled web IDE, and the official *Terminal & SSH*
add-on remains the documented break-glass path when T3 itself is down. Any
future change to this endpoint must keep it tailnet-only and must not turn it
into a general LAN SSH server.

## Considered Options

- Install `openssh-server` and publish or map port 22: rejected because it adds
  an SSH daemon, host-key and credential management, and a LAN attack surface,
  and it reopens the second-entry-point decision of ADR 0002.
- Run Tailscale in kernel/TUN mode as root or with `NET_ADMIN`, `/dev/net/tun`,
  capabilities or host networking: rejected because userspace networking is
  sufficient for Tailscale SSH and needs none of those privileges.
- Rely on the Home Assistant Tailscale add-on's node: rejected because that
  node lives in another container and filesystem; T3 Code's in-container
  detection sees no local daemon and no route to this add-on's paths.
- Patch T3 Code to advertise a remote target without Tailscale: rejected; the
  upstream `--ssh` detection already produces the desired deep link and keeps
  the add-on free to track T3 releases.
- Interactive browser login or OAuth client secrets: rejected for a headless
  add-on; an auth key plus a one-shot `force_reauth` recovery covers setup and
  node-key expiry.
- Bring Tailscale up synchronously before T3 Code: rejected because a slow,
  offline or hanging daemon or `tailscale up` would delay T3 Code startup; the
  current design logs warnings and starts T3 regardless.
- Run an add-on-managed Serve proxy, reverse proxy, TLS terminator or
  certificate manager: rejected because T3 Code's pinned releases already
  provide native Tailscale Serve support, own the route and repair it on
  restart; a second proxy would compete for the route and add a component and
  configuration surface.
- Enable Tailscale Funnel or pass any tunnel flag: rejected because it would
  expose the coding environment to the public Internet; the HTTPS endpoint
  stays tailnet-only.
- Clear stale routes with a global `tailscale serve reset`: rejected because it
  removes every Serve route on the node, including unrelated services. Cleanup
  targets only the root HTTPS `443` route.
- Expose or configure a separate HTTPS port (`--tailscale-serve-port`): rejected
  because T3 Code's default port `443` needs no suffix on the MagicDNS URL and
  keeps the port surface fixed.
- Invoke the Tailscale CLI without an auth key to clear a route: rejected
  because disabled Tailscale must stay fully inactive and create no state.

## Consequences

- A configured add-on appears as its own tailnet node, separate from the Home
  Assistant Tailscale add-on node. Users must also run the Tailscale client on
  the VS Code machine and be connected to the same tailnet.
- Node state and the `0600` auth key file persist under `/data/tailscale`; node
  keys still expire by default, so recovery requires a new key and the
  temporary `tailscale_force_reauth` option.
- Failure modes are visible only in the add-on log (warnings for daemon startup
  failure, `tailscale up` failure or timeout, and later daemon exit); restarting
  the add-on is the recovery for a dead daemon. T3 Code remains usable locally
  and through T3 Connect regardless.
- Access depends on the tailnet policy: default check mode may affect VS Code
  Remote-SSH re-authentication, and a tagged auth key needs an explicit SSH ACL
  rule before the node is offered as a target.
- Stale-route cleanup is best-effort: if the daemon socket or `tailscale` CLI
  is unavailable when `tailscale_serve` is disabled, the persisted route can
  remain in Tailscale's Serve configuration until a later start with Tailscale
  available clears it. The cleanup warning is the only signal; T3 Code starts
  normally either way. MagicDNS, HTTPS Certificates and ACLs remain
  user-managed, and enabling HTTPS makes the MagicDNS hostname visible in
  public Certificate Transparency logs.
- T3 Connect remains the zero-setup remote path and the only path for phone
  notifications; Tailscale HTTPS is an alternative for reaching T3 Code and
  the hosted web app from a tailnet device, and both can be enabled together.
- Shell tests stub `tailscaled`, `tailscale`, `s6-setuidgid` and related
  commands to cover bring-up, failure paths, non-blocking launch, stale-route
  cleanup, timeout handling and secret handling without network or a real
  daemon; Python tests guard the security posture (only port `4096/tcp`, no
  port 22, no `sshd`, no Funnel, no global Serve reset, no extra privileges,
  key only via `file:`).
