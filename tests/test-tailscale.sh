#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2154 # test fixtures and globals from sourced helpers
set -euo pipefail

# shellcheck source=/dev/null
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
# shellcheck source=/dev/null
source "${ROOT}/t3_vibecoding/lib/startup.sh"
reset_test_paths

# Point the persistent state, key and socket paths at the test temp dir and
# keep waits short so the suite never sleeps or touches /data or /var/run.
export TAILSCALE_STATE_DIR="${TEST_TMP}/data/tailscale"
export TAILSCALE_STATE_FILE="${TAILSCALE_STATE_DIR}/tailscaled.state"
export TAILSCALE_AUTH_KEY_FILE="${TAILSCALE_STATE_DIR}/auth-key"
export TAILSCALE_SOCKET="${TEST_TMP}/run/tailscale/tailscaled.sock"
export TAILSCALE_SOCKET_WAIT_SECONDS=2
export TAILSCALE_SOCKET_POLL_SECONDS=0.02
export TAILSCALE_DAEMON_POLL_SECONDS=0.02
export TAILSCALE_UP_TIMEOUT_SECONDS=5
export TAILSCALE_SERVE_CLEANUP_TIMEOUT_SECONDS=5

# shellcheck source=/dev/null
source "${ROOT}/t3_vibecoding/lib/tailscale.sh"

# tailscaled stub: records its argv and pid, persists a state file, opens the
# socket path it was given, then stays alive (like a real daemon) unless told
# to exit. STUB_TAILSCALED_SOCKET_DELAY delays the socket to simulate a slow
# daemon; STUB_TAILSCALED_EXIT_AFTER_SOCKET makes it exit later, after the
# socket opened, so the daemon-exit monitor can be observed.
cat > "${STUB_DIR}/tailscaled" <<EOF
#!/usr/bin/env bash
printf 'tailscaled %s\n' "\$*" >> "${TEST_TMP}/tailscaled.log"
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

chmod +x "${STUB_DIR}/tailscaled" "${STUB_DIR}/tailscale"

AUTH_KEY_ARG="--auth-key=file:${TAILSCALE_AUTH_KEY_FILE}"

# Expected `tailscale up` argv, with optional trailing arguments.
expected_up() {
  local hostname="$1"
  shift
  printf 'tailscale up --ssh --hostname=%s --accept-dns=false' "${hostname}"
  if [ "$#" -gt 0 ]; then
    printf ' %s' "$@"
  fi
}

# `tailscale status --json` probes also log to tailscale.log; assert against
# the up invocations only.
tailscale_up_lines() {
  grep '^tailscale up ' "${TEST_TMP}/tailscale.log" 2>/dev/null || true
}

last_tailscale_up() {
  tailscale_up_lines | tail -n 1
}

# The Serve cleanup invocation also logs to tailscale.log; assert against the
# Serve invocations only.
tailscale_serve_lines() {
  grep '^tailscale serve ' "${TEST_TMP}/tailscale.log" 2>/dev/null || true
}

# Kill a daemon stub left alive by a test, then wait for the background monitor
# and bring-up workers to notice and exit so no worker outlives the test.
stop_test_tailscaled() {
  local pid_file="${TEST_TMP}/tailscaled.pid" pid deadline

  if [ -f "${pid_file}" ]; then
    pid="$(cat "${pid_file}")"
    rm -f "${pid_file}"
    if kill -0 "${pid}" 2>/dev/null; then
      kill "${pid}" 2>/dev/null || true
      deadline=$((SECONDS + 2))
      while kill -0 "${pid}" 2>/dev/null && [ "${SECONDS}" -lt "${deadline}" ]; do
        sleep 0.02
      done
    fi
  fi
  wait 2>/dev/null || true
  return 0
}

