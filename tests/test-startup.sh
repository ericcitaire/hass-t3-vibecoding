#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2154 # test fixtures and globals from sourced helpers
set -euo pipefail

# shellcheck source=/dev/null
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
# shellcheck source=/dev/null
source "${ROOT}/t3_vibecoding/lib/startup.sh"
reset_test_paths

test_load_options() {
  CONFIG_VALUES[workspace]="/share/project"
  CONFIG_VALUES[lan_access]="false"
  CONFIG_VALUES[git_name]="Dev"
  CONFIG_VALUES[git_email]="dev@example.com"
  CONFIG_VALUES[github_token]="token"
  CONFIG_VALUES[opencode_config_json]='{"a":1}'
  CONFIG_VALUES[opencode_auth_json]='{"b":2}'
  CONFIG_VALUES[t3_settings_json]='{"c":3}'
  CONFIG_VALUES[tailscale_auth_key]="tskey-auth-test"
  CONFIG_VALUES[tailscale_hostname]="my-addon"
  CONFIG_VALUES[tailscale_force_reauth]="true"

  startup_load_options

  assert_eq "${STARTUP_OPTIONS[workspace]}" "/share/project"
  assert_eq "${STARTUP_OPTIONS[lan_access]}" "false"
  assert_eq "${STARTUP_OPTIONS[git_name]}" "Dev"
  assert_eq "${STARTUP_OPTIONS[git_email]}" "dev@example.com"
  assert_eq "${STARTUP_OPTIONS[github_token]}" "token"
  assert_eq "${STARTUP_OPTIONS[opencode_config_json]}" '{"a":1}'
  assert_eq "${STARTUP_OPTIONS[opencode_auth_json]}" '{"b":2}'
  assert_eq "${STARTUP_OPTIONS[t3_settings_json]}" '{"c":3}'
  assert_eq "${STARTUP_OPTIONS[tailscale_auth_key]}" "tskey-auth-test"
  assert_eq "${STARTUP_OPTIONS[tailscale_hostname]}" "my-addon"
  assert_eq "${STARTUP_OPTIONS[tailscale_force_reauth]}" "true"
}

test_tailscale_force_reauth_defaults_off_and_fails_closed() {
  unset 'CONFIG_VALUES[tailscale_force_reauth]'
  startup_load_options
  assert_eq "${STARTUP_OPTIONS[tailscale_force_reauth]}" "false"
  if startup_tailscale_force_reauth_enabled; then
    fail "force reauth enabled when option is absent"
  fi

  for value in "" "null" "false" "yes-please"; do
    CONFIG_VALUES[tailscale_force_reauth]="${value}"
    startup_load_options
    assert_eq "${STARTUP_OPTIONS[tailscale_force_reauth]}" "false"
    if startup_tailscale_force_reauth_enabled; then
      fail "force reauth enabled for value [${value}]"
    fi
  done

  CONFIG_VALUES[tailscale_force_reauth]="true"
  startup_load_options
  assert_eq "${STARTUP_OPTIONS[tailscale_force_reauth]}" "true"
  startup_tailscale_force_reauth_enabled || fail "force reauth not enabled for true"
  unset 'CONFIG_VALUES[tailscale_force_reauth]'
}

test_tailscale_serve_adds_flag_only_when_enabled_and_configured() {
  local invocation lan
  for lan in true false; do
    CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
    CONFIG_VALUES[lan_access]="${lan}"
    CONFIG_VALUES[tailscale_auth_key]="tskey-auth-test"
    CONFIG_VALUES[tailscale_serve]="true"
    rm -f "${TEST_TMP}/t3.log" "${TEST_TMP}/log.info"

    startup_load_options
    ( startup_exec_t3 ) >/dev/null 2>&1

    invocation="$(cat "${TEST_TMP}/t3.log")"
    assert_contains "${invocation}" "--tailscale-serve"
    if [ "${lan}" = "true" ]; then
      assert_contains "${invocation}" "--host 0.0.0.0"
    else
      assert_contains "${invocation}" "--host 127.0.0.1"
    fi
    assert_contains "$(cat "${TEST_TMP}/log.info")" "Tailscale HTTPS enabled"

    case "${invocation}" in
      *"--tailscale-serve-port"*) fail "tailscale serve port option was passed" ;;
      *"--tunnel"* | *funnel*) fail "Funnel flag was passed to t3" ;;
    esac
  done
  unset 'CONFIG_VALUES[tailscale_serve]' 'CONFIG_VALUES[tailscale_auth_key]'
}

