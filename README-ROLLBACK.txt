URGENT — run this to fix your hotspot:

    sudo ~/hotspot-fix/rollback-hotspot-fix.sh

What went wrong:
- The keepalive service started the hotspot at boot BEFORE wlan1 connected,
  which broke NAT (clients get WiFi but no internet).
- Restarting systemd-logind disrupted your KDE session.
- The sleep inhibitor used an invalid flag and failed silently.

What the rollback does:
- Disables and stops the keepalive watchdog
- Removes the logind sleep override
- Stops all broken hotspot instances
- Waits for wlan1 to connect
- Starts a clean hotspot

Manual fallback if rollback fails:
    sudo create_ap --stop wlan0
    sudo create_ap --no-virt -c 6 wlan0 wlan1 letslove1emother chadlovesyou