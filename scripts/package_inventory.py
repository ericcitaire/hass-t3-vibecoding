#!/usr/bin/env python3
"""Dockerfile package inventory shared by the add-on verifier scripts.

Verifiers declare the Debian packages the image must keep, and this module owns
the one definition of what the image installs: it reads `apt-get install`
commands from Dockerfile text, including commands split over backslash
continuation lines and commands spread across several `RUN` layers, and it
compares the result with a verifier's declaration.

The interface is deliberately two functions:

* `installed_packages(text)` returns the package names an `apt-get install`
  command names.
* `missing_packages(packages, required)` returns the declared packages that are
  absent, in declaration order.

Command matching, continuation handling and token filtering are implementation
details of this module; callers only see the inventory.
"""

from __future__ import annotations

import re
from collections.abc import Iterable

__all__ = ["installed_packages", "missing_packages"]

# An `apt-get install` command runs up to the next `&&` or the end of the text;
# `npm install` and friends never match because the command is spelled out.
_INSTALL = re.compile(r"apt-get\s+install\b(?P<args>.*?)(?:&&|\Z)", re.DOTALL)
# Debian binary package names: lowercase letters, digits, plus, minus, dot.
_TOKEN = re.compile(r"^[a-z0-9][a-z0-9+.-]*$")


def installed_packages(text: str) -> set[str]:
    """Return every package named by an `apt-get install` command in a Dockerfile."""

    packages: set[str] = set()
    for match in _INSTALL.finditer(text):
        args = match.group("args").replace("\\", " ")
        for token in re.split(r"\s+", args):
            if _TOKEN.match(token):
                packages.add(token)
    return packages


def missing_packages(packages: set[str], required: Iterable[str]) -> list[str]:
    """Return the declared packages that `packages` does not contain, in order."""

    return [name for name in required if name not in packages]
