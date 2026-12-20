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
export TAILSCALE_UP_TIMEOUT_SECONDS=5

# shellcheck source=/dev/null
source "${ROOT}/t3_vibecoding/lib/tailscale.sh"

# tailscaled stub: records its argv, persists a state file, and opens the
# socket path it was given so the module's readiness wait succeeds.
cat > "${STUB_DIR}/tailscaled" <<EOF
#!/usr/bin/env bash
printf 'tailscaled %s\n' "\$*" >> "${TEST_TMP}/tailscaled.log"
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
exit "\${STUB_TAILSCALED_EXIT:-0}"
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

reset_tailscale_test() {
  rm -rf "${TAILSCALE_STATE_DIR}" "$(dirname "${TAILSCALE_SOCKET}")"
  rm -f "${TEST_TMP}/tailscaled.log" "${TEST_TMP}/tailscale.log" \
    "${TEST_TMP}/t3.log" "${TEST_TMP}/log.info" \
    "${TEST_TMP}/s6-setuidgid.log" "${TEST_TMP}/tailscale.stderr"
  unset 'CONFIG_VALUES[tailscale_auth_key]' 'CONFIG_VALUES[tailscale_hostname]' \
    'CONFIG_VALUES[tailscale_force_reauth]' \
    STUB_TAILSCALED_NO_SOCKET STUB_TAILSCALED_NO_STATE STUB_TAILSCALED_EXIT \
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
  TAILSCALE_UP_TIMEOUT_SECONDS=5
}

assert_no_secret_in_logs() {
  local secret="$1" file
  for file in "${TEST_TMP}/log.info" "${TEST_TMP}/tailscale.log" \
    "${TEST_TMP}/tailscaled.log" "${TEST_TMP}/tailscale.stderr" \
    "${TEST_TMP}/t3.log"; do
    if [ -f "${file}" ] && grep -Fq -- "${secret}" "${file}"; then
      fail "secret leaked into ${file}"
    fi
  done
}

test_disabled_does_not_start_tailscale_and_keeps_t3_launch() {
  reset_tailscale_test
  startup_load_options

  tailscale_start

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

  tailscale_start 2>"${TEST_TMP}/tailscale.stderr"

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

  local info
  info="$(cat "${TEST_TMP}/log.info")"
  assert_contains "${info}" "Tailscale enabled"
  assert_contains "${info}" "Starting Tailscale daemon"
  assert_contains "${info}" "Tailscale up"

  assert_no_secret_in_logs "${secret}"
}

test_custom_hostname_and_persisted_state_skip_auth_key() {
  reset_tailscale_test
  local secret="tskey-auth-ONCE-456"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_hostname]="my-vibecoding"
  startup_load_options

  tailscale_start 2>"${TEST_TMP}/tailscale.stderr"

  local first_cli
  first_cli="$(cat "${TEST_TMP}/tailscale.log")"
  assert_contains "${first_cli}" "--hostname=my-vibecoding"
  assert_contains "${first_cli}" "--auth-key=file:${TAILSCALE_AUTH_KEY_FILE}"
  assert_file "${TAILSCALE_STATE_FILE}"

  # A second start reuses the persisted node registration and must not
  # re-supply the consumed one-off auth key.
  rm -f "${TEST_TMP}/tailscaled.log" "${TEST_TMP}/tailscale.log" \
    "${TEST_TMP}/s6-setuidgid.log"
  rm -rf "$(dirname "${TAILSCALE_SOCKET}")"

  tailscale_start 2>"${TEST_TMP}/tailscale.stderr"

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

  tailscale_start 2>"${TEST_TMP}/tailscale.stderr"

  local cli
  cli="$(cat "${TEST_TMP}/tailscale.log")"
  assert_eq "${cli}" \
    "tailscale up --ssh --hostname=t3-vibecoding --accept-dns=false --force-reauth --auth-key=file:${TAILSCALE_AUTH_KEY_FILE}"

  assert_eq "$(cat "${TAILSCALE_AUTH_KEY_FILE}")" "${secret}"
  assert_mode "${TAILSCALE_AUTH_KEY_FILE}" 600
  assert_contains "$(cat "${TEST_TMP}/log.info")" "force re-authentication"

  assert_no_secret_in_logs "${secret}"
}

test_force_reauth_on_fresh_state_passes_force_reauth() {
  reset_tailscale_test
  local secret="tskey-auth-FRESH-012"
  CONFIG_VALUES[tailscale_auth_key]="${secret}"
  CONFIG_VALUES[tailscale_force_reauth]="true"
  startup_load_options

  tailscale_start 2>"${TEST_TMP}/tailscale.stderr"

  assert_eq "$(cat "${TEST_TMP}/tailscale.log")" \
    "tailscale up --ssh --hostname=t3-vibecoding --accept-dns=false --force-reauth --auth-key=file:${TAILSCALE_AUTH_KEY_FILE}"
  assert_mode "${TAILSCALE_AUTH_KEY_FILE}" 600
  assert_no_secret_in_logs "${secret}"
}

test_force_reauth_alone_does_not_start_tailscale() {
  reset_tailscale_test
  CONFIG_VALUES[tailscale_force_reauth]="true"
  startup_load_options

  tailscale_start 2>"${TEST_TMP}/tailscale.stderr"

  assert_no_file "${TEST_TMP}/tailscaled.log"
  assert_no_file "${TEST_TMP}/tailscale.log"
  [ ! -e "${TAILSCALE_STATE_DIR}" ] || fail "state directory created while disabled"
  assert_contains "$(cat "${TEST_TMP}/log.info")" "Tailscale disabled"
}

test_daemon_failure_warns_and_t3_still_starts() {
  reset_tailscale_test
  CONFIG_VALUES[tailscale_auth_key]="tskey-auth-FAIL"
  export STUB_TAILSCALED_NO_SOCKET=1
  export STUB_TAILSCALED_EXIT=1
  startup_load_options

  local output status=0
  output="$(tailscale_start 2>&1)" || status=$?

  assert_eq "${status}" 0
  assert_contains "${output}" "Tailscale daemon exited before opening"
  assert_contains "${output}" "continuing without Tailscale"
  assert_no_file "${TEST_TMP}/tailscale.log"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "t3 --mode web"
}

test_up_failure_warns_and_t3_still_starts() {
  reset_tailscale_test
  CONFIG_VALUES[tailscale_auth_key]="tskey-auth-UPFAIL"
  export STUB_TAILSCALE_UP_EXIT=1
  startup_load_options

  local output status=0
  output="$(tailscale_start 2>&1)" || status=$?

  assert_eq "${status}" 0
  assert_contains "${output}" "Tailscale up failed (exit 1)"
  assert_contains "${output}" "continuing without Tailscale"

  ( startup_exec_t3 ) >/dev/null 2>&1
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "t3 --mode web"
}

test_up_timeout_warns_and_continues() {
  reset_tailscale_test
  CONFIG_VALUES[tailscale_auth_key]="tskey-auth-TIMEOUT"
  export STUB_TAILSCALE_UP_SLEEP=5
  TAILSCALE_UP_TIMEOUT_SECONDS=0.2
  startup_load_options

  local output status=0 start="${SECONDS}"
  output="$(tailscale_start 2>&1)" || status=$?

  assert_eq "${status}" 0
  [ $((SECONDS - start)) -lt 3 ] || fail "tailscale up blocked past its timeout"
  assert_contains "${output}" "Tailscale up timed out"
  assert_contains "${output}" "continuing without Tailscale"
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

finish_tests
