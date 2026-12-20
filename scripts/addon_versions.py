#!/usr/bin/env python3
"""Release metadata truth for the add-on.

A released add-on version appears on four surfaces that must always agree:

* the ``ARG`` defaults in ``t3_vibecoding/Dockerfile`` (the bundled components);
* ``version`` in ``t3_vibecoding/config.yaml`` (which is also the image tag the
  Supervisor pulls);
* the top entry of ``t3_vibecoding/CHANGELOG.md``;
* the component versions and manually pinned Tailscale version quoted in
  ``t3_vibecoding/DOCS.md``.

``t3_vibecoding/CHANGELOG.md`` also carries a permanent ``## Unreleased``
section. Authors add one bullet per user-visible change there, grouped under
``### Added``, ``### Changed`` or ``### Fixed``; the release workflow folds that
section into the new version entry and leaves it empty.

``scripts/dependency-sweep.py`` rewrites those surfaces and
``scripts/verify-versions.py`` checks them; both go through this module so that
"coherent" has exactly one definition.
"""

from __future__ import annotations

import itertools
import re
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from textwrap import fill

ADDON_DIR = "t3_vibecoding"
DOCKERFILE = f"{ADDON_DIR}/Dockerfile"
CONFIG = f"{ADDON_DIR}/config.yaml"
CHANGELOG = f"{ADDON_DIR}/CHANGELOG.md"
DOCS = f"{ADDON_DIR}/DOCS.md"

SURFACES = (DOCKERFILE, CONFIG, CHANGELOG, DOCS)
TAILSCALE_ARG = "TAILSCALE_VERSION"

_VERSION = r"v?\d+\.\d+\.\d+"
_TAILSCALE_DOCS_VERSION = re.compile(rf"`tailscale` ({_VERSION})")
_VERSION_LINE = re.compile(r"^version:\s*\"(?P<version>[^\"]+)\"\s*$", re.MULTILINE)
_CHANGELOG_HEADING = re.compile(
    r"^## (?P<version>\d+\.\d+\.\d+)[ \t]*$", re.MULTILINE
)
_UNRELEASED_HEADING = re.compile(r"^## Unreleased[ \t]*$", re.MULTILINE)
_SECTION_HEADING = re.compile(r"^### (?P<name>[^\n]+?)[ \t]*$", re.MULTILINE)
_IMAGE = re.compile(r"^image:\s*\"(?P<image>[^\"]+)\"\s*$", re.MULTILINE)

UNRELEASED_SECTIONS = ("Added", "Changed", "Fixed")
BUNDLED_SECTION = "Bundled components"

PLACEHOLDERS = ("TODO", "FIXME", "TBD", "XXX")

WRAP = 80


@dataclass(frozen=True)
class Component:
    """One upstream project pinned in the image by a Dockerfile build arg."""

    key: str
    label: str
    short: str
    arg: str
    package: str
    datasource: str
    docs_patterns: tuple[str, ...]
    release_url: str

    def url(self, previous: str, latest: str) -> str:
        return self.release_url.format(
            package=self.package, previous=previous, latest=latest
        )


COMPONENTS: tuple[Component, ...] = (
    Component(
        key="opencode",
        label="OpenCode CLI",
        short="OpenCode",
        arg="OPENCODE_VERSION",
        package="@opencode/cli",
        datasource="npm",
        docs_patterns=(rf"`@opencode/cli` ({_VERSION})",),
        release_url="https://www.npmjs.com/package/{package}/v/{latest}",
    ),
    Component(
        key="t3",
        label="T3 Code",
        short="T3",
        arg="T3_VERSION",
        package="t3",
        datasource="npm",
        docs_patterns=(rf"`t3` ({_VERSION})",),
        release_url="https://www.npmjs.com/package/{package}/v/{latest}",
    ),
    Component(
        key="claude",
        label="Claude Code",
        short="Claude Code",
        arg="CLAUDE_CODE_VERSION",
        package="@anthropic-ai/claude-code",
        datasource="npm",
        docs_patterns=(rf"`@anthropic-ai/claude-code` ({_VERSION})",),
        release_url="https://www.npmjs.com/package/{package}/v/{latest}",
    ),
    Component(
        key="codex",
        label="OpenAI Codex CLI",
        short="Codex",
        arg="CODEX_VERSION",
        package="@openai/codex",
        datasource="npm",
        docs_patterns=(rf"`@openai/codex` ({_VERSION})",),
        release_url="https://www.npmjs.com/package/{package}/v/{latest}",
    ),
    Component(
        key="copilot",
        label="GitHub Copilot CLI",
        short="Copilot",
        arg="COPILOT_VERSION",
        package="@github/copilot",
        datasource="npm",
        docs_patterns=(rf"`@github/copilot` ({_VERSION})",),
        release_url="https://www.npmjs.com/package/{package}/v/{latest}",
    ),
)