test_tailscale_serve_disabled_absent_null_or_malformed_keeps_launch() {
  local invocation value stderr
  for value in __unset__ "" "null" "false" "yes-please"; do
    CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
    CONFIG_VALUES[lan_access]="true"
    CONFIG_VALUES[tailscale_auth_key]="tskey-auth-test"
    if [ "${value}" = "__unset__" ]; then
      unset 'CONFIG_VALUES[tailscale_serve]'
    else
      CONFIG_VALUES[tailscale_serve]="${value}"
    fi
    rm -f "${TEST_TMP}/t3.log" "${TEST_TMP}/log.info" "${TEST_TMP}/warn.log"

    startup_load_options 2>"${TEST_TMP}/warn.log"
    ( startup_exec_t3 ) >/dev/null 2>&1

    invocation="$(cat "${TEST_TMP}/t3.log")"
    assert_eq "${invocation}" \
      "t3 --mode web --host 0.0.0.0 --port ${T3_PORT} --base-dir ${T3_HOME} --no-browser --auto-bootstrap-project-from-cwd ${TEST_TMP}/workspace"
    assert_contains "$(cat "${TEST_TMP}/log.info")" "Tailscale HTTPS disabled"
    stderr="$(cat "${TEST_TMP}/warn.log")"
    if [ "${value}" = "yes-please" ]; then
      assert_contains "${stderr}" "Invalid tailscale_serve value 'yes-please'"
      assert_contains "${stderr}" "Tailscale HTTPS"
    else
      assert_eq "${stderr}" ""
    fi
  done
  unset 'CONFIG_VALUES[tailscale_serve]' 'CONFIG_VALUES[tailscale_auth_key]'
}

test_tailscale_serve_true_without_auth_key_is_ignored() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[tailscale_serve]="true"
  unset 'CONFIG_VALUES[tailscale_auth_key]'
  rm -f "${TEST_TMP}/t3.log" "${TEST_TMP}/log.info"

  startup_load_options
  ( startup_exec_t3 ) >/dev/null 2>&1

  local invocation
  invocation="$(cat "${TEST_TMP}/t3.log")"
  assert_eq "${invocation}" \
    "t3 --mode web --host 0.0.0.0 --port ${T3_PORT} --base-dir ${T3_HOME} --no-browser --auto-bootstrap-project-from-cwd ${TEST_TMP}/workspace"
  local log
  log="$(cat "${TEST_TMP}/log.info")"
  assert_contains "${log}" "Tailscale HTTPS ignored"
  assert_contains "${log}" "no auth key"
  unset 'CONFIG_VALUES[tailscale_serve]'
}

test_prepare_home() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[git_name]="Dev"
  CONFIG_VALUES[git_email]="dev@example.com"
  rm -f "${TEST_TMP}/git.log"

  startup_load_options
  startup_prepare_home

  [ -d "${HOME_DIR}" ] || fail "home not created"
  [ -d "${T3_HOME}" ] || fail "t3 home not created"
  [ -d "${TEST_TMP}/workspace" ] || fail "workspace not created"
  assert_contains "$(cat "${TEST_TMP}/git.log")" "user.name Dev"
  assert_contains "$(cat "${TEST_TMP}/git.log")" "user.email dev@example.com"
  assert_contains "$(cat "${TEST_TMP}/git.log")" "safe.directory ${TEST_TMP}/workspace"
}

test_run_as_dev() {
  local output
  # shellcheck disable=SC2016 # $HOME must expand inside the child shell
  output="$(startup_run_as_dev sh -c 'printf "%s" "$HOME"')"
  assert_eq "${output}" "${HOME_DIR}"

  # T3 picks the integrated terminal's shell from $SHELL.
  # shellcheck disable=SC2016 # $SHELL must expand inside the child shell
  output="$(startup_run_as_dev sh -c 'printf "%s" "$SHELL"')"
  assert_eq "${output}" "/bin/bash"
}

test_log_versions_from_build_stamp() {
  printf '%s' '{"opencode":"1.2.3","t3":"4.5.6","claude":"7.8.9","codex":"0.4.5","copilot":"6.7.8","tailscale":"9.8.7","addon":"0.9.0"}' > "${VERSIONS_FILE}"
  rm -f "${TEST_TMP}/log.info"

  startup_log_versions

  local log
  log="$(cat "${TEST_TMP}/log.info")"
  assert_contains "${log}" "Bundled versions: opencode 1.2.3, t3 4.5.6"
  assert_contains "${log}" "Bundled agents: claude 7.8.9, codex 0.4.5, copilot 6.7.8"
  assert_contains "${log}" "Bundled tools: tailscale 9.8.7"
  case "${log}" in
    *"0.9.0"* | *"addon"*) fail "addon version logged as a bundled component" ;;
  esac
}

