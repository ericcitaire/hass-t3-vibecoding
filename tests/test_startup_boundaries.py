#!/usr/bin/env python3
"""Boundary checks for the startup module's internal implementation files.

Credential setup and Userspace Tailscale are implementation details behind the
startup interface: startup.sh owns option normalization, paths, identities and
child environments and passes them in explicitly.
"""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ADDON = ROOT / "t3_vibecoding"
HELPERS_SH = (ROOT / "tests" / "helpers.sh").read_text(encoding="utf-8")
TEST_FILES = [
    ROOT / "tests" / "helpers.sh",
    ROOT / "tests" / "test-startup.sh",
    ROOT / "tests" / "test-credentials.sh",
    ROOT / "tests" / "test-tailscale.sh",
]
SHELL_SUITES = [
    ROOT / "tests" / "test-startup.sh",
    ROOT / "tests" / "test-credentials.sh",
    ROOT / "tests" / "test-tailscale.sh",
]
IMPLEMENTATION_FILES = {
    "credentials.sh": (ADDON / "lib" / "credentials.sh").read_text(encoding="utf-8"),
    "tailscale.sh": (ADDON / "lib" / "tailscale.sh").read_text(encoding="utf-8"),
}

FORBIDDEN_STARTUP_STATE = (
    "STARTUP_",
    "startup_",
    "DEV_UID",
    "DEV_GID",
    "DEV_USER",
    "HOME_DIR",
    "T3_HOME",
    "bashio::config",
)


def shell_code(text: str) -> str:
    """Drop comment lines so documentation-only words are not inspected."""
    return "\n".join(
        line for line in text.splitlines() if not line.lstrip().startswith("#")
    )


class StartupModuleBoundaryTest(unittest.TestCase):
    def test_implementation_modules_do_not_read_startup_state(self):
        for name, text in IMPLEMENTATION_FILES.items():
            code = shell_code(text)
            for token in FORBIDDEN_STARTUP_STATE:
                self.assertNotIn(
                    token,
                    code,
                    f"{name} reads startup state directly via {token!r}",
                )

    def test_shell_suites_finish_with_finish_tests(self):
        for path in SHELL_SUITES:
            lines = [
                line.strip()
                for line in path.read_text(encoding="utf-8").splitlines()
                if line.strip() and not line.lstrip().startswith("#")
            ]
            self.assertTrue(lines, f"{path.name} is empty")
            self.assertEqual(
                lines[-1],
                "finish_tests",
                f"{path.name} must end with finish_tests so failures fail the suite",
            )

    def test_shell_tests_only_cross_the_startup_boot_interface(self):
        self.assertIn("startup_boot", shell_code(HELPERS_SH))
        for path in TEST_FILES:
            code = shell_code(path.read_text(encoding="utf-8"))
            for forbidden in (
                "lib/credentials.sh",
                "lib/tailscale.sh",
                "credentials_apply",
                "credentials_authenticate_gh",
                "tailscale_start",
            ):
                self.assertNotIn(
                    forbidden,
                    code,
                    f"{path.name} reaches into startup internals via {forbidden!r}",
                )


if __name__ == "__main__":
    sys.exit(unittest.main())
