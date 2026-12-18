#!/usr/bin/env python3
"""Tests for the add-on option declarations and consistency check."""

from __future__ import annotations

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
