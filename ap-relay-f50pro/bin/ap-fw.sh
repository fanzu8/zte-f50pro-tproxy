#!/system/bin/sh
# F50Pro (Android 15 / iptables-legacy) firewall layer for ap-relay.
# Supports two modes (PROXY_MODE in ap-relay.conf):
#   tun      : DNS hijack + policy routing into mihomo TUN; TCP+UDP proxied.
#   redirect : DNS hijack + TCP REDIRECT to mihomo redir-port.
# Bypass selection (state.conf):
#   PROXY_USB=0 -> true USB clients bypass; PROXY_HOTSPOT=0 -> Wi-Fi clients bypass.
#   Bypass via client MAC learned on bridge port: nat RETURN + mangle fwmark -> UPLINK_IF (TUN mode).
. "$(dirname "$0")/lib.sh"
set -u

BUSYBOX=/data/adb/magisk/busybox
PROXY_MODE=${PROXY_MODE:-tun}

del_loop() {
	_t=$1; shift
	while iptables -t "$_t" -D "$@" 2>/dev/null; do :; done
}
del6_loop() {
	while ip6tables -D "$@" 2>/dev/null; do :; done
}

# Remove every filter rule tagged --comment ap-relay (exact token), regardless
# of TUN device name, so changing TUN_DEV does not
# leave stale ACCEPT rules for the old interface behind.
purge_filter_ap_rules() {
	for _ch in FORWARD INPUT; do
		iptables -S "$_ch" 2>/dev/null | while IFS= read -r _line; do
			case "$_line" in
				*"--comment ap-relay "*) ;;
				*) continue ;;
			esac
			_spec=${_line#-A $_ch }
			[ -n "$_spec" ] || continue
			# shellcheck disable=SC2086
			iptables -D "$_ch" $_spec 2>/dev/null || true
		done
	done
}

cleanup() {
	# nat chain + jump
	del_loop nat PREROUTING -i "$AP_IF" -m comment --comment ap-relay-nat -j AP_RELAY_NAT
	iptables -t nat -F AP_RELAY_NAT 2>/dev/null || true
	iptables -t nat -X AP_RELAY_NAT 2>/dev/null || true
	del_loop nat PREROUTING -i "$AP_IF" -m comment --comment ap-relay-dns -j AP_RELAY_DNS
	iptables -t nat -F AP_RELAY_DNS 2>/dev/null || true
	iptables -t nat -X AP_RELAY_DNS 2>/dev/null || true

	# filter FORWARD / INPUT
	purge_filter_ap_rules
	del_loop filter FORWARD -i "$AP_IF" -d "$FAKE_IP_NET" -p udp --dport "$QUIC_PORT" -m comment --comment ap-relay-quic -j REJECT
	del_loop filter FORWARD -i "$AP_IF" -p udp --dport "$QUIC_PORT" -m mark ! --mark "$USB_BYPASS_MARK/$USB_BYPASS_MASK" -m comment --comment ap-relay-quic -j REJECT
	del_loop filter FORWARD -i "$AP_IF" -o "$TUN_DEV" -m comment --comment ap-relay -j ACCEPT
	del_loop filter FORWARD -i "$TUN_DEV" -o "$AP_IF" -m comment --comment ap-relay -j ACCEPT
	del_loop filter FORWARD -i "$TUN_DEV" -m comment --comment ap-relay -j ACCEPT
	del_loop filter FORWARD -o "$TUN_DEV" -m comment --comment ap-relay -j ACCEPT
	del_loop filter INPUT -i "$TUN_DEV" -m comment --comment ap-relay -j ACCEPT
	del_loop filter INPUT -i "$AP_IF" -p tcp --dport "$UI_PORT" -m comment --comment ap-relay -j ACCEPT
	del_loop filter INPUT -i "$AP_IF" -p tcp --dport "$GLOBAL_PORT" -m comment --comment ap-relay -j ACCEPT
	del_loop filter INPUT -i "$AP_IF" -p udp --dport "$DNS_PORT" -m comment --comment ap-relay -j ACCEPT
	del_loop filter INPUT -i "$AP_IF" -p tcp --dport "$DNS_PORT" -m comment --comment ap-relay -j ACCEPT

	# WAN port blocks
	for _wp in "$GLOBAL_PORT" "$REDIR_PORT" "$UI_PORT" "$DNS_PORT" "$CONTROL_PORT"; do
		del_loop filter INPUT -i "$UPLINK_IF" -p tcp --dport "$_wp" -m comment --comment ap-relay-wan -j DROP
		del_loop filter INPUT -i "$UPLINK_IF" -p udp --dport "$_wp" -m comment --comment ap-relay-wan -j DROP
	done

	# mangle bypass chain
	del_loop mangle PREROUTING -i "$AP_IF" -m comment --comment ap-relay-usb -j AP_RELAY_USB
	iptables -t mangle -F AP_RELAY_USB 2>/dev/null || true
	iptables -t mangle -X AP_RELAY_USB 2>/dev/null || true

	# IPv6 block rules
	del6_loop FORWARD -i "$AP_IF" -m comment --comment ap-relay6 -j DROP
	del6_loop INPUT -i "$AP_IF" -p udp --dport "$DNS_STD_PORT" -m comment --comment ap-relay6 -j DROP
	del6_loop INPUT -i "$AP_IF" -p tcp --dport "$DNS_STD_PORT" -m comment --comment ap-relay6 -j DROP

	# policy routing leftovers
	while ip rule del pref "$USB_BYPASS_PREF" 2>/dev/null; do :; done
	while ip rule del pref "$RULE_PREF" 2>/dev/null; do :; done
	ip route flush table "$TABLE_ID" 2>/dev/null || true
}

