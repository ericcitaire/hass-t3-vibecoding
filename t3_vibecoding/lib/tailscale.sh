#!/usr/bin/env bash
# Tailscale module: optional userspace daemon and Tailscale SSH bring-up.

TAILSCALE_STATE_DIR="${TAILSCALE_STATE_DIR:-/data/tailscale}"
TAILSCALE_STATE_FILE="${TAILSCALE_STATE_FILE:-${TAILSCALE_STATE_DIR}/tailscaled.state}"
TAILSCALE_AUTH_KEY_FILE="${TAILSCALE_AUTH_KEY_FILE:-${TAILSCALE_STATE_DIR}/auth-key}"
TAILSCALE_SOCKET="${TAILSCALE_SOCKET:-/var/run/tailscale/tailscaled.sock}"
TAILSCALE_SOCKET_WAIT_SECONDS="${TAILSCALE_SOCKET_WAIT_SECONDS:-10}"
TAILSCALE_SOCKET_POLL_SECONDS="${TAILSCALE_SOCKET_POLL_SECONDS:-0.2}"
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

tailscale_start() {
  local hostname state_existed=0 wait_status=0 up_status=0 daemon_pid
  local -a up_args=()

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

  bashio::log.info "Starting Tailscale daemon (userspace networking, state=${TAILSCALE_STATE_DIR})"
  startup_run_as_dev tailscaled \
    --tun=userspace-networking \
    --state="${TAILSCALE_STATE_FILE}" \
    --socket="${TAILSCALE_SOCKET}" &
  daemon_pid=$!

  _tailscale_wait_for_socket "${daemon_pid}" || wait_status=$?
  if [ "${wait_status}" -eq 1 ]; then
    bashio::log.warning "Tailscale daemon exited before opening ${TAILSCALE_SOCKET}; continuing without Tailscale"
    return 0
  fi
  if [ "${wait_status}" -ne 0 ]; then
    bashio::log.warning "Tailscale daemon did not open ${TAILSCALE_SOCKET} within ${TAILSCALE_SOCKET_WAIT_SECONDS}s; continuing without Tailscale"
    return 0
  fi

  up_args=(up --ssh "--hostname=${hostname}" --accept-dns=false)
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
  startup_run_as_dev timeout "${TAILSCALE_UP_TIMEOUT_SECONDS}" tailscale "${up_args[@]}" || up_status=$?

  if [ "${up_status}" -eq 0 ]; then
    bashio::log.info "Tailscale up: hostname ${hostname}, Tailscale SSH enabled"
    return 0
  fi
  if [ "${up_status}" -eq 124 ]; then
    bashio::log.warning "Tailscale up timed out after ${TAILSCALE_UP_TIMEOUT_SECONDS}s; continuing without Tailscale"
  else
    bashio::log.warning "Tailscale up failed (exit ${up_status}); continuing without Tailscale"
  fi
  return 0
}
