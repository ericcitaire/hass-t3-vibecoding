#!/usr/bin/env python3
"""Tests for the release metadata helpers and the release workflow."""

from __future__ import annotations

import contextlib
import io
import shutil
import subprocess
import sys
import tempfile
import unittest
from dataclasses import replace
from importlib import util
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent.parent / "scripts"
sys.path.insert(0, str(SCRIPTS))

import addon_versions as versions


def load_script(name: str):
    """Import a scripts/ entry point whose file name is not importable."""

    spec = util.spec_from_file_location(
        name.replace("-", "_"), SCRIPTS / f"{name}.py"
    )
    module = util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


sweep = load_script("dependency-sweep")
gate = load_script("verify-changelog")
addon_info = load_script("addon-info")

ROOT = Path(__file__).resolve().parent.parent


def component(key: str) -> versions.Component:
    return next(item for item in versions.COMPONENTS if item.key == key)


class CatalogueTest(unittest.TestCase):
    def test_catalogue_has_five_swept_components_and_a_manual_tailscale_pin(self):
        by_key = {item.key: item for item in versions.COMPONENTS}
        self.assertEqual(
            set(by_key), {"opencode", "t3", "claude", "codex", "copilot", "tailscale"}
        )
        for key in ("opencode", "t3", "claude", "codex", "copilot"):
            with self.subTest(key=key):
                self.assertEqual(by_key[key].sweep_mode, versions.SWEEP_MODE_SWEPT)
                self.assertTrue(by_key[key].package)
                self.assertTrue(by_key[key].datasource)
                self.assertTrue(by_key[key].release_url)
        tailscale = by_key["tailscale"]
        self.assertEqual(tailscale.sweep_mode, versions.SWEEP_MODE_MANUAL_PIN)
        self.assertEqual(tailscale.arg, "TAILSCALE_VERSION")
        self.assertEqual(tailscale.docs_patterns, (r"`tailscale` (v?\d+\.\d+\.\d+)",))

    def test_every_catalogue_entry_declares_its_stamp_key(self):
        self.assertEqual(
            {item.key: item.stamp_key for item in versions.COMPONENTS},
            {
                "opencode": "opencode",
                "t3": "t3",
                "claude": "claude",
                "codex": "codex",
                "copilot": "copilot",
                "tailscale": "tailscale",
            },
        )

    def test_catalogue_identities_are_unique(self):
        self.assertEqual(versions.validate_components(versions.COMPONENTS), [])
        keys = [item.key for item in versions.COMPONENTS]
        args = [item.arg for item in versions.COMPONENTS]
        stamp_keys = [item.stamp_key for item in versions.COMPONENTS]
        patterns = [
            pattern
            for item in versions.COMPONENTS
            for pattern in item.docs_patterns
        ]
        self.assertEqual(len(keys), len(set(keys)))
        self.assertEqual(len(args), len(set(args)))
        self.assertEqual(len(stamp_keys), len(set(stamp_keys)))
        self.assertEqual(len(patterns), len(set(patterns)))

    def test_swept_and_manual_helpers_follow_the_catalogue_modes(self):
        self.assertEqual(
            [item.key for item in versions.swept_components()],
            ["opencode", "t3", "claude", "codex", "copilot"],
        )
        self.assertEqual(
            [item.key for item in versions.manual_pin_components()],
            ["tailscale"],
        )

    def test_unknown_sweep_mode_is_rejected(self):
        for mode in ("auto", "", None):
            with self.subTest(mode=mode):
                broken = replace(component("t3"), sweep_mode=mode)
                errors = versions.validate_components([broken])
                self.assertTrue(
                    any("unknown sweep mode" in error for error in errors), errors
                )

    def test_incomplete_component_is_rejected(self):
        for field, value in (
            ("key", ""),
            ("label", ""),
            ("short", ""),
            ("arg", ""),
            ("stamp_key", ""),
            ("stamp_key", None),
            ("docs_patterns", ()),
        ):
            with self.subTest(field=field):
                broken = replace(component("t3"), **{field: value})
                errors = versions.validate_components([broken])
                self.assertTrue(
                    any(
                        "missing" in error or "no documentation" in error
                        for error in errors
                    ),
                    errors,
                )
        with self.subTest("manual pin required fields"):
            broken = replace(component("tailscale"), docs_patterns=())
            errors = versions.validate_components([broken])
            self.assertTrue(
                any("no documentation pattern" in error for error in errors), errors
            )

    def test_swept_entries_require_valid_sweep_fields(self):
        cases = (
            ({"package": None}, "missing package"),
            ({"package": ""}, "missing package"),
            ({"datasource": None}, "invalid datasource"),
            ({"datasource": "pypi"}, "invalid datasource"),
            ({"release_url": None}, "missing release_url"),
            ({"release_url": ""}, "missing release_url"),
            (
                {"release_url": "https://example.com/{missing}"},
                "invalid release_url",
            ),
            (
                {"release_url": "https://example.com/{latest"},
                "invalid release_url",
            ),
        )
        for changes, expected in cases:
            with self.subTest(changes=changes):
                broken = replace(component("t3"), **changes)
                errors = versions.validate_components([broken])
                self.assertTrue(
                    any(expected in error for error in errors), errors
                )

    def test_duplicate_catalogue_identities_are_rejected(self):
        base = component("t3")
        other_pattern = (r"`other` (v?\d+\.\d+\.\d+)",)
        cases = (
            (
                "duplicate component key",
                replace(base, arg="OTHER_VERSION", docs_patterns=other_pattern),
            ),
            (
                "duplicate build arg",
                replace(base, key="other", docs_patterns=other_pattern),
            ),
            (
                "duplicate documentation pattern",
                replace(base, key="other", arg="OTHER_VERSION"),
            ),
            (
                "duplicate stamp key 't3'",
                replace(
                    base,
                    key="other",
                    arg="OTHER_VERSION",
                    docs_patterns=other_pattern,
                ),
            ),
        )
        for expected, duplicate in cases:
            with self.subTest(expected=expected):
                errors = versions.validate_components([base, duplicate])
                self.assertTrue(
                    any(expected in error for error in errors), errors
                )

    def test_component_stamp_key_cannot_use_the_reserved_addon_key(self):
        broken = replace(component("t3"), stamp_key="addon")
        errors = versions.validate_components([broken])
        self.assertTrue(
            any(
                "t3" in error and "addon" in error and "reserved" in error
                for error in errors
            ),
            errors,
        )

    def test_check_files_rejects_a_malformed_catalogue(self):
        files = versions.read_surfaces(ROOT)
        broken = (replace(component("t3"), sweep_mode="nightly"),)
        errors = versions.check_files(files, components=broken)
        self.assertTrue(
            any("unknown sweep mode" in error for error in errors), errors
        )


