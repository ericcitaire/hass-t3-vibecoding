#!/usr/bin/env bash
# Shared setup and assertions for the add-on shell module tests.
# shellcheck disable=SC2034 # shared globals consumed by the sourced test files

HELPERS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HELPERS_DIR}/.." && pwd)"

TEST_TMP="$(mktemp -d)"
STUB_DIR="${TEST_TMP}/bin"
mkdir -p "${STUB_DIR}"
BOOT_OUT="${TEST_TMP}/boot.out"
EVENTS_FILE="${TEST_TMP}/events.log"
: > "${TEST_TMP}/boot.pgids"

# --- Boot process-group cleanup -------------------------------------------

_boot_group_alive() {
  local pgid="$1"

  kill -0 -- "-${pgid}" 2>/dev/null || return 1
  # Zombies are already dead but still answer kill -0 until reaped.
  ps -eo stat=,pgid= 2>/dev/null |
    awk -v pgid="${pgid}" '$2 == pgid && $1 !~ /^Z/ { found = 1 } END { exit(found ? 0 : 1) }'
}

# Kill every process group launched by run_boot in this test run. Each boot
# runs in its own session with setsid so background workers (socat, tailscaled,
# tailscale monitors and bring-up workers) can be terminated together and never
# leak into the next test.
cleanup_boot_processes() {
  local pgid deadline

  [ -f "${TEST_TMP}/boot.pgids" ] || return 0
  while IFS= read -r pgid; do
    [ -n "${pgid}" ] || continue
    if _boot_group_alive "${pgid}"; then
      kill -TERM -- "-${pgid}" 2>/dev/null || true
      deadline=$((SECONDS + 2))
      while _boot_group_alive "${pgid}" && [ "${SECONDS}" -lt "${deadline}" ]; do
        sleep 0.02
      done
      if _boot_group_alive "${pgid}"; then
        kill -KILL -- "-${pgid}" 2>/dev/null || true
      fi
    fi
  done < "${TEST_TMP}/boot.pgids"
  : > "${TEST_TMP}/boot.pgids"
  rm -f "${TEST_TMP}/boot.pgid"
  return 0
}

trap 'cleanup_boot_processes; rm -rf "${TEST_TMP}"' EXIT

# --- PATH command stubs ----------------------------------------------------

cat > "${STUB_DIR}/s6-setuidgid" <<EOF
#!/usr/bin/env bash
printf 's6-setuidgid %s\n' "\$*" >> "${TEST_TMP}/s6-setuidgid.log"
shift
exec "\$@"
EOF

cat > "${STUB_DIR}/git" <<EOF
#!/usr/bin/env bash
printf 'git %s\n' "\$*" >> "${TEST_TMP}/git.log"
printf 'stub:git %s\n' "\$*" >> "${TEST_TMP}/events.log"
{
  printf '# git %s\n' "\$*"
  env
} >> "${TEST_TMP}/env.git"
EOF

cat > "${STUB_DIR}/gh" <<EOF
#!/usr/bin/env bash
cat >/dev/null || true
printf 'gh %s\n' "\$*" >> "${TEST_TMP}/gh.log"
printf 'stub:gh %s\n' "\$*" >> "${TEST_TMP}/events.log"
{
  printf '# gh %s\n' "\$*"
  env
} >> "${TEST_TMP}/env.gh"
EOF

cat > "${STUB_DIR}/opencode" <<'EOF'
#!/usr/bin/env bash
printf '2.1.2\n'
EOF

cat > "${STUB_DIR}/t3" <<EOF
#!/usr/bin/env bash
printf 't3 %s\n' "\$*" >> "${TEST_TMP}/t3.log"
printf 'stub:t3 %s\n' "\$*" >> "${TEST_TMP}/events.log"
{
  printf '# t3 %s\n' "\$*"
  env
} >> "${TEST_TMP}/env.t3"
if [ "\${1:-}" = "--version" ]; then printf '0.1.0\n'; fi
EOF