apply_common_nat() {
	# nat chain: optional bypass + DNS hijack; returns bypass kind via _bk
	_bk=$(ap_bypass_kind)
	iptables -t nat -N AP_RELAY_NAT 2>/dev/null || true
	iptables -t nat -F AP_RELAY_NAT
	if [ "$_bk" = "all" ]; then
		iptables -t nat -A AP_RELAY_NAT -m comment --comment ap-relay-bypass -j RETURN
	elif [ "$_bk" != "none" ]; then
		ap_bypass_macs | while IFS= read -r _mac; do
			[ -n "$_mac" ] || continue
			iptables -t nat -A AP_RELAY_NAT -m mac --mac-source "$_mac" \
				-m comment --comment ap-relay-usb -j RETURN
		done
	fi
	iptables -t nat -A AP_RELAY_NAT -p udp --dport "$DNS_STD_PORT" \
		-m comment --comment ap-relay -j REDIRECT --to-ports "$DNS_PORT"
	iptables -t nat -A AP_RELAY_NAT -p tcp --dport "$DNS_STD_PORT" \
		-m comment --comment ap-relay -j REDIRECT --to-ports "$DNS_PORT"
	iptables -t nat -I PREROUTING 1 -i "$AP_IF" \
		-m comment --comment ap-relay-nat -j AP_RELAY_NAT
}

apply_common_input_v6_wan() {
	iptables -I INPUT 1 -i "$AP_IF" -p tcp --dport "$UI_PORT" -m comment --comment ap-relay -j ACCEPT
	iptables -I INPUT 1 -i "$AP_IF" -p tcp --dport "$GLOBAL_PORT" -m comment --comment ap-relay -j ACCEPT
	iptables -I INPUT 1 -i "$AP_IF" -p udp --dport "$DNS_PORT" -m comment --comment ap-relay -j ACCEPT
	iptables -I INPUT 1 -i "$AP_IF" -p tcp --dport "$DNS_PORT" -m comment --comment ap-relay -j ACCEPT
	for _wp in "$GLOBAL_PORT" "$REDIR_PORT" "$UI_PORT" "$DNS_PORT" "$CONTROL_PORT"; do
		iptables -I INPUT 1 -i "$UPLINK_IF" -p tcp --dport "$_wp" -m comment --comment ap-relay-wan -j DROP
		iptables -I INPUT 1 -i "$UPLINK_IF" -p udp --dport "$_wp" -m comment --comment ap-relay-wan -j DROP
	done
	echo 1 > "/proc/sys/net/ipv6/conf/$AP_IF/disable_ipv6" 2>/dev/null || true
	if command -v ip6tables >/dev/null 2>&1; then
		ip6tables -I FORWARD 1 -i "$AP_IF" -m comment --comment ap-relay6 -j DROP
		ip6tables -I INPUT 1 -i "$AP_IF" -p udp --dport "$DNS_STD_PORT" -m comment --comment ap-relay6 -j DROP
		ip6tables -I INPUT 1 -i "$AP_IF" -p tcp --dport "$DNS_STD_PORT" -m comment --comment ap-relay6 -j DROP
	fi
}

