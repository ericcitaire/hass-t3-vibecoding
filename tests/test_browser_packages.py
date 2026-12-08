#!/usr/bin/env python3
"""Tests for the browser package check."""

from __future__ import annotations

import contextlib
import io
import sys
import tempfile
import unittest
from importlib import util
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "scripts"

_spec = util.spec_from_file_location(
    "verify_browser_packages", SCRIPTS / "verify-browser-packages.py"
)
assert _spec and _spec.loader
browser = util.module_from_spec(_spec)
_spec.loader.exec_module(browser)


class ExtractGroupsTest(unittest.TestCase):
    def groups_for(self, payload: bytes) -> list[list[str]]:
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / "t3"
            binary.write_bytes(payload)
            return browser.extract_groups(binary)

    def test_reads_the_legacy_double_quoted_list(self):
        payload = (
            b"const DEBIAN_PACKAGES = [\n"
            b'\t["libnss3"],\n'
            b'\t["libglib2.0-0t64", "libglib2.0-0"]\n'
            b"];\n"
        )
        self.assertEqual(
            self.groups_for(payload),
            [["libnss3"], ["libglib2.0-0t64", "libglib2.0-0"]],
        )

    def test_reads_the_minified_backticked_list(self):
        payload = (
            b"X=`browser setup`,$U=[[`libnss3`],"
            b"[`libglib2.0-0t64`,`libglib2.0-0`]];var Next = class {};"
        )
        self.assertEqual(
            self.groups_for(payload),
            [["libnss3"], ["libglib2.0-0t64", "libglib2.0-0"]],
        )

    def test_ignores_unrelated_string_arrays(self):
        payload = (
            b"let shells=[[`bash`],[`zsh`]];"
            b"$U=[[`libnss3`],[`libx11-6`]];"
        )
        self.assertEqual(
            self.groups_for(payload), [["libnss3"], ["libx11-6"]]
        )

    def test_keeps_the_longest_anchored_list(self):
        payload = (
            b"A=[[`libnss3`]];"
            b"B=[[`libnss3`],[`libglib2.0-0t64`],[`libx11-6`]];"
        )
        self.assertEqual(
            self.groups_for(payload),
            [["libnss3"], ["libglib2.0-0t64"], ["libx11-6"]],
        )

    def test_a_missing_list_explains_what_to_update(self):
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / "t3"
            binary.write_bytes(b"a binary without the list")
            with self.assertRaises(browser.PackageListError) as raised:
                browser.extract_groups(binary)
        message = str(raised.exception)
        self.assertIn(str(binary), message)
        self.assertIn("libnss3", message)
        self.assertIn("0001-preview-browser-system-libs.md", message)
        self.assertNotIn("script, probably", message)

    def test_a_launcher_is_named_as_the_likely_cause(self):
        message = browser._missing_list(
            Path("/tmp/t3"), b"#!/usr/bin/env node\nconsole.log('launcher')"
        )
        self.assertIn("npm launcher", message)
        self.assertIn("t3 --version", message)

    def test_main_reports_the_error_without_a_traceback(self):
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / "t3"
            binary.write_bytes(b"a binary without the list")
            stderr = io.StringIO()
            argv = sys.argv
            sys.argv = ["verify-browser-packages.py", "--binary", str(binary)]
            try:
                with contextlib.redirect_stderr(stderr):
                    code = browser.main()
            finally:
                sys.argv = argv
        self.assertEqual(code, 1)
        self.assertIn("Could not find", stderr.getvalue())
        self.assertNotIn("Traceback", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
