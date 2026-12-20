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

# shellcheck source=/dev/null
source "${ROOT}/t3_vibecoding/lib/tailscale.sh"

# tailscaled stub: records its argv and pid, persists a state file, opens the
# socket path it was given, then stays alive (like a real daemon) unless told
# to exit. STUB_TAILSCALED_EXIT_AFTER_SOCKET makes it exit later, after the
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

# tailscale stub: records its argv and simulates up success, failure or hang.
cat > "${STUB_DIR}/tailscale" <<EOF
#!/usr/bin/env bash
printf 'tailscale %s\n' "\$*" >> "${TEST_TMP}/tailscale.log"
if [ "\${1:-}" = "up" ] && [ "\${STUB_TAILSCALE_UP_SLEEP:-0}" != "0" ]; then
  exec sleep "\${STUB_TAILSCALE_UP_SLEEP}"
fi
exit "\${STUB_TAILSCALE_UP_EXIT:-0}"
EOF

chmod +x "${STUB_DIR}/tailscaled" "${STUB_DIR}/tailscale"

# Kill a daemon stub left alive by a test. The background monitor notices the
# exit and logs it, which is exactly what the production monitor does.
stop_test_tailscaled() {
  local pid_file="${TEST_TMP}/tailscaled.pid" pid deadline

  [ -f "${pid_file}" ] || return 0
  pid="$(cat "${pid_file}")"
  rm -f "${pid_file}"
  if kill -0 "${pid}" 2>/dev/null; then
    kill "${pid}" 2>/dev/null || true
    deadline=$((SECONDS + 2))
    while kill -0 "${pid}" 2>/dev/null && [ "${SECONDS}" -lt "${deadline}" ]; do
      sleep 0.02
    done
  fi
  return 0
}

reset_tailscale_test() {
  stop_test_tailscaled
  rm -rf "${TAILSCALE_STATE_DIR}" "$(dirname "${TAILSCALE_SOCKET}")"
  rm -f "${TEST_TMP}/tailscaled.log" "${TEST_TMP}/tailscale.log" \
    "${TEST_TMP}/t3.log" "${TEST_TMP}/log.info" \
    "${TEST_TMP}/s6-setuidgid.log" "${TEST_TMP}/tailscale.stderr" \
    "${TEST_TMP}/tailscale.out"
  unset 'CONFIG_VALUES[tailscale_auth_key]' 'CONFIG_VALUES[tailscale_hostname]' \
    'CONFIG_VALUES[tailscale_force_reauth]' \
    STUB_TAILSCALED_NO_SOCKET STUB_TAILSCALED_NO_STATE STUB_TAILSCALED_EXIT \
    STUB_TAILSCALED_SLEEP STUB_TAILSCALED_EXIT_AFTER_SOCKET \
    STUB_TAILSCALE_UP_EXIT STUB_TAILSCALE_UP_SLEEP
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
  TAILSCALE_UP_TIMEOUT_SECONDS=5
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

test_auth_key_starts_userspace_daemon_and_ssh_up() {
  reset_tailscale_test
  local secret="tskey-auth-SECRET-123"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  startup_load_options

  run_tailscale_start
  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale up --ssh"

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

  local cli
  cli="$(cat "${TEST_TMP}/tailscale.log")"
  assert_contains "${cli}" \
    "tailscale up --ssh --hostname=t3-vibecoding --accept-dns=false --auth-key=file:${TAILSCALE_AUTH_KEY_FILE}"
  assert_contains "$(cat "${TEST_TMP}/s6-setuidgid.log")" \
    "s6-setuidgid dev timeout ${TAILSCALE_UP_TIMEOUT_SECONDS} tailscale up"

  wait_for_log "${TEST_TMP}/log.info" "Tailscale up: hostname t3-vibecoding"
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
  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale up --ssh --hostname=my-vibecoding"
  stop_test_tailscaled

  local first_cli
  first_cli="$(cat "${TEST_TMP}/tailscale.log")"
  assert_contains "${first_cli}" "--auth-key=file:${TAILSCALE_AUTH_KEY_FILE}"
  assert_file "${TAILSCALE_STATE_FILE}"

  # A second start reuses the persisted node registration and must not
  # re-supply the consumed one-off auth key.
  rm -f "${TEST_TMP}/tailscaled.log" "${TEST_TMP}/tailscale.log" \
    "${TEST_TMP}/s6-setuidgid.log"
  rm -rf "$(dirname "${TAILSCALE_SOCKET}")"

  run_tailscale_start
  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale up --ssh --hostname=my-vibecoding"

  local second_cli
  second_cli="$(cat "${TEST_TMP}/tailscale.log")"
  assert_contains "${second_cli}" \
    "tailscale up --ssh --hostname=my-vibecoding --accept-dns=false"
  case "${second_cli}" in
    *"--auth-key"*) fail "auth key re-supplied despite persisted state" ;;
    *"--force-reauth"*) fail "re-authentication requested on a normal restart" ;;
  esac
  assert_file "${TAILSCALE_AUTH_KEY_FILE}"
  assert_mode "${TAILSCALE_AUTH_KEY_FILE}" 600
  assert_no_secret_in_logs "${secret}"
  stop_test_tailscaled
}

test_force_reauth_reauthenticates_with_configured_key() {
  reset_tailscale_test
  local secret="tskey-auth-ROTATED-789"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_force_reauth]="true"
  startup_load_options

  # A persisted (but expired) node registration must not stop the recovery.
  mkdir -p "${TAILSCALE_STATE_DIR}"
  printf 'expired-state\n' > "${TAILSCALE_STATE_FILE}"

  run_tailscale_start
  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale up --ssh"

  local cli
  cli="$(cat "${TEST_TMP}/tailscale.log")"
  assert_eq "${cli}" \
    "tailscale up --ssh --hostname=t3-vibecoding --accept-dns=false --force-reauth --auth-key=file:${TAILSCALE_AUTH_KEY_FILE}"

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
  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale up --ssh"

  assert_eq "$(cat "${TEST_TMP}/tailscale.log")" \
    "tailscale up --ssh --hostname=t3-vibecoding --accept-dns=false --force-reauth --auth-key=file:${TAILSCALE_AUTH_KEY_FILE}"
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
  assert_no_file "${TEST_TMP}/tailscale.log"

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
  assert_contains "$(cat "${TEST_TMP}/tailscale.out")" "continuing without Tailscale"
  # The daemon never became ready, so bring-up is skipped rather than left
  # hanging on a missing socket.
  assert_no_file "${TEST_TMP}/tailscale.log"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "t3 --mode web"
  assert_no_secret_in_logs "${secret}"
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
run_test test_auth_key_starts_userspace_daemon_and_ssh_up
run_test test_custom_hostname_and_persisted_state_skip_auth_key
run_test test_force_reauth_reauthenticates_with_configured_key
run_test test_force_reauth_on_fresh_state_passes_force_reauth
run_test test_force_reauth_alone_does_not_start_tailscale
run_test test_daemon_failure_warns_and_t3_still_starts
run_test test_up_failure_warns_and_t3_still_starts
run_test test_up_timeout_warns_and_continues
run_test test_hanging_daemon_does_not_block_t3_launch
run_test test_hanging_up_does_not_block_t3_launch
run_test test_daemon_exit_after_up_is_logged

finish_tests
