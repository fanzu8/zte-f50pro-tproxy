#!/system/bin/sh
# Control web UI server (busybox httpd + CGI) on AP_IF only.
# Usage: ap-relay-web.sh start|stop|status
set -u
AP_RELAY_DIR=${AP_RELAY_DIR:-/data/adb/ap-relay}
BIN=$AP_RELAY_DIR/bin
LOG_DIR=$AP_RELAY_DIR/logs
WWW=$AP_RELAY_DIR/www
PIDFILE=$LOG_DIR/httpd.pid
BUSYBOX=/data/adb/magisk/busybox
. "$BIN/lib.sh" 2>/dev/null || exit 1

mkdir -p "$LOG_DIR"

input_rule_present() {
	_rules=$(iptables -S INPUT 2>/dev/null)
	case "$_rules" in
		*"-A INPUT -i $AP_IF -p tcp -m tcp --dport $CONTROL_PORT -m comment --comment ap-relay-web -j ACCEPT"*) return 0 ;;
	esac
	return 1
}

add_input_rule() {
	input_rule_present && return 0
	del_input_rule
	iptables -I INPUT 1 -i "$AP_IF" -p tcp --dport "$CONTROL_PORT" \
		-m comment --comment ap-relay-web -j ACCEPT
}

del_input_rule() {
	while iptables -D INPUT -i "$AP_IF" -p tcp --dport "$CONTROL_PORT" \
		-m comment --comment ap-relay-web -j ACCEPT 2>/dev/null; do :; done
}

pid_alive() {
	[ -r "$PIDFILE" ] || return 1
	_p=""
	IFS= read -r _p < "$PIDFILE" 2>/dev/null
	case "$_p" in ''|*[!0-9]*) return 1 ;; esac
	kill -0 "$_p" 2>/dev/null || return 1
	# Guard against stale pidfile PID reuse across reboot.
	[ -r "/proc/$_p/cmdline" ] || return 1
	_cmd=$("$BUSYBOX" tr '\0' ' ' < "/proc/$_p/cmdline" 2>/dev/null)
	case "$_cmd" in *httpd*) ;; *) return 1 ;; esac
	case "$_cmd" in *"$WWW"*) ;; *) return 1 ;; esac
	return 0
}

start() {
	[ -d "$WWW" ] || { echo "ap-relay-web: missing $WWW" >&2; return 1; }
	if pid_alive; then
		input_rule_present || add_input_rule
		return 0
	fi
	add_input_rule
	rm -f "$PIDFILE"
	"$BUSYBOX" sh -c 'trap "" HUP; echo $$ > "$1"; shift; exec "$@"' _ \
		"$PIDFILE" "$BUSYBOX" httpd -f -p "${UI_BIND}:${CONTROL_PORT}" -h "$WWW" \
		2>&1 | "$BIN/ap-relay-log.sh" web &
	_w=0
	while [ "$_w" -lt 20 ]; do
		sleep 0.2
		pid_alive && break
		_w=$((_w+1))
	done
	if pid_alive; then
		echo "ap-relay-web: started on ${UI_BIND}:${CONTROL_PORT}"
		return 0
	else
		echo "ap-relay-web: failed to start (see $AP_RELAY_LOG)" >&2
		return 1
	fi
}

stop() {
	if pid_alive; then
		_p=$(cat "$PIDFILE" 2>/dev/null)
		kill "$_p" 2>/dev/null || true
		sleep 0.2
		kill -9 "$_p" 2>/dev/null || true
	fi
	rm -f "$PIDFILE"
	del_input_rule
	echo "ap-relay-web: stopped"
}

case "${1:-status}" in
	start) start ;;
	stop) stop ;;
	status) if pid_alive; then echo "running pid=$(cat "$PIDFILE")"; else echo "stopped"; fi ;;
	*) echo "usage: $0 {start|stop|status}" >&2; exit 2 ;;
esac
