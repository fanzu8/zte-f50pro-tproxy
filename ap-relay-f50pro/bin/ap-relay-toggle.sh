#!/system/bin/sh
# Control state for ap-relay on F50Pro.
# Usage: ap-relay-toggle.sh on|off|toggle|usb-on|usb-off|status|apply
# State is persisted in state.conf:
#   PROXY_ENABLE=1|0   global transparent proxy switch
#   PROXY_USB=0|1      0 = USB clients bypass mihomo (default), 1 = USB also proxied
set -u
AP_RELAY_DIR=${AP_RELAY_DIR:-/data/adb/ap-relay}
BIN=$AP_RELAY_DIR/bin
STATE=$AP_RELAY_DIR/state.conf
. "$BIN/lib.sh" 2>/dev/null || exit 1
set -u

read_state() {
	PROXY_ENABLE=1
	PROXY_USB=0
	PROXY_HOTSPOT=1
	[ -r "$STATE" ] && . "$STATE"
	PROXY_ENABLE=${PROXY_ENABLE:-1}
	PROXY_USB=${PROXY_USB:-0}
	PROXY_HOTSPOT=${PROXY_HOTSPOT:-1}
}

write_state() {
	umask 077
	printf 'PROXY_ENABLE=%s\nPROXY_USB=%s\nPROXY_HOTSPOT=%s\n' "$PROXY_ENABLE" "$PROXY_USB" "$PROXY_HOTSPOT" > "$STATE.tmp"
	chmod 600 "$STATE.tmp"
	mv -f "$STATE.tmp" "$STATE"
}

do_sync() {
	ap_capture "$BIN/ap-relay-service.sh" sync
	_rc=$?
	_out=$_ap_cap_out
	if [ "$_rc" != "0" ]; then
		[ -n "$_out" ] || _out="操作失败（详见 /data/adb/ap-relay/logs/ap-relay.log）"
		printf '%s\n' "$_out" >&2
		return 1
	fi
	return 0
}

apply_and_status() {
	do_sync
	_rc=$?
	"$BIN/ap-relay-service.sh" status
	return $_rc
}

cmd=${1:-status}
read_state
case "$cmd" in
	on)      PROXY_ENABLE=1; write_state; apply_and_status ;;
	off)     PROXY_ENABLE=0; write_state; apply_and_status ;;
	toggle)  [ "$PROXY_ENABLE" = "1" ] && PROXY_ENABLE=0 || PROXY_ENABLE=1; write_state; apply_and_status ;;
	usb-on)  PROXY_USB=1; write_state; apply_and_status ;;
	usb-off) PROXY_USB=0; write_state; apply_and_status ;;
	hotspot-on)  PROXY_HOTSPOT=1; write_state; apply_and_status ;;
	hotspot-off) PROXY_HOTSPOT=0; write_state; apply_and_status ;;
	set)
		# set <proxy 0|1> <usb 0|1> <hotspot 0|1>
		case "${2:-}" in 0|1) PROXY_ENABLE=$2 ;; *) exit 2 ;; esac
		case "${3:-}" in 0|1) PROXY_USB=$3 ;; *) exit 2 ;; esac
		case "${4:-}" in 0|1) PROXY_HOTSPOT=$4 ;; *) exit 2 ;; esac
		write_state; apply_and_status ;;
	status)  "$BIN/ap-relay-service.sh" status ;;
	apply)   do_sync ;;
	*) echo "usage: $0 {on|off|toggle|usb-on|usb-off|hotspot-on|hotspot-off|set 0|1 0|1 0|1|status|apply}" >&2; exit 2 ;;
esac

