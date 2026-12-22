#!/system/bin/sh
# F50Pro service manager + watchdog for ap-relay (TUN/redirect modes, no systemd).
# Paths: /data/adb/ap-relay
# Commands: boot | sync | start | stop | restart | ensure-web | stop-mihomo | status | watchdog
set -u

AP_RELAY_DIR=${AP_RELAY_DIR:-/data/adb/ap-relay}
BIN=$AP_RELAY_DIR/bin
MIHOME_DIR=$AP_RELAY_DIR/mihomo
CONF=$MIHOME_DIR/config.gen.yaml
STATE=$AP_RELAY_DIR/state.conf
LOG_DIR=$AP_RELAY_DIR/logs
ERRFILE=$LOG_DIR/last_error
BUSYBOX=/data/adb/magisk/busybox

. "$BIN/lib.sh" 2>/dev/null || exit 1
set -u
case "${DNS_LISTEN:-}" in *:*) _dp=${DNS_LISTEN##*:} ;; *) _dp=${DNS_PORT:-} ;; esac
DNS_PORT=${DNS_PORT:-$_dp}

mkdir -p "$LOG_DIR" "$MIHOME_DIR/providers"

log() {
	ap_log service info "$*"
}

log_warn() {
	ap_log service warn "$*"
}

log_error() {
	ap_log service error "$*"
}

fail_msg() {
	log_error "$*"
	echo "$*" > "$ERRFILE" 2>/dev/null || true
	return 1
}

read_state() {
	# Long-running watchdog must pick up ap-relay.conf changes (mode/TUN/stack)
	# made by the UI or helper scripts, not only state.conf.
	[ -r "$BIN/lib.sh" ] && . "$BIN/lib.sh"
	PROXY_ENABLE=1
	PROXY_USB=0
	PROXY_HOTSPOT=1
	[ -r "$STATE" ] && . "$STATE"
	PROXY_ENABLE=${PROXY_ENABLE:-1}
	PROXY_USB=${PROXY_USB:-0}
	PROXY_HOTSPOT=${PROXY_HOTSPOT:-1}
}

pidfile_alive() {
	[ -n "${1:-}" ] || return 1
	[ -r "$1" ] || return 1
	_p=""
	IFS= read -r _p < "$1" 2>/dev/null
	case "$_p" in ''|*[!0-9]*) return 1 ;; esac
	kill -0 "$_p" 2>/dev/null
}

pid_alive() {
	pidfile_alive "${1:-}" || return 1
	# Guard against stale pidfile PID reuse across reboot (full check only).
	[ -r "/proc/$_p/cmdline" ] || return 1
	_cmd=$("$BUSYBOX" tr '\0' ' ' < "/proc/$_p/cmdline" 2>/dev/null)
	case "$_cmd" in *mihomo*) ;; *) return 1 ;; esac
	case "$_cmd" in *"$MIHOME_DIR"*) ;; *) return 1 ;; esac
	return 0
}

port_open() {
	ss -lnt 2>/dev/null | grep -q ":$1 "
}

wait_ports() {
	_i=0
	while [ "$_i" -lt 60 ]; do
		_ok=1
		_want="$GLOBAL_PORT $UI_PORT $DNS_PORT"
		[ "$PROXY_MODE" = "redirect" ] && _want="$_want $REDIR_PORT"
		for _p in $_want; do
			port_open "$_p" || _ok=0
		done
		[ "$_ok" = "1" ] && return 0
		_i=$((_i+1)); sleep 0.5
	done
	return 1
}

wait_tun() {
	_i=0
	while [ "$_i" -lt 60 ]; do
		ip link show "$TUN_DEV" >/dev/null 2>&1 && return 0
		_i=$((_i+1)); sleep 0.2
	done
	return 1
}

cleanup_all() {
	ap_run_tagged fw "$BIN/ap-fw.sh" cleanup || true
	ap_run_tagged route "$BIN/ap-tun-unroute.sh" || true
}

