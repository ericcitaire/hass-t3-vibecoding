#!/usr/bin/env python3
"""Check that the add-on image still ships the PDF tooling agents rely on.

Agents read real documents (scanned meeting minutes, statements) and need both
a fast text extractor and a page renderer. The image installs them as Debian
packages because its Python is externally managed: `pip install` requires
`--break-system-packages`, which is the trap this check keeps out of the image.

Run locally in the add-on container or from a checkout:
    python3 scripts/verify-pdf-packages.py
"""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import package_inventory

ROOT = Path(__file__).resolve().parent.parent
DOCKERFILE = ROOT / "t3_vibecoding" / "Dockerfile"

# Package name -> what it brings to the image.
REQUIRED = {
    "poppler-utils": "pdftotext, pdfinfo, pdftoppm and pdfimages",
    "python3-pil": "Pillow (PIL) for saving rendered pages",
    "python3-pymupdf": "PyMuPDF for text extraction and page rendering",
    "python3-reportlab": "ReportLab for generating PDFs",
}


def main() -> int:
    packages = package_inventory.installed_packages(
        DOCKERFILE.read_text(encoding="utf-8")
    )
    missing = package_inventory.missing_packages(packages, REQUIRED)
    if missing:
        print("PDF tooling check failed:", file=sys.stderr)
        for name in missing:
            print(
                f"  - {name} is not installed by apt-get in "
                f"{DOCKERFILE.relative_to(ROOT)} ({REQUIRED[name]})",
                file=sys.stderr,
            )
        return 1

    print(f"PDF tooling OK: {', '.join(REQUIRED)}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
