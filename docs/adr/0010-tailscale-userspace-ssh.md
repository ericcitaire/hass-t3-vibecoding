# Run userspace Tailscale with Tailscale SSH for Open in VS Code

Status: accepted

T3 Code's **Open in VS Code** action needs to find a Tailscale node and an SSH
route inside the add-on container before it can build a VS Code Remote-SSH deep
link. The official Home Assistant Tailscale add-on does not satisfy that: it
runs in a different container with its own socket, node identity and filesystem,
and its node cannot reach this add-on's project paths. Publishing a regular SSH
daemon would add a second credential and a LAN entry point, which the add-on
deliberately does not have (see ADR 0002).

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
- Shell tests stub `tailscaled`, `tailscale`, `s6-setuidgid` and related
  commands to cover bring-up, failure paths, non-blocking launch and secret
  handling without network or a real daemon; Python tests guard the security
  posture (no port 22, no `sshd`, no extra privileges, key only via `file:`).