test_log_versions_missing_stamp_warns_and_uses_unknown() {
  rm -f "${VERSIONS_FILE}" "${TEST_TMP}/log.info" "${TEST_TMP}/warn.log"

  startup_log_versions 2>"${TEST_TMP}/warn.log"

  local log warning
  log="$(cat "${TEST_TMP}/log.info")"
  warning="$(cat "${TEST_TMP}/warn.log")"
  assert_contains "${warning}" "Version stamp missing: ${VERSIONS_FILE}"
  assert_contains "${log}" "Bundled versions: opencode unknown, t3 unknown"
  assert_contains "${log}" "Bundled agents: claude unknown, codex unknown, copilot unknown"
  assert_contains "${log}" "Bundled tools: tailscale unknown"
}

test_t3_host_follows_lan_access() {
  CONFIG_VALUES[lan_access]="true"
  startup_load_options
  assert_eq "$(startup_t3_host)" "0.0.0.0"

  CONFIG_VALUES[lan_access]="false"
  startup_load_options
  assert_eq "$(startup_t3_host)" "127.0.0.1"

  unset 'CONFIG_VALUES[lan_access]'
  startup_load_options
  assert_eq "$(startup_t3_host)" "0.0.0.0"

  CONFIG_VALUES[lan_access]="null"
  startup_load_options
  assert_eq "$(startup_t3_host)" "0.0.0.0"

  CONFIG_VALUES[lan_access]="unexpected"
  startup_load_options
  assert_eq "$(startup_t3_host)" "127.0.0.1"
}

test_t3_launch_invocation() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  rm -f "${TEST_TMP}/t3.log"
  startup_load_options

  ( startup_exec_t3 ) >/dev/null 2>&1

  local invocation
  invocation="$(cat "${TEST_TMP}/t3.log")"
  assert_contains "${invocation}" "t3 --mode web"
  assert_contains "${invocation}" "--host 0.0.0.0"
  assert_contains "${invocation}" "--port ${T3_PORT}"
  assert_contains "${invocation}" "--base-dir ${T3_HOME}"
  assert_contains "${invocation}" "--no-browser"
  assert_contains "${invocation}" "--auto-bootstrap-project-from-cwd"
  assert_contains "${invocation}" "${TEST_TMP}/workspace"

  # t3 >= 0.1.11 rejects --auto-bootstrap-project-from-cwd on `t3 serve`.
  case "${invocation}" in
    "t3 serve" | "t3 serve "*) fail "t3 serve rejects --auto-bootstrap-project-from-cwd" ;;
  esac
}

test_t3_launch_loopback_when_lan_disabled() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="false"
  rm -f "${TEST_TMP}/t3.log"
  startup_load_options

  ( startup_exec_t3 ) >/dev/null 2>&1

  local invocation
  invocation="$(cat "${TEST_TMP}/t3.log")"
  assert_contains "${invocation}" "--host 127.0.0.1"
  case "${invocation}" in
    *"--host 0.0.0.0"*) fail "LAN-disabled server still binds 0.0.0.0" ;;
  esac
}

test_watchdog_probe_runs_only_when_lan_disabled() {
  rm -f "${TEST_TMP}/socat.log"

  CONFIG_VALUES[lan_access]="true"
  startup_load_options
  startup_start_watchdog_probe
  wait
  assert_no_file "${TEST_TMP}/socat.log"

  CONFIG_VALUES[lan_access]="false"
  startup_load_options
  startup_start_watchdog_probe
  wait
  assert_file "${TEST_TMP}/socat.log"

  local invocation
  invocation="$(cat "${TEST_TMP}/socat.log")"
  assert_contains "${invocation}" "TCP-LISTEN:${T3_PORT},bind=172.30.33.3,reuseaddr,fork"
  assert_contains "${invocation}" "TCP-LISTEN:${T3_PORT},bind=10.1.0.192,reuseaddr,fork"
  assert_contains "${invocation}" "EXEC:/bin/true"
}

test_watchdog_probe_logs_when_socat_exits() {
  CONFIG_VALUES[lan_access]="false"
  startup_load_options

  local output
  export STUB_SOCAT_EXIT=1
  output="$(startup_watchdog_probe_listener 172.30.33.3 2>&1)"
  unset STUB_SOCAT_EXIT

  assert_contains "${output}" "Watchdog TCP probe on 172.30.33.3:${T3_PORT} stopped unexpectedly"
}

run_test test_load_options
run_test test_tailscale_force_reauth_defaults_off_and_fails_closed
run_test test_tailscale_serve_adds_flag_only_when_enabled_and_configured
run_test test_tailscale_serve_disabled_absent_null_or_malformed_keeps_launch
run_test test_tailscale_serve_true_without_auth_key_is_ignored
run_test test_prepare_home
run_test test_run_as_dev
run_test test_log_versions_from_build_stamp
run_test test_log_versions_missing_stamp_warns_and_uses_unknown
run_test test_t3_host_follows_lan_access
run_test test_t3_launch_invocation
run_test test_t3_launch_loopback_when_lan_disabled
run_test test_watchdog_probe_runs_only_when_lan_disabled
run_test test_watchdog_probe_logs_when_socat_exits

finish_tests
