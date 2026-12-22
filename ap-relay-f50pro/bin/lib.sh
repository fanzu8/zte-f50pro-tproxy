#!/bin/sh
# 公共变量加载。所有设备/网络相关的具体值都在 ap-relay.conf 中定义，
# 本文件只提供加载逻辑和少量通用行为开关，不写死 IP / 端口 / 接口 / MAC。
AP_RELAY_DIR=${AP_RELAY_DIR:-/data/adb/ap-relay}
CONF_FILE="$AP_RELAY_DIR/ap-relay.conf"
STATE_FILE="$AP_RELAY_DIR/state.conf"
LOG_DIR=${LOG_DIR:-$AP_RELAY_DIR/logs}
AP_RELAY_LOG=${AP_RELAY_LOG:-$LOG_DIR/ap-relay.log}
AP_UPDATE_MARKER=$AP_RELAY_DIR/.updating
AP_BUSYBOX=${AP_BUSYBOX:-${BUSYBOX:-/data/adb/magisk/busybox}}
export AP_RELAY_DIR AP_RELAY_LOG
[ -r "$CONF_FILE" ] && . "$CONF_FILE"
[ -r "$STATE_FILE" ] && . "$STATE_FILE"

ap_log_escape() {
	_ap_esc=$1
	_ap_esc=${_ap_esc//\\/\\\\}
	_ap_esc=${_ap_esc//\"/\\\"}
	AP_LOG_ESC=$_ap_esc
}

ap_log_level_for_line() {
	case "$1" in
		*'level="error"'*|*'level=error'*|*'level="fatal"'*|*'level=fatal'*|*'level="panic"'*|*'level=panic'*)
			AP_LOG_LEVEL=error ;;
		*'level="warn"'*|*'level=warn'*|*'level="warning"'*|*'level=warning'*)
			AP_LOG_LEVEL=warn ;;
		*[Ee][Rr][Rr][Oo][Rr]*|*[Ff][Aa][Ii][Ll]*|*[Ff][Aa][Tt][Aa][Ll]*|*[Pp][Aa][Nn][Ii][Cc]*|*[Ii][Nn][Vv][Aa][Ll][Ii][Dd]*|*[Mm][Ii][Ss][Ss][Ii][Nn][Gg]*|*失败*|*错误*|*异常*|*无法*|*未通过*|*未生效*|*未就绪*|*未出现*|*未创建*|*找不到*|*读不到*|*不存在*|*无效*|*缺失*|*消失*)
			AP_LOG_LEVEL=error ;;
		*[Ww][Aa][Rr][Nn]*|*警告*)
			AP_LOG_LEVEL=warn ;;
		*)
			AP_LOG_LEVEL=info ;;
	esac
}

ap_log_emit() {
	_ap_emit_tag=$1
	_ap_emit_level=$2
	shift 2
	ap_log_escape "$*"
	_ap_ts=$("$AP_BUSYBOX" date -u +%Y-%m-%dT%H:%M:%S.%NZ 2>/dev/null)
	print -r -- "time=\"$_ap_ts\" level=\"$_ap_emit_level\" msg=\"[$_ap_emit_tag] $AP_LOG_ESC\""
}

ap_log() {
	[ "$#" -ge 1 ] || return 0
	_ap_tag=$1; shift
	_ap_level=info
	case "${1:-}" in
		info|warn|error) _ap_level=$1; shift ;;
	esac
	ap_log_emit "$_ap_tag" "$_ap_level" "$*" >> "$AP_RELAY_LOG"
}

ap_run_tagged() {
	_ap_tag=$1; shift
	if [ -d /dev/shm ] && [ -w /dev/shm ]; then
		_ap_tmp=/dev/shm/ap-relay/.log.$$.tmp
		"$AP_BUSYBOX" mkdir -p /dev/shm/ap-relay 2>/dev/null || _ap_tmp=$LOG_DIR/.log.$$.tmp
	else
		_ap_tmp=$LOG_DIR/.log.$$.tmp
	fi
	"$@" > "$_ap_tmp" 2>&1
	_ap_rc=$?
	if [ -s "$_ap_tmp" ]; then
		"$AP_RELAY_DIR/bin/ap-relay-log.sh" "$_ap_tag" < "$_ap_tmp"
	fi
	"$AP_BUSYBOX" rm -f "$_ap_tmp" 2>/dev/null || true
	return "$_ap_rc"
}

ap_capture() {
	if [ -d /dev/shm ] && [ -w /dev/shm ]; then
		_ap_cap_tmp=/dev/shm/ap-relay/.cap.$$.tmp
		"$AP_BUSYBOX" mkdir -p /dev/shm/ap-relay 2>/dev/null || _ap_cap_tmp=$LOG_DIR/.cap.$$.tmp
	else
		_ap_cap_tmp=$LOG_DIR/.cap.$$.tmp
	fi
	"$@" > "$_ap_cap_tmp" 2>&1
	_ap_cap_rc=$?
	_ap_cap_out=$(cat "$_ap_cap_tmp" 2>/dev/null)
	"$AP_BUSYBOX" rm -f "$_ap_cap_tmp" 2>/dev/null || true
	return "$_ap_cap_rc"
}