class ArchitectureDecisionTest(unittest.TestCase):
    def test_adr_0005_matches_the_catalogue_and_manual_tailscale_pin(self):
        text = (
            ROOT / "docs" / "adr" / "0005-scheduled-dependency-sweep.md"
        ).read_text(encoding="utf-8")
        self.assertNotIn("POWERLEVEL10K_VERSION", text)
        self.assertIn("release catalogue", text)
        self.assertIn("manual pin", text)
        self.assertIn("versions.json", text)
        self.assertIn("weekly", text)
        self.assertIn("chore/dependency-sweep", text)


class VersionMathTest(unittest.TestCase):
    def test_parse_accepts_a_v_prefix(self):
        self.assertEqual(versions.parse_version("v1.20.0"), (1, 20, 0))
        self.assertEqual(versions.parse_version("2.1.3"), (2, 1, 3))

    def test_classify_bump_follows_the_upstream_kind(self):
        self.assertEqual(versions.classify_bump("2.1.3", "2.1.4"), "patch")
        self.assertEqual(versions.classify_bump("2.1.3", "2.2.0"), "minor")
        self.assertEqual(versions.classify_bump("0.1.0", "1.0.0"), "minor")
        self.assertEqual(versions.classify_bump("2.1.3", "2.1.3"), "none")
        self.assertEqual(versions.classify_bump("2.1.3", "2.1.2"), "none")

    def test_next_version_keeps_the_addon_scheme(self):
        self.assertEqual(versions.next_version("0.14.0", "minor"), "0.15.0")
        self.assertEqual(versions.next_version("0.14.0", "patch"), "0.14.1")
        self.assertEqual(versions.next_version("0.14.3", "patch"), "0.14.4")


