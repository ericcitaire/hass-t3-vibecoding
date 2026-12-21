#!/usr/bin/env bash
# Tailscale module: optional userspace daemon and Tailscale SSH bring-up.
# Internal implementation behind startup.sh; all inputs are passed explicitly.
#
# Bring-up is failure-safe and non-blocking for T3 Code: the daemon is launched
# before run.sh execs T3, the socket is awaited briefly, and `tailscale up`
# runs in a background worker with its own timeout. A slow daemon that opens
# its socket later is still brought up by a background worker. A slow, offline
# or broken Tailscale never delays or prevents T3 Code startup; every failure
# is logged as a warning instead. The auth key only ever reaches the CLI
# through a 0600 file, never through argv or the log.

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

# Log a non-fatal Tailscale warning; bring-up always continues instead of
# aborting T3 Code startup.
_tailscale_warn() {
  bashio::log.warning "$*"
  return 0
}

# Run a Tailscale CLI command as `dev` with a bounded timeout. A failure or
# timeout is logged as a warning carrying the caller's outcome text; the
# helper returns the command's exit status and never aborts T3 Code startup.
# Usage: _tailscale_run_bounded <run-as-dev> <timeout-seconds> <label> <outcome> <command...>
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

# Wait for the Tailscale daemon socket while the daemon is alive.
# Usage: _tailscale_wait_for_socket <pid> [<timeout-seconds>|none]
# Returns 0 when the socket is ready, 1 when the daemon exits first, and 2 when
# the deadline expires while the daemon is still alive. Omitting the timeout
# uses TAILSCALE_SOCKET_WAIT_SECONDS; "none" polls until the socket appears or
# the daemon exits.
_tailscale_wait_for_socket() {
  local pid="$1" timeout="${2-${TAILSCALE_SOCKET_WAIT_SECONDS}}" deadline=""

  if [ "${timeout}" != "none" ]; then
    deadline=$((SECONDS + timeout))
  fi

  while [ ! -e "${TAILSCALE_SOCKET}" ]; do
    if ! kill -0 "${pid}" 2>/dev/null; then
      wait "${pid}" 2>/dev/null || true
      return 1
    fi
    if [ -n "${deadline}" ] && [ "${SECONDS}" -ge "${deadline}" ]; then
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
  _tailscale_warn "Tailscale daemon exited; Tailscale is offline until the add-on restarts"
}

# Ask the local daemon for its backend state. Command failure, malformed JSON
# or a missing field returns an empty state so bring-up falls back to passing
# the configured auth key instead of blocking.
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

# Attempt the stale-route cleanup in the background so a configured start that
# never reaches `tailscale up` still makes the best-effort attempt without
# delaying T3 Code.
_tailscale_spawn_serve_cleanup() {
  local run_as_dev="$1" serve_effective="$2"

  ( _tailscale_clear_stale_serve_route "${run_as_dev}" "${serve_effective}" ) </dev/null &
}

# Background worker: bring the node up with a bounded timeout and log the
# outcome. Runs after tailscale_start returned, so T3 Code is never delayed.
_tailscale_up() {
  local run_as_dev="$1" hostname="$2" force_reauth="$3" serve_effective="$4"
  local backend_state=""
  local -a up_args=(up --ssh "--hostname=${hostname}" --accept-dns=false)

  if [ "${force_reauth}" = "true" ]; then
    # Recovery switch: re-authenticate even when the node reports Running,
    # so a node whose key expired or whose one-off key was replaced can be
    # re-enrolled with the currently configured key. The key reaches the CLI
    # through the 0600 file, never through argv or the log.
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

  # Best-effort, after the bring-up attempt so it never delays `tailscale up`,
  # and inside this background worker so it never delays T3 Code startup.
  _tailscale_clear_stale_serve_route "${run_as_dev}" "${serve_effective}"
  return 0
}

# Background worker for a slow daemon: keep polling for its socket while the
# daemon stays alive, then run the normal bring-up. The daemon monitor owns
# the exit warning, so this worker returns silently if the daemon exits first,
# still attempting the stale-route cleanup before it goes.
_tailscale_wait_and_up() {
  local pid="$1" run_as_dev="$2" hostname="$3" force_reauth="$4"
  local serve_effective="$5" socket_status=0

  _tailscale_wait_for_socket "${pid}" none || socket_status=$?
  if [ "${socket_status}" -ne 0 ]; then
    _tailscale_clear_stale_serve_route "${run_as_dev}" "${serve_effective}"
    return 0
  fi
  _tailscale_up "${run_as_dev}" "${hostname}" "${force_reauth}" "${serve_effective}"
}

tailscale_start() {
  local run_as_dev="$1" dev_uid="$2" dev_gid="$3" auth_key="$4"
  local hostname="$5" force_reauth="$6" serve_effective="$7"
  local socket_status=0 daemon_pid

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

  # Launch the daemon synchronously so it exists before run.sh execs T3, then
  # hand its supervision to a background monitor.
  bashio::log.info "Starting Tailscale daemon (userspace networking, state=${TAILSCALE_STATE_DIR})"
  "${run_as_dev}" tailscaled \
    --tun=userspace-networking \
    --state="${TAILSCALE_STATE_FILE}" \
    --socket="${TAILSCALE_SOCKET}" </dev/null &
  daemon_pid=$!

  _tailscale_wait_for_socket "${daemon_pid}" || socket_status=$?
  if [ "${socket_status}" -eq 1 ]; then
    _tailscale_warn "Tailscale daemon exited before opening ${TAILSCALE_SOCKET}; continuing without Tailscale"
    _tailscale_spawn_serve_cleanup "${run_as_dev}" "${serve_effective}"
    return 0
  fi

  _tailscale_monitor_daemon "${daemon_pid}" </dev/null &

  if [ "${socket_status}" -eq 2 ]; then
    # The daemon is alive but slow: keep polling in the background and run the
    # normal bring-up once the socket appears. T3 Code starts now.
    ( _tailscale_wait_and_up "${daemon_pid}" "${run_as_dev}" "${hostname}" "${force_reauth}" "${serve_effective}" ) </dev/null &
    _tailscale_warn "Tailscale daemon did not open ${TAILSCALE_SOCKET} within ${TAILSCALE_SOCKET_WAIT_SECONDS}s; continuing startup and waiting in the background"
    return 0
  fi

  # Detach the worker's stdin and return immediately: T3 Code starts now, and
  # the worker logs `tailscale up` success, failure or timeout whenever it
  # settles.
  ( _tailscale_up "${run_as_dev}" "${hostname}" "${force_reauth}" "${serve_effective}" ) </dev/null &
  bashio::log.info "Tailscale bring-up continues in the background; T3 Code startup is not blocked"
  return 0
}