ap_param() {
	printf '%s' "${ALL:-}" | tr '&' '\n' | sed -n "s/^$1=//p" | tail -1 | tr -d '\r'
}

ap_auth_hash() {
	_h=$(printf '%s' "ap-relay-auth:${SECRET:-}" | "$AP_BUSYBOX" sha256sum 2>/dev/null)
	printf '%s' "${_h%% *}"
}

ap_auth_ok() {
	[ -n "${SECRET:-}" ] || return 1
	_auth=${HTTP_AUTHORIZATION:-}
	if [ -n "$_auth" ]; then
		_tok=${_auth#Bearer }
		[ "$_tok" = "$SECRET" ] && return 0
	fi
	_hash=$(ap_auth_hash)
	case "; ${HTTP_COOKIE:-};" in
		*"; ap_relay_auth=$_hash;"*) return 0 ;;
	esac
	return 1
}

ap_fail() {
	printf '%s\n' "$*" >&2
	exit 1
}

ap_marker_begin() {
	printf '%s\n' "$$" > "$AP_UPDATE_MARKER" 2>/dev/null || true
	trap 'rm -f "$AP_UPDATE_MARKER" 2>/dev/null || true' EXIT INT TERM HUP
}

ap_marker_end() {
	rm -f "$AP_UPDATE_MARKER" 2>/dev/null || true
	trap - EXIT INT TERM HUP
}

ap_mihomo_apply_logged() {
	_ap_apply_tag=$1
	_ap_apply_tmpl=$2
	_ap_apply_conf=$3
	_ap_apply_local=$4
	ap_capture "$AP_RELAY_DIR/bin/mihomo-apply.sh" \
		"$_ap_apply_tmpl" "$_ap_apply_conf" "$_ap_apply_local"
	_ap_apply_rc=$?
	if [ -n "$_ap_cap_out" ]; then
		printf '%s\n' "$_ap_cap_out" | "$AP_RELAY_DIR/bin/ap-relay-log.sh" "$_ap_apply_tag"
	fi
	return "$_ap_apply_rc"
}

ap_port_macs() {
	_ap_pm_portif=${1:-}
	[ -n "$_ap_pm_portif" ] || return 0
	[ -d "/sys/class/net/$AP_IF/brif/$_ap_pm_portif" ] || return 0
	[ -r "/sys/class/net/$AP_IF/brif/$_ap_pm_portif/port_no" ] || return 0
	_ap_pm_hex=""
	IFS= read -r _ap_pm_hex < "/sys/class/net/$AP_IF/brif/$_ap_pm_portif/port_no" 2>/dev/null
	case "$_ap_pm_hex" in ''|*[!0-9a-fA-F]*) return 0 ;; esac
	_ap_pm_dec=$((0x$_ap_pm_hex))
	[ "$_ap_pm_dec" -gt 0 ] 2>/dev/null || return 0
	"$AP_BUSYBOX" brctl showmacs "$AP_IF" 2>/dev/null |
		"$AP_BUSYBOX" awk -v p="$_ap_pm_dec" '
			$1 == p && $3 == "no" {
				m = tolower($2)
				if (m ~ /^[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]:[0-9a-f][0-9a-f]$/ && !seen[m]++) print m
			}' |
		"$AP_BUSYBOX" sort
}

ap_bypass_kind() {
	if [ "${PROXY_USB:-0}" = "0" ] && [ "${PROXY_HOTSPOT:-1}" = "0" ]; then
		echo all
	elif [ "${PROXY_USB:-0}" = "0" ]; then
		echo usb
	elif [ "${PROXY_HOTSPOT:-1}" = "0" ]; then
		echo wlan
	else
		echo none
	fi
}

ap_bypass_macs() {
	case "$(ap_bypass_kind)" in
		usb) ap_port_macs "$USB_IF" ;;
		wlan) ap_port_macs "$WIFI_IF" ;;
		*) : ;;
	esac
}

PROXY_ENABLE=${PROXY_ENABLE:-1}
PROXY_USB=${PROXY_USB:-0}
PROXY_HOTSPOT=${PROXY_HOTSPOT:-1}
PROXY_MODE=${PROXY_MODE:-tun}

# 兼容旧配置：只写了 PROXY_PORT 时等价于 GLOBAL_PORT。
if [ -z "${GLOBAL_PORT:-}" ] && [ -n "${PROXY_PORT:-}" ]; then
	GLOBAL_PORT=$PROXY_PORT
fi
PROXY_PORT=${PROXY_PORT:-${GLOBAL_PORT:-}}

# 轮询命中后不要马上下结论：接口 up、hostapd 写入 ssid、TUN 建好之后，
# 内核/驱动把状态同步到 sysfs、iw、ip 的输出往往还晚一拍。
# 再等 1 秒（5×0.2s），然后由调用方复验一次，避免“看起来好了其实还没好”的竞态。
settle() {
	_n=0
	while [ "$_n" -lt 5 ]; do
		sleep 0.2
		_n=$((_n + 1))
	done
}
