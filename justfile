# Task runner for the Home Assistant add-on. Install just: https://github.com/casey/just
set shell := ["bash", "-uc"]

default:
    @just --list

# Option, version and bundled-tooling checks.
verify:
    python3 scripts/verify-options.py
    python3 scripts/verify-versions.py
    python3 scripts/verify-network-tools.py

# Startup, credentials, Tailscale, and Python unit tests.
test:
    bash tests/test-startup.sh
    bash tests/test-credentials.sh
    bash tests/test-tailscale.sh
    python3 -m unittest discover --start-directory tests --pattern "test_*.py"

# Build the add-on image locally. Requires Docker.
build-local:
    docker build -t hass-t3-vibecoding:local t3_vibecoding

# Fast startup smoke test.
smoke:
    bash tests/test-startup.sh

# Compare the browser package list with a real t3 binary.
verify-browser-packages binary:
    python3 scripts/verify-browser-packages.py --binary "{{ binary }}"
