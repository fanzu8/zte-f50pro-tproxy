#!/bin/sh
# ===========================================================================
# 配置层：mihomo 渲染变量
# ===========================================================================
# 职责：只负责「把变量准备好」，不含任何函数或业务逻辑。
#
# 载入顺序（后面的覆盖前面的）：
#   1. 本文件里的保守默认值（保证缺项也能渲染）
#   2. 平台配置（/data/adb/ap-relay/ap-relay.conf）
#   3. 私有配置（/data/adb/ap-relay/ap-relay.local.conf，只放 SECRET / SUB_URL / SUB_URL_2 / SUB_URL_3）
#
# 用法（被其它脚本 source，不要直接执行）：
#   MIHOMO_PLATFORM_CONF=/path/platform.conf \
#   MIHOMO_LOCAL_CONF=/path/private.conf \
#       . mihomo-vars.sh
#
# 为什么不用 `. mihomo-vars.sh <平台配置> <私有配置>`：
#   dash 的 `.` 会忽略额外参数，此时被载入文件里的 $1 其实是调用方的
#   $1（例如模板路径），会把模板误当成平台配置去 source。
#   环境变量在 busybox ash / bash / dash 下行为一致。
#
# 平台配置省略时按固定路径探测；私有配置默认跟随平台配置的后缀：
#   设备   : /data/adb/ap-relay/ap-relay.conf → /data/adb/ap-relay/ap-relay.local.conf
#
# 凭据约束：SECRET、SUB_URL、SUB_URL_2、SUB_URL_3 只允许出现在 .local.conf（权限 600），
# 仓库、模板、平台配置里一律不写真实值。
#
# 工具约束（两台设备都缺一不可的才算数）：
#   有   : sed / awk / grep / curl / wget / md5sum / sort / uniq
#   没有 : 路由器没有 python3、mktemp、diff、cmp、sha256sum；手机没有 jq
# 因此本目录脚本一律不依赖后者。
# ===========================================================================

# ---- 1. 平台配置 -----------------------------------------------------------
# 调用方可用 MIHOMO_PLATFORM_CONF 预置；为空时按固定路径探测。
# 最终值记住，方便出错时打印「到底读的是哪份配置」。
AP_RELAY_DIR=${AP_RELAY_DIR:-/data/adb/ap-relay}
MIHOMO_PLATFORM_CONF=${MIHOMO_PLATFORM_CONF:-}
if [ -z "$MIHOMO_PLATFORM_CONF" ] && [ -r "$AP_RELAY_DIR/ap-relay.conf" ]; then
	MIHOMO_PLATFORM_CONF="$AP_RELAY_DIR/ap-relay.conf"
fi
if [ -n "$MIHOMO_PLATFORM_CONF" ] && [ -r "$MIHOMO_PLATFORM_CONF" ]; then
	. "$MIHOMO_PLATFORM_CONF"
fi

# ---- 2. 私有配置（凭据） ---------------------------------------------------
# 只在用户没有显式指定时，才根据平台配置的位置推断默认路径。
MIHOMO_LOCAL_CONF=${MIHOMO_LOCAL_CONF:-}
if [ -z "$MIHOMO_LOCAL_CONF" ]; then
	MIHOMO_LOCAL_CONF="$AP_RELAY_DIR/ap-relay.local.conf"
fi
if [ -n "$MIHOMO_LOCAL_CONF" ] && [ -r "$MIHOMO_LOCAL_CONF" ]; then
	. "$MIHOMO_LOCAL_CONF"
fi

# ---- 3. 入站 / 面板 -------------------------------------------------------
# 兼容旧配置：历史变量名 PROXY_PORT 等价于 GLOBAL_PORT（与 lib.sh 保持一致）。
if [ -z "${GLOBAL_PORT:-}" ] && [ -n "${PROXY_PORT:-}" ]; then
	GLOBAL_PORT=$PROXY_PORT
fi
PROXY_PORT=${PROXY_PORT:-${GLOBAL_PORT:-}}
ALLOW_LAN=${ALLOW_LAN:-true}           # 是否允许局域网设备用代理端口
# 端口 / 监听地址 / 接口 / DNS 等具体值全部来自 ap-relay.conf。
# 本文件不再写死具体的 IP、端口或接口名。