class SurfacesTest(unittest.TestCase):
    def setUp(self):
        self.files = versions.read_surfaces(ROOT)

    def test_the_repository_is_coherent(self):
        self.assertEqual(versions.check_files(self.files), [])

    def test_config_must_match_the_top_changelog_entry(self):
        stale = dict(self.files)
        current = versions.read_config_version(self.files[versions.CONFIG])
        stale[versions.CONFIG] = versions.write_config_version(
            self.files[versions.CONFIG], versions.next_version(current, "patch")
        )
        errors = versions.check_files(stale)
        self.assertTrue(any("top CHANGELOG entry" in error for error in errors))

    def test_docs_must_quote_the_build_arg(self):
        component = next(c for c in versions.COMPONENTS if c.key == "t3")
        pinned = versions.read_args(self.files[versions.DOCKERFILE])["T3_VERSION"]
        stale = dict(self.files)
        stale[versions.DOCS] = versions.rewrite_docs_versions(
            self.files[versions.DOCS], component, pinned, "0.0.9"
        )
        self.assertNotEqual(stale[versions.DOCS], self.files[versions.DOCS])
        errors = versions.check_files(stale)
        self.assertTrue(any("T3 Code quotes" in error for error in errors))

    def test_docs_must_quote_the_tailscale_pin(self):
        tailscale = component("tailscale")
        pinned = versions.read_args(self.files[versions.DOCKERFILE])[tailscale.arg]
        stale = dict(self.files)
        stale[versions.DOCS] = versions.rewrite_docs_versions(
            self.files[versions.DOCS], tailscale, pinned, "0.0.9"
        )
        self.assertNotEqual(stale[versions.DOCS], self.files[versions.DOCS])
        errors = versions.check_files(stale)
        self.assertTrue(any("Tailscale quotes" in error for error in errors))

    def test_missing_tailscale_docs_quote_is_an_error(self):
        tailscale = component("tailscale")
        pinned = versions.read_args(self.files[versions.DOCKERFILE])[tailscale.arg]
        stale = dict(self.files)
        stale[versions.DOCS] = self.files[versions.DOCS].replace(
            f"`tailscale` {pinned}", "`tailscale`", 1
        )
        self.assertNotEqual(stale[versions.DOCS], self.files[versions.DOCS])
        errors = versions.check_files(stale)
        self.assertTrue(
            any("no version quoted for Tailscale" in error for error in errors)
        )

    def test_missing_tailscale_build_arg_is_an_error(self):
        tailscale = component("tailscale")
        line = next(
            line
            for line in self.files[versions.DOCKERFILE].splitlines(keepends=True)
            if line.startswith(f"ARG {tailscale.arg}=")
        )
        stale = dict(self.files)
        stale[versions.DOCKERFILE] = self.files[versions.DOCKERFILE].replace(
            line, "", 1
        )
        errors = versions.check_files(stale)
        self.assertTrue(
            any(
                f"ARG {tailscale.arg} is missing" in error
                for error in errors
            )
        )

    def test_missing_swept_build_arg_is_an_error(self):
        t3 = component("t3")
        line = next(
            line
            for line in self.files[versions.DOCKERFILE].splitlines(keepends=True)
            if line.startswith(f"ARG {t3.arg}=")
        )
        stale = dict(self.files)
        stale[versions.DOCKERFILE] = self.files[versions.DOCKERFILE].replace(
            line, "", 1
        )
        errors = versions.check_files(stale)
        self.assertTrue(
            any(f"ARG {t3.arg} is missing" in error for error in errors), errors
        )

    def test_missing_swept_docs_quote_is_an_error(self):
        t3 = component("t3")
        pinned = versions.read_args(self.files[versions.DOCKERFILE])[t3.arg]
        stale = dict(self.files)
        stale[versions.DOCS] = self.files[versions.DOCS].replace(
            f"`t3` {pinned}", "`t3`", 1
        )
        self.assertNotEqual(stale[versions.DOCS], self.files[versions.DOCS])
        errors = versions.check_files(stale)
        self.assertTrue(
            any(f"no version quoted for {t3.label}" in error for error in errors),
            errors,
        )

    def test_placeholders_block_a_release(self):
        dirty = dict(self.files)
        top = versions.changelog_versions(self.files[versions.CHANGELOG])[0]
        dirty[versions.CHANGELOG] = self.files[versions.CHANGELOG].replace(
            f"## {top}\n", f"## {top}\n\n- TODO describe the impact\n", 1
        )
        errors = versions.check_files(dirty)
        self.assertTrue(any("TODO" in error for error in errors))

    def test_changelog_must_decrease(self):
        broken = dict(self.files)
        broken[versions.CHANGELOG] = (
            "# Changelog\n\n## Unreleased\n\n## 0.14.0\n\n- x\n\n## 0.15.0\n\n- y\n"
        )
        errors = versions.check_files(broken)
        self.assertTrue(any("must decrease" in error for error in errors))

    def test_dockerfile_stamp_covers_every_catalogue_component_and_addon(self):
        dockerfile = self.files[versions.DOCKERFILE]
        for item in versions.COMPONENTS:
            with self.subTest(component=item.key):
                self.assertIn(
                    f'--arg {item.stamp_key} "${{{item.arg}}}"', dockerfile
                )
                self.assertIn(f"{item.stamp_key}: ${item.stamp_key}", dockerfile)
        self.assertIn('--arg addon "${BUILD_VERSION}"', dockerfile)
        self.assertIn("addon: $addon", dockerfile)
        self.assertIn("chmod 644 /etc/t3-vibecoding/versions.json", dockerfile)

    def test_build_stamp_and_startup_reads_match_the_catalogue(self):
        self.assertEqual(
            versions.check_stamp(
                self.files[versions.DOCKERFILE], versions.COMPONENTS
            ),
            [],
        )
        self.assertEqual(
            versions.check_startup(self.files[versions.STARTUP], versions.COMPONENTS),
            [],
        )
        self.assertEqual(
            set(versions.startup_log_keys(self.files[versions.STARTUP])),
            {item.stamp_key for item in versions.COMPONENTS},
        )

    def test_stamp_must_contain_every_catalogue_key(self):
        claude = component("claude")
        stale = dict(self.files)
        dockerfile = self.files[versions.DOCKERFILE]
        dockerfile = dockerfile.replace(
            f'      --arg {claude.stamp_key} "${{{claude.arg}}}" \\\n', "", 1
        )
        dockerfile = dockerfile.replace(
            f"{claude.stamp_key}: ${claude.stamp_key}, ", "", 1
        )
        stale[versions.DOCKERFILE] = dockerfile
        self.assertNotEqual(
            stale[versions.DOCKERFILE], self.files[versions.DOCKERFILE]
        )
        errors = versions.check_files(stale)
        self.assertTrue(
            any(
                claude.stamp_key in error and "missing" in error
                for error in errors
            ),
            errors,
        )

    def test_stamp_must_not_add_an_unknown_key(self):
        stale = dict(self.files)
        dockerfile = self.files[versions.DOCKERFILE]
        dockerfile = dockerfile.replace(
            '      --arg addon "${BUILD_VERSION}" \\\n',
            '      --arg extra "${T3_VERSION}" \\\n'
            '      --arg addon "${BUILD_VERSION}" \\\n',
            1,
        )
        dockerfile = dockerfile.replace(
            "addon: $addon}", "extra: $extra, addon: $addon}", 1
        )
        stale[versions.DOCKERFILE] = dockerfile
        self.assertNotEqual(
            stale[versions.DOCKERFILE], self.files[versions.DOCKERFILE]
        )
        errors = versions.check_files(stale)
        self.assertTrue(
            any("extra" in error and "unknown" in error for error in errors),
            errors,
        )

    def test_stamp_must_not_rename_a_catalogue_key(self):
        claude = component("claude")
        stale = dict(self.files)
        dockerfile = self.files[versions.DOCKERFILE]
        dockerfile = dockerfile.replace(
            f'--arg {claude.stamp_key} "${{{claude.arg}}}"',
            f'--arg claude_cli "${{{claude.arg}}}"',
            1,
        )
        dockerfile = dockerfile.replace(
            f"{claude.stamp_key}: ${claude.stamp_key}",
            "claude_cli: $claude_cli",
            1,
        )
        stale[versions.DOCKERFILE] = dockerfile
        self.assertNotEqual(
            stale[versions.DOCKERFILE], self.files[versions.DOCKERFILE]
        )
        errors = versions.check_files(stale)
        self.assertTrue(
            any(claude.stamp_key in error for error in errors), errors
        )
        self.assertTrue(
            any("claude_cli" in error for error in errors), errors
        )

    def test_stamp_key_must_be_bound_to_its_own_build_arg(self):
        claude = component("claude")
        codex = component("codex")
        stale = dict(self.files)
        stale[versions.DOCKERFILE] = self.files[versions.DOCKERFILE].replace(
            f'--arg {claude.stamp_key} "${{{claude.arg}}}"',
            f'--arg {claude.stamp_key} "${{{codex.arg}}}"',
            1,
        )
        self.assertNotEqual(
            stale[versions.DOCKERFILE], self.files[versions.DOCKERFILE]
        )
        errors = versions.check_files(stale)
        self.assertTrue(
            any(
                claude.stamp_key in error
                and codex.arg in error
                and claude.arg in error
                for error in errors
            ),
            errors,
        )

    def test_stamp_must_carry_the_addon_key(self):
        stale = dict(self.files)
        dockerfile = self.files[versions.DOCKERFILE]
        dockerfile = dockerfile.replace(
            '      --arg addon "${BUILD_VERSION}" \\\n', "", 1
        )
        dockerfile = dockerfile.replace("addon: $addon", "", 1)
        stale[versions.DOCKERFILE] = dockerfile
        errors = versions.check_files(stale)
        self.assertTrue(
            any("addon" in error and "missing" in error for error in errors),
            errors,
        )

    def test_startup_must_read_every_catalogue_stamp_key(self):
        stale = dict(self.files)
        line = (
            "    tailscale_version=\"$(jq -r '.tailscale // \"unknown\"' "
            "\"${VERSIONS_FILE}\")\"\n"
        )
        self.assertIn(line, self.files[versions.STARTUP])
        stale[versions.STARTUP] = self.files[versions.STARTUP].replace(
            line, "", 1
        )
        errors = versions.check_files(stale)
        self.assertTrue(
            any(
                "tailscale" in error and "missing" in error for error in errors
            ),
            errors,
        )

    def test_startup_must_not_read_an_unknown_stamp_key(self):
        stale = dict(self.files)
        line = (
            "    tailscale_version=\"$(jq -r '.tailscale // \"unknown\"' "
            "\"${VERSIONS_FILE}\")\"\n"
        )
        stale[versions.STARTUP] = self.files[versions.STARTUP].replace(
            line,
            line
            + "    extra_version=\"$(jq -r '.extra // \"unknown\"' "
            "\"${VERSIONS_FILE}\")\"\n",
            1,
        )
        errors = versions.check_files(stale)
        self.assertTrue(
            any("extra" in error and "unknown" in error for error in errors),
            errors,
        )

    def test_startup_must_not_rename_a_catalogue_stamp_key(self):
        stale = dict(self.files)
        stale[versions.STARTUP] = self.files[versions.STARTUP].replace(
            ".tailscale //", ".tail //", 1
        )
        self.assertNotEqual(
            stale[versions.STARTUP], self.files[versions.STARTUP]
        )
        errors = versions.check_files(stale)
        self.assertTrue(
            any("tailscale" in error and "missing" in error for error in errors),
            errors,
        )
        self.assertTrue(
            any("'tail'" in error and "unknown" in error for error in errors),
            errors,
        )

    def test_docs_rewrite_updates_every_quotation(self):
        component = next(c for c in versions.COMPONENTS if c.key == "t3")
        previous = versions.read_args(self.files[versions.DOCKERFILE])["T3_VERSION"]
        latest = versions.next_version(previous, "patch")
        rewritten = versions.rewrite_docs_versions(
            self.files[versions.DOCS], component, previous, latest
        )
        self.assertNotIn(previous, rewritten)
        self.assertEqual(versions.docs_versions(rewritten)["t3"], {latest})


    def test_unreleased_is_the_first_entry(self):
        text = versions.replace_unreleased(
            self.files[versions.CHANGELOG],
            "### Added\n\n- A staged feature.",
        )
        top = versions.changelog_versions(text)[0]
        self.assertTrue(versions.has_unreleased(text))
        self.assertEqual(versions.unreleased_kind(text), "minor")
        self.assertLess(
            text.index("## Unreleased"), text.index(f"## {top}\n")
        )
        self.assertEqual(versions.check_unreleased(text), [])

    def test_missing_unreleased_is_an_error(self):
        changelog = self.files[versions.CHANGELOG]
        release = versions.next_version(
            versions.changelog_versions(changelog)[0], "minor"
        )
        broken = changelog.replace("## Unreleased\n", f"## {release}\n")
        errors = versions.check_unreleased(broken)
        self.assertTrue(any("no '## Unreleased'" in error for error in errors))

    def test_unreleased_sections_are_limited(self):
        text = versions.replace_unreleased(
            self.files[versions.CHANGELOG],
            "### Added\n\n- A feature.\n\n### Notes\n\n- Something else.",
        )
        errors = versions.check_unreleased(text)
        self.assertTrue(any("### Notes" in error for error in errors))

    def test_unreleased_placeholder_is_an_error(self):
        text = versions.replace_unreleased(
            self.files[versions.CHANGELOG], "### Fixed\n\n- TODO fix it."
        )
        errors = versions.check_unreleased(text)
        self.assertTrue(any("TODO" in error for error in errors))

    def test_unreleased_kind_follows_the_sections(self):
        changelog = self.files[versions.CHANGELOG]
        cases = {
            "### Added\n\n- x.": "minor",
            "### Changed\n\n- x.": "minor",
            "### Fixed\n\n- x.": "patch",
            "": None,
        }
        for body, expected in cases.items():
            with self.subTest(body=body):
                text = versions.replace_unreleased(changelog, body)
                self.assertEqual(versions.unreleased_kind(text), expected)

    def test_fold_keeps_human_sections_and_appends_components(self):
        changelog = self.files[versions.CHANGELOG]
        text = versions.replace_unreleased(
            changelog,
            "### Added\n\n- A feature.\n\n### Fixed\n\n- A fix.",
        )
        release = versions.next_version(
            versions.changelog_versions(changelog)[0], "minor"
        )
        folded = versions.fold_unreleased(
            text, release, ["- A bundled component."]
        )
        self.assertIn(f"## {release}", folded)
        self.assertIn("### Added\n\n- A feature.", folded)
        self.assertIn("### Fixed\n\n- A fix.", folded)
        self.assertIn("### Bundled components", folded)
        self.assertFalse(versions.has_unreleased(folded))
        self.assertEqual(versions.changelog_versions(folded)[0], release)
        self.assertEqual(versions.check_unreleased(folded), [])
        self.assertIn("A feature.", versions.top_entry(folded))


class PrepareTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)
        shutil.copytree(ROOT / versions.ADDON_DIR, self.root / versions.ADDON_DIR)
        self.empty_unreleased()

    def tearDown(self):
        self.directory.cleanup()

    def empty_unreleased(self):
        text = read(versions.CHANGELOG, self.root)
        write(versions.CHANGELOG, versions.replace_unreleased(text, ""), self.root)

    def resolve(self, latest: dict[str, str]):
        return lambda component: latest.get(component.key) or self.pinned(component)

    def pinned(self, component: versions.Component) -> str:
        return versions.read_args(read(versions.DOCKERFILE, self.root))[component.arg]

    def next_upstream(self, key: str, kind: str) -> str:
        """A version above the pinned one, so drift never depends on real releases."""

        component = next(c for c in versions.COMPONENTS if c.key == key)
        previous = self.pinned(component)
        bumped = versions.next_version(previous, kind)
        return f"v{bumped}" if previous.startswith("v") else bumped

    def test_no_drift_prepares_nothing(self):
        payload = sweep.prepare(
            self.root,
            force=False,
            guard_days=None,
            resolve=self.resolve({}),
            dry_run=False,
        )
        self.assertFalse(payload["prepared"])
        self.assertEqual(
            read(versions.CONFIG, self.root), read(versions.CONFIG, ROOT)
        )

    def test_unreleased_only_prepares_a_minor_release(self):
        current = versions.read_config_version(read(versions.CONFIG, self.root))
        text = read(versions.CHANGELOG, self.root)
        write(
            versions.CHANGELOG,
            versions.replace_unreleased(text, "### Added\n\n- Ship PDF tooling."),
            self.root,
        )
        payload = sweep.prepare(
            self.root,
            force=False,
            guard_days=None,
            resolve=self.resolve({}),
            dry_run=False,
        )

        self.assertTrue(payload["prepared"])
        self.assertEqual(payload["kind"], "minor")
        self.assertEqual(payload["version"], versions.next_version(current, "minor"))
        self.assertEqual(
            payload["changed_files"], sorted([versions.CONFIG, versions.CHANGELOG])
        )

        files = versions.read_surfaces(self.root)
        self.assertEqual(versions.check_files(files), [])
        self.assertIn("Ship PDF tooling", versions.top_entry(files[versions.CHANGELOG]))
        self.assertFalse(versions.has_unreleased(files[versions.CHANGELOG]))

    def test_invalid_unreleased_staging_fails_before_writing(self):
        text = read(versions.CHANGELOG, self.root)
        write(
            versions.CHANGELOG,
            versions.replace_unreleased(text, "### Notes\n\n- Something."),
            self.root,
        )
        with self.assertRaises(SystemExit) as caught:
            sweep.prepare(
                self.root,
                force=False,
                guard_days=None,
                resolve=self.resolve({}),
                dry_run=False,
            )
        self.assertIn("CHANGELOG staging", str(caught.exception))

    def test_unreleased_and_drift_share_one_release(self):
        text = read(versions.CHANGELOG, self.root)
        write(
            versions.CHANGELOG,
            versions.replace_unreleased(text, "### Fixed\n\n- Correct a thing."),
            self.root,
        )
        payload = sweep.prepare(
            self.root,
            force=False,
            guard_days=None,
            resolve=self.resolve({"opencode": self.next_upstream("opencode", "patch")}),
            dry_run=False,
        )

        self.assertTrue(payload["prepared"])
        self.assertEqual(payload["kind"], "patch")
        entry = versions.top_entry(versions.read_surfaces(self.root)[versions.CHANGELOG])
        self.assertIn("Correct a thing.", entry)
        self.assertIn("### Bundled components", entry)
        self.assertIn("Update `@opencode/cli`", entry)

    def test_patch_drift_produces_one_coherent_release(self):
        current = versions.read_config_version(read(versions.CONFIG, self.root))
        opencode = self.next_upstream("opencode", "patch")
        t3 = self.next_upstream("t3", "patch")
        payload = sweep.prepare(
            self.root,
            force=False,
            guard_days=None,
            resolve=self.resolve({"opencode": opencode, "t3": t3}),
            dry_run=False,
        )

        self.assertTrue(payload["prepared"])
        self.assertEqual(payload["kind"], "patch")
        self.assertEqual(payload["version"], versions.next_version(current, "patch"))
        self.assertEqual(payload["changed_files"], sorted(versions.SURFACES))

        files = versions.read_surfaces(self.root)
        self.assertEqual(versions.check_files(files), [])
        self.assertEqual(versions.read_args(files[versions.DOCKERFILE])["T3_VERSION"], t3)
        self.assertEqual(
            versions.read_config_version(files[versions.CONFIG]), payload["version"]
        )
        self.assertEqual(
            versions.changelog_versions(files[versions.CHANGELOG])[0], payload["version"]
        )
        self.assertEqual(
            versions.docs_versions(files[versions.DOCS])["opencode"], {opencode}
        )
        body = str(payload["pr_body"])
        self.assertIn("ghcr.io/ericcitaire/hass-t3-vibecoding", body)
        self.assertIn(str(payload["version"]), body)

    def test_minor_upstream_release_opens_a_minor_addon_release(self):
        payload = sweep.prepare(
            self.root,
            force=False,
            guard_days=None,
            resolve=self.resolve({"t3": self.next_upstream("t3", "minor")}),
            dry_run=False,
        )
        self.assertEqual(payload["kind"], "minor")
        self.assertTrue(str(payload["version"]).endswith(".0"))

    def test_force_release_without_drift_keeps_the_components(self):
        before = versions.read_args(read(versions.DOCKERFILE, self.root))
        payload = sweep.prepare(
            self.root,
            force=True,
            guard_days=None,
            resolve=self.resolve({}),
            dry_run=False,
        )
        self.assertTrue(payload["prepared"])
        self.assertIn("package refresh", str(payload["commit_message"]))
        self.assertEqual(
            versions.read_args(read(versions.DOCKERFILE, self.root)), before
        )
        files = versions.read_surfaces(self.root)
        self.assertEqual(versions.check_files(files), [])

    def test_guard_without_git_history_stays_permissive(self):
        payload = sweep.prepare(
            self.root,
            force=True,
            guard_days=7,
            resolve=self.resolve({}),
            dry_run=False,
            now=int(sweep.time.time()),
        )
        # The checkout has no git history for the copied tree, so the guard
        # cannot fire; this asserts the fallback stays permissive.
        self.assertTrue(payload["prepared"])

    def test_dry_run_writes_nothing(self):
        before = read(versions.CONFIG, self.root)
        payload = sweep.prepare(
            self.root,
            force=False,
            guard_days=None,
            resolve=self.resolve({"opencode": self.next_upstream("opencode", "patch")}),
            dry_run=True,
        )
        self.assertTrue(payload["prepared"])
        self.assertEqual(read(versions.CONFIG, self.root), before)

    def test_manual_pin_is_not_resolved_measured_or_released(self):
        swept_keys = [item.key for item in versions.swept_components()]
        resolved: list[str] = []

        def resolve(item: versions.Component) -> str:
            resolved.append(item.key)
            if item.sweep_mode == versions.SWEEP_MODE_MANUAL_PIN:
                raise AssertionError(f"manual pin {item.key} was resolved")
            return self.pinned(item)

        payload = sweep.prepare(
            self.root,
            force=False,
            guard_days=None,
            resolve=resolve,
            dry_run=False,
        )
        self.assertFalse(payload["prepared"])
        self.assertEqual(resolved, swept_keys)
        self.assertEqual(
            [row["key"] for row in payload["components"]],
            swept_keys,
        )

    def test_swept_release_never_touches_the_manual_pin(self):
        swept_keys = [item.key for item in versions.swept_components()]
        resolved: list[str] = []

        def resolve(item: versions.Component) -> str:
            resolved.append(item.key)
            if item.sweep_mode == versions.SWEEP_MODE_MANUAL_PIN:
                raise AssertionError(f"manual pin {item.key} was resolved")
            if item.key == "opencode":
                return self.next_upstream("opencode", "patch")
            return self.pinned(item)

        tailscale = component("tailscale")
        before = versions.read_surfaces(self.root)
        payload = sweep.prepare(
            self.root,
            force=False,
            guard_days=None,
            resolve=resolve,
            dry_run=False,
        )

        self.assertTrue(payload["prepared"])
        self.assertEqual(resolved, swept_keys)
        self.assertEqual(payload["drift"], ["opencode"])
        self.assertEqual(
            [row["key"] for row in payload["components"]],
            swept_keys,
        )
        files = versions.read_surfaces(self.root)
        self.assertEqual(versions.check_files(files), [])
        self.assertEqual(
            versions.read_args(files[versions.DOCKERFILE])[tailscale.arg],
            versions.read_args(before[versions.DOCKERFILE])[tailscale.arg],
        )
        self.assertEqual(
            versions.docs_versions(files[versions.DOCS])["tailscale"],
            versions.docs_versions(before[versions.DOCS])["tailscale"],
        )
        entry = versions.top_entry(files[versions.CHANGELOG])
        self.assertNotIn("Tailscale", entry)
        self.assertNotIn("Tailscale", str(payload["commit_message"]))
        self.assertNotIn("Tailscale", str(payload["pr_body"]))


