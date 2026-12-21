#!/usr/bin/env python3
"""Tests for the shared Dockerfile package inventory."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent.parent / "scripts"
sys.path.insert(0, str(SCRIPTS))

import package_inventory as inventory


class InstalledPackagesTest(unittest.TestCase):
    def test_reads_a_single_line_install(self):
        dockerfile = (
            "RUN apt-get install -y --no-install-recommends "
            "poppler-utils python3-pil\n"
        )
        self.assertEqual(
            inventory.installed_packages(dockerfile),
            {"poppler-utils", "python3-pil"},
        )

    def test_reads_an_install_split_over_continuation_lines(self):
        dockerfile = (
            "RUN apt-get update \\\n"
            " && apt-get install -y --no-install-recommends \\\n"
            "      poppler-utils \\\n"
            "      python3-pil \\\n"
            " && rm -rf /var/lib/apt/lists/*\n"
        )
        self.assertEqual(
            inventory.installed_packages(dockerfile),
            {"poppler-utils", "python3-pil"},
        )

    def test_collects_installs_from_several_layers(self):
        dockerfile = (
            "RUN apt-get update \\\n"
            " && apt-get install -y --no-install-recommends nodejs \\\n"
            " && rm -rf /var/lib/apt/lists/*\n"
            "RUN apt-get update \\\n"
            " && apt-get install -y --no-install-recommends gh \\\n"
            " && rm -rf /var/lib/apt/lists/*\n"
            "RUN apt-get install -y --no-install-recommends \\\n"
            "      poppler-utils python3-pil\n"
        )
        self.assertEqual(
            inventory.installed_packages(dockerfile),
            {"nodejs", "gh", "poppler-utils", "python3-pil"},
        )

    def test_stops_at_the_next_shell_command(self):
        dockerfile = (
            "RUN apt-get install -y --no-install-recommends nmap \\\n"
            " && npm install -g t3 \\\n"
            " && echo tcpdump\n"
        )
        packages = inventory.installed_packages(dockerfile)
        self.assertIn("nmap", packages)
        self.assertNotIn("install", packages)
        self.assertNotIn("tcpdump", packages)

    def test_ignores_install_commands_that_are_not_apt_get(self):
        dockerfile = (
            "RUN npm install -g t3\n"
            "RUN pip install --break-system-packages poppler-utils\n"
        )
        self.assertEqual(inventory.installed_packages(dockerfile), set())

    def test_keeps_debian_package_names_and_drops_shell_fragments(self):
        dockerfile = (
            "RUN apt-get install -y --no-install-recommends \\\n"
            "      libcap2-bin python3-paramiko \\\n"
            "      $(cat /tmp/browser-packages.txt) \\\n"
            "      \"quoted\" 2>/dev/null\n"
        )
        self.assertEqual(
            inventory.installed_packages(dockerfile),
            {"libcap2-bin", "python3-paramiko"},
        )


class MissingPackagesTest(unittest.TestCase):
    def test_reports_nothing_when_every_declared_package_is_installed(self):
        required = {"poppler-utils": "pdftotext", "python3-pil": "Pillow"}
        self.assertEqual(
            inventory.missing_packages({"poppler-utils", "python3-pil"}, required),
            [],
        )

    def test_reports_only_the_absent_packages(self):
        required = {"poppler-utils": "", "python3-pil": "", "python3-pymupdf": ""}
        self.assertEqual(
            inventory.missing_packages({"poppler-utils"}, required),
            ["python3-pil", "python3-pymupdf"],
        )

    def test_keeps_the_declaration_order(self):
        required = {"python3-reportlab": "", "poppler-utils": "", "python3-pil": ""}
        self.assertEqual(
            inventory.missing_packages({"poppler-utils"}, required),
            ["python3-reportlab", "python3-pil"],
        )

    def test_an_empty_installed_set_leaves_every_package_missing(self):
        required = ("nmap", "tcpdump")
        self.assertEqual(
            inventory.missing_packages(set(), required), ["nmap", "tcpdump"]
        )


if __name__ == "__main__":
    unittest.main()