start_mihomo() {
	read_state
	if pid_alive "$LOG_DIR/mihomo.pid"; then
		return 0
	fi
	[ -f "$CONF" ] || { log_error "config missing: $CONF"; return 1; }
	[ -x "$BIN/mihomo" ] || { log_error "binary missing: $BIN/mihomo"; return 1; }
	rotate_ap_relay_log || log_warn "ap-relay.log rotation failed"
	"$BUSYBOX" pkill -f "^$BIN/mihomo -d $MIHOME_DIR" 2>/dev/null || true
	"$BUSYBOX" sh -c 'trap "" HUP; echo $$ > "$1"; cd "$2" || exit 1; shift 2; exec "$@"' _ \
		"$LOG_DIR/mihomo.pid" "$MIHOME_DIR" "$BIN/mihomo" -d "$MIHOME_DIR" -f "$CONF" \
		2>&1 | "$BIN/ap-relay-log.sh" mihomo &
	_w=0; _pid=""
	while [ "$_w" -lt 20 ]; do
		_pid=$(cat "$LOG_DIR/mihomo.pid" 2>/dev/null)
		[ -n "$_pid" ] && break
		sleep 0.1; _w=$((_w+1))
	done
	log "started mihomo pid=$_pid"
	return 0
}

stop_mihomo() {
	if pid_alive "$LOG_DIR/mihomo.pid"; then
		_p=$(cat "$LOG_DIR/mihomo.pid" 2>/dev/null)
		kill "$_p" 2>/dev/null || true
		_i=0
		while kill -0 "$_p" 2>/dev/null && [ "$_i" -lt 20 ]; do
			sleep 0.2; _i=$((_i+1))
		done
		kill -9 "$_p" 2>/dev/null || true
		log "stopped mihomo pid=$_p"
	fi
	rm -f "$LOG_DIR/mihomo.pid"
	"$BUSYBOX" pkill -f "^$BIN/mihomo -d $MIHOME_DIR" 2>/dev/null || true
}

ensure_web() {
	[ -x "$BIN/ap-relay-web.sh" ] || return 0
	ap_run_tagged web "$BIN/ap-relay-web.sh" start || true
}

ensure_dns() {
	[ -x "$BIN/ap-relay-dns.sh" ] || return 0
	ap_run_tagged dns "$BIN/ap-relay-dns.sh" ensure || true
}

dns_needs_ensure() {
	[ -r "$LOG_DIR/ap-dnsmasq.pid" ] || return 0
	_dnsp=""
	IFS= read -r _dnsp < "$LOG_DIR/ap-dnsmasq.pid" 2>/dev/null
	case "$_dnsp" in ''|*[!0-9]*) return 0 ;; esac
	kill -0 "$_dnsp" 2>/dev/null || return 0
	_pids=$("$BUSYBOX" pidof dnsmasq 2>/dev/null) || _pids=""
	[ -n "$_pids" ] || return 1
	for _p in $_pids; do
		[ "$_p" = "$_dnsp" ] && continue
		[ -r "/proc/$_p/stat" ] || continue
		_st=""
		IFS= read -r _st < "/proc/$_p/stat" 2>/dev/null
		case "$_st" in *") Z "*) continue ;; esac
		return 0
	done
	return 1
}

rotate_ap_relay_log() {
	_log=$AP_RELAY_LOG
	[ -f "$_log" ] || return 0
	_size=$("$BUSYBOX" stat -c '%s' "$_log" 2>/dev/null) || return 0
	case "$_size" in ''|*[!0-9]*) return 0 ;; esac
	_max=${AP_RELAY_LOG_MAX:-10485760}
	case "$_max" in ''|*[!0-9]*) _max=10485760 ;; esac
	[ "$_size" -ge "$_max" ] || return 0
	# copytruncate: all writers hold O_APPEND; mv would leave them on old inode.
	if cp -f "$_log" "$_log.1" 2>/dev/null && : > "$_log" 2>/dev/null; then
		log "rotated ap-relay.log: $_size bytes -> ap-relay.log.1"
		return 0
	fi
	return 1
}

wait_baseband() {
	_i=0
	while [ "$_i" -lt 150 ]; do
		if ip addr show dev "$AP_IF" 2>/dev/null | grep -q 'inet ' &&
		   ip addr show dev "$UPLINK_IF" 2>/dev/null | grep -q 'inet '; then
			return 0
		fi
		_i=$((_i+1)); sleep 1
	done
	log_warn "wait_baseband timeout (AP_IF=$AP_IF UPLINK_IF=$UPLINK_IF)"
	return 1
}

port_macs() {
	ap_port_macs "$1" | "$BUSYBOX" tr '\n' ' '
}