class MeasureTest(unittest.TestCase):
    def test_measure_reports_drift_per_component(self):
        dockerfile = read(versions.DOCKERFILE, ROOT)
        pinned = versions.read_args(dockerfile)
        opencode = versions.next_version(pinned["OPENCODE_VERSION"], "patch")
        rows = sweep.measure(
            dockerfile,
            lambda component: opencode
            if component.key == "opencode"
            else pinned[component.arg],
        )
        bumps = {row["key"]: row["bump"] for row in rows}
        self.assertEqual(bumps["opencode"], "patch")
        self.assertEqual(bumps["t3"], "none")

    def test_measure_only_measures_swept_components(self):
        dockerfile = read(versions.DOCKERFILE, ROOT)
        pinned = versions.read_args(dockerfile)
        resolved: list[str] = []

        def resolve(item: versions.Component) -> str:
            resolved.append(item.key)
            if item.sweep_mode == versions.SWEEP_MODE_MANUAL_PIN:
                raise AssertionError(f"manual pin {item.key} was resolved")
            return pinned[item.arg]

        rows = sweep.measure(dockerfile, resolve)
        swept_keys = [item.key for item in versions.swept_components()]
        self.assertEqual([row["key"] for row in rows], swept_keys)
        self.assertEqual(resolved, swept_keys)