# ---------------------------------------------------------------- versions


def parse_version(value: str) -> tuple[int, int, int]:
    """Turn ``2.1.3`` or ``v1.20.0`` into a comparable tuple."""

    match = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)", value.strip())
    if match is None:
        raise ValueError(f"not a semantic version: {value!r}")
    major, minor, patch = (int(part) for part in match.groups())
    return major, minor, patch


def classify_bump(current: str, latest: str) -> str:
    """Classify an upstream move as ``none``, ``patch`` or ``minor``.

    The add-on follows the same discipline as its history: an upstream major or
    minor release opens an add-on minor release, an upstream patch stays a
    patch.
    """

    previous_version = parse_version(current)
    latest_version = parse_version(latest)
    if latest_version <= previous_version:
        return "none"
    if latest_version[:2] != previous_version[:2]:
        return "minor"
    return "patch"


def next_version(current: str, kind: str) -> str:
    major, minor, patch = parse_version(current)
    if kind == "minor":
        return f"{major}.{minor + 1}.0"
    if kind == "patch":
        return f"{major}.{minor}.{patch + 1}"
    raise ValueError(f"unknown release kind: {kind!r}")


# ------------------------------------------------------------- Dockerfile


def read_args(text: str) -> dict[str, str]:
    return dict(re.findall(r"^ARG ([A-Z0-9_]+)=(\S+)\s*$", text, re.MULTILINE))


def read_arg(text: str, name: str) -> str:
    """One build arg default; a missing arg is an error, never a blank."""

    value = read_args(text).get(name)
    if value is None:
        raise ValueError(f"{DOCKERFILE}: ARG {name} is missing")
    return value


def write_arg(text: str, name: str, value: str) -> str:
    pattern = rf"^ARG {re.escape(name)}=\S+\s*$"
    rewritten, count = re.subn(
        pattern, f"ARG {name}={value}", text, count=1, flags=re.MULTILINE
    )
    if count != 1:
        raise ValueError(f"{DOCKERFILE}: ARG {name} is missing")
    return rewritten


# -------------------------------------------------------------- config.yaml


def read_config_version(text: str) -> str:
    match = _VERSION_LINE.search(text)
    if match is None:
        raise ValueError(f"{CONFIG}: no 'version: \"x.y.z\"' line")
    return match.group("version")


def write_config_version(text: str, version: str) -> str:
    rewritten, count = _VERSION_LINE.subn(
        f'version: "{version}"', text, count=1
    )
    if count != 1:
        raise ValueError(f"{CONFIG}: no 'version: \"x.y.z\"' line")
    return rewritten


def read_image(text: str) -> str:
    match = _IMAGE.search(text)
    if match is None:
        raise ValueError(f"{CONFIG}: no 'image: \"...\"' line")
    return match.group("image")


# ------------------------------------------------------------------- DOCS


def docs_versions(text: str) -> dict[str, set[str]]:
    """Return the versions quoted in DOCS.md, per component key."""

    found: dict[str, set[str]] = {}
    for component in COMPONENTS:
        values: set[str] = set()
        for pattern in component.docs_patterns:
            values.update(match.group(1) for match in re.finditer(pattern, text))
        found[component.key] = values
    return found


def docs_tailscale_versions(text: str) -> set[str]:
    """Return the versions quoted for the manually pinned Tailscale arg."""

    return {match.group(1) for match in _TAILSCALE_DOCS_VERSION.finditer(text)}


def rewrite_docs_versions(text: str, component: Component, previous: str, latest: str) -> str:
    if previous == latest:
        return text
    for pattern in component.docs_patterns:
        text = re.sub(
            pattern,
            lambda match: match.group(0).replace(match.group(1), latest),
            text,
        )
    return text


# -------------------------------------------------------------- CHANGELOG


def changelog_versions(text: str) -> list[str]:
    return [match.group("version") for match in _CHANGELOG_HEADING.finditer(text)]