cat > "${STUB_DIR}/ip" <<'EOF'
#!/usr/bin/env bash
printf '2: eth0    inet 172.30.33.3/23 brd 172.30.33.255 scope global eth0\n'
printf '3: eth1    inet 10.1.0.192/24 brd 10.1.0.255 scope global eth1\n'
EOF

cat > "${STUB_DIR}/nc" <<'EOF'
#!/usr/bin/env bash
exit "${STUB_NC_EXIT:-0}"
EOF

cat > "${STUB_DIR}/socat" <<EOF
#!/usr/bin/env bash
printf 'socat %s\n' "\$*" >> "${TEST_TMP}/socat.log"
printf 'stub:socat %s\n' "\$*" >> "${TEST_TMP}/events.log"
{
  printf '# socat %s\n' "\$*"
  env
} >> "${TEST_TMP}/env.socat"
exit "\${STUB_SOCAT_EXIT:-0}"
EOF

cat > "${STUB_DIR}/chown" <<EOF
#!/usr/bin/env bash
printf 'chown %s\n' "\$*" >> "${TEST_TMP}/chown.log"
exit 0
EOF

# tailscaled stub: records its argv and pid, persists a state file, opens the
# socket path it was given, then stays alive (like a real daemon) unless told
# to exit. STUB_TAILSCALED_SOCKET_DELAY delays the socket to simulate a slow
# daemon; STUB_TAILSCALED_EXIT_AFTER_SOCKET makes it exit later, after the
# socket opened, so the daemon-exit monitor can be observed.
cat > "${STUB_DIR}/tailscaled" <<EOF
#!/usr/bin/env bash
printf 'tailscaled %s\n' "\$*" >> "${TEST_TMP}/tailscaled.log"
printf 'stub:tailscaled %s\n' "\$*" >> "${TEST_TMP}/events.log"
{
  printf '# tailscaled %s\n' "\$*"
  env
} >> "${TEST_TMP}/env.tailscaled"
printf '%s\n' "\$\$" > "${TEST_TMP}/tailscaled.pid"
socket=""
state=""
for arg in "\$@"; do
  case "\${arg}" in
    --socket=*) socket="\${arg#--socket=}" ;;
    --state=*) state="\${arg#--state=}" ;;
  esac
done
if [ -n "\${state}" ] && [ "\${STUB_TAILSCALED_NO_STATE:-0}" != "1" ]; then
  mkdir -p "\$(dirname "\${state}")"
  printf 'persisted-state\n' > "\${state}"
fi
if [ "\${STUB_TAILSCALED_SOCKET_DELAY:-0}" != "0" ]; then
  sleep "\${STUB_TAILSCALED_SOCKET_DELAY}"
fi
if [ "\${STUB_TAILSCALED_NO_SOCKET:-0}" != "1" ] && [ -n "\${socket}" ]; then
  mkdir -p "\$(dirname "\${socket}")"
  : > "\${socket}"
fi
if [ "\${STUB_TAILSCALED_EXIT_AFTER_SOCKET:-0}" != "0" ]; then
  sleep "\${STUB_TAILSCALED_EXIT_AFTER_SOCKET}"
  exit 0
fi
if [ "\${STUB_TAILSCALED_EXIT:-0}" != "0" ]; then
  exit "\${STUB_TAILSCALED_EXIT}"
fi
exec sleep "\${STUB_TAILSCALED_SLEEP:-30}"
EOF