usb_sig() {
	case "${PROXY_USB:-0}:${PROXY_HOTSPOT:-1}" in
		0:1)
			_u=$(port_macs "$USB_IF"); _u=${_u% }
			USB_SIG="usb:${_u:-none}|wlan:-"
			;;
		1:0)
			_w=$(port_macs "$WIFI_IF"); _w=${_w% }
			USB_SIG="usb:-|wlan:${_w:-none}"
			;;
		*)
			USB_SIG="usb:-|wlan:-"
			;;
	esac
}

apply_rules() {
	read_state
	if [ "$PROXY_ENABLE" = "0" ]; then
		cleanup_all
		stop_mihomo
		rm -f "$ERRFILE" 2>/dev/null || true
		log "proxy disabled, direct mode rules cleaned"
		return 0
	fi
	if ! start_mihomo; then
		cleanup_all
		fail_msg "mihomo 启动失败（缺少配置或二进制，详见 ap-relay.log）"
		return 1
	fi
	if ! wait_ports; then
		log_warn "mihomo ports not ready (mode=$PROXY_MODE UI=$UI_PORT mixed=$GLOBAL_PORT dns=$DNS_PORT redir=$REDIR_PORT)"
		stop_mihomo
		cleanup_all
		fail_msg "mihomo 端口未就绪，已回退直连"
		return 1
	fi
	if [ "$PROXY_MODE" = "tun" ]; then
		if ! wait_tun; then
			log_warn "TUN $TUN_DEV did not appear"
			stop_mihomo
			cleanup_all
			fail_msg "TUN 接口 $TUN_DEV 未创建，已回退直连"
			return 1
		fi
		if ! ap_run_tagged fw "$BIN/ap-fw.sh" apply; then
			cleanup_all
			fail_msg "防火墙规则应用失败，已回退直连"
			return 1
		fi
		if ! ap_run_tagged route "$BIN/ap-tun-route.sh"; then
			cleanup_all
			fail_msg "TUN 策略路由应用失败，已回退直连"
			return 1
		fi
	else
		if ! ap_run_tagged fw "$BIN/ap-fw.sh" apply; then
			cleanup_all
			fail_msg "防火墙规则应用失败，已回退直连"
			return 1
		fi
	fi
	usb_sig
	echo "$USB_SIG" > "$LOG_DIR/usb_macs.last"
	rm -f "$ERRFILE" 2>/dev/null || true
	log "proxy enabled (mode=$PROXY_MODE USB=$PROXY_USB HOTSPOT=$PROXY_HOTSPOT)"
	return 0
}

ports_ok() {
	_ss=$1
	case "$_ss" in *":$GLOBAL_PORT "*) ;; *) return 1 ;; esac
	case "$_ss" in *":$UI_PORT "*) ;; *) return 1 ;; esac
	case "$_ss" in *":$DNS_PORT "*) ;; *) return 1 ;; esac
	if [ "$PROXY_MODE" = "redirect" ]; then
		case "$_ss" in *":$REDIR_PORT "*) ;; *) return 1 ;; esac
	fi
	return 0
}

healthy_light() {
	pidfile_alive "$LOG_DIR/mihomo.pid" || return 1
	_ss=$(ss -lnt 2>/dev/null)
	ports_ok "$_ss" || return 1
	if [ "$PROXY_MODE" != "redirect" ]; then
		[ -e "/sys/class/net/$TUN_DEV" ] || return 1
	fi
	_nat=$(iptables -t nat -S PREROUTING 2>/dev/null)
	case "$_nat" in *ap-relay-nat*) ;; *) return 1 ;; esac
	return 0
}

has_line() {
	case "
$1
" in
		*"
$2
"*) return 0 ;;
	esac
	return 1
}

has_line_prefix() {
	case "
$1
" in
		*"
$2"*) return 0 ;;
	esac
	return 1
}

