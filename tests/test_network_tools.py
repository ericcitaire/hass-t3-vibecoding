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

import package_inventory as inventory

_spec = util.spec_from_file_location(
    "verify_network_tools", SCRIPTS / "verify-network-tools.py"
)
assert _spec and _spec.loader
tools = util.module_from_spec(_spec)
_spec.loader.exec_module(tools)


class NetworkToolsTest(unittest.TestCase):
    def test_the_repository_installs_the_toolbox(self):
        packages = inventory.installed_packages(
            (ROOT / "t3_vibecoding" / "Dockerfile").read_text(encoding="utf-8")
        )
        self.assertEqual(inventory.missing_packages(packages, tools.REQUIRED), [])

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
