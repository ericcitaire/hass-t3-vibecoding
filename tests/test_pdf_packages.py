#!/usr/bin/env python3
"""Tests for the PDF tooling check."""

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
    "verify_pdf_packages", SCRIPTS / "verify-pdf-packages.py"
)
assert _spec and _spec.loader
pdf = util.module_from_spec(_spec)
_spec.loader.exec_module(pdf)


class PdfPackagesTest(unittest.TestCase):
    def test_the_repository_installs_the_declared_stack(self):
        packages = inventory.installed_packages(
            (ROOT / "t3_vibecoding" / "Dockerfile").read_text(encoding="utf-8")
        )
        self.assertEqual(inventory.missing_packages(packages, pdf.REQUIRED), [])

    def test_the_declaration_lists_the_pdf_stack(self):
        self.assertEqual(
            set(pdf.REQUIRED),
            {
                "poppler-utils",
                "python3-pil",
                "python3-pymupdf",
                "python3-reportlab",
            },
        )
        for name, description in pdf.REQUIRED.items():
            self.assertTrue(description, f"{name} has no description")


if __name__ == "__main__":
    unittest.main()
