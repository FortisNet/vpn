#!/bin/sh
# Optional scheduled entry point for an isolated Apple Silicon lab host.
# No USB targets, live notifications, production credentials or uploads.
set -eu
umask 077
cd "$(dirname "$0")/.."
if [ "${FORTIS_DISPOSABLE_LAB:-}" != yes ]; then
  echo 'Requires FORTIS_DISPOSABLE_LAB=yes on the dedicated emulator host.' >&2
  exit 2
fi
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export PATH="$ANDROID_HOME/platform-tools:$PATH"
devices=$(adb devices)
if printf '%s\n' "$devices" | tail -n +2 | grep -q '[^[:space:]]'; then
  echo 'Lab unavailable. Disconnect all other adb devices before starting.' >&2
  exit 2
fi
mkdir -p build/lifecycle
lock=build/lifecycle/.scheduled
mkdir "$lock" || exit 2
trap 'rmdir "$lock"' EXIT
trap 'exit 2' INT TERM HUP
# A new AVD per row keeps policy, account-free fixture and deadline isolated.
# Preserve failures even when a later row or replay succeeds.
failed=0
for api in ${FORTIS_LAB_APIS:-34 35 36}; do
  case "$api" in 34|35|36) ;; *) exit 2 ;; esac
  export FORTIS_LAB_API="$api"
  for trial in free_recovery_stress free_death_lockdown routing blocking; do
    case "$trial" in
      routing) set -- dns_direct dns_encrypted dns_private_opportunistic dns_private_hostname ipv6_blackhole wifi_cellular ipv6_after_switch doze ;;
      blocking) set -- doze_lockdown doze_boot_lockdown process_kill_all_lockdown ;;
      *) set -- "$trial" ;;
    esac
    log=$(mktemp build/lifecycle/private.XXXXXXXX)
    printf 'API %s %s\n' "$api" "$trial"
    if ! sh tool/lifecycle-android.sh "$@" >"$log" 2>&1; then failed=1; fi
    folder=$(sed -n 's/^Results in //p' "$log" | tail -1)
    if [ -z "$folder" ] || [ ! -s "$folder/results.json" ]; then
      echo 'Missing lab evidence' >&2
      exit 2
    fi
    python3 -B tool/protection_report.py "$folder" --expect "$@" || failed=1
  done
done
exit "$failed"