# ---- 4. DNS ---------------------------------------------------------------
# DNS_LISTEN / PROXY_SERVER_NS / 上游 DNS 等均由平台配置提供。

# ---- 5. sniffer -----------------------------------------------------------
# REDIRECT 模式必须 true（否则规则按 IP 匹配，域名规则失效）；TUN 模式 false。

# ---- 6. TUN ---------------------------------------------------------------
# TUN_DEV / TUN_ENABLE / TUN_STACK / TUN_AUTO_DETECT_INTERFACE 均由平台配置提供。

# ---- 7. geo 数据 ----------------------------------------------------------
GEO_AUTO_UPDATE=${GEO_AUTO_UPDATE:-true}
GEO_UPDATE_INTERVAL=${GEO_UPDATE_INTERVAL:-2160}   # 单位：小时（90 天）

# ---- 8. 订阅 provider -----------------------------------------------------
# SUB_URL / SUB_URL_2 / SUB_URL_3 是凭据，必须在私有配置里；这里只给空默认值。
# 模板有 3 个 provider 槽位：订阅1、订阅2 必填，订阅3 可选（SUB_URL_3 非空时
# 渲染器按 # >>> if SUB_URL_3 条件块自动包含）。
# provider 名字建议只用 [A-Za-z0-9_.-]；mihomo-ctl.sh / verify 按这个格式解析。
PROVIDER_NAME=${PROVIDER_NAME:-sub1}
PROVIDER_NAME_2=${PROVIDER_NAME_2:-sub2}
PROVIDER_NAME_3=${PROVIDER_NAME_3:-sub3}
SUB_URL=${SUB_URL:-}
SUB_URL_2=${SUB_URL_2:-}
SUB_URL_3=${SUB_URL_3:-}
SUB_UA=${SUB_UA:-clash-verge/v2.0.0}
SUB_UA_2=${SUB_UA_2:-$SUB_UA}
SUB_UA_3=${SUB_UA_3:-$SUB_UA}
SUB_INTERVAL=${SUB_INTERVAL:-21600}      # 秒；21600 = 6 小时
SUB_INTERVAL_2=${SUB_INTERVAL_2:-$SUB_INTERVAL}
SUB_INTERVAL_3=${SUB_INTERVAL_3:-$SUB_INTERVAL}
HEALTH_CHECK_INTERVAL=${HEALTH_CHECK_INTERVAL:-180}
HEALTH_CHECK_INTERVAL_2=${HEALTH_CHECK_INTERVAL_2:-$HEALTH_CHECK_INTERVAL}
HEALTH_CHECK_INTERVAL_3=${HEALTH_CHECK_INTERVAL_3:-$HEALTH_CHECK_INTERVAL}
SECRET=${SECRET:-}


# ---- 9. 渲染变量清单 ------------------------------------------------------
# 只有这个清单里的变量会被喂给渲染器；新增模板占位符时记得同步加进来。
# 顺序即注释顺序，便于排查「模板里有、清单里漏了」。
MIHOMO_VAR_LIST="GLOBAL_PORT UI_PORT UI_BIND ALLOW_LAN BIND_ADDRESS LOG_LEVEL
REDIR_LINE DNS_PORT DNS_STD_PORT DNS_LISTEN PROXY_SERVER_NS SNIFFER_OVERRIDE_DESTINATION
SNIFFER_HTTP_PORTS HTTP_PORT HTTP_ALT_START HTTP_ALT_END TLS_PORT TLS_ALT_PORT
TUN_DEV TUN_ENABLE TUN_STACK TUN_AUTO_DETECT_INTERFACE UPLINK_IF GEO_AUTO_UPDATE
GEO_UPDATE_INTERVAL PROVIDER_NAME SUB_URL SUB_UA SUB_INTERVAL
HEALTH_CHECK_INTERVAL PROVIDER_NAME_2 SUB_URL_2 SUB_UA_2 SUB_INTERVAL_2
HEALTH_CHECK_INTERVAL_2 PROVIDER_NAME_3 SUB_URL_3 SUB_UA_3 SUB_INTERVAL_3
HEALTH_CHECK_INTERVAL_3 SECRET FAKE_IP_RANGE MIHOMO_DEFAULT_NAMESERVERS
MIHOMO_NAMESERVERS DNS_HOST_ALIDNS DNS_HOST_DOHPUB DNS_HOST_NMSLS"