apply_redirect() {
	apply_common_nat
	# private/reserved destinations direct
	for _net in $BYPASS_PRIVATE_NETS; do
		iptables -t nat -A AP_RELAY_NAT -d "$_net" -m comment --comment ap-relay -j RETURN
	done
	iptables -t nat -A AP_RELAY_NAT -p tcp -m comment --comment ap-relay -j REDIRECT --to-ports "$REDIR_PORT"
	iptables -I FORWARD 1 -i "$AP_IF" -d "$FAKE_IP_NET" -p udp --dport "$QUIC_PORT" \
		-m comment --comment ap-relay-quic -j REJECT
	apply_common_input_v6_wan
	if ! iptables -t nat -S PREROUTING 2>/dev/null | grep -q 'ap-relay-nat' ||
	   ! iptables -t nat -S AP_RELAY_NAT 2>/dev/null | grep -q -- "--to-ports $REDIR_PORT"; then
		echo "ap-fw: redirect apply verification failed" >&2
		exit 1
	fi
	echo "ap-fw: applied (mode=redirect port=$REDIR_PORT bypass=$_bk)"
}

apply_tun() {
	apply_common_nat
	_bk=$(ap_bypass_kind)
	# mangle: mark bypass clients so the USB_BYPASS_PREF rule sends them to UPLINK_IF
	if [ "$_bk" != "none" ]; then
		iptables -t mangle -N AP_RELAY_USB 2>/dev/null || true
		iptables -t mangle -F AP_RELAY_USB
		if [ "$_bk" = "all" ]; then
			iptables -t mangle -A AP_RELAY_USB -m comment --comment ap-relay-bypass \
				-j MARK --set-xmark "$USB_BYPASS_MARK/$USB_BYPASS_MASK"
		else
			ap_bypass_macs | while IFS= read -r _mac; do
				[ -n "$_mac" ] || continue
				iptables -t mangle -A AP_RELAY_USB -m mac --mac-source "$_mac" \
					-m comment --comment ap-relay-usb -j MARK --set-xmark "$USB_BYPASS_MARK/$USB_BYPASS_MASK"
			done
		fi
		iptables -t mangle -I PREROUTING 1 -i "$AP_IF" \
			-m comment --comment ap-relay-usb -j AP_RELAY_USB
		while ip rule del pref "$USB_BYPASS_PREF" 2>/dev/null; do :; done
		ip rule add fwmark "$USB_BYPASS_MARK/$USB_BYPASS_MASK" lookup "$UPLINK_IF" pref "$USB_BYPASS_PREF"
	fi
	# forward into/out of TUN
	iptables -I FORWARD 1 -i "$AP_IF" -o "$TUN_DEV" -m comment --comment ap-relay -j ACCEPT
	iptables -I FORWARD 1 -i "$TUN_DEV" -o "$AP_IF" -m comment --comment ap-relay -j ACCEPT
	iptables -I FORWARD 1 -i "$TUN_DEV" -m comment --comment ap-relay -j ACCEPT
	iptables -I FORWARD 1 -o "$TUN_DEV" -m comment --comment ap-relay -j ACCEPT
	# QUIC reject for proxied clients (matches ap-relay template), bypass marked packets exempt
	iptables -I FORWARD 1 -i "$AP_IF" -p udp --dport "$QUIC_PORT" \
		-m mark ! --mark "$USB_BYPASS_MARK/$USB_BYPASS_MASK" \
		-m comment --comment ap-relay-quic -j REJECT
	# INPUT: TUN loopback (mixed/system stack) + services
	iptables -I INPUT 1 -i "$TUN_DEV" -m comment --comment ap-relay -j ACCEPT
	apply_common_input_v6_wan
	if ! iptables -t nat -S PREROUTING 2>/dev/null | grep -q 'ap-relay-nat' ||
	   ! iptables -S FORWARD 2>/dev/null | grep -q -- "-o $TUN_DEV .*ap-relay"; then
		echo "ap-fw: tun apply verification failed" >&2
		exit 1
	fi
	echo "ap-fw: applied (mode=tun dev=$TUN_DEV bypass=$_bk)"
}

apply() {
	if [ "${PROXY_ENABLE:-1}" = "0" ]; then
		cleanup
		echo "ap-fw: proxy disabled, rules cleaned"
		exit 0
	fi
	echo 1 > /proc/sys/net/ipv4/ip_forward 2>/dev/null || true
	cleanup
	if [ "$PROXY_MODE" = "redirect" ]; then
		apply_redirect
	else
		apply_tun
	fi
}

case "${1:-apply}" in
	apply) apply ;;
	cleanup) cleanup; echo "ap-fw: cleaned" ;;
	*) echo "usage: $0 [apply|cleanup]" >&2; exit 2 ;;
esac
