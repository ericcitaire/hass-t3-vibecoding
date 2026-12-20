#!/usr/bin/env bash
# Tailscale module: optional userspace daemon and Tailscale SSH bring-up.
#
# Bring-up is failure-safe and non-blocking for T3 Code: the daemon is launched
# before run.sh execs T3, the socket is awaited briefly, and `tailscale up`
# runs in a background worker with its own timeout. A slow, offline or broken
# Tailscale never delays or prevents T3 Code startup; every failure is logged
# as a warning instead. The auth key only ever reaches the CLI through a 0600
# file, never through argv or the log.

TAILSCALE_STATE_DIR="${TAILSCALE_STATE_DIR:-/data/tailscale}"
TAILSCALE_STATE_FILE="${TAILSCALE_STATE_FILE:-${TAILSCALE_STATE_DIR}/tailscaled.state}"
TAILSCALE_AUTH_KEY_FILE="${TAILSCALE_AUTH_KEY_FILE:-${TAILSCALE_STATE_DIR}/auth-key}"
TAILSCALE_SOCKET="${TAILSCALE_SOCKET:-/var/run/tailscale/tailscaled.sock}"
TAILSCALE_SOCKET_WAIT_SECONDS="${TAILSCALE_SOCKET_WAIT_SECONDS:-5}"
TAILSCALE_SOCKET_POLL_SECONDS="${TAILSCALE_SOCKET_POLL_SECONDS:-0.2}"
TAILSCALE_DAEMON_POLL_SECONDS="${TAILSCALE_DAEMON_POLL_SECONDS:-2}"
TAILSCALE_UP_TIMEOUT_SECONDS="${TAILSCALE_UP_TIMEOUT_SECONDS:-30}"
TAILSCALE_DEFAULT_HOSTNAME="t3-vibecoding"

_tailscale_persist_auth_key() {
  local key="$1" tmp="${TAILSCALE_AUTH_KEY_FILE}.tmp"

  (
    umask 077
    printf '%s' "${key}" > "${tmp}"
  )
  chmod 600 "${tmp}"
  chown "${DEV_UID}:${DEV_GID}" "${tmp}"
  mv "${tmp}" "${TAILSCALE_AUTH_KEY_FILE}"
}

_tailscale_prepare() {
  local socket_dir

  socket_dir="$(dirname "${TAILSCALE_SOCKET}")"
  mkdir -p "${TAILSCALE_STATE_DIR}" "${socket_dir}"
  chown "${DEV_UID}:${DEV_GID}" "${TAILSCALE_STATE_DIR}" "${socket_dir}"
  _tailscale_persist_auth_key "${STARTUP_OPTIONS[tailscale_auth_key]}"
}

_tailscale_wait_for_socket() {
  local pid="$1" deadline=$((SECONDS + TAILSCALE_SOCKET_WAIT_SECONDS))

  while [ ! -e "${TAILSCALE_SOCKET}" ]; do
    if ! kill -0 "${pid}" 2>/dev/null; then
      wait "${pid}" 2>/dev/null || true
      return 1
    fi
    if [ "${SECONDS}" -ge "${deadline}" ]; then
      return 2
    fi
    sleep "${TAILSCALE_SOCKET_POLL_SECONDS}"
  done
  return 0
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
  bashio::log.warning "Tailscale daemon exited; Tailscale is offline until the add-on restarts"
}

