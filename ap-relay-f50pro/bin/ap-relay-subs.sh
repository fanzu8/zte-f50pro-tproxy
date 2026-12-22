#!/system/bin/sh
# Update/clear subscription URLs in ap-relay.local.conf and re-render/apply.
# Usage:
#   ap-relay-subs.sh update <url1> <url2> [url3]   empty arg keeps existing URL
#   ap-relay-subs.sh clear <1|2|3>                 clear one slot (keep at least one)
#   ap-relay-subs.sh mask                          masked URLs for display
# URLs are validated and never printed to logs.
set -u
umask 077
AP_RELAY_DIR=${AP_RELAY_DIR:-/data/adb/ap-relay}
BIN=$AP_RELAY_DIR/bin
LOCAL=$AP_RELAY_DIR/ap-relay.local.conf
LOG_DIR=$AP_RELAY_DIR/logs
. "$BIN/lib.sh" 2>/dev/null || exit 1
set -u
mkdir -p "$LOG_DIR"

valid_url() {
	case "$1" in
		http://*|https://*) ;;
		*) return 1 ;;
	esac
	[ "${#1}" -le 2048 ] || return 1
	# reject quotes/whitespace/backslash/shell-special characters that could break the conf
	printf '%s' "$1" | grep -qE "['\"\\\\[:space:]]" && return 1
	return 0
}

mask_url() {
	printf '%s' "$1" | sed -E 's#^(https?://[^/]+).*#\1/***#'
}

write_and_apply() {
	tmp="$LOCAL.tmp.$$"
	bak="$LOG_DIR/local.conf.bak.$$"
	cp -p "$LOCAL" "$bak" || ap_fail "备份配置失败"
	chmod 600 "$bak" 2>/dev/null || true
	{
		printf "SECRET='%s'\n" "$SECRET"
		printf "SUB_URL='%s'\n" "$SUB_URL"
		printf "SUB_URL_2='%s'\n" "$SUB_URL_2"
		printf "SUB_URL_3='%s'\n" "$SUB_URL_3"
	} > "$tmp" || ap_fail "写入临时配置失败"
	chmod 600 "$tmp" || ap_fail "设置权限失败"
	mv -f "$tmp" "$LOCAL" || ap_fail "替换配置失败"
	if ! ap_mihomo_apply_logged apply "$AP_RELAY_DIR/templates/mihomo.config.yaml" "$AP_RELAY_DIR/ap-relay.conf" "$LOCAL"; then
		cp -p "$bak" "$LOCAL"
		chmod 600 "$LOCAL"
		ap_mihomo_apply_logged apply "$AP_RELAY_DIR/templates/mihomo.config.yaml" "$AP_RELAY_DIR/ap-relay.conf" "$LOCAL" || true
		rm -f "$bak"
		ap_fail "应用订阅失败，已回滚到上一份配置"
	fi
	rm -f "$bak"
}

cmd=${1:-}
case "$cmd" in
	update)
		_u1=${2:-}; _u2=${3:-}; _u3=${4:-}
		[ -r "$LOCAL" ] || ap_fail "缺少 ap-relay.local.conf"
		SECRET=""; SUB_URL=""; SUB_URL_2=""; SUB_URL_3=""
		. "$LOCAL"
		if [ -n "$_u1" ]; then
			valid_url "$_u1" || ap_fail "订阅1 链接格式无效"
			SUB_URL=$_u1
		fi
		if [ -n "$_u2" ]; then
			valid_url "$_u2" || ap_fail "订阅2 链接格式无效"
			SUB_URL_2=$_u2
		fi
		if [ -n "$_u3" ]; then
			valid_url "$_u3" || ap_fail "订阅3 链接格式无效"
			SUB_URL_3=$_u3
		fi
		if [ -z "$SUB_URL" ] && [ -z "$SUB_URL_2" ] && [ -z "$SUB_URL_3" ]; then
			ap_fail "至少需要保留一个订阅"
		fi
		ap_marker_begin
		write_and_apply
		ap_marker_end
		echo "订阅已更新并应用"
		;;
	clear)
		slot=${2:-}
		case "$slot" in 1|2|3) ;; *) ap_fail "无效的订阅槽位" ;; esac
		[ -r "$LOCAL" ] || ap_fail "缺少 ap-relay.local.conf"
		SECRET=""; SUB_URL=""; SUB_URL_2=""; SUB_URL_3=""
		. "$LOCAL"
		case "$slot" in
			1) cur=$SUB_URL; SUB_URL="" ;;
			2) cur=$SUB_URL_2; SUB_URL_2="" ;;
			3) cur=$SUB_URL_3; SUB_URL_3="" ;;
		esac
		if [ -z "$cur" ]; then
			echo "订阅$slot 已经是空的"
			exit 0
		fi
		if [ -z "$SUB_URL" ] && [ -z "$SUB_URL_2" ] && [ -z "$SUB_URL_3" ]; then
			ap_fail "至少需要保留一个订阅"
		fi
		ap_marker_begin
		write_and_apply
		ap_marker_end
		echo "订阅$slot 已清空并应用"
		;;
	mask)
		SECRET=""; SUB_URL=""; SUB_URL_2=""; SUB_URL_3=""
		[ -r "$LOCAL" ] && . "$LOCAL"
		printf '1:%s\n2:%s\n3:%s\n' "$(mask_url "${SUB_URL:-}")" "$(mask_url "${SUB_URL_2:-}")" "$(mask_url "${SUB_URL_3:-}")"
		;;
	*) ap_fail "usage: $0 {update <url1> <url2> [url3]|clear <1|2|3>|mask}" ;;
esac
