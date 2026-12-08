#!/usr/bin/env python3
"""Compare the add-on's browser packages with T3 Code's own list.

T3 embeds the Debian packages its headless preview browser needs in the
`t3 browser setup` command. This script extracts that list from a T3 binary
and compares it with `t3_vibecoding/browser-packages.txt`.

The embedded list is an array of alternatives, one group per library:

    [["libnss3"], ["libglib2.0-0t64", "libglib2.0-0"], ...]

Minification rewrites its surrounding constant between releases (0.1.14 used
`DEBIAN_PACKAGES = [` with double quotes, 0.1.15 used `$U=[[` with backticks),
so the list is located by its contents rather than by the constant's name.

Run locally with a binary from the installed npm package:

    python3 scripts/verify-browser-packages.py --binary /path/to/t3

CI installs `t3@<T3_VERSION>`, runs it once so it downloads the platform
binary, and passes that binary.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import addon_versions

ROOT = Path(__file__).resolve().parent.parent
DOCKERFILE = ROOT / "t3_vibecoding" / "Dockerfile"
PACKAGES = ROOT / "t3_vibecoding" / "browser-packages.txt"
ADR = ROOT / "docs" / "adr" / "0001-preview-browser-system-libs.md"

# Start of the array-of-arrays literal, whatever quotes the minifier picked.
ARRAY_START = re.compile(rb'\[\s*\[\s*["`](?P<first>[^"`\s]{1,64})["`]')
# Debian binary package names: lowercase letters, digits, plus, minus, dot.
PACKAGE = re.compile(r"[a-z0-9][a-z0-9+.-]*\Z")
# Chromium always links against NSS, so its package anchors the list.
ANCHOR = "libnss3"
WINDOW = 8192


class PackageListError(ValueError):
    """T3's embedded browser package list could not be read."""


def _parse_groups(text: str) -> list[list[str]] | None:
    """Parse one `[[...], [...]]` literal at the start of `text`."""

    groups: list[list[str]] = []
    current: list[str] | None = None
    depth = 0
    index = 0
    while index < len(text):
        char = text[index]
        if char in ('"', "`"):
            end = text.find(char, index + 1)
            if end < 0:
                return None
            token = text[index + 1 : end]
            if current is None or not token:
                return None
            current.append(token)
            index = end + 1
            continue
        if char == "[":
            depth += 1
            if depth == 2:
                current = []
            elif depth > 2:
                return None
        elif char == "]":
            depth -= 1
            if depth == 1:
                if current is None:
                    return None
                groups.append(current)
                current = None
            elif depth == 0:
                return groups or None
            elif depth < 0:
                return None
        elif char.isspace() or char == ",":
            pass
        else:
            return None
        index += 1
    return None


def _missing_list(binary: Path, data: bytes) -> str:
    lines = [
        f"Could not find T3's browser package list in {binary}.",
        "Expected the array behind `t3 browser setup`, which contains "
        f"{ANCHOR!r}.",
        "T3 changed how it bundles that list (0.1.15 renamed and minified the "
        "constant), so the extraction in "
        f"{Path(__file__).name} no longer matches.",
        f"Update it for the new shape; see {ADR.relative_to(ROOT)}.",
    ]
    if data.startswith(b"#!"):
        lines.append(
            "This path is a script, probably the `t3` npm launcher: run "
            "`t3 --version` once so it downloads the platform binary, then "
            "pass that binary instead."
        )
    return "\n".join(lines)


def extract_groups(binary: Path) -> list[list[str]]:
    try:
        data = binary.read_bytes()
    except OSError as error:
        raise PackageListError(
            f"Could not read the T3 binary {binary}: {error.strerror or error}"
        ) from error

    candidates: list[list[list[str]]] = []
    for match in ARRAY_START.finditer(data):
        window = data[match.start() : match.start() + WINDOW]
        groups = _parse_groups(window.decode("utf-8", "replace"))
        if groups is None:
            continue
        if not all(PACKAGE.match(name) for group in groups for name in group):
            continue
        candidates.append(groups)

    anchored = [
        groups
        for groups in candidates
        if any(ANCHOR in group for group in groups)
    ]
    if not anchored:
        raise PackageListError(_missing_list(binary, data))
    # Other arrays of strings exist in the binary; the browser list is the
    # longest anchored one.
    return max(anchored, key=len)


def read_packages(path: Path) -> list[str]:
    packages: list[str] = []
    for line in path.read_text(encoding="utf-8").splitlines():
        name = line.strip()
        if name and not name.startswith("#"):
            packages.append(name)
    return packages


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", required=True, type=Path, help="path to the t3 executable")
    parser.add_argument("--packages", type=Path, default=PACKAGES)
    args = parser.parse_args()

    try:
        version = addon_versions.read_arg(
            DOCKERFILE.read_text(encoding="utf-8"), "T3_VERSION"
        )
    except ValueError as error:
        print(error, file=sys.stderr)
        return 1

    try:
        groups = extract_groups(args.binary)
    except PackageListError as error:
        print(error, file=sys.stderr)
        return 1

    packages = read_packages(args.packages)

    errors: list[str] = []
    for group in groups:
        matches = [package for package in packages if package in group]
        if not matches:
            errors.append(f"missing a package for {group}")
        elif len(matches) > 1:
            errors.append(f"multiple packages for {group}: {matches}")

    known = {package for group in groups for package in group}
    for package in packages:
        if package not in known:
            errors.append(f"unexpected package not in T3's list: {package}")

    duplicates = sorted({package for package in packages if packages.count(package) > 1})
    for package in duplicates:
        errors.append(f"duplicate package: {package}")

    if errors:
        print(f"Browser packages do not match T3 {version}:", file=sys.stderr)
        for error in errors:
            print(f"  - {error}", file=sys.stderr)
        return 1

    print(f"Browser packages OK: {len(groups)} T3 groups covered (t3 {version}).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
