#!/usr/bin/env bash
# Remove all hotspot / dual-WiFi customizations and restore normal WiFi.
# Run: sudo bash /home/mountaindewurbest/remove-all-hotspot-changes.sh
set -euo pipefail

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "Run with sudo:"
  echo "  sudo bash $0"
  exit 1
fi

USER_HOME="/home/mountaindewurbest"
echo "==> Stopping hotspot / create_ap / hostapd / dnsmasq leftovers"

# Prefer installed binaries if present
for stop_cmd in \
  "/usr/local/bin/create_ap --stop wlan0" \
  "/usr/local/bin/create_ap --stop wlan1" \
  "/usr/local/bin/create_ap --stop ap0" \
  "$USER_HOME/create_ap/create_ap --stop wlan0" \
  "$USER_HOME/create_ap/create_ap --stop wlan1" \
  "/usr/local/bin/hotspot stop"
do
  # shellcheck disable=SC2086
  $stop_cmd 2>/dev/null || true
done

pkill -f 'create_ap' 2>/dev/null || true
pkill -f 'hostapd' 2>/dev/null || true
pkill -f 'hotspot-keepalive' 2>/dev/null || true
# Only kill dnsmasq instances started by create_ap (not system-wide if any)
pkill -f 'dnsmasq.*create_ap' 2>/dev/null || true
pkill -f 'dnsmasq.*/tmp/create_ap' 2>/dev/null || true

echo "==> Disabling and removing systemd units"
systemctl disable --now hotspot-keepalive.service 2>/dev/null || true
systemctl disable --now wlan0-ensure-managed.service 2>/dev/null || true
systemctl disable --now create_ap.service 2>/dev/null || true
systemctl disable --now hostapd.service 2>/dev/null || true

rm -f /etc/systemd/system/hotspot-keepalive.service
rm -f /etc/systemd/system/wlan0-ensure-managed.service
rm -f /etc/systemd/logind.conf.d/50-hotspot-no-idle-suspend.conf
rmdir /etc/systemd/logind.conf.d 2>/dev/null || true
systemctl daemon-reload

echo "==> Removing installed scripts and configs"
rm -f /usr/local/bin/hotspot
rm -f /usr/local/bin/hotspot-keepalive
rm -f /usr/local/bin/create_ap
rm -f /usr/local/bin/ensure-wlan0-managed
rm -f /etc/create_ap.conf
rm -f /etc/udev/rules.d/99-mt7921u-no-autosuspend.rules
rm -f /etc/modprobe.d/mt7921u.conf
rm -f /var/log/hotspot.log /var/log/hotspot-keepalive.log
rm -f /run/hotspot.pid
rm -rf /run/hotspot 2>/dev/null || true
rm -f /tmp/create_ap.all.lock
rm -rf /tmp/create_ap.* 2>/dev/null || true

echo "==> Restoring NetworkManager.conf (drop hotspot unmanaged rules)"
NM_CONF="/etc/NetworkManager/NetworkManager.conf"
if [[ -f "$NM_CONF" ]]; then
  # Remove unmanaged-devices line(s) that mention ap0/wlan0 from our setup
  if grep -qE '^unmanaged-devices=' "$NM_CONF"; then
    # Drop the whole unmanaged-devices keyfile section entry if only ap0/wlan
    python3 - <<'PY' || true
from pathlib import Path
p = Path("/etc/NetworkManager/NetworkManager.conf")
text = p.read_text()
lines = text.splitlines(keepends=True)
out = []
for line in lines:
    if line.startswith("unmanaged-devices="):
        val = line.split("=", 1)[1].strip()
        parts = [x.strip() for x in val.split(",") if x.strip()]
        keep = [x for x in parts if x not in (
            "interface-name:ap0",
            "interface-name:wlan0",
            "interface-name:wlan1",
        )]
        if keep:
            out.append("unmanaged-devices=" + ",".join(keep) + "\n")
        # else drop the line entirely
        continue
    out.append(line)
# Drop empty [keyfile] section if nothing left under it
cleaned = []
i = 0
while i < len(out):
    if out[i].strip() == "[keyfile]":
        j = i + 1
        body = []
        while j < len(out) and not out[j].startswith("["):
            if out[j].strip():
                body.append(out[j])
            j += 1
        if body:
            cleaned.append(out[i])
            cleaned.extend(body)
        i = j
        continue
    cleaned.append(out[i])
    i += 1
p.write_text("".join(cleaned))
PY
  fi
fi

echo "==> Resetting IP forwarding and leftover NAT (best-effort)"
sysctl -w net.ipv4.ip_forward=0 >/dev/null || true
# Clear common create_ap iptables leftovers if iptables present
if command -v iptables >/dev/null 2>&1; then
  iptables -t nat -F 2>/dev/null || true
  iptables -t nat -X 2>/dev/null || true
  # Do not flush filter table fully — docker may own chains; only drop MASQUERADE if we can
fi
# nft: leave docker alone; only delete create_ap-style tables if present
if command -v nft >/dev/null 2>&1; then
  nft list tables 2>/dev/null | while read -r _ family name; do
    case "$name" in
      create_ap*|hotspot*) nft delete table "$family" "$name" 2>/dev/null || true ;;
    esac
  done
fi

echo "==> Reloading udev + NetworkManager"
udevadm control --reload-rules 2>/dev/null || true
udevadm trigger 2>/dev/null || true

# Ensure wlan0 is managed
if command -v nmcli >/dev/null 2>&1; then
  nmcli general reload 2>/dev/null || systemctl reload NetworkManager 2>/dev/null || systemctl restart NetworkManager
  sleep 1
  if ip link show wlan0 >/dev/null 2>&1; then
    nmcli device set wlan0 managed yes 2>/dev/null || true
    ip link set wlan0 up 2>/dev/null || true
  fi
  if ip link show wlan1 >/dev/null 2>&1; then
    nmcli device set wlan1 managed yes 2>/dev/null || true
    ip link set wlan1 up 2>/dev/null || true
  fi
fi

# Reload mt7921u driver stack so a re-plugged adapter can bind cleanly
echo "==> Reloading MediaTek USB WiFi driver (mt7921u)"
modprobe -r mt7921u 2>/dev/null || true
modprobe -r mt792x_usb 2>/dev/null || true
modprobe mt7921u 2>/dev/null || true

echo
echo "==== Status ===="
echo "Interfaces:"
ip -br link
echo
echo "WiFi phys:"
iw dev 2>/dev/null || true
echo
echo "NetworkManager devices:"
nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device status 2>/dev/null || true
echo
echo "USB WiFi (MediaTek 0e8d:7961):"
if lsusb | grep -qi '0e8d:7961'; then
  lsusb | grep -i '0e8d:7961'
  echo "  Adapter is present on USB bus."
else
  echo "  NOT present. Unplug the USB WiFi (or hub), wait 5s, plug back in."
  echo "  Then run:  ip link; nmcli device"
fi
echo
echo "Done. Hotspot system changes removed."
echo "Internal Intel WiFi should be normal NetworkManager-managed wlan0."
echo "If USB adapter still missing after re-plug, reboot once."
