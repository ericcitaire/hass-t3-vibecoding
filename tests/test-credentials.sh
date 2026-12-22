#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2154 # test fixtures and globals from sourced helpers
set -euo pipefail

# shellcheck source=/dev/null
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
reset_test_paths

test_write_json_valid() {
  local opencode_config="${HOME_DIR}/.config/opencode/opencode.json"
  local opencode_auth="${HOME_DIR}/.local/share/opencode/auth.json"
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[opencode_config_json]='{"b":2,"a":1}'
  CONFIG_VALUES[opencode_auth_json]='{"opencode":{"type":"api","key":"secret"}}'

  run_boot

  assert_file "${opencode_config}"
  assert_mode "${opencode_config}" 644
  assert_eq "$(jq -S -c . "${opencode_config}")" '{"a":1,"b":2}'
  assert_file "${opencode_auth}"
  assert_mode "${opencode_auth}" 600
  assert_eq "$(jq -S -c . "${opencode_auth}")" \
    '{"opencode":{"key":"secret","type":"api"}}'
}

test_write_json_invalid() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[opencode_config_json]='{invalid'
  CONFIG_VALUES[opencode_auth_json]='{invalid'
  CONFIG_VALUES[t3_settings_json]='{invalid'

  run_boot

  assert_no_file "${HOME_DIR}/.config/opencode/opencode.json"
  assert_no_file "${HOME_DIR}/.local/share/opencode/auth.json"
  assert_file "${T3_HOME}/userdata/settings.json"
  assert_file "${TEST_TMP}/t3.log"
  local warnings
  warnings="$(cat "${BOOT_OUT}")"
  assert_contains "${warnings}" "opencode_config_json ignored: invalid JSON"
  assert_contains "${warnings}" "opencode_auth_json ignored: invalid JSON"
  assert_contains "${warnings}" "t3_settings_json ignored: invalid JSON"
}

test_merge_json() {
  local destination="${T3_HOME}/userdata/settings.json"
  mkdir -p "$(dirname "${destination}")"
  printf '%s' '{"keep":1,"nested":{"a":1}}' > "${destination}"
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[t3_settings_json]='{"nested":{"b":2}}'

  run_boot

  assert_file "${destination}"
  assert_mode "${destination}" 600
  assert_eq "$(jq -S -c . "${destination}")" \
    '{"keep":1,"keepAwakeWhileAgentsWork":false,"nested":{"a":1,"b":2}}'
  assert_no_file "${destination}.incoming"
  assert_contains "$(cat "${TEST_TMP}/log.info")" "Merging T3 Code settings"
}

test_merge_defaults() {
  local destination="${T3_HOME}/userdata/settings.json"
  mkdir -p "$(dirname "${destination}")"
  printf '%s' '{"keepAwakeWhileAgentsWork":true,"keep":1}' > "${destination}"
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"

  run_boot

  assert_file "${destination}"
  assert_mode "${destination}" 600
  assert_eq "$(jq -S -c . "${destination}")" \
    '{"keep":1,"keepAwakeWhileAgentsWork":true}'
}

test_build_env() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[github_token]="token"
  CONFIG_VALUES[env_vars]='[{"name":"ANTHROPIC_API_KEY","value":"sk-ant"},{"name":"bad-name","value":"nope"}]'

  run_boot

  assert_env_entry "${TEST_TMP}/env.t3" "GH_TOKEN=token"
  assert_env_entry "${TEST_TMP}/env.t3" "ANTHROPIC_API_KEY=sk-ant"
  assert_no_env_entry "${TEST_TMP}/env.t3" "bad-name=nope"
  assert_contains "$(cat "${BOOT_OUT}")" "env_vars: ignoring invalid name: bad-name"
}

test_apply_writes_everything() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[github_token]="token"
  CONFIG_VALUES[opencode_config_json]='{"provider":{"opencode":{"enabled":true}}}'
  CONFIG_VALUES[opencode_auth_json]='{"opencode":{"type":"api","key":"secret"}}'
  CONFIG_VALUES[t3_settings_json]='{"providers":{"opencode":{"enabled":true}}}'

  run_boot

  assert_file "${HOME_DIR}/.config/opencode/opencode.json"
  assert_mode "${HOME_DIR}/.config/opencode/opencode.json" 644
  assert_file "${HOME_DIR}/.local/share/opencode/auth.json"
  assert_mode "${HOME_DIR}/.local/share/opencode/auth.json" 600
  assert_file "${T3_HOME}/userdata/settings.json"
  assert_mode "${T3_HOME}/userdata/settings.json" 600
  assert_eq "$(jq -S -c . "${T3_HOME}/userdata/settings.json")" \
    '{"keepAwakeWhileAgentsWork":false,"providers":{"opencode":{"enabled":true}}}'

  assert_contains "$(cat "${TEST_TMP}/gh.log")" "auth login --with-token"
  assert_contains "$(cat "${TEST_TMP}/gh.log")" "auth setup-git"

  local summary
  summary="$(cat "${TEST_TMP}/log.info")"
  assert_contains "${summary}" "Applied credentials/config"
  assert_contains "${summary}" "github"
  assert_contains "${summary}" "opencode-config"
  assert_contains "${summary}" "opencode-auth"
  assert_contains "${summary}" "t3-defaults"
  assert_contains "${summary}" "t3-settings"
}

test_user_option_overrides_defaults() {
  CONFIG_VALUES[workspace]="${TEST_TMP}/workspace"
  CONFIG_VALUES[lan_access]="true"
  CONFIG_VALUES[t3_settings_json]='{"keepAwakeWhileAgentsWork":true}'

  run_boot

  assert_eq "$(jq -S -c . "${T3_HOME}/userdata/settings.json")" \
    '{"keepAwakeWhileAgentsWork":true}'
}

run_test test_write_json_valid
run_test test_write_json_invalid
run_test test_merge_json
run_test test_merge_defaults
run_test test_build_env
run_test test_apply_writes_everything
run_test test_user_option_overrides_defaults

finish_tests