healthy() {
	pid_alive "$LOG_DIR/mihomo.pid" || return 1
	_ss=$(ss -lnt 2>/dev/null)
	ports_ok "$_ss" || return 1
	_nat=$(iptables -t nat -S 2>/dev/null)
	case "$_nat" in *ap-relay-nat*) ;; *) return 1 ;; esac
	_chain=$_nat
	case "${PROXY_USB:-0}:${PROXY_HOTSPOT:-1}" in
		0:0) _kind=all ;;
		0:1) _kind=usb ;;
		1:0) _kind=wlan ;;
		*) _kind=none ;;
	esac
	# verify NAT bypass rules match current client mode
	case "$_kind" in
		all)
			has_line "$_chain" "-A AP_RELAY_NAT -m comment --comment ap-relay-bypass -j RETURN" || return 1
			;;
		none)
			case "$_chain" in *ap-relay-usb*|*ap-relay-bypass*) return 1 ;; esac
			;;
		usb|wlan)
			case "$_chain" in *ap-relay-bypass*) return 1 ;; esac
			if [ "$_kind" = "usb" ]; then
				_macs=$(port_macs "$USB_IF")
			else
				_macs=$(port_macs "$WIFI_IF")
			fi
			for _m in $_macs; do
				case "$_chain" in *"--mac-source $_m"*) ;; *) return 1 ;; esac
			done
			;;
	esac
	[ -r "/proc/sys/net/ipv6/conf/$AP_IF/disable_ipv6" ] || return 1
	_ipv6=""
	IFS= read -r _ipv6 < "/proc/sys/net/ipv6/conf/$AP_IF/disable_ipv6" 2>/dev/null
	[ "$_ipv6" = "1" ] || return 1
	_filter=$(iptables -S 2>/dev/null)
	case "$_filter" in *"--comment ap-relay-wan -j DROP"*) ;; *) return 1 ;; esac
	_wan_count=0
	_old_ifs=$IFS
	IFS='
'
	for _line in $_filter; do
		case "$_line" in *"--comment ap-relay-wan -j DROP"*) _wan_count=$((_wan_count+1)) ;; esac
	done
	IFS=$_old_ifs
	[ "$_wan_count" -ge 10 ] || return 1
	_ip6f=$(ip6tables -S FORWARD 2>/dev/null)
	case "$_ip6f" in *"--comment ap-relay6 -j DROP"*) ;; *) return 1 ;; esac
	_iprules=$(ip rule show 2>/dev/null)
	if [ "$PROXY_MODE" = "tun" ]; then
		[ -e "/sys/class/net/$TUN_DEV" ] || return 1
		has_line_prefix "$_iprules" "$RULE_PREF:" || return 1
		has_line "$_filter" "-A FORWARD -i $AP_IF -o $TUN_DEV -m comment --comment ap-relay -j ACCEPT" || return 1
		has_line "$_filter" "-A FORWARD -i $TUN_DEV -o $AP_IF -m comment --comment ap-relay -j ACCEPT" || return 1
		has_line "$_filter" "-A FORWARD -i $TUN_DEV -m comment --comment ap-relay -j ACCEPT" || return 1
		has_line "$_filter" "-A FORWARD -o $TUN_DEV -m comment --comment ap-relay -j ACCEPT" || return 1
		_quic_ok=0
		_old_ifs=$IFS
		IFS='
'
		for _line in $_filter; do
			case "$_line" in *"-i $AP_IF -p udp "*"--dport $QUIC_PORT "*"ap-relay-quic"*) _quic_ok=1; break ;; esac
		done
		IFS=$_old_ifs
		[ "$_quic_ok" = "1" ] || return 1
		has_line "$_filter" "-A INPUT -i $TUN_DEV -m comment --comment ap-relay -j ACCEPT" || return 1
		_mangle=$(iptables -t mangle -S PREROUTING 2>/dev/null)
		if [ "$_kind" = "none" ]; then
			case "$_mangle" in *ap-relay-usb*) return 1 ;; esac
			has_line_prefix "$_iprules" "$USB_BYPASS_PREF:" && return 1
		else
			case "$_mangle" in *ap-relay-usb*) ;; *) return 1 ;; esac
			has_line_prefix "$_iprules" "$USB_BYPASS_PREF:" || return 1
		fi
	else
		case "$_chain" in *"--to-ports $REDIR_PORT"*) ;; *) return 1 ;; esac
		_quic_ok=0
		_old_ifs=$IFS
		IFS='
'
		for _line in $_filter; do
			case "$_line" in *"-d $FAKE_IP_NET -i $AP_IF -p udp "*"ap-relay-quic"*) _quic_ok=1; break ;; esac
		done
		IFS=$_old_ifs
		[ "$_quic_ok" = "1" ] || return 1
		# stale TUN rule must not exist in redirect mode
		has_line_prefix "$_iprules" "$RULE_PREF:" && return 1
		has_line_prefix "$_iprules" "$USB_BYPASS_PREF:" && return 1
	fi
	return 0
}

