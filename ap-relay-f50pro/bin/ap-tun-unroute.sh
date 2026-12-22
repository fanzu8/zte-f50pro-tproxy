#!/system/bin/sh
# Remove ap-relay policy routing; traffic falls back to Android native tethering.
. "$(dirname "$0")/lib.sh"
while ip rule del iif "$AP_IF" lookup "$TABLE_ID" pref "$RULE_PREF" 2>/dev/null; do :; done
while ip rule del pref "$RULE_PREF" 2>/dev/null; do :; done
ip route flush table "$TABLE_ID" 2>/dev/null || true

# USB bypass rule (fwmark -> UPLINK_IF)
while ip rule del pref "$USB_BYPASS_PREF" 2>/dev/null; do :; done