# tailscale stub: records its argv, answers `status --json` with a configurable
# BackendState, and simulates up success, failure or hang.
cat > "${STUB_DIR}/tailscale" <<EOF
#!/usr/bin/env bash
printf 'tailscale %s\n' "\$*" >> "${TEST_TMP}/tailscale.log"
printf 'stub:tailscale %s\n' "\$*" >> "${TEST_TMP}/events.log"
{
  printf '# tailscale %s\n' "\$*"
  env
} >> "${TEST_TMP}/env.tailscale"
if [ "\${1:-}" = "status" ] && [ "\${2:-}" = "--json" ]; then
  if [ "\${STUB_TAILSCALE_STATUS_EXIT:-0}" != "0" ]; then
    exit "\${STUB_TAILSCALE_STATUS_EXIT}"
  fi
  printf '{"BackendState":"%s"}\n' "\${STUB_TAILSCALE_BACKEND_STATE:-NeedsLogin}"
  exit 0
fi
if [ "\${1:-}" = "up" ] && [ "\${STUB_TAILSCALE_UP_SLEEP:-0}" != "0" ]; then
  exec sleep "\${STUB_TAILSCALE_UP_SLEEP}"
fi
if [ "\${1:-}" = "serve" ]; then
  if [ "\${STUB_TAILSCALE_SERVE_SLEEP:-0}" != "0" ]; then
    exec sleep "\${STUB_TAILSCALE_SERVE_SLEEP}"
  fi
  exit "\${STUB_TAILSCALE_SERVE_EXIT:-0}"
fi
exit "\${STUB_TAILSCALE_UP_EXIT:-0}"
EOF