updating_active() {
	_mf=$AP_UPDATE_MARKER
	[ -r "$_mf" ] || return 1
	_mp=$(cat "$_mf" 2>/dev/null)
	if [ -n "$_mp" ] && kill -0 "$_mp" 2>/dev/null; then
		return 0
	fi
	rm -f "$_mf" 2>/dev/null || true
	return 1
}

sync_once() {
	# helper scripts update ap-relay.conf + config.gen.yaml under this marker;
	# do not let the watchdog react to the intermediate state.
	if updating_active; then
		return 0
	fi
	read_state
	if ! pidfile_alive "$LOG_DIR/ap-dnsmasq.pid"; then
		run_locked ensure_dns
	elif [ "${SYNC_FULL:-1}" = "1" ] && dns_needs_ensure; then
		run_locked ensure_dns
	fi
	if [ "${SYNC_FULL:-1}" = "1" ]; then
		run_locked ensure_web
		run_locked rotate_ap_relay_log || log_warn "ap-relay.log rotation failed"
	else
		pidfile_alive "$LOG_DIR/httpd.pid" || run_locked ensure_web
	fi
	if [ "$PROXY_ENABLE" = "0" ]; then
		if pidfile_alive "$LOG_DIR/mihomo.pid"; then
			run_locked apply_rules
		elif [ "${SYNC_FULL:-1}" = "1" ]; then
			_natpre=$(iptables -t nat -S PREROUTING 2>/dev/null)
			case "$_natpre" in
				*ap-relay-nat*) run_locked apply_rules ;;
			esac
		fi
		return 0
	fi
	usb_sig
	_sig=$USB_SIG
	_last=""
	[ -f "$LOG_DIR/usb_macs.last" ] && IFS= read -r _last < "$LOG_DIR/usb_macs.last" 2>/dev/null
	_need=0
	if [ "$_sig" != "$_last" ]; then
		log "clients changed: '${_last}' -> '${_sig}'"
		_need=1
	fi
	if [ "${SYNC_FULL:-1}" = "1" ]; then
		if ! healthy; then
			log_warn "proxy unhealthy; re-applying"
			_need=1
		fi
	else
		if ! healthy_light; then
			log_warn "proxy unhealthy (light); re-applying"
			_need=1
		fi
	fi
	[ "$_need" = "1" ] && { run_locked apply_rules || return 1; }
	return 0
}

if [ -d /dev/shm ]; then
	LOCKBASE=/dev/shm/ap-relay
	"$BUSYBOX" mkdir -p "$LOCKBASE" 2>/dev/null || true
	LOCKDIR=$LOCKBASE/.lockdir
else
	LOCKDIR=$AP_RELAY_DIR/.lockdir
fi
LOCK_HELD=0
lock_acquire() {
	_tries=0
	while ! "$BUSYBOX" mkdir "$LOCKDIR" 2>/dev/null; do
		_old=""
		[ -r "$LOCKDIR/pid" ] && IFS= read -r _old < "$LOCKDIR/pid" 2>/dev/null
		if [ -z "$_old" ]; then
			# Owner may have created the dir but not written pid yet; give it a
			# short grace period instead of deleting a live lock.
			_w=0
			while [ -z "$_old" ] && [ "$_w" -lt 10 ]; do
				sleep 0.1
				[ -r "$LOCKDIR/pid" ] && IFS= read -r _old < "$LOCKDIR/pid" 2>/dev/null
				_w=$((_w+1))
			done
		fi
		if [ -n "$_old" ] && kill -0 "$_old" 2>/dev/null; then
			_tries=$((_tries+1))
			[ "$_tries" -gt 150 ] && return 1
			sleep 0.2
		else
			# dead pid or empty lockdir persisted beyond grace period -> stale
			"$BUSYBOX" rm -rf "$LOCKDIR" 2>/dev/null || true
		fi
	done
	echo "$$" > "$LOCKDIR/pid" 2>/dev/null || true
	LOCK_HELD=1
	return 0
}
lock_release() {
	"$BUSYBOX" rm -rf "$LOCKDIR" 2>/dev/null || true
	LOCK_HELD=0
}
run_locked() {
	if [ "$LOCK_HELD" = "1" ]; then
		"$@"
		return $?
	fi
	lock_acquire || return 1
	"$@"
	_rl_rc=$?
	lock_release
	return "$_rl_rc"
}

watchdog_loop() {
	_n=0
	while true; do
		sleep 10
		_n=$((_n + 1))
		if [ $((_n % 6)) -eq 0 ]; then
			SYNC_FULL=1
		else
			SYNC_FULL=0
		fi
		sync_once
	done
}

