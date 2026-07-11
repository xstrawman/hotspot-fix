#!/usr/bin/env bash
# Undo the broken hotspot-fix and restore a clean working hotspot.
set -uo pipefail

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    echo "Run with sudo: sudo $0"
    exit 1
fi

USER_HOME="/home/mountaindewurbest"
HOTSPOT_SRC="$USER_HOME/.local/bin/hotspot"
CREATE_AP="/usr/local/bin/create_ap"
[[ -x "$CREATE_AP" ]] || CREATE_AP="$USER_HOME/create_ap/create_ap"

echo "==> Stopping the keepalive watchdog"
systemctl disable --now hotspot-keepalive.service 2>/dev/null || true
pkill -f hotspot-keepalive 2>/dev/null || true

echo "==> Removing logind sleep override"
rm -f /etc/systemd/logind.conf.d/50-hotspot-no-idle-suspend.conf

echo "==> Stopping all hotspot processes"
"$CREATE_AP" --stop wlan0 2>/dev/null || true
"$CREATE_AP" --stop wlan1 2>/dev/null || true
pkill -f 'create_ap.*wlan0' 2>/dev/null || true
pkill -f 'hostapd.*wlan0' 2>/dev/null || true
pkill -f 'dnsmasq.*create_ap' 2>/dev/null || true
rm -f /run/hotspot.pid /run/hotspot/inhibit.pid
rm -rf /tmp/create_ap.wlan0.conf.* /tmp/create_ap.common.conf 2>/dev/null || true
sleep 2

echo "==> Waiting for wlan1 uplink"
for i in $(seq 1 30); do
    if iw dev wlan1 link 2>/dev/null | grep -q 'Connected to'; then
        echo "    wlan1 connected."
        break
    fi
    [[ "$i" -eq 30 ]] && echo "    WARNING: wlan1 not connected yet."
    sleep 1
done

echo "==> Installing hotspot script"
install -Dm755 "$HOTSPOT_SRC" /usr/local/bin/hotspot
[[ -x "$USER_HOME/create_ap/create_ap" ]] && install -Dm755 "$USER_HOME/create_ap/create_ap" /usr/local/bin/create_ap

echo "==> UFW route rules (if active)"
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q 'Status: active'; then
    ufw route allow in on wlan0 out on wlan1 2>/dev/null || true
    ufw route allow in on wlan1 out on wlan0 2>/dev/null || true
fi

echo "==> Starting hotspot"
if /usr/local/bin/hotspot start; then
    echo ""
    /usr/local/bin/hotspot status
    exit 0
fi

echo ""
echo "hotspot start failed — trying direct create_ap..."
if "$CREATE_AP" --no-virt -c 6 wlan0 wlan1 letslove1emother chadlovesyou; then
    echo "Hotspot started via create_ap."
    exit 0
fi

echo "FAILED. Check: sudo journalctl -b | tail -50"
exit 1