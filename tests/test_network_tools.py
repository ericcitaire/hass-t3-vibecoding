#!/usr/bin/env python3
"""Tests for the network toolbox check."""

from __future__ import annotations

import sys
import unittest
from importlib import util
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "scripts"
sys.path.insert(0, str(SCRIPTS))

_spec = util.spec_from_file_location(
    "verify_network_tools", SCRIPTS / "verify-network-tools.py"
)
assert _spec and _spec.loader
tools = util.module_from_spec(_spec)
_spec.loader.exec_module(tools)


class NetworkToolsTest(unittest.TestCase):
    def test_the_repository_installs_the_toolbox(self):
        packages = tools.installed_packages(
            (ROOT / "t3_vibecoding" / "Dockerfile").read_text(encoding="utf-8")
        )
        self.assertEqual(tools.missing_packages(packages), [])

    def test_a_missing_package_is_reported(self):
        dockerfile = (
            "RUN apt-get update \\\n"
            " && apt-get install -y --no-install-recommends \\\n"
            "      nmap tcpdump \\\n"
            " && rm -rf /var/lib/apt/lists/*\n"
        )
        packages = tools.installed_packages(dockerfile)
        missing = tools.missing_packages(packages)
        self.assertIn("bind9-dnsutils", missing)
        self.assertNotIn("nmap", missing)
        self.assertNotIn("tcpdump", missing)

    def test_continuation_lines_and_other_layers_are_parsed(self):
        dockerfile = (
            "RUN apt-get install -y --no-install-recommends \\\n"
            "      nodejs \\\n"
            " && npm install -g t3\n"
            "RUN apt-get install -y --no-install-recommends nmap\n"
            "RUN apt-get install -y --no-install-recommends \\\n"
            "      iproute2 iputils-ping bind9-dnsutils netcat-openbsd \\\n"
            "      traceroute tcpdump whois arp-scan fping avahi-utils \\\n"
            "      sshpass net-tools socat python3-paramiko libcap2-bin\n"
        )
        packages = tools.installed_packages(dockerfile)
        self.assertIn("nodejs", packages)
        self.assertIn("nmap", packages)
        self.assertEqual(tools.missing_packages(packages), [])

    def test_the_acceptance_binaries_are_declared(self):
        expected = {
            "nmap",
            "dig",
            "nslookup",
            "host",
            "ping",
            "ip",
            "ss",
            "nc",
            "traceroute",
            "tcpdump",
            "whois",
            "arp-scan",
            "fping",
            "avahi-browse",
            "avahi-resolve",
            "sshpass",
        }
        declared = tools.required_binaries()
        self.assertLessEqual(expected, set(declared))
        self.assertEqual(len(declared), len(set(declared)))

    def test_binary_check_reports_tools_missing_from_path(self):
        present = {"nmap", "dig", "ping"}
        missing = tools.missing_binaries(present.__contains__)
        self.assertIn("ss", missing)
        self.assertNotIn("nmap", missing)
        self.assertNotIn("ping", missing)


if __name__ == "__main__":
    unittest.main()
