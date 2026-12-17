# Ship a white-hat network diagnostics toolbox

Status: accepted

Agents auditing the home LAN from the add-on's integrated terminal had only
`curl`, `openssl`, `python3`, `jq` and `ssh`. They rewrote TCP scanners,
DNS/mDNS/RPC probes and an SSH askpass shim in Python to get by. The image now
installs the standard Debian diagnostics and inventory packages at build time:
`iproute2`, `iputils-ping`, `bind9-dnsutils`, `nmap`, `netcat-openbsd`,
`traceroute`, `tcpdump`, `whois`, `arp-scan`, `fping`, `sshpass`, `net-tools`,
`socat` and `python3-paramiko`.

What shapes the implementation:

- The packages come from Debian trixie with `--no-install-recommends`, like the
  rest of the image, so the add-on does not grow a desktop or a service stack.
- `bind9-dnsutils` is named explicitly because `dnsutils` is only a virtual
  package in trixie; it brings `dig`, `nslookup` and `host`.
- The raw-socket tools (`ping`, `fping`, `tcpdump`, `traceroute`, `arp-scan`)
  get the `cap_net_raw` file capability. The add-on runs as `dev`, and Docker's
  default bounding set includes `NET_RAW`, so they work without root. `tcpdump`
  cannot set promiscuous mode because `NET_ADMIN` is not granted; use `-p` to
  capture without it.
- `/usr/sbin` is added to the agent's `PATH`, because Debian puts `arp-scan`,
  `route` and `arp` there.
- mDNS discovery is left to `nmap`'s NSE scripts. `avahi-utils` was rejected
  because its clients only talk to a running Avahi daemon.

## Considered Options

- Let agents install packages at runtime: rejected because the image's Python
  is externally managed, the add-on user has no `sudo`, and a runtime install
  is neither reproducible nor persistent.
- Ship an offensive distribution (Kali, Metasploit, sqlmap): rejected because
  the goal is LAN diagnosis and inventory, and the extra attack surface and
  image size are not wanted.
- Install only `nmap`: rejected because DNS, packet capture, ARP inventory and
  SSH automation each need their own client; `nmap` still covers mDNS through
  its NSE scripts.
- Install `avahi-utils` or run an Avahi daemon inside the add-on: rejected
  because the clients are useless without a daemon, and a daemon needs D-Bus,
  a working multicast path and a second mDNS responder on the host.

## Consequences

- The image grows by the toolbox; it is a deliberate trade-off for agents that
  can diagnose a network instead of reimplementing its protocols.
- Some tools are privileged by design: `arp-scan` and `tcpdump` send or read
  raw frames, and `tcpdump` captures without promiscuous mode.
- `scripts/verify-network-tools.py` checks the package list, and
  `tests/test_network_tools.py` keeps the expected binaries in sync.