reset_tailscale_test() {
  stop_test_tailscaled
  rm -rf "${TAILSCALE_STATE_DIR}" "$(dirname "${TAILSCALE_SOCKET}")"
  rm -f "${TEST_TMP}/tailscaled.log" "${TEST_TMP}/tailscale.log" \
    "${TEST_TMP}/t3.log" "${TEST_TMP}/log.info" "${TEST_TMP}/log.debug" \
    "${TEST_TMP}/s6-setuidgid.log" "${TEST_TMP}/tailscale.stderr" \
    "${TEST_TMP}/tailscale.out"
  unset 'CONFIG_VALUES[tailscale_auth_key]' 'CONFIG_VALUES[tailscale_hostname]' \
    'CONFIG_VALUES[tailscale_force_reauth]' 'CONFIG_VALUES[tailscale_serve]' \
    STUB_TAILSCALED_NO_SOCKET STUB_TAILSCALED_NO_STATE STUB_TAILSCALED_EXIT \
    STUB_TAILSCALED_SLEEP STUB_TAILSCALED_EXIT_AFTER_SOCKET \
    STUB_TAILSCALED_SOCKET_DELAY STUB_TAILSCALE_BACKEND_STATE \
    STUB_TAILSCALE_STATUS_EXIT STUB_TAILSCALE_UP_EXIT \
    STUB_TAILSCALE_UP_SLEEP STUB_TAILSCALE_SERVE_EXIT \
    STUB_TAILSCALE_SERVE_SLEEP
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[git_name]=""
  CONFIG_VALUES[git_email]=""
  CONFIG_VALUES[github_token]=""
  CONFIG_VALUES[env_vars]="[]"
  CONFIG_VALUES[opencode_config_json]=""
  CONFIG_VALUES[opencode_auth_json]=""
  CONFIG_VALUES[t3_settings_json]=""
  CONFIG_VALUES[tailscale_hostname]=""
  TAILSCALE_SOCKET_WAIT_SECONDS=2
  TAILSCALE_SOCKET_POLL_SECONDS=0.02
  TAILSCALE_DAEMON_POLL_SECONDS=0.02
  TAILSCALE_STATUS_TIMEOUT_SECONDS=5
  TAILSCALE_UP_TIMEOUT_SECONDS=5
  TAILSCALE_SERVE_CLEANUP_TIMEOUT_SECONDS=5
}

# Run tailscale_start with its output captured in a file. Background workers
# keep writing to that file, so tests never wrap this call in `$(...)`: a
# worker inheriting the command-substitution pipe would block it.
run_tailscale_start() {
  tailscale_start >>"${TEST_TMP}/tailscale.out" 2>&1
}

assert_no_secret_in_logs() {
  local secret="$1" file
  for file in "${TEST_TMP}/log.info" "${TEST_TMP}/tailscale.log" \
    "${TEST_TMP}/tailscaled.log" "${TEST_TMP}/tailscale.stderr" \
    "${TEST_TMP}/tailscale.out" "${TEST_TMP}/t3.log"; do
    if [ -f "${file}" ] && grep -Fq -- "${secret}" "${file}"; then
      fail "secret leaked into ${file}"
    fi
  done
}

test_disabled_does_not_start_tailscale_and_keeps_t3_launch() {
  reset_tailscale_test
  startup_load_options

  run_tailscale_start

  assert_no_file "${TEST_TMP}/tailscaled.log"
  assert_no_file "${TEST_TMP}/tailscale.log"
  [ ! -e "${TAILSCALE_STATE_DIR}" ] || fail "state directory created while disabled"
  [ ! -e "$(dirname "${TAILSCALE_SOCKET}")" ] || fail "socket directory created while disabled"
  assert_contains "$(cat "${TEST_TMP}/log.info")" "Tailscale disabled"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_eq "$(cat "${TEST_TMP}/t3.log")" \
    "t3 --mode web --host 0.0.0.0 --port 4096 --base-dir ${T3_HOME} --no-browser --auto-bootstrap-project-from-cwd ${TEST_TMP}/workspace"
}

