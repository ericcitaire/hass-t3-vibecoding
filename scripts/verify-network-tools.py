#!/usr/bin/env python3
"""Check that the add-on image still ships the network toolbox agents rely on.

Agents inventory and diagnose the home LAN from the integrated terminal. When
the usual Debian tools are missing they rewrite TCP scanners, DNS/mDNS probes
and SSH password helpers in Python, which is slow and error-prone. The image
installs this toolbox as Debian packages; this check keeps the package list
from drifting away from that intent.

The toolbox is for diagnosis and inventory, not offence: it carries no
Metasploit, sqlmap or payload framework.

Run locally from a checkout:
    python3 scripts/verify-network-tools.py

Run inside the built image with the checkout mounted to check the binaries too:
    python3 scripts/verify-network-tools.py --binaries
"""

from __future__ import annotations

import argparse
import re
import shutil
import sys
from collections.abc import Callable
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCKERFILE = ROOT / "t3_vibecoding" / "Dockerfile"

# Package name -> (what it brings to the image, binaries agents invoke).
REQUIRED = {
    "iproute2": ("ip and ss for addresses, routes and sockets", ("ip", "ss")),
    "iputils-ping": ("ping for reachability", ("ping",)),
    "bind9-dnsutils": (
        "dig, nslookup and host for DNS",
        ("dig", "nslookup", "host"),
    ),
    "nmap": ("port and host inventory", ("nmap",)),
    "netcat-openbsd": ("nc for ad-hoc TCP/UDP checks", ("nc",)),
    "traceroute": ("traceroute for path diagnosis", ("traceroute",)),
    "tcpdump": ("packet capture", ("tcpdump",)),
    "whois": ("domain and address registration lookup", ("whois",)),
    "arp-scan": ("layer-2 neighbour inventory", ("arp-scan",)),
    "fping": ("fast ICMP sweeps", ("fping",)),
    "avahi-utils": (
        "avahi-browse and avahi-resolve for mDNS",
        ("avahi-browse", "avahi-resolve"),
    ),
    "sshpass": ("non-interactive SSH password automation", ("sshpass",)),
    "net-tools": (
        "netstat, route and arp for legacy diagnostics",
        ("netstat", "route", "arp"),
    ),
    "socat": ("scripted TCP/UDP relays", ("socat",)),
    "python3-paramiko": ("the paramiko Python module", ()),
    "libcap2-bin": ("setcap for the raw-socket file capabilities", ("setcap",)),
}

INSTALL = re.compile(r"apt-get\s+install\b(?P<args>.*?)(?:&&|\Z)", re.DOTALL)
TOKEN = re.compile(r"^[a-z0-9][a-z0-9+.-]*$")


def installed_packages(text: str) -> set[str]:
    """Return every package named by an `apt-get install` command in a Dockerfile."""

    packages: set[str] = set()
    for match in INSTALL.finditer(text):
        args = match.group("args").replace("\\", " ")
        for token in re.split(r"\s+", args):
            if TOKEN.match(token):
                packages.add(token)
    return packages


def missing_packages(packages: set[str]) -> list[str]:
    return [name for name in REQUIRED if name not in packages]


def required_binaries() -> list[str]:
    return [binary for _, binaries in REQUIRED.values() for binary in binaries]


def missing_binaries(which: Callable[[str], str | None] = shutil.which) -> list[str]:
    return [binary for binary in required_binaries() if not which(binary)]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--binaries",
        action="store_true",
        help="also require the binaries on PATH (run inside the built image)",
    )
    args = parser.parse_args(argv)

    packages = installed_packages(DOCKERFILE.read_text(encoding="utf-8"))
    missing = missing_packages(packages)
    if missing:
        print("Network toolbox check failed:", file=sys.stderr)
        for name in missing:
            description, _ = REQUIRED[name]
            print(
                f"  - {name} is not installed by apt-get in "
                f"{DOCKERFILE.relative_to(ROOT)} ({description})",
                file=sys.stderr,
            )
        return 1

    if args.binaries:
        absent = missing_binaries()
        if absent:
            print("Network toolbox binaries missing from PATH:", file=sys.stderr)
            for name in absent:
                print(f"  - {name}", file=sys.stderr)
            return 1

    print(
        f"Network toolbox OK: {len(REQUIRED)} packages "
        f"({', '.join(required_binaries())})."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