chmod +x "${STUB_DIR}"/*

# --- Fake bashio and boot child -------------------------------------------

declare -A CONFIG_VALUES=()

# Fake bashio sourced by the boot child; config values come from the snapshot
# written by run_boot and logs keep the same files the old in-process shim used.
cat > "${TEST_TMP}/bashio.sh" <<EOF
#!/usr/bin/env bash
bashio::config() {
  local key="\$1"
  if [ -n "\${BASHIO_CONFIG_DIR:-}" ] && [ -f "\${BASHIO_CONFIG_DIR}/\${key}" ]; then
    cat "\${BASHIO_CONFIG_DIR}/\${key}"
  fi
}

bashio::var.has_value() {
  [ -n "\${1:-}" ]
}

bashio::config.true() {
  [ "\$(bashio::config "\$1")" = "true" ]
}

bashio::log.info() {
  printf 'INFO: %s\n' "\$*" >> "${TEST_TMP}/log.info"
  printf 'log:INFO: %s\n' "\$*" >> "${TEST_TMP}/events.log"
}

bashio::log.debug() {
  printf 'DEBUG: %s\n' "\$*" >> "${TEST_TMP}/log.debug"
  printf 'log:DEBUG: %s\n' "\$*" >> "${TEST_TMP}/events.log"
}

bashio::log.warning() {
  printf 'WARN: %s\n' "\$*" >&2
  printf 'log:WARN: %s\n' "\$*" >> "${TEST_TMP}/events.log"
}
EOF

# Fresh child shell for one boot. startup_boot ends in exec of T3, so every
# test owns a separate process that becomes the T3 stub.
cat > "${TEST_TMP}/boot.sh" <<EOF
#!/usr/bin/env bash
set -e

printf '%s\n' "\$\$" > "${TEST_TMP}/boot.pgid"

# shellcheck source=/dev/null
source "${TEST_TMP}/bashio.sh"
# shellcheck source=/dev/null
source "${ROOT}/t3_vibecoding/lib/startup.sh"

startup_boot
EOF
chmod +x "${TEST_TMP}/boot.sh"

# --- Test paths and boot harness ------------------------------------------

reset_test_paths() {
  export PATH="${STUB_DIR}:${PATH}"
  export HOME_DIR="${TEST_TMP}/home"
  export T3_HOME="${TEST_TMP}/t3code"
  export VERSIONS_FILE="${TEST_TMP}/versions.json"
  export STARTUP_PATH="${STUB_DIR}:/usr/bin:/bin"
  export TAILSCALE_STATE_DIR="${TEST_TMP}/data/tailscale"
  export TAILSCALE_STATE_FILE="${TAILSCALE_STATE_DIR}/tailscaled.state"
  export TAILSCALE_AUTH_KEY_FILE="${TAILSCALE_STATE_DIR}/auth-key"
  export TAILSCALE_SOCKET="${TEST_TMP}/run/tailscale/tailscaled.sock"
  export TAILSCALE_SOCKET_WAIT_SECONDS=2
  export TAILSCALE_SOCKET_POLL_SECONDS=0.02
  export TAILSCALE_DAEMON_POLL_SECONDS=0.02
  export TAILSCALE_STATUS_TIMEOUT_SECONDS=5
  export TAILSCALE_UP_TIMEOUT_SECONDS=5
  export TAILSCALE_SERVE_CLEANUP_TIMEOUT_SECONDS=5
}

reset_test_state() {
  local var
  local -a stub_vars=()

  cleanup_boot_processes
  rm -rf "${HOME_DIR}" "${T3_HOME}" "${TEST_TMP}/workspace" \
    "${TEST_TMP}/data" "${TEST_TMP}/run" "${TEST_TMP}"/config.*
  rm -f "${TEST_TMP}"/*.log "${TEST_TMP}"/*.out "${TEST_TMP}"/env.* \
    "${TEST_TMP}/versions.json" "${TEST_TMP}/boot.pgid"
  mapfile -t stub_vars < <(compgen -v STUB_)
  for var in "${stub_vars[@]}"; do
    unset "${var}"
  done
  CONFIG_VALUES=()
  export TAILSCALE_STATE_DIR="${TEST_TMP}/data/tailscale"
  export TAILSCALE_STATE_FILE="${TAILSCALE_STATE_DIR}/tailscaled.state"
  export TAILSCALE_AUTH_KEY_FILE="${TAILSCALE_STATE_DIR}/auth-key"
  export TAILSCALE_SOCKET="${TEST_TMP}/run/tailscale/tailscaled.sock"
  export TAILSCALE_SOCKET_WAIT_SECONDS=2
  export TAILSCALE_SOCKET_POLL_SECONDS=0.02
  export TAILSCALE_DAEMON_POLL_SECONDS=0.02
  export TAILSCALE_STATUS_TIMEOUT_SECONDS=5
  export TAILSCALE_UP_TIMEOUT_SECONDS=5
  export TAILSCALE_SERVE_CLEANUP_TIMEOUT_SECONDS=5
  : > "${TEST_TMP}/boot.pgids"
  rm -f "${TEST_TMP}/boot.pgid"
  printf '%s' '{"opencode":"1.2.3","t3":"4.5.6","claude":"7.8.9","codex":"0.4.5","copilot":"6.7.8","tailscale":"9.8.7","addon":"0.0.0"}' \
    > "${VERSIONS_FILE}"
}

snapshot_boot_config() {
  local key directory

  directory="${TEST_TMP}/config.$$.${RANDOM}"
  rm -rf "${directory}"
  mkdir -p "${directory}"
  for key in "${!CONFIG_VALUES[@]}"; do
    printf '%s' "${CONFIG_VALUES[$key]}" > "${directory}/${key}"
  done
  printf '%s' "${directory}"
}

# Run startup_boot once in a fresh child shell with the current CONFIG_VALUES
# and test environment. Output goes to a file because background workers may
# still write after the child execs T3.
run_boot() {
  local config_dir pid pgid status=0 var
  local -a child_env=() child_vars=()

  cleanup_boot_processes
  config_dir="$(snapshot_boot_config)"
  : > "${BOOT_OUT}"
  rm -f "${TEST_TMP}/boot.pgid"

  child_env=(
    "BASHIO_CONFIG_DIR=${config_dir}"
    "HOME_DIR=${HOME_DIR}"
    "T3_HOME=${T3_HOME}"
    "VERSIONS_FILE=${VERSIONS_FILE}"
    "STARTUP_PATH=${STARTUP_PATH}"
    "TEST_TMP=${TEST_TMP}"
    "PATH=${PATH}"
  )
  mapfile -t child_vars < <({ compgen -v STUB_; compgen -v TAILSCALE_; })
  for var in "${child_vars[@]}"; do
    child_env+=("${var}=${!var}")
  done

  setsid --wait env "${child_env[@]}" bash "${TEST_TMP}/boot.sh" \
    >>"${BOOT_OUT}" 2>&1 </dev/null &
  pid=$!
  wait "${pid}" || status=$?
  if [ -f "${TEST_TMP}/boot.pgid" ]; then
    pgid="$(cat "${TEST_TMP}/boot.pgid")"
  else
    pgid="${pid}"
  fi
  printf '%s\n' "${pgid}" >> "${TEST_TMP}/boot.pgids"
  if [ "${status}" -ne 0 ]; then
    fail "startup_boot exited with status ${status}: $(cat "${BOOT_OUT}")"
  fi
}

# --- Assertions ------------------------------------------------------------

TESTS_RUN=0
TESTS_FAILED=0
CURRENT_TEST=""

fail() {
  printf 'FAIL %s: %s\n' "${CURRENT_TEST}" "$*" >&2
  exit 1
}

assert_eq() {
  [ "$1" = "$2" ] || fail "expected [$2], got [$1]"
}

assert_file() {
  [ -f "$1" ] || fail "missing file $1"
}

assert_no_file() {
  [ ! -e "$1" ] || fail "unexpected file $1"
}

assert_mode() {
  assert_eq "$(stat -c '%a' "$1")" "$2"
}

assert_contains() {
  case "$1" in
    *"$2"*) ;;
    *) fail "expected [$1] to contain [$2]" ;;
  esac
}

assert_event_order() {
  local file="$1" last=0 pattern line

  shift
  assert_file "${file}"
  for pattern in "$@"; do
    line="$(awk -v pat="${pattern}" 'index($0, pat) { print NR; exit }' "${file}")"
    [ -n "${line}" ] || fail "missing event [${pattern}] in ${file}"
    [ "${line}" -gt "${last}" ] || fail "event [${pattern}] out of order in ${file}"
    last="${line}"
  done
}

assert_env_entry() {
  local file="$1" entry="$2"

  assert_file "${file}"
  grep -Fxq -- "${entry}" "${file}" || fail "expected env entry [${entry}] in ${file}"
}

assert_no_env_entry() {
  local file="$1" entry="$2"

  if [ -f "${file}" ] && grep -Fxq -- "${entry}" "${file}"; then
    fail "unexpected env entry [${entry}] in ${file}"
  fi
}

# Wait, with a bounded deadline, for a line matching a fixed string to appear in
# a file. Background workers write log lines asynchronously, so tests poll the
# log instead of sleeping for a guessed duration.
wait_for_log() {
  local file="$1" pattern="$2" timeout="${3:-5}"
  local deadline=$((SECONDS + timeout))

  while :; do
    if [ -f "${file}" ] && grep -Fq -- "${pattern}" "${file}"; then
      return 0
    fi
    if [ "${SECONDS}" -ge "${deadline}" ]; then
      fail "timed out waiting for [${pattern}] in ${file}"
    fi
    sleep 0.02
  done
}

run_test() {
  CURRENT_TEST="$1"
  TESTS_RUN=$((TESTS_RUN + 1))
  reset_test_state
  if ("$1"); then
    cleanup_boot_processes
    printf 'ok %s\n' "$1"
  else
    cleanup_boot_processes
    TESTS_FAILED=$((TESTS_FAILED + 1))
    printf 'not ok %s\n' "$1"
  fi
}

finish_tests() {
  if [ "${TESTS_FAILED}" -ne 0 ]; then
    printf '%d test(s) failed\n' "${TESTS_FAILED}" >&2
    exit 1
  fi

  printf '%d tests passed\n' "${TESTS_RUN}"
}
