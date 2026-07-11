#!/usr/bin/env bash
# Keep the hotspot alive: re-apply power fixes and restart if it dies.
set -euo pipefail

readonly HOTSPOT="/usr/local/bin/hotspot"
readonly CHECK_INTERVAL=60
readonly LOG_TAG="hotspot-keepalive"

log() {
    logger -t "$LOG_TAG" "$*"
}

reapply_power_fixes() {
    # wlan0 = internal AP radio, wlan1 = AX3000 uplink (current working layout).
    for iface in wlan0 wlan1; do
        [[ -d "/sys/class/net/$iface" ]] || continue
        iw dev "$iface" set power_save off 2>/dev/null || true
        iwconfig "$iface" power off 2>/dev/null || true
    done

    local usb_sysfs
    usb_sysfs=$(readlink -f /sys/class/net/wlan1/device 2>/dev/null || true)
    if [[ -n "$usb_sysfs" && -f "$usb_sysfs/power/control" ]]; then
        echo on >"$usb_sysfs/power/control" 2>/dev/null || true
        echo -1 >"$usb_sysfs/power/autosuspend_delay_ms" 2>/dev/null || true
    fi
}

hotspot_running() {
    if [[ -x "$HOTSPOT" ]] && "$HOTSPOT" status 2>/dev/null | grep -q 'running'; then
        return 0
    fi
    pgrep -f 'hostapd.*wlan0' >/dev/null 2>&1 && return 0
    command -v create_ap >/dev/null 2>&1 \
        && create_ap --list-running 2>/dev/null | grep -qE ' wlan0( |$)' && return 0
    return 1
}

main() {
    [[ $EUID -eq 0 ]] || { echo "Run as root." >&2; exit 1; }

    log "Keepalive started (check every ${CHECK_INTERVAL}s)"

    while true; do
        reapply_power_fixes

        if ! hotspot_running; then
            log "Hotspot not running — attempting restart"
            if "$HOTSPOT" start >>/var/log/hotspot-keepalive.log 2>&1; then
                log "Hotspot restarted successfully"
            else
                log "Hotspot restart failed — see /var/log/hotspot-keepalive.log"
            fi
        fi

        sleep "$CHECK_INTERVAL"
    done
}

main "$@"