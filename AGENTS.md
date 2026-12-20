## Language

Reply to me in French. Everything committed to this repository — code, commits, and Markdown documentation — is in English. French is reserved for interactions between agents and me.

## Conventions

Keep add-on release metadata coherent: `version` in `t3_vibecoding/config.yaml`, the top entry in `t3_vibecoding/CHANGELOG.md`, and the component versions quoted in `t3_vibecoding/DOCS.md` (including the manually pinned Tailscale version) must match the `ARG` defaults in `t3_vibecoding/Dockerfile` (`scripts/verify-versions.py` checks it). A version is released by merging the Release workflow's release PR; never bump `version` on `main` by hand.

Every pull request that changes a user-visible path adds one bullet under `## Unreleased` in `t3_vibecoding/CHANGELOG.md`, grouped under `### Added`, `### Changed` or `### Fixed`. Documentation-, CI- and test-only pull requests are exempt; the `skip-changelog` label opts out of an internal change. The Release workflow folds `## Unreleased` into the new version entry, and the build workflow creates the annotated tag `v<version>` and the GitHub Release after the image is published.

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
