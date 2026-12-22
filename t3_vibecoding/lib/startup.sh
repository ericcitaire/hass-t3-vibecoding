#!/usr/bin/env bash
# Startup module: load options, prepare the home, run child processes as dev.

DEV_UID=1000
DEV_GID=1000
DEV_USER="dev"
HOME_DIR="${HOME_DIR:-/data/home}"
T3_HOME="${T3_HOME:-/data/t3code}"
T3_PORT=4096
T3_LAN_HOST="0.0.0.0"
T3_LOOPBACK_HOST="127.0.0.1"
VERSIONS_FILE="${VERSIONS_FILE:-/etc/t3-vibecoding/versions.json}"
STARTUP_PATH="${STARTUP_PATH:-/usr/local/bin:/usr/bin:/usr/sbin:/bin:${HOME_DIR}/.opencode/bin}"
TAILSCALE_DEFAULT_HOSTNAME="t3-vibecoding"

STARTUP_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${STARTUP_LIB_DIR}/credentials.sh"
# shellcheck source=/dev/null
source "${STARTUP_LIB_DIR}/tailscale.sh"

declare -A STARTUP_OPTIONS=()
declare -a STARTUP_DEV_ENV=()
declare -a STARTUP_T3_SECRET_ENV=()

# Normalize a boolean option: absent or null takes the default, malformed
# values fall back to the safe value with a warning.
_startup_normalize_bool() {
  local option="$1" default_value="$2" fallback_value="$3" warning="$4"
  local value="${STARTUP_OPTIONS[${option}]:-}"

  case "${value}" in
    "" | "null")
      value="${default_value}"
      ;;
    "true" | "false")
      ;;
    *)
      bashio::log.warning "Invalid ${option} value '${value}': ${warning}"
      value="${fallback_value}"
      ;;
  esac
  STARTUP_OPTIONS[${option}]="${value}"
}

startup_load_options() {
  STARTUP_OPTIONS[workspace]="$(bashio::config 'workspace')"
  STARTUP_OPTIONS[lan_access]="$(bashio::config 'lan_access')"
  STARTUP_OPTIONS[git_name]="$(bashio::config 'git_name')"
  STARTUP_OPTIONS[git_email]="$(bashio::config 'git_email')"
  STARTUP_OPTIONS[github_token]="$(bashio::config 'github_token')"
  STARTUP_OPTIONS[opencode_config_json]="$(bashio::config 'opencode_config_json')"
  STARTUP_OPTIONS[opencode_auth_json]="$(bashio::config 'opencode_auth_json')"
  STARTUP_OPTIONS[t3_settings_json]="$(bashio::config 't3_settings_json')"
  STARTUP_OPTIONS[tailscale_auth_key]="$(bashio::config 'tailscale_auth_key')"
  STARTUP_OPTIONS[tailscale_hostname]="$(bashio::config 'tailscale_hostname')"
  STARTUP_OPTIONS[tailscale_force_reauth]="$(bashio::config 'tailscale_force_reauth')"
  STARTUP_OPTIONS[tailscale_serve]="$(bashio::config 'tailscale_serve')"

  # `lan_access` defaults to true (including legacy configs where the option is
  # missing/null). Any malformed value fails closed so a bad option can never
  # silently reopen the LAN HTTP listener.
  _startup_normalize_bool lan_access true false "disabling LAN HTTP access"

  # `tailscale_force_reauth` is a temporary recovery switch. Absent/null means
  # off, and a malformed value fails safe to off so a bad option never
  # re-authenticates the node on every start.
  _startup_normalize_bool tailscale_force_reauth false false "disabling Tailscale re-authentication"

  # `tailscale_serve` opts T3 Code into its native Tailscale Serve integration.
  # Absent/null means off, and a malformed value fails closed to off so a bad
  # option never exposes T3 Code over HTTPS unexpectedly.
  _startup_normalize_bool tailscale_serve false false "disabling Tailscale HTTPS"
}

_startup_build_dev_env() {
  STARTUP_DEV_ENV=(
    "HOME=${HOME_DIR}"
    "T3CODE_HOME=${T3_HOME}"
    "XDG_CONFIG_HOME=${HOME_DIR}/.config"
    "XDG_DATA_HOME=${HOME_DIR}/.local/share"
    "XDG_CACHE_HOME=${HOME_DIR}/.cache"
    "TERM=xterm-256color"
    # T3 opens the integrated terminal with $SHELL (and hydrates PATH through
    # it), so this is what makes bash the terminal's shell.
    "SHELL=/bin/bash"
    "PATH=${STARTUP_PATH}"
  )
}

