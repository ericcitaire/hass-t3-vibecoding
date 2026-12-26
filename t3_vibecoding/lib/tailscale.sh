#!/usr/bin/env bash

TAILSCALE_STATE_DIR="${TAILSCALE_STATE_DIR:-/data/tailscale}"
TAILSCALE_STATE_FILE="${TAILSCALE_STATE_FILE:-${TAILSCALE_STATE_DIR}/tailscaled.state}"
TAILSCALE_AUTH_KEY_FILE="${TAILSCALE_AUTH_KEY_FILE:-${TAILSCALE_STATE_DIR}/auth-key}"
TAILSCALE_SOCKET="${TAILSCALE_SOCKET:-/var/run/tailscale/tailscaled.sock}"
TAILSCALE_SOCKET_WAIT_SECONDS="${TAILSCALE_SOCKET_WAIT_SECONDS:-5}"
TAILSCALE_SOCKET_POLL_SECONDS="${TAILSCALE_SOCKET_POLL_SECONDS:-0.2}"
TAILSCALE_DAEMON_POLL_SECONDS="${TAILSCALE_DAEMON_POLL_SECONDS:-2}"
TAILSCALE_STATUS_TIMEOUT_SECONDS="${TAILSCALE_STATUS_TIMEOUT_SECONDS:-5}"
TAILSCALE_UP_TIMEOUT_SECONDS="${TAILSCALE_UP_TIMEOUT_SECONDS:-30}"
TAILSCALE_SERVE_CLEANUP_TIMEOUT_SECONDS="${TAILSCALE_SERVE_CLEANUP_TIMEOUT_SECONDS:-5}"

TAILSCALE_SOCKET_READY=0
TAILSCALE_SOCKET_DAEMON_EXITED=1
TAILSCALE_SOCKET_TIMEOUT=2

_tailscale_warn() {
  bashio::log.warning "$*"
  return 0
}

_tailscale_run_bounded() {
  local run_as_dev="$1" timeout_seconds="$2" label="$3" outcome="$4" status=0
  shift 4

  "${run_as_dev}" timeout "${timeout_seconds}" "$@" </dev/null || status=$?
  if [ "${status}" -eq 0 ]; then
    return 0
  fi
  if [ "${status}" -eq 124 ]; then
    _tailscale_warn "${label} timed out after ${timeout_seconds}s; ${outcome}"
  else
    _tailscale_warn "${label} failed (exit ${status}); ${outcome}"
  fi
  return "${status}"
}

_tailscale_persist_auth_key() {
  local key="$1" dev_uid="$2" dev_gid="$3"
  local tmp="${TAILSCALE_AUTH_KEY_FILE}.tmp"

  (
    umask 077
    printf '%s' "${key}" > "${tmp}"
  )
  chmod 600 "${tmp}"
  chown "${dev_uid}:${dev_gid}" "${tmp}"
  mv "${tmp}" "${TAILSCALE_AUTH_KEY_FILE}"
}

_tailscale_prepare() {
  local dev_uid="$1" dev_gid="$2" auth_key="$3"
  local socket_dir

  socket_dir="$(dirname "${TAILSCALE_SOCKET}")"
  mkdir -p "${TAILSCALE_STATE_DIR}" "${socket_dir}"
  chown "${dev_uid}:${dev_gid}" "${TAILSCALE_STATE_DIR}" "${socket_dir}"
  _tailscale_persist_auth_key "${auth_key}" "${dev_uid}" "${dev_gid}"
}

_tailscale_wait_for_socket() {
  local pid="$1" timeout="${2-${TAILSCALE_SOCKET_WAIT_SECONDS}}" deadline=""

  if [ "${timeout}" != "none" ]; then
    deadline=$((SECONDS + timeout))
  fi

  while [ ! -e "${TAILSCALE_SOCKET}" ]; do
    if ! kill -0 "${pid}" 2>/dev/null; then
      wait "${pid}" 2>/dev/null || true
      return "${TAILSCALE_SOCKET_DAEMON_EXITED}"
    fi
    if [ -n "${deadline}" ] && [ "${SECONDS}" -ge "${deadline}" ]; then
      return "${TAILSCALE_SOCKET_TIMEOUT}"
    fi
    sleep "${TAILSCALE_SOCKET_POLL_SECONDS}"
  done
  return "${TAILSCALE_SOCKET_READY}"
}

# Watch the daemon without being its parent: `wait` only works for children of
# the shell that spawned the process, and after run.sh execs T3 the background
# worker is still alive while the daemon is a child of the T3 process. Polling
# `kill -0` works across that exec and logs a late daemon exit.
_tailscale_monitor_daemon() {
  local pid="$1"

  while kill -0 "${pid}" 2>/dev/null; do
    sleep "${TAILSCALE_DAEMON_POLL_SECONDS}"
  done
  _tailscale_warn "Tailscale daemon exited; Tailscale is offline until the add-on restarts"
}

_tailscale_backend_state() {
  local run_as_dev="$1" json=""

  if json="$("${run_as_dev}" timeout "${TAILSCALE_STATUS_TIMEOUT_SECONDS}" tailscale status --json </dev/null 2>/dev/null)"; then
    printf '%s' "${json}" | jq -r '.BackendState // empty' 2>/dev/null || true
  fi
  return 0
}

