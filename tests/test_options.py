#!/usr/bin/env python3
"""Tests for the add-on option declarations, image defaults and consistency."""

from __future__ import annotations

import re
import subprocess
import sys
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
ADDON = ROOT / "t3_vibecoding"


class OptionsTest(unittest.TestCase):
    def test_lan_access_defaults_to_enabled(self):
        config = yaml.safe_load((ADDON / "config.yaml").read_text(encoding="utf-8"))
        self.assertIs(config["options"]["lan_access"], True)
        self.assertEqual(config["schema"]["lan_access"], "bool")

    def test_tailscale_options_default_to_empty(self):
        config = yaml.safe_load((ADDON / "config.yaml").read_text(encoding="utf-8"))
        self.assertEqual(config["options"]["tailscale_auth_key"], "")
        self.assertEqual(config["schema"]["tailscale_auth_key"], "password?")
        self.assertEqual(config["options"]["tailscale_hostname"], "")
        self.assertEqual(config["schema"]["tailscale_hostname"], "str?")
        self.assertIs(config["options"]["tailscale_force_reauth"], False)
        self.assertEqual(config["schema"]["tailscale_force_reauth"], "bool")

    def test_tailscale_serve_defaults_to_disabled(self):
        config = yaml.safe_load((ADDON / "config.yaml").read_text(encoding="utf-8"))
        self.assertIs(config["options"]["tailscale_serve"], False)
        self.assertEqual(config["schema"]["tailscale_serve"], "bool")

    def test_image_sets_t3code_home_default(self):
        dockerfile = (ADDON / "Dockerfile").read_text(encoding="utf-8")
        self.assertRegex(
            dockerfile,
            re.compile(
                r"^ENV\s+(?:.*\s)?T3CODE_HOME=/data/t3code(?:\s+.*)?$", re.MULTILINE
            ),
        )

    def test_option_truth_check_passes(self):
        completed = subprocess.run(
            [sys.executable, str(ROOT / "scripts" / "verify-options.py")],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(
            completed.returncode,
            0,
            completed.stdout + completed.stderr,
        )


if __name__ == "__main__":
    unittest.main()
