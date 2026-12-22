#!/usr/bin/env bash
# Credentials module: one intake for secret files and gh CLI authentication.
# Internal implementation behind startup.sh; all inputs are passed explicitly.

# Settings applied on every start for keys the user has not chosen. T3 Code's
# "Keep awake while agents work" spawns systemd-inhibit, which talks to
# systemd-logind over the system bus: the add-on container has neither, so the
# helper fails with ENOENT and retries with an exponential backoff, logging
# "keep-awake sleep inhibitor stopped" during every run. The setting is
# useless here, so it defaults to off; the UI or t3_settings_json can turn it
# back on.
T3_DEFAULT_SETTINGS='{"keepAwakeWhileAgentsWork":false}'

_credentials_write_json() {
  local value="$1" destination="$2" mode="$3" label="$4"
  local message="$5" dev_uid="$6" dev_gid="$7" directory

  if ! bashio::var.has_value "${value}"; then
    return 1
  fi
  if ! printf '%s' "${value}" | jq -e . >/dev/null 2>&1; then
    bashio::log.warning "${label} ignored: invalid JSON"
    return 1
  fi

  bashio::log.info "${message}"
  directory="$(dirname "${destination}")"
  mkdir -p "${directory}"
  printf '%s' "${value}" | jq . > "${destination}.tmp"
  chmod "${mode}" "${destination}.tmp"
  chown "${dev_uid}:${dev_gid}" "${destination}.tmp"
  mv "${destination}.tmp" "${destination}"
}

_credentials_merge_json() {
  local value="$1" destination="$2" mode="$3" label="$4"
  local message="$5" dev_uid="$6" dev_gid="$7" merge="${8:-.[0] * .[1]}"
  local directory incoming

  if ! bashio::var.has_value "${value}"; then
    return 1
  fi
  if ! printf '%s' "${value}" | jq -e . >/dev/null 2>&1; then
    bashio::log.warning "${label} ignored: invalid JSON"
    return 1
  fi

  bashio::log.info "${message}"
  directory="$(dirname "${destination}")"
  mkdir -p "${directory}"
  incoming="${destination}.incoming"
  printf '%s' "${value}" | jq . > "${incoming}"
  if [ -f "${destination}" ]; then
    jq -s "${merge}" "${destination}" "${incoming}" > "${destination}.tmp"
  else
    cp "${incoming}" "${destination}.tmp"
  fi
  chmod "${mode}" "${destination}.tmp"
  chown "${dev_uid}:${dev_gid}" "${destination}.tmp"
  mv "${destination}.tmp" "${destination}"
  rm -f "${incoming}"
}

# Merges defaults: unlike _credentials_merge_json, keys already set in the
# destination win, so a setting the user changed in the T3 Code UI survives
# every restart.
_credentials_merge_defaults() {
  _credentials_merge_json "$1" "$2" "$3" "$4" "$5" "$6" "$7" '.[1] * .[0]'
}

_credentials_authenticate_gh() {
  local run_as_dev="$1" github_token="$2"

  if ! bashio::var.has_value "${github_token}"; then
    return 1
  fi

  bashio::log.info "Authenticating the gh CLI"
  if printf '%s' "${github_token}" | "${run_as_dev}" gh auth login --with-token; then
    if ! "${run_as_dev}" gh auth setup-git; then
      bashio::log.warning "gh auth setup-git failed"
    fi
    return 0
  fi

  bashio::log.warning "gh auth login failed (invalid token?)"
  return 1
}

credentials_apply() {
  local run_as_dev="$1" dev_uid="$2" dev_gid="$3" home_dir="$4" t3_home="$5"
  local github_token="$6" opencode_config_json="$7" opencode_auth_json="$8"
  local t3_settings_json="$9"
  local -a applied=()
  local directory

  if _credentials_authenticate_gh "${run_as_dev}" "${github_token}"; then
    applied+=("github")
  fi

  if _credentials_write_json \
    "${opencode_config_json}" \
    "${home_dir}/.config/opencode/opencode.json" \
    644 \
    "opencode_config_json" \
    "Writing OpenCode configuration" \
    "${dev_uid}" "${dev_gid}"; then
    applied+=("opencode-config")
  fi

  if _credentials_write_json \
    "${opencode_auth_json}" \
    "${home_dir}/.local/share/opencode/auth.json" \
    600 \
    "opencode_auth_json" \
    "Writing OpenCode credentials" \
    "${dev_uid}" "${dev_gid}"; then
    applied+=("opencode-auth")
  fi

  if _credentials_merge_defaults \
    "${T3_DEFAULT_SETTINGS}" \
    "${t3_home}/userdata/settings.json" \
    600 \
    "T3 Code defaults" \
    "Applying T3 Code defaults (settings.json)" \
    "${dev_uid}" "${dev_gid}"; then
    applied+=("t3-defaults")
  fi

  if _credentials_merge_json \
    "${t3_settings_json}" \
    "${t3_home}/userdata/settings.json" \
    600 \
    "t3_settings_json" \
    "Merging T3 Code settings (settings.json)" \
    "${dev_uid}" "${dev_gid}"; then
    applied+=("t3-settings")
  fi

  for directory in "${home_dir}/.config" "${home_dir}/.local/share" "${t3_home}/userdata"; do
    if [ -d "${directory}" ]; then
      chown -R "${dev_uid}:${dev_gid}" "${directory}"
    fi
  done

  if [ "${#applied[@]}" -gt 0 ]; then
    bashio::log.info "Applied credentials/config: ${applied[*]}"
  fi
}