# Clear the root HTTPS 443 Serve route that a previous start persisted when
# `tailscale_serve` was enabled. T3 Code owns that route while the option is
# effective, so this only runs when it is not: clearing it keeps T3 Code from
# being served over HTTPS after the option is disabled. Only the root route is
# removed; a global Serve reset would wipe unrelated routes, so it is never
# used. The call runs as `dev` with a bounded timeout and a failure is only a
# warning, never a reason to stop T3 Code.
_tailscale_clear_stale_serve_route() {
  local run_as_dev="$1" serve_effective="$2"

  if [ "${serve_effective}" = "true" ]; then
    return 0
  fi

  bashio::log.debug "Clearing stale Tailscale HTTPS root route"
  if _tailscale_run_bounded \
    "${run_as_dev}" \
    "${TAILSCALE_SERVE_CLEANUP_TIMEOUT_SECONDS}" \
    "Tailscale HTTPS route cleanup" "continuing" \
    tailscale serve --https=443 --set-path=/ off; then
    bashio::log.debug "Tailscale HTTPS root route cleared"
  fi
  return 0
}

_tailscale_spawn_serve_cleanup() {
  local run_as_dev="$1" serve_effective="$2"

  ( _tailscale_clear_stale_serve_route "${run_as_dev}" "${serve_effective}" ) </dev/null &
}

_tailscale_up() {
  local run_as_dev="$1" hostname="$2" force_reauth="$3" serve_effective="$4"
  local backend_state=""
  local -a up_args=(up --ssh "--hostname=${hostname}" --accept-dns=false)

  if [ "${force_reauth}" = "true" ]; then
    up_args+=(--force-reauth "--auth-key=file:${TAILSCALE_AUTH_KEY_FILE}")
    bashio::log.info "Tailscale force re-authentication requested: re-authenticating with the configured auth key"
  else
    # Gate on the node's backend state, not on state-file existence:
    # tailscaled writes the state file before authentication succeeds, so a
    # persisted file can still belong to a node that needs login. Reusing the
    # registration only when Running keeps a consumed one-off key out of normal
    # restarts while still passing the configured key after a failed first
    # authentication.
    backend_state="$(_tailscale_backend_state "${run_as_dev}")"
    if [ "${backend_state}" = "Running" ]; then
      bashio::log.info "Tailscale node is running: reusing persisted registration without the auth key"
    else
      bashio::log.info "Tailscale node is not running (state ${backend_state:-unknown}): authenticating with the configured auth key"
      up_args+=("--auth-key=file:${TAILSCALE_AUTH_KEY_FILE}")
    fi
  fi

  bashio::log.info "Bringing Tailscale up (hostname ${hostname}, Tailscale SSH enabled)"
  if _tailscale_run_bounded \
    "${run_as_dev}" \
    "${TAILSCALE_UP_TIMEOUT_SECONDS}" \
    "Tailscale up" "continuing without Tailscale" \
    tailscale "${up_args[@]}"; then
    bashio::log.info "Tailscale up: hostname ${hostname}, Tailscale SSH enabled"
  fi

  _tailscale_clear_stale_serve_route "${run_as_dev}" "${serve_effective}"
  return 0
}

_tailscale_wait_and_up() {
  local pid="$1" run_as_dev="$2" hostname="$3" force_reauth="$4"
  local serve_effective="$5" socket_status="${TAILSCALE_SOCKET_READY}"

  _tailscale_wait_for_socket "${pid}" none || socket_status=$?
  if [ "${socket_status}" -ne "${TAILSCALE_SOCKET_READY}" ]; then
    _tailscale_clear_stale_serve_route "${run_as_dev}" "${serve_effective}"
    return 0
  fi
  _tailscale_up "${run_as_dev}" "${hostname}" "${force_reauth}" "${serve_effective}"
}

tailscale_start() {
  local run_as_dev="$1" dev_uid="$2" dev_gid="$3" auth_key="$4"
  local hostname="$5" force_reauth="$6" serve_effective="$7"
  local socket_status="${TAILSCALE_SOCKET_READY}" daemon_pid

  if ! bashio::var.has_value "${auth_key}"; then
    bashio::log.info "Tailscale disabled: no auth key configured"
    return 0
  fi

  bashio::log.info "Tailscale enabled (hostname ${hostname})"

  if ! _tailscale_prepare "${dev_uid}" "${dev_gid}" "${auth_key}"; then
    _tailscale_warn "Tailscale setup failed: cannot prepare state directories or auth key; continuing without Tailscale"
    _tailscale_spawn_serve_cleanup "${run_as_dev}" "${serve_effective}"
    return 0
  fi

  bashio::log.info "Starting Tailscale daemon (userspace networking, state=${TAILSCALE_STATE_DIR})"
  "${run_as_dev}" tailscaled \
    --tun=userspace-networking \
    --state="${TAILSCALE_STATE_FILE}" \
    --socket="${TAILSCALE_SOCKET}" </dev/null &
  daemon_pid=$!

  _tailscale_wait_for_socket "${daemon_pid}" || socket_status=$?
  if [ "${socket_status}" -eq "${TAILSCALE_SOCKET_DAEMON_EXITED}" ]; then
    _tailscale_warn "Tailscale daemon exited before opening ${TAILSCALE_SOCKET}; continuing without Tailscale"
    _tailscale_spawn_serve_cleanup "${run_as_dev}" "${serve_effective}"
    return 0
  fi

  _tailscale_monitor_daemon "${daemon_pid}" </dev/null &

  if [ "${socket_status}" -eq "${TAILSCALE_SOCKET_TIMEOUT}" ]; then
    ( _tailscale_wait_and_up "${daemon_pid}" "${run_as_dev}" "${hostname}" "${force_reauth}" "${serve_effective}" ) </dev/null &
    _tailscale_warn "Tailscale daemon did not open ${TAILSCALE_SOCKET} within ${TAILSCALE_SOCKET_WAIT_SECONDS}s; continuing startup and waiting in the background"
    return 0
  fi

  ( _tailscale_up "${run_as_dev}" "${hostname}" "${force_reauth}" "${serve_effective}" ) </dev/null &
  bashio::log.info "Tailscale bring-up continues in the background; T3 Code startup is not blocked"
  return 0
}
