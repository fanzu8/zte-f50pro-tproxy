# zte-f50pro-tproxy / ap-relay 控制面（非官方 ZTE F50Pro / MU3356 / B28）

> 非官方项目，与中兴通讯（ZTE）无任何关联，未获官方授权或认可；仅供自有设备、学习研究使用。

基于开源仓库 [fanzu8/ap-relay](https://github.com/fanzu8/ap-relay) 的脚本、配置管线和 mihomo 模板，为 F50Pro（Android 15，已 Root + Magisk 28103）移植的透明代理平台层。**不使用**第三方工具包的 mihomo/Tailscale/配置/脚本。

完整特性、架构与原理见上一级 [`README.md`](../README.md)；部署、配置、Root/备份步骤、控制台与状态页说明见 [`USAGE.md`](../USAGE.md)；本文件偏控制面脚本/API 参考。所有环境相关值均通过全局变量定义，仓库不写具体 IP、端口、MAC、接口名、订阅链接或凭据。

## 全局变量

设备配置：`/data/adb/ap-relay/ap-relay.conf`
仓库模板：`etc/ap-relay.conf.example`（复制到设备后填写 `<...>` 占位符）

| 分组 | 变量 |
|---|---|
| 接口 | `AP_IF`、`UPLINK_IF`、`USB_IF`、`WIFI_IF`、`LO_IF`、`LOOPBACK_IP`、`TUN_DEV` |
| 地址/网段 | `AP_IP`、`AP_NET`、`FAKE_IP_RANGE`、`FAKE_IP_NET`、`BYPASS_PRIVATE_NETS` |
| 端口 | `ORIGINAL_WEB_PORT`、`CONTROL_PORT`、`UI_PORT`、`UI_BIND`、`WILDCARD_BIND_IP`、`GLOBAL_PORT`、`PROXY_PORT`、`DNS_PORT`、`DNS_STD_PORT`、`DNS_LISTEN`、`REDIR_PORT`、`QUIC_PORT`、`HTTP_PORT`、`HTTP_ALT_START`、`HTTP_ALT_END`、`TLS_PORT`、`TLS_ALT_PORT` |
| DNS/伪装 | `CLIENT_DNS_UPSTREAM`、`PORTAL_DOMAIN`、`PROXY_SERVER_NS`、`MIHOMO_DEFAULT_NAMESERVERS`、`MIHOMO_NAMESERVERS`、`DNS_HOST_ALIDNS`、`DNS_HOST_DOHPUB`、`DNS_HOST_NMSLS` |
| 策略路由 | `TABLE_ID`、`RULE_PREF`、`USB_BYPASS_PREF`、`USB_BYPASS_MARK`、`USB_BYPASS_MASK` |
| 模式/开关 | `PROXY_MODE`、`PROXY_ENABLE`、`PROXY_USB`、`PROXY_HOTSPOT`、`TUN_ENABLE`、`TUN_STACK`、`TUN_AUTO_DETECT_INTERFACE`、`REDIR_LINE`、`LOG_LEVEL`、`AP_RELAY_LOG_MAX` |
| 凭据（仅设备） | `SECRET`、`SUB_URL`、`SUB_URL_2`、`SUB_URL_3`（`/data/adb/ap-relay/ap-relay.local.conf`，600） |

## 部署位置（设备）

```text
/data/adb/ap-relay/
├── ap-relay.conf              # 全局变量（由 etc/ap-relay.conf.example 填写）
├── ap-relay.local.conf        # SECRET + 订阅 URL（600，仅设备）
├── state.conf                 # PROXY_ENABLE / PROXY_USB / PROXY_HOTSPOT（600）
├── bin/
│   ├── mihomo                 # 官方 MetaCubeX mihomo（android-arm64）
│   ├── mihomo-vars.sh         # 上游变量层（无具体环境值）
│   ├── mihomo-lib.sh          # 上游能力层
│   ├── mihomo-config.sh       # 渲染/校验
│   ├── mihomo-ctl.sh          # reload / refresh
│   ├── mihomo-apply.sh        # 参数校验 + 备份/应用/回滚
│   ├── ap-fw.sh               # iptables/nat/mangle/ip rule 防火墙
│   ├── ap-relay-service.sh    # boot / sync / watchdog
│   ├── ap-relay-toggle.sh     # 命令行开关
│   ├── ap-relay-subs.sh       # 订阅更新/校验/应用/回滚
│   ├── ap-relay-tun.sh        # 转发模式/堆栈/设备名更新/回滚
│   ├── ap-relay-dns.sh        # 旁路 DNS（替换 netd 空转 dnsmasq）
│   ├── ap-relay-web.sh        # busybox httpd 控制台
│   ├── ap-relay-log.sh        # 统一日志逐行加时间戳/标签包装
│   ├── ap-tun-route.sh        # TUN 策略路由
│   ├── ap-tun-unroute.sh      # 清理策略路由
│   └── lib.sh                 # 全局变量加载 / 统一日志辅助
├── templates/mihomo.config.yaml   # mihomo 模板（变量由 mihomo-vars.sh 提供）
├── templates/metacubexd.config.js # 面板默认后端地址模板（部署时替换占位符）
├── mihomo/                    # config.gen.yaml、providers/、geo 数据、ui/
├── www/                       # 静态页面 + assets/ + cgi-bin/{api,status.json,control}
├── scripts/zte-trim-unused.sh # 停用无用 Android 服务
├── scripts/zte-perf-sync.sh   # 同步 ZTE 性能模式数据库与 thermal 属性
└── logs/                      # ap-relay.log（统一日志）/ last_error / pid
```

开机自启：`/data/adb/service.d/ap-relay.sh` → `ap-relay-service.sh boot`（等待 `${AP_IF}` 与 `${UPLINK_IF}` IPv4 后应用状态，并进入 10 秒轻量巡检 + 每 60 秒完整巡检 watchdog）。

## 工作模式

- 默认 `PROXY_MODE=tun`，`TUN_DEV=${TUN_DEV}`，`TUN_STACK=gvisor`，模板 `mtu: 1400`
- DNS `${DNS_STD_PORT}` → REDIRECT `${DNS_PORT}`（fake-ip DNS，监听 `${DNS_LISTEN}`）
- 非旁路客户端流量经 `ip rule iif ${AP_IF} lookup ${TABLE_ID} pref ${RULE_PREF}` + table `${TABLE_ID}` default dev `${TUN_DEV}` 进入 TUN
- 私网/保留与旁路客户端在 nat/mangle 处理；旁路客户端打 fwmark `${USB_BYPASS_MARK}`，`ip rule pref ${USB_BYPASS_PREF} lookup ${UPLINK_IF}` 直连
- QUIC：FORWARD UDP `${QUIC_PORT}` 对未打旁路标记的流量 REJECT
- IPv6：`${AP_IF} disable_ipv6=1` + ip6tables 丢弃 `${AP_IF}` 转发/DNS
- WAN 侧 INPUT DROP 服务端口 `${GLOBAL_PORT}` / `${REDIR_PORT}` / `${UI_PORT}` / `${DNS_PORT}` / `${CONTROL_PORT}`
- 兼容保留 `PROXY_MODE=redirect`（nat REDIRECT `${REDIR_PORT}`）
- **关键：TUN 接口名必须包含 `tun`**

## USB 共享与开关

- 通过 `brctl showmacs ${AP_IF}` 动态识别桥端口 `${USB_IF}` / `${WIFI_IF}` 上的客户端 MAC，不在配置中写死 MAC
- 状态：`PROXY_ENABLE`（总开关）、`PROXY_USB`（默认 0）、`PROXY_HOTSPOT`（默认 1）
- 按桥端口 MAC 动态生成 nat 旁路规则：
  - 代理开 + USB 0 + 热点 1（默认）：旁路 `${USB_IF}` 上客户端，仅热点代理
  - 代理开 + USB 1 + 热点 1：全部走代理
  - 代理开 + USB 1 + 热点 0：旁路 `${WIFI_IF}` 上客户端，仅 USB 代理
  - 代理开 + USB 0 + 热点 0：链首全部直连
  - 代理关：清空 nat 规则 + 停 mihomo，全部直连

## 控制台与 API

- 页面路由：`/` 控制台、`/login/` 登录、`/status/` 系统状态、`/subscriptions/` 订阅管理、`/forward/` 转发设置；旧 `/cgi-bin/control` 302 兼容跳转
- API：`/cgi-bin/api?action=login|logout|state|config|subs|forward`，POST `set_proxy|set_usb|set_hotspot|save_subs|clear_sub|save_forward`；cookie 或 `Authorization: Bearer ${SECRET}` 认证，401 返回 JSON
- 控制台：大号 **透明代理** 总开关 + 对齐的 USB 共享 / Wi-Fi 热点 行（无动画，AJAX）；操作失败顶部红色错误框
- 面板/原厂后台链接由 `/cgi-bin/api?action=config` 根据 `${UI_BIND}` / `${UI_PORT}` / `${AP_IP}` / `${ORIGINAL_WEB_PORT}` 动态生成，页面不写死地址
- 系统状态页（`/status/`）与只读 JSON（`/cgi-bin/status.json`）：
  - 指标：VBUS、SoC/主板/GPU 温度、CPU 簇在线状态、`/proc/stat` 标准 8 项百分比、load1、内存、`/data` 用量、网络接口计数器/速率/pps/sockets
  - 网络接口候选由 `${UPLINK_IF}` / `${AP_IF}` / `${USB_IF}` / `${WIFI_IF}` / `${TUN_DEV}` / `${LO_IF}` 决定，默认 `${UPLINK_IF}`，不在前端写死接口名
  - 窗口/采集间隔候选值与 chargecap 一致（窗口 15s～48h 默认 1min；采集 0.01s～20s 默认 0.5s）；仅页面打开且可见时采样，隐藏/关闭即停止
  - CPU/网络差分基线只写 tmpfs（`/dev/shm/ap-relay/status.{cpu,net}.state`），曲线历史只在浏览器内存
- 订阅管理（`/subscriptions/`）：3 个槽位，留空保持原值，支持单独清空；URL 仅存设备 `ap-relay.local.conf`，校验/渲染/`mihomo -t` 失败自动回滚
- 转发设置（`/forward/`）：模式 / 堆栈 / 设备名；仅 TUN 可编辑；设备名必须含 `tun`；失败自动回滚
- 只读状态 JSON：`/cgi-bin/status.json` 支持 Bearer/Cookie 认证，可供脚本轮询；字段采用英文指标名

## 可靠性与日志

- watchdog 每 10 秒重读 `ap-relay.conf` / `state.conf`；更新文件期间 `.updating` 标记让 watchdog 跳过中间状态
- 10 秒轻量巡检只检查 mihomo PID、监听端口、TUN 接口、关键 NAT 规则、web/dns pidfile 与客户端变化；每 6 次（60 秒）执行一次完整 `healthy()`、web 输入规则校验、DNS 外部实例检查和日志轮转检查；锁目录使用 `/dev/shm/ap-relay/.lockdir`，且只在需要修改状态时获取
- 模式/订阅/转发更新原子写 + 备份 + 回滚；日志 diff 脱敏，不打印订阅 URL / SECRET
- `healthy()` 完整校验 TUN FORWARD/INPUT、QUIC reject、WAN 端口 DROP、IPv6 规则和 `${AP_IF} disable_ipv6=1`；缺失/失败由 watchdog 自动重装
- 统一日志 `logs/ap-relay.log`：logfmt 格式 `time="YYYY-MM-DDTHH:MM:SS.nnnnnnnnnZ" level="info|warn|error" msg="[来源] 消息"`（UTC RFC3339Nano，双引号/反斜杠转义）；操作记录为 `info`，警告为 `warn`，错误为 `error`；来源为 `[service]`、`[mihomo]`、`[web]`、`[dns]`、`[fw]`、`[route]`、`[apply]`、`[tun-apply]`；`bin/ap-relay-log.sh` 负责给后台进程输出逐行加时间戳、标签和级别判定
- `ap-relay.log` 轮转：watchdog 在完整巡检（每 60 秒）时检查大小，达到 `AP_RELAY_LOG_MAX`（默认 10MB，即 10485760 字节）时先复制为 `ap-relay.log.1` 再原地截断（copytruncate，适配所有 `O_APPEND` 写入方）；mihomo 启动前也会检查一次。`last_error` 是独立错误状态文件，不并入日志
- `mihomo`/`httpd` pidfile 校验 `/proc/<pid>/cmdline`，避免陈旧 PID 复用
- 配置/内核升级流程见上游 [fanzu8/ap-relay](https://github.com/fanzu8/ap-relay)：`mihomo-apply.sh --dry-run` 预检，`mihomo-apply.sh` 应用，失败自动回滚

## 功耗 / 无用服务与旁路 DNS

- `scripts/zte-trim-unused.sh`（部署到 `/data/adb/service.d/`）在 `boot_completed` 后停用相机、蓝牙、广播/红外、媒体/DRM 等 init 服务，并禁用打印/蓝牙 MIDI/铃声选择等包；NFC 保留
- **ZTE 性能模式状态修复**：`scripts/zte-perf-sync.sh`（部署到 `/data/adb/service.d/`）解决原厂 `ZteThermalService` 重启后关闭性能模式不生效的问题。原厂服务重启后从 `default` 场景起步，后台关闭性能模式时因目标场景同为 `default` 而跳过 HAL 调用，遗留 `persist.vendor.thermal.perf=1`、CPU 4–7 在线。脚本读取 `/data/user_de/0/com.zte.web/databases/web_settings.db` 中的 `performance_mode`，开机后校正一次，随后通过 `inotifyd` 监听数据库写入事件（`IN_MODIFY`/close-write）即时把 `persist.vendor.thermal.perf` 校正为一致值，不再定时轮询；不改系统文件、不改 governor/sleep，R3G 侧无改动。实测异常状态自动恢复 `perf=0`、`online=0-3`
- **音频服务（`audioserver` / audio HAL）必须保留运行**：停掉会导致 `system_server` AudioService 锁阻塞，约 110 秒触发 watchdog 重启 framework/netd，Wi-Fi 热点消失
- **默认 DNS（netd dnsmasq）CPU 空转优化**：Android 15 netd 启动的 `/system/bin/dnsmasq` 将 stdin 作为控制管道；管道写端关闭后 EOF 使 `select()/read()` 忙等，实测空转约 85–90% 单核（关代理也仍存在）。`ap-relay-dns.sh` 停止 netd 的实例，使用同一系统 `/system/bin/dnsmasq` 二进制启动独立实例，并用 keepalive 进程保持 stdin 打开；监听 `${AP_IP}:${DNS_STD_PORT}` / `${LOOPBACK_IP}:${DNS_STD_PORT}`，上游 `${CLIENT_DNS_UPSTREAM}`，`${PORTAL_DOMAIN} -> ${AP_IP}`，同时服务 USB 旁路客户端 DNS。实测 CPU 约 86% → 0.0%；不改 `/system` 文件，netd 残留一个无害僵尸条目；watchdog 每 10 秒轻量检查自家实例 pidfile，每 60 秒完整巡检调用 `ap-relay-dns.sh ensure` 防止系统重新拉起默认实例或自家实例异常退出

## 常用命令（设备上 `su -c`）

```sh
D=/data/adb/ap-relay
$D/bin/ap-relay-service.sh status
$D/bin/ap-relay-toggle.sh on | off | toggle
$D/bin/ap-relay-toggle.sh usb-on | usb-off
$D/bin/ap-relay-web.sh status
$D/bin/ap-relay-dns.sh status
$D/bin/mihomo-apply.sh --dry-run $D/templates/mihomo.config.yaml $D/ap-relay.conf $D/ap-relay.local.conf
$D/bin/mihomo-apply.sh $D/templates/mihomo.config.yaml $D/ap-relay.conf $D/ap-relay.local.conf
$D/bin/mihomo-ctl.sh reload
$D/bin/mihomo-ctl.sh refresh sub1
```

## 凭据

`SECRET`、`SUB_URL`、`SUB_URL_2`、`SUB_URL_3` 只保存于设备 `/data/adb/ap-relay/ap-relay.local.conf`（mode 600），不进入本目录文件、日志、模板或文档。
