#!/system/bin/sh
# Android/F50Pro adaptation of ap-relay ap-tun-route.sh.
# Strategy routing: only forwarded traffic entering AP_IF is sent into mihomo TUN.
# Local processes (including ADB/Web/OTA and mihomo itself) do not match iif AP_IF.
# IPv4 only; IPv6 on AP_IF is disabled by ap-fw.sh.
. "$(dirname "$0")/lib.sh"
set -u

if [ "${PROXY_ENABLE:-1}" = "0" ]; then
	exit 0
fi

i=0
while [ "$i" -lt 50 ]; do
	ip link show "$TUN_DEV" >/dev/null 2>&1 && break
	sleep 0.2; i=$((i+1))
done
if ! ip link show "$TUN_DEV" >/dev/null 2>&1; then
	echo "ap-tun-route: TUN $TUN_DEV 未出现" >&2
	exit 1
fi
settle
if ! ip link show "$TUN_DEV" >/dev/null 2>&1; then
	echo "ap-tun-route: TUN $TUN_DEV 在等待后消失" >&2
	exit 1
fi
ip link set "$TUN_DEV" up 2>/dev/null || true

for f in /proc/sys/net/ipv4/conf/*/rp_filter; do echo 0 > "$f" 2>/dev/null || true; done

# Clean any old copies of our rule (by exact match and by our reserved priority).
while ip rule del iif "$AP_IF" lookup "$TABLE_ID" pref "$RULE_PREF" 2>/dev/null; do :; done
while ip rule del pref "$RULE_PREF" 2>/dev/null; do :; done
ip rule add iif "$AP_IF" lookup "$TABLE_ID" pref "$RULE_PREF"

ip route flush table "$TABLE_ID" 2>/dev/null || true
ip route replace "$AP_NET" dev "$AP_IF" table "$TABLE_ID"
ip route replace default dev "$TUN_DEV" table "$TABLE_ID"

echo "ap-tun-route: ok (pref=$RULE_PREF table=$TABLE_ID dev=$TUN_DEV)"