test_disabled_serve_clears_stale_https_root_route_as_dev() {
  reset_tailscale_test
  local secret="tskey-auth-CLEANUP"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_serve]="false"
  startup_load_options

  run_tailscale_start
  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname t3-vibecoding"
  wait_for_log "${TEST_TMP}/log.debug" "Tailscale HTTPS root route cleared"

  assert_eq "$(tailscale_serve_lines)" \
    "tailscale serve --https=443 --set-path=/ off"
  assert_contains "$(cat "${TEST_TMP}/s6-setuidgid.log")" \
    "s6-setuidgid dev timeout ${TAILSCALE_SERVE_CLEANUP_TIMEOUT_SECONDS} tailscale serve --https=443 --set-path=/ off"
  if grep -Eq 'Clearing stale Tailscale HTTPS root route|Tailscale HTTPS root route cleared' \
    "${TEST_TMP}/log.info" 2>/dev/null; then
    fail "routine cleanup logged at info level"
  fi

  case "$(cat "${TEST_TMP}/tailscale.log")" in
    *"serve reset"*) fail "global Serve reset invoked" ;;
    *funnel*) fail "Funnel invoked" ;;
  esac

  # T3 Code still starts unchanged, without --tailscale-serve, after cleanup.
  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_eq "$(cat "${TEST_TMP}/t3.log")" \
    "t3 --mode web --host 0.0.0.0 --port ${T3_PORT} --base-dir ${T3_HOME} --no-browser --auto-bootstrap-project-from-cwd ${TEST_TMP}/workspace"
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_enabled_serve_leaves_the_route_to_t3() {
  reset_tailscale_test
  local secret="tskey-auth-SERVE-OWNER"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_serve]="true"
  startup_load_options

  run_tailscale_start
  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname t3-vibecoding"

  assert_eq "$(tailscale_serve_lines)" ""
  for log_file in "${TEST_TMP}/log.info" "${TEST_TMP}/log.debug"; do
    if [ -f "${log_file}" ] && \
      grep -Fq "Clearing stale Tailscale HTTPS root route" "${log_file}"; then
      fail "cleanup ran while serve is effective"
    fi
  done

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "--tailscale-serve"
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_serve_without_auth_key_invokes_no_tailscale_cli() {
  reset_tailscale_test
  CONFIG_VALUES[tailscale_serve]="true"
  startup_load_options

  run_tailscale_start

  assert_no_file "${TEST_TMP}/tailscaled.log"
  assert_no_file "${TEST_TMP}/tailscale.log"
  [ ! -e "${TAILSCALE_STATE_DIR}" ] || fail "state directory created without an auth key"
  [ ! -e "$(dirname "${TAILSCALE_SOCKET}")" ] || fail "socket directory created without an auth key"
  assert_contains "$(cat "${TEST_TMP}/log.info")" "Tailscale disabled"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_eq "$(cat "${TEST_TMP}/t3.log")" \
    "t3 --mode web --host 0.0.0.0 --port ${T3_PORT} --base-dir ${T3_HOME} --no-browser --auto-bootstrap-project-from-cwd ${TEST_TMP}/workspace"
  assert_contains "$(cat "${TEST_TMP}/log.info")" "Tailscale HTTPS ignored"
}

