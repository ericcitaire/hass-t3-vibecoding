## Language

Reply to me in French. Everything committed to this repository — code, commits, and Markdown documentation — is in English. French is reserved for interactions between agents and me.

## Conventions

Keep add-on release metadata coherent: `version` in `t3_vibecoding/config.yaml`, the top entry in `t3_vibecoding/CHANGELOG.md`, and the component versions quoted in `t3_vibecoding/DOCS.md` (including the manually pinned Tailscale version) must match the `ARG` defaults in `t3_vibecoding/Dockerfile` (`scripts/verify-versions.py` checks it). A version is released by merging the Release workflow's release PR; never bump `version` on `main` by hand.

Every pull request that changes a user-visible path adds one bullet under `## Unreleased` in `t3_vibecoding/CHANGELOG.md`, grouped under `### Added`, `### Changed` or `### Fixed`. Documentation-, CI- and test-only pull requests are exempt; the `skip-changelog` label opts out of an internal change. The Release workflow folds `## Unreleased` into the new version entry, and the build workflow creates the annotated tag `v<version>` and the GitHub Release after the image is published.

## Upstream tools and platform

The add-on runs on the open-source Home Assistant platform and bundles three open-source tools. To answer questions about their behavior, APIs, CLI flags, configuration keys, protocols or error messages, read the upstream source and the official documentation:

| Project | Used as / bundled as | Source | Documentation |
|---|---|---|---|
| Home Assistant | Add-on platform: Supervisor, base image, options and watchdog | https://github.com/home-assistant | https://www.home-assistant.io/docs/ |
| T3 Code | `t3` | https://github.com/pingdotgg/t3code | https://t3.codes/docs |
| Tailscale | `tailscale`, `tailscaled` | https://github.com/tailscale/tailscale | https://tailscale.com/docs |
| OpenCode | `@opencode/cli` | https://github.com/anomalyco/opencode | https://opencode.ai/docs/ |

Match the release pinned in `t3_vibecoding/Dockerfile` (`ARG` defaults and the `BUILD_FROM` base image tag for the pinned versions). Keep the bundled binaries opaque: upstream source and docs are the reference, and no script should inspect, dump strings from or decompile them. The one exception is `scripts/verify-browser-packages.py` (`just verify-browser-packages <t3-binary>`), which reads the `t3` binary to extract T3's embedded browser package list and compare it with `t3_vibecoding/browser-packages.txt`. For this add-on's own behavior, read `t3_vibecoding/DOCS.md` and the scripts under `t3_vibecoding/` first.

## Workspaces

- The root checkout (`/data/home/hass-t3-vibecoding`) stays on `main` and is only used for integration: no work branches, no feature commits. Only merges into `main` happen there.
- Each task runs in a dedicated worktree created from `main`, never by creating a branch in the root: otherwise two threads diverge in the same checkout and the next one inherits the wrong state.
- One branch per thread. After merging into `main`, remove the worktree and its branch.
- Only one thread merges into `main`; the others hand their branch back. T3 records the branch at launch: switching branches in the root makes its metadata wrong.

## Agent skills

### Issue tracker

Issues live in GitHub Issues on `ericcitaire/hass-t3-vibecoding`, managed with `gh`. See `docs/agents/issue-tracker.md`.

### Triage labels

Canonical labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## Commands and T3 scripts

The [`justfile`](justfile) is the source of truth (`just --list`):

- `just verify` — options and version metadata checks.
- `just test` — startup, credentials, Tailscale, and Python unit tests.
- `just build-local` — build the add-on image locally with Docker.
- `just smoke` — fast startup smoke test.
- `just verify-browser-packages <t3-binary>` — compare browser package lists.

[`t3.scripts.json`](t3.scripts.json) maps the zero-argument recipes to T3
project scripts. On a new environment, find the project with
`t3_project_list`, then apply its `scripts` array with `t3_project_update`
(it replaces the whole list). T3 scripts are not
versioned; this file is. `just` must be installed (`cargo install just`).