def entry_body(text: str, version: str) -> str:
    """Return the body of the ``## <version>`` entry, without its heading."""

    headings = list(_CHANGELOG_HEADING.finditer(text))
    for index, heading in enumerate(headings):
        if heading.group("version") != version:
            continue
        start = heading.end()
        end = headings[index + 1].start() if index + 1 < len(headings) else len(text)
        return text[start:end]
    raise ValueError(f"{CHANGELOG}: no '## {version}' entry found")


def top_entry(text: str) -> str:
    """Return the body of the first CHANGELOG entry."""

    releases = changelog_versions(text)
    if not releases:
        raise ValueError(f"{CHANGELOG}: no '## <version>' entry found")
    return entry_body(text, releases[0])


def unreleased_body(text: str) -> str:
    """Return the body of the ``## Unreleased`` section."""

    heading = _UNRELEASED_HEADING.search(text)
    if heading is None:
        raise ValueError(f"{CHANGELOG}: no '## Unreleased' section")
    start = heading.end()
    next_release = _CHANGELOG_HEADING.search(text, start)
    end = next_release.start() if next_release else len(text)
    return text[start:end]


def replace_unreleased(text: str, body: str) -> str:
    """Replace the ``## Unreleased`` body, keeping the heading in place."""

    heading = _UNRELEASED_HEADING.search(text)
    if heading is None:
        raise ValueError(f"{CHANGELOG}: no '## Unreleased' section")
    start = heading.end()
    next_release = _CHANGELOG_HEADING.search(text, start)
    end = next_release.start() if next_release else len(text)
    cleaned = body.strip("\n")
    replacement = f"\n\n{cleaned}\n\n" if cleaned else "\n\n"
    return text[:start] + replacement + text[end:]


def unreleased_sections(body: str) -> dict[str, str]:
    """Return the ``### <name>`` sections of the Unreleased body."""

    headings = list(_SECTION_HEADING.finditer(body))
    sections: dict[str, str] = {}
    for index, heading in enumerate(headings):
        start = heading.end()
        end = headings[index + 1].start() if index + 1 < len(headings) else len(body)
        sections[heading.group("name").strip()] = body[start:end]
    return sections


def unreleased_bullets(text: str) -> list[str]:
    try:
        body = unreleased_body(text)
    except ValueError:
        return []
    return [line for line in body.splitlines() if line.startswith("- ")]


def has_unreleased(text: str) -> bool:
    return bool(unreleased_bullets(text))


def unreleased_kind(text: str) -> str | None:
    """The bump a staged Unreleased section calls for, if any."""

    try:
        sections = unreleased_sections(unreleased_body(text))
    except ValueError:
        return None
    if any(sections.get(name, "").strip() for name in ("Added", "Changed")):
        return "minor"
    if sections.get("Fixed", "").strip():
        return "patch"
    return None


def format_bullet(bullet: str) -> str:
    return fill(
        bullet,
        width=WRAP,
        subsequent_indent="  ",
        break_long_words=False,
        break_on_hyphens=False,
    )


def fold_unreleased(text: str, version: str, bullets: list[str]) -> str:
    """Move ``## Unreleased`` into a new ``## <version>`` entry.

    Human-written sections are kept as authored; the sweep's component bullets
    go last, under ``### Bundled components``. The Unreleased section stays in
    place, empty.
    """

    body = unreleased_body(text).strip("\n")
    parts = [f"## {version}", ""]
    if body:
        parts.append(body)
    if bullets:
        if body:
            parts.append("")
        parts.append(f"### {BUNDLED_SECTION}")
        parts.append("")
        parts.extend(format_bullet(bullet) for bullet in bullets)
    entry = "\n".join(parts).strip("\n")

    emptied = replace_unreleased(text, "")
    heading = _UNRELEASED_HEADING.search(emptied)
    if heading is None:
        raise ValueError(f"{CHANGELOG}: no '## Unreleased' section")
    start = heading.end()
    return emptied[:start] + f"\n\n{entry}\n\n" + emptied[start:].lstrip("\n")


def release_bullet(component: Component, previous: str, latest: str) -> str:
    return (
        f"- Update `{component.package}` from {previous} to **{latest}** "
        f"(the `{component.arg}` build arg default). "
        f"Release notes: {component.url(previous, latest)}"
    )


REFRESH_BULLET = (
    "- Refresh the image on its floating `trixie` base (Debian 13), picking up "
    "upstream system and security fixes. No bundled component changed."
)


# -------------------------------------------------------------- coherence


def read_surfaces(root: Path) -> dict[str, str]:
    return {path: (root / path).read_text(encoding="utf-8") for path in SURFACES}