# T3 Code secret additions: the configured GitHub token and validated env_vars.
# Only the final T3 Code exec receives this environment; every other dev child
# (git, gh, socat, tailscaled, tailscale) gets the base dev environment only.
_startup_build_t3_secret_env() {
  STARTUP_T3_SECRET_ENV=()
  if bashio::var.has_value "${STARTUP_OPTIONS[github_token]}"; then
    STARTUP_T3_SECRET_ENV+=("GH_TOKEN=${STARTUP_OPTIONS[github_token]}")
  fi
  while IFS=$'\t' read -r name value; do
    if [[ "${name}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
      STARTUP_T3_SECRET_ENV+=("${name}=${value}")
    elif [ -n "${name}" ]; then
      bashio::log.warning "env_vars: ignoring invalid name: ${name}"
    fi
  done < <(bashio::config 'env_vars' | jq -r '.[]? | [.name, .value] | @tsv' 2>/dev/null || true)
}

_startup_run_as_dev() {
  _startup_build_dev_env
  env "${STARTUP_DEV_ENV[@]}" s6-setuidgid "${DEV_USER}" "$@"
}

startup_exec_as_dev() {
  _startup_build_dev_env
  exec env "${STARTUP_DEV_ENV[@]}" "${STARTUP_T3_SECRET_ENV[@]}" s6-setuidgid "${DEV_USER}" "$@"
}

startup_prepare_home() {
  local workspace="${STARTUP_OPTIONS[workspace]}"

  bashio::log.info "Preparing persistent directories"
  mkdir -p "${HOME_DIR}" "${T3_HOME}" "${workspace}"
  chown -R "${DEV_UID}:${DEV_GID}" "${HOME_DIR}" "${T3_HOME}"
  chown "${DEV_UID}:${DEV_GID}" "${workspace}"

  if bashio::var.has_value "${STARTUP_OPTIONS[git_name]}"; then
    _startup_run_as_dev git config --global user.name "${STARTUP_OPTIONS[git_name]}"
  fi
  if bashio::var.has_value "${STARTUP_OPTIONS[git_email]}"; then
    _startup_run_as_dev git config --global user.email "${STARTUP_OPTIONS[git_email]}"
  fi
  _startup_run_as_dev git config --global --add safe.directory "${workspace}"
}

startup_log_versions() {
  local opencode_version="unknown"
  local t3_cli_version="unknown"
  local claude_code_version="unknown"
  local codex_version="unknown"
  local copilot_version="unknown"
  local tailscale_version="unknown"

  if [ -r "${VERSIONS_FILE}" ]; then
    opencode_version="$(jq -r '.opencode // "unknown"' "${VERSIONS_FILE}")"
    t3_cli_version="$(jq -r '.t3 // "unknown"' "${VERSIONS_FILE}")"
    claude_code_version="$(jq -r '.claude // "unknown"' "${VERSIONS_FILE}")"
    codex_version="$(jq -r '.codex // "unknown"' "${VERSIONS_FILE}")"
    copilot_version="$(jq -r '.copilot // "unknown"' "${VERSIONS_FILE}")"
    tailscale_version="$(jq -r '.tailscale // "unknown"' "${VERSIONS_FILE}")"
  else
    bashio::log.warning "Version stamp missing: ${VERSIONS_FILE}"
  fi

  bashio::log.info "Bundled versions: opencode ${opencode_version}, t3 ${t3_cli_version}"
  bashio::log.info "Bundled agents: claude ${claude_code_version}, codex ${codex_version}, copilot ${copilot_version}"
  bashio::log.info "Bundled tools: tailscale ${tailscale_version}"
}

startup_lan_access_enabled() {
  [ "${STARTUP_OPTIONS[lan_access]:-true}" = "true" ]
}

startup_tailscale_force_reauth_enabled() {
  [ "${STARTUP_OPTIONS[tailscale_force_reauth]:-false}" = "true" ]
}

startup_tailscale_serve_enabled() {
  [ "${STARTUP_OPTIONS[tailscale_serve]:-false}" = "true" ]
}

# Tailscale HTTPS is effective only when the option is enabled and a Tailscale
# auth key is configured. The T3 launch flag and the stale-route cleanup both
# key off this single predicate so they cannot drift apart.
startup_tailscale_serve_effective() {
  startup_tailscale_serve_enabled &&
    bashio::var.has_value "${STARTUP_OPTIONS[tailscale_auth_key]:-}"
}

_startup_tailscale_hostname() {
  local hostname="${STARTUP_OPTIONS[tailscale_hostname]:-}"

  if ! bashio::var.has_value "${hostname}"; then
    hostname="${TAILSCALE_DEFAULT_HOSTNAME}"
  fi
  printf '%s' "${hostname}"
}

startup_t3_host() {
  if startup_lan_access_enabled; then
    printf '%s' "${T3_LAN_HOST}"
  else
    printf '%s' "${T3_LOOPBACK_HOST}"
  fi
}

_startup_container_ipv4_addresses() {
  ip -4 -o addr show scope global 2>/dev/null |
    awk '{
      split($4, parts, "/")
      if (parts[1] != "" && !seen[parts[1]]++) print parts[1]
    }'
}

startup_t3_loopback_ready() {
  nc -z -w 1 "${T3_LOOPBACK_HOST}" "${T3_PORT}" >/dev/null 2>&1
}

# With HTTP LAN access disabled, T3 Code only listens on loopback. The Home
# Assistant watchdog probes tcp://[HOST]:[PORT:4096] against the container IP,
# so keep a TCP-only listener on each global IPv4 address once T3 accepts on
# loopback: it accepts and closes without serving HTTP, which keeps the
# watchdog green without exposing T3 Code. The Supervisor tcp:// check only
# verifies that a connection succeeds, so this probe does not detect a T3
# process that hangs while its loopback socket stays open.
startup_watchdog_probe_listener() {
  local address="$1"
  local status

  until startup_t3_loopback_ready; do
    sleep 1
  done

  bashio::log.info "LAN HTTP access disabled: starting watchdog TCP probe on ${address}:${T3_PORT}"
  if _startup_run_as_dev socat "TCP-LISTEN:${T3_PORT},bind=${address},reuseaddr,fork" "EXEC:/bin/true"; then
    status=0
  else
    status=$?
  fi
  bashio::log.warning "Watchdog TCP probe on ${address}:${T3_PORT} stopped unexpectedly (socat exit ${status}); Home Assistant watchdog will report the add-on unhealthy"
  return 0
}

startup_start_watchdog_probe() {
  local address
  local found=0

  if startup_lan_access_enabled; then
    return 0
  fi

  while IFS= read -r address; do
    if [ -z "${address}" ]; then
      continue
    fi
    found=1
    startup_watchdog_probe_listener "${address}" &
  done <<< "$(_startup_container_ipv4_addresses)"

  if [ "${found}" -eq 0 ]; then
    bashio::log.warning "Could not determine a container IPv4 address; the Home Assistant watchdog will fail while lan_access is disabled"
  fi
}

startup_exec_t3() {
  local host lan_state tailscale_serve_state
  local -a tailscale_serve_args=()

  host="$(startup_t3_host)"
  if startup_lan_access_enabled; then
    lan_state="LAN HTTP access enabled"
  else
    lan_state="LAN HTTP access disabled"
  fi

  if startup_tailscale_serve_effective; then
    # T3 Code owns the Serve route: it probes HTTPS capability, publishes
    # its local port on HTTPS 443 of the MagicDNS name and repairs the route
    # on restart. The default HTTPS port 443 needs no port option.
    tailscale_serve_args+=(--tailscale-serve)
    tailscale_serve_state="Tailscale HTTPS enabled"
  elif startup_tailscale_serve_enabled; then
    tailscale_serve_state="Tailscale HTTPS ignored: no auth key configured"
  else
    tailscale_serve_state="Tailscale HTTPS disabled"
  fi

  bashio::log.info "Starting T3 Code on ${host}:${T3_PORT} (user ${DEV_USER}, workspace=${STARTUP_OPTIONS[workspace]}, ${lan_state}, ${tailscale_serve_state})"

  # `t3` is the default server command. `t3 serve` does not accept
  # `--auto-bootstrap-project-from-cwd` since t3 0.1.11 (it disables project
  # bootstrap on purpose), so start through the default command and keep the
  # browser closed explicitly. `--host` takes precedence over T3's `--lan`
  # default, so it alone decides whether the HTTP/WebSocket server is bound to
  # all interfaces or to loopback.
  startup_exec_as_dev \
    t3 \
      --mode web \
      --host "${host}" \
      --port "${T3_PORT}" \
      --base-dir "${T3_HOME}" \
      --no-browser \
      --auto-bootstrap-project-from-cwd \
      "${tailscale_serve_args[@]}" \
      "${STARTUP_OPTIONS[workspace]}"
}

# Single startup entry point: owns the complete boot order and ends by exec'ing
# T3 Code.
startup_boot() {
  local force_reauth="false"
  local serve_effective="false"

  startup_load_options
  startup_prepare_home
  startup_start_watchdog_probe
  _startup_build_t3_secret_env
  startup_log_versions
  credentials_apply \
    _startup_run_as_dev \
    "${DEV_UID}" \
    "${DEV_GID}" \
    "${HOME_DIR}" \
    "${T3_HOME}" \
    "${STARTUP_OPTIONS[github_token]}" \
    "${STARTUP_OPTIONS[opencode_config_json]}" \
    "${STARTUP_OPTIONS[opencode_auth_json]}" \
    "${STARTUP_OPTIONS[t3_settings_json]}"

  if startup_tailscale_force_reauth_enabled; then
    force_reauth="true"
  fi
  if startup_tailscale_serve_effective; then
    serve_effective="true"
  fi
  tailscale_start \
    _startup_run_as_dev \
    "${DEV_UID}" \
    "${DEV_GID}" \
    "${STARTUP_OPTIONS[tailscale_auth_key]:-}" \
    "$(_startup_tailscale_hostname)" \
    "${force_reauth}" \
    "${serve_effective}"
  startup_exec_t3
}
