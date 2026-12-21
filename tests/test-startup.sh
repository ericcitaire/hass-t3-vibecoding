#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2154 # test fixtures and globals from sourced helpers
set -euo pipefail

# shellcheck source=/dev/null
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
reset_test_paths

TEST_T3_PORT=4096
EXPECTED_T3_BASE="t3 --mode web --host 0.0.0.0 --port ${TEST_T3_PORT} --base-dir ${T3_HOME} --no-browser --auto-bootstrap-project-from-cwd ${TEST_TMP}/workspace"

last_tailscale_up() {
  grep '^tailscale up ' "${TEST_TMP}/tailscale.log" 2>/dev/null | tail -n 1 || true
}

cleanup_between_boots() {
  cleanup_boot_processes
  rm -f "${TEST_TMP}/t3.log" "${TEST_TMP}/git.log" "${TEST_TMP}/gh.log" \
    "${TEST_TMP}/socat.log" "${TEST_TMP}/tailscaled.log" \
    "${TEST_TMP}/tailscale.log" "${TEST_TMP}/log.info" \
    "${TEST_TMP}/log.debug" "${TEST_TMP}/events.log" \
    "${TEST_TMP}/env."*
}

test_boot_applies_configured_values() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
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

  run_boot

  [ -d "${HOME_DIR}" ] || fail "home not created"
  [ -d "${T3_HOME}" ] || fail "t3 home not created"
  [ -d "${TEST_TMP}/workspace" ] || fail "workspace not created"
  assert_contains "$(cat "${TEST_TMP}/git.log")" "user.name Dev"
  assert_contains "$(cat "${TEST_TMP}/git.log")" "user.email dev@example.com"
  assert_contains "$(cat "${TEST_TMP}/git.log")" "safe.directory ${TEST_TMP}/workspace"
  assert_file "${HOME_DIR}/.config/opencode/opencode.json"
  assert_file "${HOME_DIR}/.local/share/opencode/auth.json"
  assert_file "${T3_HOME}/userdata/settings.json"
  assert_contains "$(cat "${T3_HOME}/userdata/settings.json")" '"c": 3'
  assert_contains "$(cat "${TEST_TMP}/gh.log")" "auth login --with-token"

  assert_contains "$(cat "${TEST_TMP}/t3.log")" "--host 127.0.0.1"
  assert_contains "$(cat "${TEST_TMP}/t3.log")" "${TEST_TMP}/workspace"

  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale up "
  assert_contains "$(last_tailscale_up)" "--hostname=my-addon"
  assert_contains "$(last_tailscale_up)" "--force-reauth"
  assert_env_entry "${TEST_TMP}/env.t3" "GH_TOKEN=token"
}

test_tailscale_force_reauth_defaults_off_and_fails_closed() {
  local value up
  for value in "__unset__" "" "null" "false" "yes-please" "true"; do
    cleanup_between_boots
    CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
    CONFIG_VALUES[lan_access]="true"
    CONFIG_VALUES[tailscale_auth_key]="tskey-auth-test"
    if [ "${value}" = "__unset__" ]; then
      unset 'CONFIG_VALUES[tailscale_force_reauth]'
    else
      CONFIG_VALUES[tailscale_force_reauth]="${value}"
    fi

    run_boot
    wait_for_log "${TEST_TMP}/tailscale.log" "tailscale up "
    up="$(last_tailscale_up)"
    if [ "${value}" = "true" ]; then
      assert_contains "${up}" "--force-reauth"
    else
      case "${up}" in
        *"--force-reauth"*) fail "force reauth enabled for value [${value}]" ;;
      esac
    fi
    if [ "${value}" = "yes-please" ]; then
      wait_for_log "${BOOT_OUT}" "Invalid tailscale_force_reauth value 'yes-please'"
      assert_contains "$(cat "${BOOT_OUT}")" "disabling Tailscale re-authentication"
    else
      if grep -Fq "Invalid tailscale_force_reauth" "${BOOT_OUT}"; then
        fail "unexpected force reauth warning for value [${value}]"
      fi
    fi
  done
}

