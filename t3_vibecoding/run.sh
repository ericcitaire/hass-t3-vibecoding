#!/usr/bin/with-contenv bashio
set -e

# shellcheck source=/dev/null
source /usr/local/lib/t3-vibecoding/startup.sh
# shellcheck source=/dev/null
source /usr/local/lib/t3-vibecoding/credentials.sh
# shellcheck source=/dev/null
source /usr/local/lib/t3-vibecoding/tailscale.sh

startup_load_options
startup_prepare_home
startup_start_watchdog_probe
credentials_env
startup_log_versions
credentials_apply
tailscale_start

startup_exec_t3
