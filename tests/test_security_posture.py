#!/usr/bin/env python3
"""Security posture checks for the optional Tailscale SSH integration.

Tailscale SSH is a tailnet-only endpoint for T3 Code's "Open in VS Code" deep
link. These checks keep it from drifting into a LAN SSH surface or a
privileged networking setup, and keep auth key material out of logs and argv.
"""

from __future__ import annotations

import re
import sys
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
ADDON = ROOT / "t3_vibecoding"
CONFIG = yaml.safe_load((ADDON / "config.yaml").read_text(encoding="utf-8"))
DOCKERFILE = (ADDON / "Dockerfile").read_text(encoding="utf-8")
RUN_SH = (ADDON / "run.sh").read_text(encoding="utf-8")
STARTUP_SH = (ADDON / "lib" / "startup.sh").read_text(encoding="utf-8")
TAILSCALE_SH = (ADDON / "lib" / "tailscale.sh").read_text(encoding="utf-8")


def shell_code(text: str) -> str:
    """Drop comment lines so documentation-only words are not inspected."""
    return "\n".join(
        line for line in text.splitlines() if not line.lstrip().startswith("#")
    )


class SecurityPostureTest(unittest.TestCase):
    def test_only_the_t3_web_port_is_published(self):
        self.assertEqual(CONFIG["ports"], {"4096/tcp": 4096})
        self.assertNotIn("22", str(CONFIG["ports"]))
        self.assertNotIn("sshd", str(CONFIG).lower())

    def test_no_privileged_or_host_networking_keys(self):
        forbidden = {
            "privileged",
            "full_access",
            "devices",
            "host_network",
            "host_network_mode",
            "network_mode",
            "cap_add",
            "capabilities",
            "apparmor",
            "host_pid",
        }
        self.assertEqual(forbidden & set(CONFIG), set())

    def test_image_ships_no_ssh_daemon(self):
        self.assertNotIn("openssh-server", DOCKERFILE)
        self.assertNotIn("sshd", DOCKERFILE.lower())
        self.assertNotIn("dropbear", DOCKERFILE.lower())

    def test_no_privileged_networking_for_tailscale(self):
        # Comments explain the absence of these settings, so inspect only the
        # effective Dockerfile and shell instructions.
        def code(text: str) -> str:
            return "\n".join(
                line for line in text.splitlines() if not line.lstrip().startswith("#")
            )

        combined = "\n".join(code(text) for text in (DOCKERFILE, RUN_SH, TAILSCALE_SH))
        for forbidden in (
            "--privileged",
            "NET_ADMIN",
            "/dev/net/tun",
            "network_mode: host",
            "--tun=tailscale",
            "--tun=taptun",
        ):
            self.assertNotIn(forbidden, combined)
        self.assertIn("--tun=userspace-networking", TAILSCALE_SH)

    def test_tailscale_https_is_tailnet_only_and_never_funneled(self):
        # Comments may name Funnel to explain that it is not used, so inspect
        # only the effective shell instructions.
        combined = "\n".join(
            shell_code(text).lower() for text in (RUN_SH, STARTUP_SH, TAILSCALE_SH)
        )
        self.assertNotIn("funnel", combined)
        self.assertNotIn("serve reset", combined)

    def test_tailscale_https_cleanup_only_clears_the_root_route(self):
        # A global `tailscale serve reset` would remove unrelated routes, so the
        # cleanup must target only the root HTTPS 443 route.
        code = shell_code(TAILSCALE_SH)
        self.assertIn("tailscale serve --https=443 --set-path=/ off", code)
        serve_lines = [line for line in code.splitlines() if "tailscale serve" in line]
        self.assertTrue(serve_lines)
        for line in serve_lines:
            self.assertIn("--https=443", line)
            self.assertIn("--set-path=/", line)
            self.assertRegex(line, r"\boff\b")

    def test_tailscale_https_adds_no_port_option(self):
        self.assertNotIn("--tailscale-serve-port", shell_code(STARTUP_SH))
        self.assertNotIn("--tailscale-serve-port", shell_code(TAILSCALE_SH))
        self.assertNotIn("tailscale serve --bg", shell_code(TAILSCALE_SH))

    def test_auth_key_never_reaches_argv_or_logs(self):
        # The key is handed to the CLI through the 0600 file, never as a
        # literal value on the command line or in a log message.
        auth_key_args = re.findall(r"--auth-key=[^\s\"']+", TAILSCALE_SH)
        self.assertTrue(auth_key_args)
        self.assertTrue(all(arg.startswith("--auth-key=file:") for arg in auth_key_args))

        log_lines = [line for line in TAILSCALE_SH.splitlines() if "bashio::log" in line]
        self.assertTrue(log_lines)
        for line in log_lines:
            self.assertNotIn("tailscale_auth_key", line)
            self.assertNotIn("TAILSCALE_AUTH_KEY_FILE", line)


if __name__ == "__main__":
    sys.exit(unittest.main())