test_tailscale_serve_adds_flag_only_when_enabled_and_configured() {
  local lan invocation
  for lan in true false; do
    cleanup_between_boots
    CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
    CONFIG_VALUES[lan_access]="${lan}"
    CONFIG_VALUES[tailscale_auth_key]="tskey-auth-test"
    CONFIG_VALUES[tailscale_serve]="true"

    run_boot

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
}

test_tailscale_serve_disabled_absent_null_or_malformed_keeps_launch() {
  local value invocation stderr
  for value in __unset__ "" "null" "false" "yes-please"; do
    cleanup_between_boots
    CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
    CONFIG_VALUES[lan_access]="true"
    CONFIG_VALUES[tailscale_auth_key]="tskey-auth-test"
    if [ "${value}" = "__unset__" ]; then
      unset 'CONFIG_VALUES[tailscale_serve]'
    else
      CONFIG_VALUES[tailscale_serve]="${value}"
    fi

    run_boot

    invocation="$(cat "${TEST_TMP}/t3.log")"
    assert_eq "${invocation}" "${EXPECTED_T3_BASE}"
    assert_contains "$(cat "${TEST_TMP}/log.info")" "Tailscale HTTPS disabled"
    stderr="$(cat "${BOOT_OUT}")"
    if [ "${value}" = "yes-please" ]; then
      assert_contains "${stderr}" "Invalid tailscale_serve value 'yes-please'"
      assert_contains "${stderr}" "Tailscale HTTPS"
    else
      assert_eq "${stderr}" ""
    fi
  done
}

test_tailscale_serve_true_without_auth_key_is_ignored() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[tailscale_serve]="true"
  unset 'CONFIG_VALUES[tailscale_auth_key]'

  run_boot

  assert_eq "$(cat "${TEST_TMP}/t3.log")" "${EXPECTED_T3_BASE}"
  local log
  log="$(cat "${TEST_TMP}/log.info")"
  assert_contains "${log}" "Tailscale HTTPS ignored"
  assert_contains "${log}" "no auth key"
}

test_prepare_home() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[git_name]="Dev"
  CONFIG_VALUES[git_email]="dev@example.com"

  run_boot

  [ -d "${HOME_DIR}" ] || fail "home not created"
  [ -d "${T3_HOME}" ] || fail "t3 home not created"
  [ -d "${TEST_TMP}/workspace" ] || fail "workspace not created"
  assert_contains "$(cat "${TEST_TMP}/git.log")" "user.name Dev"
  assert_contains "$(cat "${TEST_TMP}/git.log")" "user.email dev@example.com"
  assert_contains "$(cat "${TEST_TMP}/git.log")" "safe.directory ${TEST_TMP}/workspace"
}

test_boot_dev_command_environment() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[git_name]="Dev"

  run_boot

  assert_env_entry "${TEST_TMP}/env.t3" "HOME=${HOME_DIR}"
  assert_env_entry "${TEST_TMP}/env.t3" "T3CODE_HOME=${T3_HOME}"
  assert_env_entry "${TEST_TMP}/env.t3" "XDG_CONFIG_HOME=${HOME_DIR}/.config"
  assert_env_entry "${TEST_TMP}/env.t3" "XDG_DATA_HOME=${HOME_DIR}/.local/share"
  assert_env_entry "${TEST_TMP}/env.t3" "XDG_CACHE_HOME=${HOME_DIR}/.cache"
  assert_env_entry "${TEST_TMP}/env.t3" "TERM=xterm-256color"
  assert_env_entry "${TEST_TMP}/env.t3" "SHELL=/bin/bash"
  assert_env_entry "${TEST_TMP}/env.t3" "PATH=${STARTUP_PATH}"
  assert_env_entry "${TEST_TMP}/env.git" "HOME=${HOME_DIR}"
  assert_env_entry "${TEST_TMP}/env.git" "SHELL=/bin/bash"
}