test_serve_cleanup_failure_warns_and_t3_starts() {
  reset_tailscale_test
  local secret="tskey-auth-CLEANUP-FAIL"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_serve]="false"
  export STUB_TAILSCALE_SERVE_EXIT=1
  startup_load_options

  run_tailscale_start
  wait_for_log "${TEST_TMP}/tailscale.out" \
    "Tailscale HTTPS route cleanup failed (exit 1)"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "t3 --mode web"
  case "$(cat "${TEST_TMP}/t3.log")" in
    *"--tailscale-serve"*) fail "tailscale serve passed after a cleanup failure" ;;
  esac
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_serve_cleanup_timeout_warns_and_t3_starts() {
  reset_tailscale_test
  local secret="tskey-auth-CLEANUP-TIMEOUT"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_serve]="false"
  export STUB_TAILSCALE_SERVE_SLEEP=5
  TAILSCALE_SERVE_CLEANUP_TIMEOUT_SECONDS=0.2
  startup_load_options

  local start="${SECONDS}"
  run_tailscale_start
  [ $((SECONDS - start)) -lt 3 ] || fail "tailscale_start blocked on the Serve cleanup"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "t3 --mode web"

  wait_for_log "${TEST_TMP}/tailscale.out" \
    "Tailscale HTTPS route cleanup timed out"
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_auth_key_starts_userspace_daemon_and_ssh_up() {
  reset_tailscale_test
  local secret="tskey-auth-SECRET-123"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  startup_load_options

  run_tailscale_start
  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname t3-vibecoding"

  local daemon
  daemon="$(cat "${TEST_TMP}/tailscaled.log")"
  assert_contains "${daemon}" "--tun=userspace-networking"
  assert_contains "${daemon}" "--state=${TAILSCALE_STATE_FILE}"
  assert_contains "${daemon}" "--socket=${TAILSCALE_SOCKET}"
  assert_contains "$(cat "${TEST_TMP}/s6-setuidgid.log")" "s6-setuidgid dev tailscaled"

  [ -d "${TAILSCALE_STATE_DIR}" ] || fail "state directory not created"
  [ -d "$(dirname "${TAILSCALE_SOCKET}")" ] || fail "socket directory not created"
  assert_file "${TAILSCALE_AUTH_KEY_FILE}"
  assert_mode "${TAILSCALE_AUTH_KEY_FILE}" 600
  assert_eq "$(cat "${TAILSCALE_AUTH_KEY_FILE}")" "${secret}"

  assert_contains "$(cat "${TEST_TMP}/tailscale.log")" "tailscale status --json"
  assert_eq "$(last_tailscale_up)" \
    "$(expected_up t3-vibecoding "${AUTH_KEY_ARG}")"
  assert_contains "$(cat "${TEST_TMP}/s6-setuidgid.log")" \
    "s6-setuidgid dev timeout ${TAILSCALE_UP_TIMEOUT_SECONDS} tailscale up"

  local info
  info="$(cat "${TEST_TMP}/log.info")"
  assert_contains "${info}" "Tailscale enabled"
  assert_contains "${info}" "Starting Tailscale daemon"

  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_custom_hostname_and_persisted_state_skip_auth_key() {
  reset_tailscale_test
  local secret="tskey-auth-ONCE-456"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_hostname]="my-vibecoding"
  startup_load_options

  run_tailscale_start
  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname my-vibecoding"
  stop_test_tailscaled

  assert_eq "$(last_tailscale_up)" \
    "$(expected_up my-vibecoding "${AUTH_KEY_ARG}")"
  assert_file "${TAILSCALE_STATE_FILE}"

  # A second start sees a Running node and reuses the persisted registration;
  # the consumed one-off key must not be supplied again.
  export STUB_TAILSCALE_BACKEND_STATE="Running"
  rm -f "${TEST_TMP}/tailscaled.log" "${TEST_TMP}/tailscale.log" \
    "${TEST_TMP}/s6-setuidgid.log"
  rm -rf "$(dirname "${TAILSCALE_SOCKET}")"

  run_tailscale_start
  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale status --json"
  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale up --ssh --hostname=my-vibecoding"

  assert_eq "$(last_tailscale_up)" "$(expected_up my-vibecoding)"
  assert_file "${TAILSCALE_AUTH_KEY_FILE}"
  assert_mode "${TAILSCALE_AUTH_KEY_FILE}" 600
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_existing_state_with_needs_login_passes_auth_key_without_force_reauth() {
  reset_tailscale_test
  local secret="tskey-auth-NEEDSLOGIN"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  # A state file can exist after a failed first authentication; it must not
  # suppress the configured key on the next start.
  mkdir -p "${TAILSCALE_STATE_DIR}"
  printf 'unauthenticated-state\n' > "${TAILSCALE_STATE_FILE}"
  export STUB_TAILSCALE_BACKEND_STATE="NeedsLogin"
  startup_load_options

  run_tailscale_start
  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname t3-vibecoding"

  assert_contains "$(cat "${TEST_TMP}/tailscale.log")" "tailscale status --json"
  assert_eq "$(last_tailscale_up)" \
    "$(expected_up t3-vibecoding "${AUTH_KEY_ARG}")"
  case "$(last_tailscale_up)" in
    *"--force-reauth"*) fail "force-reauth used without force_reauth enabled" ;;
  esac
  assert_mode "${TAILSCALE_AUTH_KEY_FILE}" 600
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_status_probe_failure_falls_back_to_auth_key() {
  reset_tailscale_test
  local secret="tskey-auth-STATUSFAIL"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  mkdir -p "${TAILSCALE_STATE_DIR}"
  printf 'persisted-state\n' > "${TAILSCALE_STATE_FILE}"
  export STUB_TAILSCALE_STATUS_EXIT=1
  startup_load_options

  run_tailscale_start
  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname t3-vibecoding"

  assert_eq "$(last_tailscale_up)" \
    "$(expected_up t3-vibecoding "${AUTH_KEY_ARG}")"
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_force_reauth_reauthenticates_with_configured_key() {
  reset_tailscale_test
  local secret="tskey-auth-ROTATED-789"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_force_reauth]="true"
  # Even a node that reports Running must re-authenticate when requested.
  export STUB_TAILSCALE_BACKEND_STATE="Running"
  startup_load_options

  # A persisted (but expired) node registration must not stop the recovery.
  mkdir -p "${TAILSCALE_STATE_DIR}"
  printf 'expired-state\n' > "${TAILSCALE_STATE_FILE}"

  run_tailscale_start
  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname t3-vibecoding"

  assert_eq "$(last_tailscale_up)" \
    "$(expected_up t3-vibecoding "--force-reauth" "${AUTH_KEY_ARG}")"

  assert_eq "$(cat "${TAILSCALE_AUTH_KEY_FILE}")" "${secret}"
  assert_mode "${TAILSCALE_AUTH_KEY_FILE}" 600
  wait_for_log "${TEST_TMP}/log.info" "force re-authentication"

  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_force_reauth_on_fresh_state_passes_force_reauth() {
  reset_tailscale_test
  local secret="tskey-auth-FRESH-012"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_force_reauth]="true"
  startup_load_options

  run_tailscale_start
  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname t3-vibecoding"

  assert_eq "$(last_tailscale_up)" \
    "$(expected_up t3-vibecoding "--force-reauth" "${AUTH_KEY_ARG}")"
  assert_mode "${TAILSCALE_AUTH_KEY_FILE}" 600
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_force_reauth_alone_does_not_start_tailscale() {
  reset_tailscale_test
  CONFIG_VALUES[tailscale_force_reauth]="true"
  startup_load_options

  run_tailscale_start

  assert_no_file "${TEST_TMP}/tailscaled.log"
  assert_no_file "${TEST_TMP}/tailscale.log"
  [ ! -e "${TAILSCALE_STATE_DIR}" ] || fail "state directory created while disabled"
  assert_contains "$(cat "${TEST_TMP}/log.info")" "Tailscale disabled"
}

test_daemon_exit_before_socket_still_attempts_serve_cleanup() {
  reset_tailscale_test
  local secret="tskey-auth-DAEMON-EXIT-CLEANUP"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_serve]="false"
  export STUB_TAILSCALED_NO_SOCKET=1
  export STUB_TAILSCALED_EXIT=1
  export STUB_TAILSCALE_SERVE_EXIT=1
  startup_load_options

  local start="${SECONDS}"
  run_tailscale_start
  [ $((SECONDS - start)) -lt 3 ] || fail "tailscale_start blocked on the daemon failure cleanup"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_eq "$(cat "${TEST_TMP}/t3.log")" \
    "t3 --mode web --host 0.0.0.0 --port ${T3_PORT} --base-dir ${T3_HOME} --no-browser --auto-bootstrap-project-from-cwd ${TEST_TMP}/workspace"

  wait_for_log "${TEST_TMP}/tailscale.out" "Tailscale daemon exited before opening"
  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale serve --https=443 --set-path=/ off"
  wait_for_log "${TEST_TMP}/tailscale.out" "Tailscale HTTPS route cleanup failed (exit 1)"
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_daemon_failure_warns_and_t3_still_starts() {
  reset_tailscale_test
  local secret="tskey-auth-FAIL"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  export STUB_TAILSCALED_NO_SOCKET=1
  export STUB_TAILSCALED_EXIT=1
  startup_load_options

  run_tailscale_start

  wait_for_log "${TEST_TMP}/tailscale.out" "Tailscale daemon exited before opening"
  assert_contains "$(cat "${TEST_TMP}/tailscale.out")" "continuing without Tailscale"
  # No `tailscale status` or `up` runs without a daemon, but the configured
  # stale-route cleanup is still attempted in the background.
  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale serve --https=443 --set-path=/ off"
  assert_eq "$(cat "${TEST_TMP}/tailscale.log")" \
    "tailscale serve --https=443 --set-path=/ off"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "t3 --mode web"
  assert_no_secret_in_logs "${secret}"
}

test_up_failure_warns_and_t3_still_starts() {
  reset_tailscale_test
  local secret="tskey-auth-UPFAIL"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  export STUB_TAILSCALE_UP_EXIT=1
  startup_load_options

  run_tailscale_start

  wait_for_log "${TEST_TMP}/tailscale.out" "Tailscale up failed (exit 1)"
  assert_contains "$(cat "${TEST_TMP}/tailscale.out")" "continuing without Tailscale"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "t3 --mode web"
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_up_timeout_warns_and_continues() {
  reset_tailscale_test
  local secret="tskey-auth-TIMEOUT"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  export STUB_TAILSCALE_UP_SLEEP=5
  TAILSCALE_UP_TIMEOUT_SECONDS=0.2
  startup_load_options

  local start="${SECONDS}"
  run_tailscale_start
  [ $((SECONDS - start)) -lt 3 ] || fail "tailscale_start blocked on tailscale up"

  wait_for_log "${TEST_TMP}/tailscale.out" "Tailscale up timed out"
  assert_contains "$(cat "${TEST_TMP}/tailscale.out")" "continuing without Tailscale"
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_hanging_daemon_does_not_block_t3_launch() {
  reset_tailscale_test
  local secret="tskey-auth-HANGDAEMON"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  export STUB_TAILSCALED_NO_SOCKET=1
  export STUB_TAILSCALED_SLEEP=30
  TAILSCALE_SOCKET_WAIT_SECONDS=1
  startup_load_options

  local start="${SECONDS}"
  run_tailscale_start
  [ $((SECONDS - start)) -lt 3 ] || fail "tailscale_start waited for the daemon socket too long"

  wait_for_log "${TEST_TMP}/tailscale.out" "did not open"
  assert_contains "$(cat "${TEST_TMP}/tailscale.out")" "waiting in the background"
  # The daemon never opened the socket, so bring-up has not run.
  assert_no_file "${TEST_TMP}/tailscale.log"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "t3 --mode web"
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_slow_daemon_socket_is_brought_up_in_background() {
  reset_tailscale_test
  local secret="tskey-auth-SLOW-SOCKET"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  export STUB_TAILSCALED_SOCKET_DELAY=0.2
  TAILSCALE_SOCKET_WAIT_SECONDS=0
  startup_load_options

  local start="${SECONDS}"
  run_tailscale_start
  [ $((SECONDS - start)) -lt 2 ] || fail "tailscale_start waited for a slow daemon socket"

  wait_for_log "${TEST_TMP}/tailscale.out" "did not open"
  assert_contains "$(cat "${TEST_TMP}/tailscale.out")" "waiting in the background"

  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname t3-vibecoding"
  assert_eq "$(last_tailscale_up)" \
    "$(expected_up t3-vibecoding "${AUTH_KEY_ARG}")"
  assert_no_secret_in_logs "${secret}"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "t3 --mode web"
  stop_test_tailscaled
}

test_hanging_up_does_not_block_t3_launch() {
  reset_tailscale_test
  local secret="tskey-auth-HANGUP"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  export STUB_TAILSCALE_UP_SLEEP=30
  TAILSCALE_UP_TIMEOUT_SECONDS=0.3
  startup_load_options

  local start="${SECONDS}"
  run_tailscale_start
  [ $((SECONDS - start)) -lt 3 ] || fail "tailscale_start blocked on tailscale up"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "t3 --mode web"

  wait_for_log "${TEST_TMP}/tailscale.out" "Tailscale up timed out"
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_daemon_exit_after_up_is_logged() {
  reset_tailscale_test
  local secret="tskey-auth-EXITLATER"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  export STUB_TAILSCALED_EXIT_AFTER_SOCKET=0.2
  startup_load_options

  run_tailscale_start

  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname t3-vibecoding"
  wait_for_log "${TEST_TMP}/tailscale.out" "Tailscale daemon exited"
  assert_contains "$(cat "${TEST_TMP}/tailscale.out")" "restart"
  assert_no_secret_in_logs "${secret}"
}

run_test test_disabled_does_not_start_tailscale_and_keeps_t3_launch
run_test test_disabled_serve_clears_stale_https_root_route_as_dev
run_test test_enabled_serve_leaves_the_route_to_t3
run_test test_serve_without_auth_key_invokes_no_tailscale_cli
run_test test_serve_cleanup_failure_warns_and_t3_starts
run_test test_serve_cleanup_timeout_warns_and_t3_starts
run_test test_auth_key_starts_userspace_daemon_and_ssh_up
run_test test_custom_hostname_and_persisted_state_skip_auth_key
run_test test_existing_state_with_needs_login_passes_auth_key_without_force_reauth
run_test test_status_probe_failure_falls_back_to_auth_key
run_test test_force_reauth_reauthenticates_with_configured_key
run_test test_force_reauth_on_fresh_state_passes_force_reauth
run_test test_force_reauth_alone_does_not_start_tailscale
run_test test_daemon_exit_before_socket_still_attempts_serve_cleanup
run_test test_daemon_failure_warns_and_t3_still_starts
run_test test_up_failure_warns_and_t3_still_starts
run_test test_up_timeout_warns_and_continues
run_test test_hanging_daemon_does_not_block_t3_launch
run_test test_slow_daemon_socket_is_brought_up_in_background
run_test test_hanging_up_does_not_block_t3_launch
run_test test_daemon_exit_after_up_is_logged

finish_tests