class VerifyVersionsTest(unittest.TestCase):
    def test_reports_swept_components_and_manual_pins(self):
        completed = subprocess.run(
            [sys.executable, str(SCRIPTS / "verify-versions.py")],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(completed.returncode, 0, completed.stdout + completed.stderr)
        output = completed.stdout
        version = versions.read_config_version(read(versions.CONFIG, ROOT))
        self.assertIn(f"Release metadata OK: {version}", output)
        for item in versions.swept_components():
            self.assertIn(item.label, output)
        tailscale = component("tailscale")
        pinned = versions.read_args(read(versions.DOCKERFILE, ROOT))[tailscale.arg]
        self.assertIn(f"{tailscale.label} {pinned}", output)
        self.assertIn("manual pin", output)


class AddonInfoTest(unittest.TestCase):
    """The shell's way into the release surfaces."""

    def test_version_prints_the_addon_version(self):
        code, out, err = run_info("version")
        self.assertEqual(code, 0, err)
        self.assertEqual(
            out.strip(),
            versions.read_config_version(read(versions.CONFIG, ROOT)),
        )

    def test_image_prints_the_published_image(self):
        code, out, err = run_info("image")
        self.assertEqual(code, 0, err)
        self.assertEqual(
            out.strip(), versions.read_image(read(versions.CONFIG, ROOT))
        )

    def test_arg_prints_the_pinned_default(self):
        pinned = versions.read_args(read(versions.DOCKERFILE, ROOT))["T3_VERSION"]
        code, out, err = run_info("arg", "T3_VERSION")
        self.assertEqual(code, 0, err)
        self.assertEqual(out.strip(), pinned)

    def test_from_reads_another_surface(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "config.yaml"
            path.write_text('version: "9.9.9"\n', encoding="utf-8")
            code, out, err = run_info("version", "--from", str(path))
        self.assertEqual(code, 0, err)
        self.assertEqual(out.strip(), "9.9.9")

    def test_unknown_arg_fails_with_the_module_message(self):
        code, out, err = run_info("arg", "NOPE_VERSION")
        self.assertEqual(code, 1)
        self.assertEqual(out, "")
        self.assertIn("ARG NOPE_VERSION is missing", err)

    def test_unknown_command_is_a_usage_error(self):
        code, _, err = run_info("frobnicate")
        self.assertEqual(code, 2)
        self.assertIn("invalid choice", err)


class ChangelogGateTest(unittest.TestCase):
    def test_user_visible_paths(self):
        for path in (
            "t3_vibecoding/Dockerfile",
            "t3_vibecoding/run.sh",
            "t3_vibecoding/lib/startup.sh",
            "t3_vibecoding/services/t3/run",
            "t3_vibecoding/config.yaml",
            "t3_vibecoding/translations/en.yaml",
            "t3_vibecoding/browser-packages.txt",
            "t3_vibecoding/bashrc",
            "t3_vibecoding/icon.png",
        ):
            self.assertTrue(gate.user_visible(path), path)
        for path in (
            "t3_vibecoding/DOCS.md",
            "t3_vibecoding/README.md",
            "t3_vibecoding/CHANGELOG.md",
            "README.md",
            "docs/adr/0007-release-notes.md",
            "tests/test_startup.sh",
            "scripts/verify-versions.py",
            ".github/workflows/verify.yml",
        ):
            self.assertFalse(gate.user_visible(path), path)

    def test_unreleased_bullets_only_count_staged_bullets(self):
        text = (
            "# Changelog\n\n## Unreleased\n\n### Added\n\n- one\n- two\n\n"
            "## 0.15.1\n\n- not counted\n"
        )
        self.assertEqual(len(versions.unreleased_bullets(text)), 2)

    def test_missing_unreleased_has_no_bullets(self):
        self.assertEqual(
            versions.unreleased_bullets("# Changelog\n\n## 0.15.1\n\n- one\n"), []
        )


def read(relative: str, root: Path) -> str:
    return (root / relative).read_text(encoding="utf-8")


def write(relative: str, text: str, root: Path) -> None:
    (root / relative).write_text(text, encoding="utf-8")


def run_info(*argv: str) -> tuple[int, str, str]:
    """Run the CLI in process, the way a shell caller would."""

    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        try:
            code = addon_info.main(list(argv))
        except SystemExit as exit_error:  # argparse rejects an unknown command
            code = int(exit_error.code or 0)
    return code, out.getvalue(), err.getvalue()


if __name__ == "__main__":
    unittest.main()