def check_unreleased(text: str) -> list[str]:
    """Validate the permanent ``## Unreleased`` staging section."""

    errors: list[str] = []
    if not text.startswith("# Changelog"):
        errors.append(f"{CHANGELOG}: must start with '# Changelog'")

    heading = _UNRELEASED_HEADING.search(text)
    if heading is None:
        return errors + [f"{CHANGELOG}: no '## Unreleased' section"]
    first_release = _CHANGELOG_HEADING.search(text)
    if first_release is not None and heading.start() > first_release.start():
        errors.append(f"{CHANGELOG}: '## Unreleased' must be the first entry")

    body = unreleased_body(text)
    for placeholder in PLACEHOLDERS:
        if placeholder in body:
            errors.append(
                f"{CHANGELOG}: '## Unreleased' still contains the placeholder "
                f"{placeholder}"
            )

    sections = unreleased_sections(body)
    for name, content in sections.items():
        if name not in UNRELEASED_SECTIONS:
            errors.append(
                f"{CHANGELOG}: '### {name}' is not allowed under '## Unreleased'"
            )
        elif not any(line.startswith("- ") for line in content.splitlines()):
            errors.append(
                f"{CHANGELOG}: '### {name}' must contain at least one bullet"
            )

    in_section = False
    for line in body.splitlines():
        if line.startswith("### "):
            in_section = True
            continue
        if line.strip() and not in_section:
            errors.append(
                f"{CHANGELOG}: text under '## Unreleased' must be inside an "
                "'### Added', '### Changed' or '### Fixed' section"
            )
            break

    if has_unreleased(text) and unreleased_kind(text) is None:
        errors.append(
            f"{CHANGELOG}: '## Unreleased' bullets must be under '### Added', "
            "'### Changed' or '### Fixed'"
        )
    return errors


def check_files(files: Mapping[str, str]) -> list[str]:
    """Return every incoherence between the release surfaces."""

    errors: list[str] = []

    try:
        config_version = read_config_version(files[CONFIG])
    except ValueError as error:
        return [str(error)]

    errors.extend(check_unreleased(files[CHANGELOG]))

    releases = changelog_versions(files[CHANGELOG])
    if not releases:
        errors.append(f"{CHANGELOG}: no '## <version>' entry found")
    else:
        if releases[0] != config_version:
            errors.append(
                f"{CONFIG} version {config_version} is not the top CHANGELOG "
                f"entry {releases[0]}"
            )
        for previous, current in itertools.pairwise(releases):
            if parse_version(current) >= parse_version(previous):
                errors.append(
                    f"{CHANGELOG}: entries must decrease, {previous} is followed "
                    f"by {current}"
                )
        entry = top_entry(files[CHANGELOG])
        if not entry.strip():
            errors.append(f"{CHANGELOG}: top entry {releases[0]} is empty")
        for placeholder in PLACEHOLDERS:
            if placeholder in entry:
                errors.append(
                    f"{CHANGELOG}: top entry {releases[0]} still contains the "
                    f"placeholder {placeholder}"
                )

    args = read_args(files[DOCKERFILE])
    quoted = docs_versions(files[DOCS])
    for component in COMPONENTS:
        pinned = args.get(component.arg)
        if pinned is None:
            errors.append(f"{DOCKERFILE}: ARG {component.arg} is missing")
            continue
        values = quoted[component.key]
        if not values:
            errors.append(f"{DOCS}: no version quoted for {component.label}")
        elif values != {pinned}:
            errors.append(
                f"{DOCS}: {component.label} quotes {sorted(values)} but "
                f"ARG {component.arg}={pinned}"
            )

    # Tailscale is excluded from the automated dependency sweep, but its manual
    # pin must still match the version quoted in the documentation.
    tailscale_pinned = args.get(TAILSCALE_ARG)
    if tailscale_pinned is None:
        errors.append(f"{DOCKERFILE}: ARG {TAILSCALE_ARG} is missing")
    else:
        tailscale_quoted = docs_tailscale_versions(files[DOCS])
        if not tailscale_quoted:
            errors.append(f"{DOCS}: no version quoted for Tailscale")
        elif tailscale_quoted != {tailscale_pinned}:
            errors.append(
                f"{DOCS}: Tailscale quotes {sorted(tailscale_quoted)} but "
                f"ARG {TAILSCALE_ARG}={tailscale_pinned}"
            )

    return errors


def check_root(root: Path) -> list[str]:
    return check_files(read_surfaces(root))