test_log_versions_from_build_stamp() {
  printf '%s' '{"opencode":"1.2.3","t3":"4.5.6","claude":"7.8.9","codex":"0.4.5","copilot":"6.7.8","tailscale":"9.8.7","addon":"0.9.0"}' > "${VERSIONS_FILE}"
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"

  run_boot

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
  rm -f "${VERSIONS_FILE}"
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"

  run_boot

  local log warning
  log="$(cat "${TEST_TMP}/log.info")"
  warning="$(cat "${BOOT_OUT}")"
  assert_contains "${warning}" "Version stamp missing: ${VERSIONS_FILE}"
  assert_contains "${log}" "Bundled versions: opencode unknown, t3 unknown"
  assert_contains "${log}" "Bundled agents: claude unknown, codex unknown, copilot unknown"
  assert_contains "${log}" "Bundled tools: tailscale unknown"
}

test_t3_host_follows_lan_access() {
  local value invocation expected
  for value in __unset__ "true" "false" "null" "unexpected"; do
    cleanup_between_boots
    CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
    if [ "${value}" = "__unset__" ]; then
      unset 'CONFIG_VALUES[lan_access]'
    else
      CONFIG_VALUES[lan_access]="${value}"
    fi

    run_boot

    invocation="$(cat "${TEST_TMP}/t3.log")"
    case "${value}" in
      "false" | "unexpected") expected="127.0.0.1" ;;
      *) expected="0.0.0.0" ;;
    esac
    assert_contains "${invocation}" "--host ${expected}"
    if [ "${value}" = "unexpected" ]; then
      assert_contains "$(cat "${BOOT_OUT}")" \
        "Invalid lan_access value 'unexpected': disabling LAN HTTP access"
    fi
  done
}

test_t3_launch_invocation() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"

  run_boot

  local invocation
  invocation="$(cat "${TEST_TMP}/t3.log")"
  assert_contains "${invocation}" "t3 --mode web"
  assert_contains "${invocation}" "--host 0.0.0.0"
  assert_contains "${invocation}" "--port ${TEST_T3_PORT}"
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

  run_boot

  local invocation
  invocation="$(cat "${TEST_TMP}/t3.log")"
  assert_contains "${invocation}" "--host 127.0.0.1"
  case "${invocation}" in
    *"--host 0.0.0.0"*) fail "LAN-disabled server still binds 0.0.0.0" ;;
  esac
}

test_watchdog_probe_runs_only_when_lan_disabled() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  run_boot
  assert_no_file "${TEST_TMP}/socat.log"

  cleanup_between_boots
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="false"
  run_boot
  wait_for_log "${TEST_TMP}/socat.log" "TCP-LISTEN:${TEST_T3_PORT},bind=172.30.33.3,reuseaddr,fork"
  wait_for_log "${TEST_TMP}/socat.log" "TCP-LISTEN:${TEST_T3_PORT},bind=10.1.0.192,reuseaddr,fork"

  local invocation
  invocation="$(cat "${TEST_TMP}/socat.log")"
  assert_contains "${invocation}" "TCP-LISTEN:${TEST_T3_PORT},bind=172.30.33.3,reuseaddr,fork"
  assert_contains "${invocation}" "TCP-LISTEN:${TEST_T3_PORT},bind=10.1.0.192,reuseaddr,fork"
  assert_contains "${invocation}" "EXEC:/bin/true"
}

test_watchdog_probe_logs_when_socat_exits() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="false"
  export STUB_SOCAT_EXIT=1

  run_boot

  wait_for_log "${BOOT_OUT}" \
    "Watchdog TCP probe on 172.30.33.3:${TEST_T3_PORT} stopped unexpectedly"
  assert_contains "$(cat "${BOOT_OUT}")" "Home Assistant watchdog will report the add-on unhealthy"
}

