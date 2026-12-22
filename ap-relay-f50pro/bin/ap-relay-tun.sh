#!/system/bin/sh
# Update proxy/TUN settings in ap-relay.conf and re-render/apply safely.
# Usage: ap-relay-tun.sh set <tun|redirect> <gvisor|system|mixed> <dev>
#   redirect mode keeps existing stack/dev unchanged.
# Constraints:
#   - TUN device name 1..15 chars [A-Za-z0-9_] and MUST contain "tun".
#   - Backs up ap-relay.conf; on apply failure restores it and re-applies.
set -u
umask 077
AP_RELAY_DIR=${AP_RELAY_DIR:-/data/adb/ap-relay}
BIN=$AP_RELAY_DIR/bin
CONF=$AP_RELAY_DIR/ap-relay.conf
LOCAL=$AP_RELAY_DIR/ap-relay.local.conf
TEMPLATE=$AP_RELAY_DIR/templates/mihomo.config.yaml
LOG_DIR=$AP_RELAY_DIR/logs
. "$BIN/lib.sh" 2>/dev/null || exit 1
set -u
mkdir -p "$LOG_DIR"

valid_dev() {
	case "$1" in
		''|*[!A-Za-z0-9_]*) return 1 ;;
	esac
	[ "${#1}" -le 15 ] || return 1
	case "$1" in
		*tun*) return 0 ;;
		*) return 1 ;;
	esac
}

cmd=${1:-}
case "$cmd" in
	set)
		mode=${2:-}; stack=${3:-}; dev=${4:-}
		case "$mode" in tun|redirect) ;; *) ap_fail "无效的转发模式" ;; esac
		if [ "$mode" = "tun" ]; then
			case "$stack" in gvisor|system|mixed) ;; *) ap_fail "无效的 TUN 堆栈" ;; esac
			valid_dev "$dev" || ap_fail "TUN 设备名称必须包含 tun，只能使用字母/数字/下划线且不超过 15 个字符"
		fi
		[ -r "$CONF" ] || ap_fail "缺少 ap-relay.conf"
		[ -r "$LOCAL" ] || ap_fail "缺少 ap-relay.local.conf"

		ap_marker_begin
		bak="$LOG_DIR/ap-relay.conf.bak.$$"
		cp -p "$CONF" "$bak" || ap_fail "备份配置失败"
		tmp="$CONF.tmp.$$"
		if [ "$mode" = "redirect" ]; then
			redir_line="REDIR_LINE='redir-port: $REDIR_PORT'"
			sniff_over="SNIFFER_OVERRIDE_DESTINATION=true"
			tun_en="TUN_ENABLE=false"
		else
			redir_line="REDIR_LINE='# redir-port: 不用（走 TUN）'"
			sniff_over="SNIFFER_OVERRIDE_DESTINATION=false"
			tun_en="TUN_ENABLE=true"
		fi
		awk -v mode="$mode" -v stack="$stack" -v dev="$dev" \
		    -v redir="$redir_line" -v sniff="$sniff_over" -v tunen="$tun_en" '
		BEGIN { dm=0; ds=0; dd=0; dr=0; dn=0; de=0 }
		/^PROXY_MODE=/ { print "PROXY_MODE=" mode; dm=1; next }
		/^TUN_STACK=/ { if (mode == "tun") { print "TUN_STACK=" stack; ds=1 } else { print; ds=1 } next }
		/^TUN_DEV=/ { if (mode == "tun") { print "TUN_DEV=" dev; dd=1 } else { print; dd=1 } next }
		/^REDIR_LINE=/ { print redir; dr=1; next }
		/^SNIFFER_OVERRIDE_DESTINATION=/ { print sniff; dn=1; next }
		/^TUN_ENABLE=/ { print tunen; de=1; next }
		{ print }
		END {
			if (!dm) print "PROXY_MODE=" mode
			if (!ds && mode == "tun") print "TUN_STACK=" stack
			if (!dd && mode == "tun") print "TUN_DEV=" dev
			if (!dr) print redir
			if (!dn) print sniff
			if (!de) print tunen
		}' "$CONF" > "$tmp" || { rm -f "$tmp"; ap_fail "写入临时配置失败"; }
		chmod 644 "$tmp" 2>/dev/null || true
		mv -f "$tmp" "$CONF" || ap_fail "替换配置失败"

		if ! ap_mihomo_apply_logged tun-apply "$TEMPLATE" "$CONF" "$LOCAL"; then
			cp -p "$bak" "$CONF"
			ap_mihomo_apply_logged tun-apply "$TEMPLATE" "$CONF" "$LOCAL" || true
			rm -f "$bak"
			ap_fail "应用转发设置失败，已回滚到上一份配置"
		fi
		rm -f "$bak"
		ap_marker_end
		echo "转发设置已更新并应用"
		;;
	*) ap_fail "usage: $0 set <tun|redirect> <gvisor|system|mixed> <dev>" ;;
esac