cmd_boot() {
	(
		trap '' HUP
		wait_baseband
		sync_once
		watchdog_loop
	) </dev/null >/dev/null 2>&1 &
	echo $! > "$LOG_DIR/watchdog.pid"
	log "boot watchdog spawned pid=$(cat "$LOG_DIR/watchdog.pid" 2>/dev/null)"
}

cmd_restart() {
	lock_acquire || { fail_msg "无法获取锁，mihomo 重启中止"; return 1; }
	stop_mihomo
	start_mihomo || { fail_msg "mihomo 重启失败（mihomo 未启动）"; lock_release; return 1; }
	wait_ports || { fail_msg "mihomo 重启后端口未就绪"; lock_release; return 1; }
	if [ "$PROXY_MODE" = "tun" ]; then
		wait_tun || { fail_msg "TUN 接口 $TUN_DEV 未创建"; lock_release; return 1; }
	fi
	read_state
	if [ "$PROXY_ENABLE" = "1" ]; then
		ap_run_tagged fw "$BIN/ap-fw.sh" apply || { lock_release; return 1; }
		if [ "$PROXY_MODE" = "tun" ]; then
			ap_run_tagged route "$BIN/ap-tun-route.sh" || { lock_release; return 1; }
		fi
	fi
	log "mihomo restarted"
	lock_release
	return 0
}

cmd_status() {
	read_state
	echo "PROXY_ENABLE=$PROXY_ENABLE"
	echo "PROXY_MODE=$PROXY_MODE"
	echo "PROXY_USB=$PROXY_USB"
	echo "PROXY_HOTSPOT=$PROXY_HOTSPOT"
	pid_alive "$LOG_DIR/mihomo.pid" && echo "mihomo=running" || echo "mihomo=stopped"
	if [ "$PROXY_MODE" = "tun" ]; then
		ip link show "$TUN_DEV" >/dev/null 2>&1 && echo "tun_$TUN_DEV=up" || echo "tun_$TUN_DEV=down"
		ip rule show 2>/dev/null | grep -q "^$RULE_PREF:" && echo "tun_rule=on" || echo "tun_rule=off"
	else
		port_open "$REDIR_PORT" && echo "redir_$REDIR_PORT=up" || echo "redir_$REDIR_PORT=down"
		iptables -t nat -S PREROUTING 2>/dev/null | grep -q 'ap-relay-nat' && echo "tcp_redirect=on" || echo "tcp_redirect=off"
	fi
	port_open "$DNS_PORT" && echo "dns_$DNS_PORT=up" || echo "dns_$DNS_PORT=down"
	iptables -t nat -S PREROUTING 2>/dev/null | grep -q 'ap-relay-nat' && echo "nat_rules=on" || echo "nat_rules=off"
	usb_sig
	echo "usb_macs=$USB_SIG"
}

cmd_watchdog() {
	trap '' HUP
	watchdog_loop
}

cmd_sync_locked() {
	_wt=0
	while updating_active; do
		_wt=$((_wt+1))
		[ "$_wt" -gt 300 ] && break
		sleep 0.2
	done
	lock_acquire
	SYNC_FULL=1
	sync_once
	_rc=$?
	lock_release
	if [ "$_rc" = "0" ]; then
		rm -f "$ERRFILE" 2>/dev/null || true
		return 0
	fi
	[ -s "$ERRFILE" ] && cat "$ERRFILE" >&2
	return 1
}

case "${1:-}" in
	boot) cmd_boot ;;
	sync|start) cmd_sync_locked ;;
	stop)
		read_state
		umask 077
		printf 'PROXY_ENABLE=0\nPROXY_USB=%s\nPROXY_HOTSPOT=%s\n' "$PROXY_USB" "$PROXY_HOTSPOT" > "$STATE.tmp"
		chmod 600 "$STATE.tmp"
		mv -f "$STATE.tmp" "$STATE"
		sync_once
		;;
	restart) cmd_restart ;;
	stop-mihomo) stop_mihomo ;;
	ensure-web) ensure_web ;;
	watchdog) cmd_watchdog ;;
	status) cmd_status ;;
	*) echo "usage: $0 {boot|sync|start|stop|restart|ensure-web|stop-mihomo|watchdog|status}" >&2; exit 2 ;;
esac