test_boot_order_is_owned_by_startup_module() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[git_name]="Dev"
  CONFIG_VALUES[github_token]="token"
  CONFIG_VALUES[opencode_config_json]='{"a":1}'
  CONFIG_VALUES[env_vars]='[{"name":"bad-name","value":"nope"}]'
  CONFIG_VALUES[tailscale_force_reauth]="bogus"
  unset 'CONFIG_VALUES[tailscale_auth_key]'

  run_boot

  assert_event_order "${EVENTS_FILE}" \
    "log:WARN: Invalid tailscale_force_reauth value 'bogus'" \
    "log:INFO: Preparing persistent directories" \
    "stub:git config --global user.name Dev" \
    "log:WARN: env_vars: ignoring invalid name: bad-name" \
    "log:INFO: Bundled versions:" \
    "log:INFO: Authenticating the gh CLI" \
    "stub:gh auth login --with-token" \
    "log:INFO: Writing OpenCode configuration" \
    "log:INFO: Tailscale disabled" \
    "stub:t3 --mode web"
}

test_t3_secrets_do_not_reach_non_t3_children() {
  local file
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="false"
  CONFIG_VALUES[git_name]="Dev"
  CONFIG_VALUES[github_token]="ghp-boundary-secret"
  CONFIG_VALUES[env_vars]='[{"name":"ANTHROPIC_API_KEY","value":"sk-ant-boundary-secret"}]'
  CONFIG_VALUES[tailscale_auth_key]="tskey-auth-boundary"

  run_boot
  wait_for_log "${TEST_TMP}/env.socat" "TCP-LISTEN:${TEST_T3_PORT}"
  wait_for_log "${TEST_TMP}/tailscale.log" "tailscale up "

  for file in "${TEST_TMP}/env.gh" "${TEST_TMP}/env.git" \
    "${TEST_TMP}/env.socat" "${TEST_TMP}/env.tailscaled" \
    "${TEST_TMP}/env.tailscale"; do
    assert_file "${file}"
    assert_no_env_entry "${file}" "GH_TOKEN=ghp-boundary-secret"
    assert_no_env_entry "${file}" "ANTHROPIC_API_KEY=sk-ant-boundary-secret"
    if grep -Fq "boundary-secret" "${file}"; then
      fail "T3 secret leaked into ${file}"
    fi
  done
}

test_t3_exec_receives_t3_secrets() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[github_token]="ghp-t3-only-secret"
  CONFIG_VALUES[env_vars]='[{"name":"ANTHROPIC_API_KEY","value":"sk-ant-t3-only-secret"},{"name":"bad-name","value":"nope"}]'

  run_boot

  assert_env_entry "${TEST_TMP}/env.t3" "GH_TOKEN=ghp-t3-only-secret"
  assert_env_entry "${TEST_TMP}/env.t3" "ANTHROPIC_API_KEY=sk-ant-t3-only-secret"
  assert_no_env_entry "${TEST_TMP}/env.t3" "bad-name=nope"
  assert_contains "$(cat "${BOOT_OUT}")" "env_vars: ignoring invalid name: bad-name"
}

run_test test_boot_applies_configured_values
run_test test_t3_secrets_do_not_reach_non_t3_children
run_test test_t3_exec_receives_t3_secrets
run_test test_tailscale_force_reauth_defaults_off_and_fails_closed
run_test test_tailscale_serve_adds_flag_only_when_enabled_and_configured
run_test test_tailscale_serve_disabled_absent_null_or_malformed_keeps_launch
run_test test_tailscale_serve_true_without_auth_key_is_ignored
run_test test_prepare_home
run_test test_boot_dev_command_environment
run_test test_log_versions_from_build_stamp
run_test test_log_versions_missing_stamp_warns_and_uses_unknown
run_test test_t3_host_follows_lan_access
run_test test_t3_launch_invocation
run_test test_t3_launch_loopback_when_lan_disabled
run_test test_watchdog_probe_runs_only_when_lan_disabled
run_test test_watchdog_probe_logs_when_socat_exits
run_test test_boot_order_is_owned_by_startup_module

finish_tests
