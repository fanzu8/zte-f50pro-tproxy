#!/system/bin/sh
# Local DNS for bypassed/direct LAN clients.
#
# Android's netd tethering dnsmasq is started with a stdin control pipe; on this
# Android 15 / UMS9632 build that pipe is at EOF and the Android dnsmasq patch
# spins in check_android_listeners()/set_dns_listeners() at ~85-90% of one CPU
# core without serving traffic. We keep netd's instance stopped and run a
# local dnsmasq with a held-open stdin pipe instead.
#
# Usage: ap-relay-dns.sh ensure | start | stop | status
set -u
AP_RELAY_DIR=${AP_RELAY_DIR:-/data/adb/ap-relay}
BIN=$AP_RELAY_DIR/bin
LOG_DIR=$AP_RELAY_DIR/logs
PIDFILE=$LOG_DIR/ap-dnsmasq.pid
KEEP_PID=$LOG_DIR/ap-dns-keep.pid
DNSMASQ=/system/bin/dnsmasq
BUSYBOX=/data/adb/magisk/busybox
. "$BIN/lib.sh" 2>/dev/null || exit 1
set -u
mkdir -p "$LOG_DIR"

AP_DNS_LISTEN_IP=${AP_IP:-}
UPSTREAM=${CLIENT_DNS_UPSTREAM:-}
LO_IP=${LOOPBACK_IP:-}
PORTAL_DOMAIN=${PORTAL_DOMAIN:-}
[ -n "$AP_DNS_LISTEN_IP" ] || { echo "ap-relay-dns: missing AP_IP" >&2; exit 1; }
[ -n "$UPSTREAM" ] || { echo "ap-relay-dns: missing CLIENT_DNS_UPSTREAM" >&2; exit 1; }
[ -n "$LO_IP" ] || { echo "ap-relay-dns: missing LOOPBACK_IP" >&2; exit 1; }
[ -n "${DNS_STD_PORT:-}" ] || { echo "ap-relay-dns: missing DNS_STD_PORT" >&2; exit 1; }
[ -n "$PORTAL_DOMAIN" ] || { echo "ap-relay-dns: missing PORTAL_DOMAIN" >&2; exit 1; }

pid_is_ours() {
	_p=${1:-}
	case "$_p" in ''|*[!0-9]*) return 1 ;; esac
	kill -0 "$_p" 2>/dev/null || return 1
	[ -r "/proc/$_p/cmdline" ] || return 1
	_cmd=$("$BUSYBOX" tr '\0' ' ' < "/proc/$_p/cmdline" 2>/dev/null)
	case "$_cmd" in
		*"$PIDFILE"*) return 0 ;;
		*) return 1 ;;
	esac
}

ours_alive() {
	[ -r "$PIDFILE" ] || return 1
	_p=""
	IFS= read -r _p < "$PIDFILE" 2>/dev/null
	pid_is_ours "$_p"
}

kill_foreign() {
	# netd's dnsmasq has --listen-mark and no ap-relay pidfile path.
	# Skip our own pid and zombies (zombie cmdline is empty).
	_ours=""
	[ -r "$PIDFILE" ] && IFS= read -r _ours < "$PIDFILE" 2>/dev/null
	for _p in $("$BUSYBOX" pidof dnsmasq 2>/dev/null); do
		[ "$_p" = "$_ours" ] && continue
		[ -r "/proc/$_p/cmdline" ] || continue
		[ -r "/proc/$_p/stat" ] || continue
		_st=""
		IFS= read -r _st < "/proc/$_p/stat" 2>/dev/null
		case "$_st" in *") Z "*) continue ;; esac
		_cmd=$("$BUSYBOX" tr '\0' ' ' < "/proc/$_p/cmdline" 2>/dev/null)
		case "$_cmd" in
			*dnsmasq*--listen-mark*)
				case "$_cmd" in
					*"$PIDFILE"*) ;;
					*) kill "$_p" 2>/dev/null || true ;;
				esac
				;;
		esac
	done
}

start_dns() {
	rm -f "$PIDFILE" 2>/dev/null || true
	_srv=""
	for _s in $UPSTREAM; do
		_srv="$_srv --server=$_s"
	done
	# The writer shell keeps the pipe write end open forever (no data written),
	# so Android dnsmasq's check_android_listeners() blocks in read() instead of
	# spinning on EOF. All fds are detached from the caller.
	(
		trap '' HUP
		"$BUSYBOX" sh -c 'echo $$ > "$1"; while :; do sleep 3600; done' _ "$KEEP_PID" |
			exec "$DNSMASQ" --keep-in-foreground --no-resolv --no-poll --no-hosts \
				--bind-interfaces --listen-address="$AP_DNS_LISTEN_IP" \
				--listen-address="$LO_IP" --port="$DNS_STD_PORT" --user=dns_tether \
				--listen-mark 0xf0063 \
				--address="/$PORTAL_DOMAIN/$AP_DNS_LISTEN_IP" \
				$_srv --cache-size=1000 --pid-file="$PIDFILE"
	) </dev/null 2>&1 | "$BIN/ap-relay-log.sh" dns &
	_i=0
	while [ "$_i" -lt 25 ]; do
		if ours_alive; then
			_p=$(cat "$PIDFILE" 2>/dev/null)
			echo "ap-dns: started pid=$_p upstream='$UPSTREAM'"
			return 0
		fi
		_i=$((_i + 1))
		sleep 0.2
	done
	echo "ap-dns: failed to start (see $AP_RELAY_LOG)" >&2
	return 1
}

stop_dns() {
	_p=$(cat "$PIDFILE" 2>/dev/null)
	if pid_is_ours "$_p"; then
		kill "$_p" 2>/dev/null || true
		echo "ap-dns: stopped pid=$_p"
	fi
	_k=$(cat "$KEEP_PID" 2>/dev/null)
	if [ -n "$_k" ] && kill -0 "$_k" 2>/dev/null; then
		kill "$_k" 2>/dev/null || true
	fi
	rm -f "$PIDFILE" "$KEEP_PID" 2>/dev/null || true
}

case "${1:-status}" in
	ensure)
		if ours_alive; then
			# cheap check for a respawned netd dnsmasq (pidof only)
			kill_foreign
			exit 0
		fi
		kill_foreign
		stop_dns >/dev/null 2>&1 || true
		sleep 0.2
		start_dns
		;;
	start)
		kill_foreign
		if ours_alive; then
			exit 0
		fi
		stop_dns >/dev/null 2>&1 || true
		sleep 0.2
		start_dns
		;;
	stop)
		stop_dns
		;;
	status)
		if ours_alive; then
			echo "ap-dns: running pid=$(cat "$PIDFILE")"
		else
			echo "ap-dns: stopped"
		fi
		;;
	*) echo "usage: $0 {ensure|start|stop|status}" >&2; exit 2 ;;
esac