# Background worker: bring the node up with a bounded timeout and log the
# outcome. Runs after tailscale_start returned, so T3 Code is never delayed.
_tailscale_up() {
  local hostname="$1" state_existed="$2" status=0
  local -a up_args=(up --ssh "--hostname=${hostname}" --accept-dns=false)

  if startup_tailscale_force_reauth_enabled; then
    # Recovery switch: re-authenticate even when persisted state exists, so a
    # node whose key expired or whose one-off key was replaced can be
    # re-enrolled with the currently configured key. The key reaches the CLI
    # through the 0600 file, never through argv or the log.
    up_args+=(--force-reauth "--auth-key=file:${TAILSCALE_AUTH_KEY_FILE}")
    bashio::log.info "Tailscale force re-authentication requested: re-authenticating with the configured auth key"
  elif [ "${state_existed}" -eq 0 ]; then
    up_args+=("--auth-key=file:${TAILSCALE_AUTH_KEY_FILE}")
  else
    bashio::log.info "Tailscale persisted state found: reusing node registration without the auth key"
  fi

  bashio::log.info "Bringing Tailscale up (hostname ${hostname}, Tailscale SSH enabled)"
  startup_run_as_dev timeout "${TAILSCALE_UP_TIMEOUT_SECONDS}" tailscale "${up_args[@]}" </dev/null || status=$?

  if [ "${status}" -eq 0 ]; then
    bashio::log.info "Tailscale up: hostname ${hostname}, Tailscale SSH enabled"
    return 0
  fi
  if [ "${status}" -eq 124 ]; then
    bashio::log.warning "Tailscale up timed out after ${TAILSCALE_UP_TIMEOUT_SECONDS}s; continuing without Tailscale"
  else
    bashio::log.warning "Tailscale up failed (exit ${status}); continuing without Tailscale"
  fi
  return 0
}

tailscale_start() {
  local hostname state_existed=0 wait_status=0 daemon_pid

  if ! bashio::var.has_value "${STARTUP_OPTIONS[tailscale_auth_key]:-}"; then
    bashio::log.info "Tailscale disabled: no auth key configured"
    return 0
  fi

  hostname="${STARTUP_OPTIONS[tailscale_hostname]:-}"
  if ! bashio::var.has_value "${hostname}"; then
    hostname="${TAILSCALE_DEFAULT_HOSTNAME}"
  fi

  if [ -e "${TAILSCALE_STATE_FILE}" ]; then
    state_existed=1
  fi

  bashio::log.info "Tailscale enabled (hostname ${hostname})"

  if ! _tailscale_prepare; then
    bashio::log.warning "Tailscale setup failed: cannot prepare state directories or auth key; continuing without Tailscale"
    return 0
  fi

  # Launch the daemon synchronously so it exists before run.sh execs T3, then
  # hand its supervision to a background monitor.
  bashio::log.info "Starting Tailscale daemon (userspace networking, state=${TAILSCALE_STATE_DIR})"
  startup_run_as_dev tailscaled \
    --tun=userspace-networking \
    --state="${TAILSCALE_STATE_FILE}" \
    --socket="${TAILSCALE_SOCKET}" </dev/null &
  daemon_pid=$!

  _tailscale_wait_for_socket "${daemon_pid}" || wait_status=$?
  if [ "${wait_status}" -eq 1 ]; then
    bashio::log.warning "Tailscale daemon exited before opening ${TAILSCALE_SOCKET}; continuing without Tailscale"
    return 0
  fi
  if [ "${wait_status}" -ne 0 ]; then
    # The daemon is still alive but slow: keep monitoring it so a later exit is
    # logged, and let T3 Code start without waiting any longer.
    _tailscale_monitor_daemon "${daemon_pid}" </dev/null &
    bashio::log.warning "Tailscale daemon did not open ${TAILSCALE_SOCKET} within ${TAILSCALE_SOCKET_WAIT_SECONDS}s; continuing without Tailscale"
    return 0
  fi

  _tailscale_monitor_daemon "${daemon_pid}" </dev/null &

  # Detach the worker's stdin and return immediately: T3 Code starts now, and
  # the worker logs `tailscale up` success, failure or timeout whenever it
  # settles.
  ( _tailscale_up "${hostname}" "${state_existed}" ) </dev/null &
  bashio::log.info "Tailscale bring-up continues in the background; T3 Code startup is not blocked"
  return 0
}
