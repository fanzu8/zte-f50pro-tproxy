# zte-f50pro-tproxy — 部署、配置与运维指南

> 本文档包含设备状态、全局变量、部署步骤、透明代理配置与行为、控制台与 API、省电/DNS/性能修复细节、运维命令、日志、仓库目录、验证记录和参考链接。
> 特性、架构与设计原理见 [`README.md`](README.md)。

> **敏感数据警告**：`backup/` 含本机 IMEI、`prodnv`、`calinv` 等设备私有数据，**禁止上传、提交或分享**；`*.local.conf`（SECRET / 订阅 URL）只存在设备本地。仓库中不写具体 IP、端口、MAC、接口名、订阅链接或凭据。

> **Root/刷机风险声明**：本项目涉及 BootROM 读取、分区备份、AVB 禁用、Magisk Root、启动链修改及原厂数据库/服务调整，仅适用于本人自有设备的学习研究。操作不当可能导致设备变砖、基带/校准数据丢失、保修失效、数据泄露或违反当地法律法规及设备使用条款；请先完成全量备份并自行评估风险，作者不承担任何责任。


## 设备状态

| 项目 | 值 |
|---|---|
| 机型 | ZTE F50Pro / MU3356 / B28 |
| 系统 | Android 15，内核 6.6.98，活动槽 `_a` |
| SoC | Unisoc UMS9632（6×Cortex-A55 + 2×Cortex-A78，6nm） |
| 存储/内存 | 64GB eMMC / 2GB RAM |
| Root | Magisk 28103，`/debug_ramdisk/su` |
| 网络角色 | WAN 接口 `${UPLINK_IF}`；LAN 网桥 `${AP_IF}`（成员 `${USB_IF}`、`${WIFI_IF}`），LAN 地址 `${AP_IP}` |
| 原厂后台 | `http://${AP_IP}:${ORIGINAL_WEB_PORT}/` |
| 控制台 | `http://${UI_BIND}:${CONTROL_PORT}/` |

## 全局变量与配置表

设备实际配置：`/data/adb/ap-relay/ap-relay.conf`
仓库模板：`ap-relay-f50pro/etc/ap-relay.conf.example`（全部为 `<...>` 占位符）

| 分组 | 变量 |
|---|---|
| 接口 | `AP_IF`、`UPLINK_IF`、`USB_IF`、`WIFI_IF`、`LO_IF`、`LOOPBACK_IP`、`TUN_DEV` |
| 地址/网段 | `AP_IP`、`AP_NET`、`FAKE_IP_RANGE`、`FAKE_IP_NET`、`BYPASS_PRIVATE_NETS` |
| 端口 | `ORIGINAL_WEB_PORT`、`CONTROL_PORT`、`UI_PORT`、`UI_BIND`、`WILDCARD_BIND_IP`、`GLOBAL_PORT`、`PROXY_PORT`、`DNS_PORT`、`DNS_STD_PORT`、`DNS_LISTEN`、`REDIR_PORT`、`QUIC_PORT`、`HTTP_PORT`、`HTTP_ALT_START`、`HTTP_ALT_END`、`TLS_PORT`、`TLS_ALT_PORT` |
| DNS/伪装 | `CLIENT_DNS_UPSTREAM`、`PORTAL_DOMAIN`、`PROXY_SERVER_NS`、`MIHOMO_DEFAULT_NAMESERVERS`、`MIHOMO_NAMESERVERS`、`DNS_HOST_ALIDNS`、`DNS_HOST_DOHPUB`、`DNS_HOST_NMSLS` |
| 策略路由 | `TABLE_ID`、`RULE_PREF`、`USB_BYPASS_PREF`、`USB_BYPASS_MARK`、`USB_BYPASS_MASK` |
| 模式/开关 | `PROXY_MODE`、`PROXY_ENABLE`、`PROXY_USB`、`PROXY_HOTSPOT`、`TUN_ENABLE`、`TUN_STACK`、`TUN_AUTO_DETECT_INTERFACE`、`REDIR_LINE`、`LOG_LEVEL`、`AP_RELAY_LOG_MAX` |
| 订阅/面板 | `PROVIDER_NAME*`、`SUB_URL*`、`SUB_UA*`、`SUB_INTERVAL*`、`HEALTH_CHECK_INTERVAL*`、`SECRET`（最后几项凭据只在 `ap-relay.local.conf`） |

> 脚本通过 `lib.sh` 加载 `ap-relay.conf`；Web 页面不写死地址，链接、网卡列表等由 `/cgi-bin/api` 和 `/cgi-bin/status.json` 按配置变量返回。

## 完整实现步骤

### 1. BootROM 全量备份与救砖链路

```sh
spd_dump_macos_arm64 --wait 900 --kick --verbose 1 path backup partition_list ... r all reset
```

- 备份 81 个分区镜像 + `partition_list.xml`，`backup/SHA256SUMS.txt` 82 项校验全部 OK
- 备份跳过 `cache`、`blackbox`、`userdata`
- 已验证 BootROM 读取、比对、`w_force` 回写、自动重启全链路
- 恢复命令（变量来自 `backup/` 中的对应分区文件）：

```sh
spd_dump --wait 1800 --kick --verbose 1 \
  w_force trustos_a backup/trustos_a \
  w_force init_boot_a backup/init_boot_a \
  w_force misc backup/misc reset
```

分区与 A/B 启动细节不在本仓库中提供。

### 2. Root（Magisk 28103）

| 分区 | 镜像 | 说明 |
|---|---|---|
| `trustos_a` | `root-work/tos-noavb-a.img` | 由本机 `sml_a + trustos_a` 派生，禁用 AVB 校验 |
| `init_boot_a` | `root-work/init_boot_root_a.img` | B28 Magisk 28103，修正 Magisk 路径，保留 USB NCM/RNDIS |

- 来源说明：`root-work/make_root_init_boot.py` 的 Magisk 路径修正与 cpio 长度补偿逻辑参考 [`oyzer0/zte-f50pro-flash`](https://github.com/oyzer0/zte-f50pro-flash) 的 `fix-init-boot.py`；基础 Magisk init_boot 与工具素材来自 [`Tai1win10c/zte-f50pro-macos-toolkit`](https://github.com/Tai1win10c/zte-f50pro-macos-toolkit)（`vendor/tai/`，不在 Git）；B28 分区/启动实测资料参考 `oyzer0/zte-f50pro-flash` 与 [`againrivers/zte-f50pro-b28-root`](https://github.com/againrivers/zte-f50pro-b28-root)
- 不要使用 Magisk App 的卸载/还原功能；恢复统一走 BROM + `backup/`
- 开机后网络 ADB：设备 ADB 端口（默认 5555）；`su` 位于 `/debug_ramdisk/su`
- Root 后原厂后台和 USB 网络共享保持可用

### 3. 部署 ap-relay

1. 参考上游 [fanzu8/ap-relay](https://github.com/fanzu8/ap-relay) 了解 mihomo 配置管线、脚本分层和变量约定；F50Pro 平台差异已适配在本目录 `ap-relay-f50pro/`。
2. 复制 `ap-relay-f50pro/` 到设备 `/data/adb/ap-relay/`：
   - `bin/`：`mihomo`（官方 v1.19.35 android-arm64-v8）、`ap-fw.sh`、`ap-relay-service.sh`、`ap-relay-toggle.sh`、`ap-relay-subs.sh`、`ap-relay-tun.sh`、`ap-relay-dns.sh`、`ap-relay-web.sh`、`mihomo-*.sh`、`lib.sh`
   - `templates/`：`mihomo.config.yaml`、`metacubexd.config.js`
   - `www/`：静态页面、`assets/`、`cgi-bin/{api,status.json,control}`
   - `etc/ap-relay.conf.example` → 复制为设备 `/data/adb/ap-relay/ap-relay.conf` 并填写所有 `<...>` 变量
   - `ap-relay.local.conf`（设备本地 600）：`SECRET`、`SUB_URL`、`SUB_URL_2`、`SUB_URL_3`（订阅 URL 不进仓库）
3. 生成/部署 MetaCubeXD 配置时，把 `templates/metacubexd.config.js` 的 `http://<UI_BIND>:<UI_PORT>` 替换为实际变量值，放到 mihomo UI 目录。
4. 开机钩子：
   - `/data/adb/service.d/ap-relay.sh` → `ap-relay-service.sh boot`
   - `/data/adb/service.d/zte-trim-unused.sh` → 停用无用 Android 服务
   - `/data/adb/service.d/zte-perf-sync.sh` → 同步 ZTE 性能模式设置与实际 CPU 属性
5. 启动顺序：等 `${AP_IF}` 和 `${UPLINK_IF}` IPv4 就绪 → 应用状态 → 启动 mihomo/防火墙/DNS/控制台 → 进入 watchdog（10 秒轻量巡检 / 每 60 秒完整巡检）。

### 4. 透明代理工作方式

当前默认模式由变量控制：

```text
PROXY_ENABLE=1
PROXY_USB=0
PROXY_HOTSPOT=1
PROXY_MODE=tun
TUN_DEV=${TUN_DEV}
TUN_STACK=gvisor
MTU=1400
```

流量链路：

- **TUN 模式**：非旁路客户端经 `ip rule pref ${RULE_PREF} lookup ${TABLE_ID}` → `${TUN_DEV}`，TCP/UDP 进入 mihomo
- **DNS**：代理客户端 DNS `${DNS_STD_PORT}` → REDIRECT `${DNS_PORT}`（fake-ip）；旁路客户端走 `ap-relay-dns.sh` 提供的 `${AP_IP}:${DNS_STD_PORT}` / `${LOOPBACK_IP}:${DNS_STD_PORT}`，上游为 `${CLIENT_DNS_UPSTREAM}`，`${PORTAL_DOMAIN} -> ${AP_IP}`
- **USB 旁路**：通过 `brctl showmacs ${AP_IF}` 动态识别 `${USB_IF}` 客户端 MAC，标记旁路 `fwmark ${USB_BYPASS_MARK}` → `ip rule pref ${USB_BYPASS_PREF} lookup ${UPLINK_IF}`
- **QUIC**：未旁路客户端 UDP `${QUIC_PORT}` REJECT，强制回落 TCP
- **IPv6**：`${AP_IF}` 关闭 IPv6 + ip6tables 丢弃转发/DNS
- **WAN 侧**：INPUT 丢弃服务端口 `${GLOBAL_PORT}` / `${REDIR_PORT}` / `${UI_PORT}` / `${DNS_PORT}` / `${CONTROL_PORT}`
- **REDIRECT 兼容模式**：`PROXY_MODE=redirect`（nat REDIRECT `${REDIR_PORT}`），默认仍用 TUN
- **关键坑**：TUN 接口名 `${TUN_DEV}` **必须包含 `tun`**，否则转发载荷损坏

开关组合：

| 总开关 | USB | 热点 | 行为 |
|---|---|---|---|
| 开 | 0 | 1 | 默认：USB 直连，仅 Wi-Fi 热点走代理 |
| 开 | 1 | 1 | 全部走代理 |
| 开 | 1 | 0 | 仅 USB 走代理，热点直连 |
| 开 | 0 | 0 | 全部直连（规则保留，mihomo 可运行） |
| 关 | - | - | 清空 nat 规则并停止 mihomo，全部直连 |

MetaCubeXD（`http://${UI_BIND}:${UI_PORT}/ui/`）里的 TUN 开关走运行时 `PATCH /configs`，不持久化且会绕过外部策略路由；转发模式统一在控制台的“转发设置”修改。

## 控制台前端界面

地址：`http://${UI_BIND}:${CONTROL_PORT}/`（busybox httpd + 静态页面 + CGI JSON API）


### 页面路由

| 路径 | 页面 |
|---|---|
| `/` | 控制台 |
| `/login/` | 登录 |
| `/status/` | 系统状态 |
| `/subscriptions/` | 订阅管理 |
| `/forward/` | 转发设置 |
| `/cgi-bin/status.json` | 只读状态 JSON（状态页 / 脚本） |
| `/cgi-bin/api` | 控制与读取 API |

旧地址 `/cgi-bin/control?...` 通过 302 跳转到新页面。

### 认证

- 登录：`/login/` 表单提交 `${SECRET}` → 302 到 `/`，设置 `ap_relay_auth` cookie（`HttpOnly; SameSite=Strict`）
- 退出：`/cgi-bin/api?action=logout` → 302 到 `/login/` 并清 cookie
- 浏览器页面使用 cookie；`/cgi-bin/api` 与 `/cgi-bin/status.json` 也支持 `Authorization: Bearer <SECRET>`
- 静态 HTML/JS/CSS 不含敏感数据；未登录访问 API/JSON 返回 401 JSON

### 控制台 `/`

- 顶部对齐的大号“透明代理”总开关 + 对齐的“USB 共享 / Wi-Fi 热点”行
- 开关通过 AJAX 调用 `/cgi-bin/api`，无整页刷新、无 CSS 动画/过渡
- 总开关关闭时子开关置灰禁用但保留状态
- 操作失败顶部显示可关闭的红色错误框
- 链接（运行时由 API 按变量生成）：系统状态、订阅管理、转发设置、mihomo 面板、原厂后台

### 订阅管理 `/subscriptions/`

- 订阅1 / 订阅2 / 订阅3 三个 URL 输入框，留空保持原值
- 当前 URL 登录后完整显示；每项提供独立“清空”按钮
- 至少保留一个订阅
- `ap-relay-subs.sh` 校验 http(s)/长度/危险字符，原子写 `ap-relay.local.conf`（600），校验渲染并 `mihomo -t`，失败自动回滚；不打印 URL
- 订阅链接只存在设备 `ap-relay.local.conf`，仓库和文档不保存任何真实订阅链接

### 转发设置 `/forward/`

- 转发模式：TUN / REDIRECT
- TUN 堆栈：`gvisor / system / mixed`
- TUN 设备名称：必须包含 `tun`、长度 ≤15
- 仅选择 TUN 时可编辑下面两项；REDIRECT 时置灰并保持原值
- 应用失败自动回滚 `ap-relay.conf`

### 系统状态 `/status/`

参考 chargecap 系统页紧凑布局，无动画：


- **电源**：VBUS（V，3 位小数，来源 `charger.0/vbus_now`，回退 IIO 通道）
- **温度**：SoC / 主板 / GPU（°C，同名 thermal zone 多个时取均值；排除异常传感器）
- **CPU 在线**：按簇展示 `A55: cpu0-5` / `A78: cpu6-7`，在线/离线状态
- **CPU**：`/proc/stat` 标准 8 项百分比
  `%usr / %nice / %sys / %idle / %iowait / %irq / %soft / %steal` 与 `load1`
- **内存**：`used% / used / total / avail / cached / swap`（JSON 为 MB，页面自动适配 KB/MB/GB）
- **存储**：`/data` 的 used / total / used%
- **网络**：`↑ / ↓ / ↑pps / ↓pps / sockets`，接口列表按配置变量过滤，默认 `${UPLINK_IF}`
- **曲线**：单 canvas 多曲线叠加，每条曲线独立自动缩放、独立彩色 Y 轴刻度，线宽 0.75px
- **窗口/采集间隔**：候选值与 chargecap 一致
  - 窗口：`15s / 30s / 1min / 2min / 5min / 10min / 30min / 1h / 2h / 4h / 8h / 12h / 18h / 24h / 36h / 48h`，默认 `1min`
  - 采集：`0.01s / 0.03s / 0.05s / 0.1s / 0.3s / 0.5s / 1s / 2s / 3s / 5s / 10s / 15s / 20s`，默认 `0.5s`
- **采集约束**：只读、只在前端页面打开且可见时 AJAX 采样；隐藏/关闭页面停止请求；无后台常驻采集进程，无 eMMC/f2fs 写入
- **存储位置**：曲线历史只在浏览器内存；CPU/网络差分基线只在 `/dev/shm/ap-relay/status.{cpu,net}.state`（tmpfs）

### 只读 JSON `/cgi-bin/status.json`

- `Authorization: Bearer <SECRET>` 或登录 cookie
- 字段采用 `/proc`/`/sys` 标准命名 + 明确单位后缀，例如：

```json
{
  "power": {"vbus_v": 4.897},
  "thermal": {"soc_c": 42.2, "board_c": 39.1, "gpu_c": 40.2},
  "cpu": {
    "online": "0-3",
    "load1": 17.47,
    "percent": {
      "user": 5.7, "nice": 0.2, "system": 11.1, "idle": 81.9,
      "iowait": 0.0, "irq": 0.5, "softirq": 0.6, "steal": 0.0
    }
  },
  "memory": {"MemTotal_MB": 1433.9, "used_MB": 898.6, "used_pct": 62.7},
  "filesystem": {"/data": {"size_MB": 52387.0, "used_MB": 973.5, "used_pct": 1.9}},
  "net": {"default_interface": "${UPLINK_IF}",
          "interfaces": {"${UPLINK_IF}": {"rx_bytes": 0, "rx_bytes_per_second": 0}},
          "sockstat": {"sockets": 297}}
}
```

- 不包含电流、WAN IP、MAC、序列号、订阅 URL、SECRET
- CPU 百分比与网络速率需要两次采样差分，第一次请求可能为 `null`

## 省电优化与旁路 DNS

- **停用无用服务**（`/data/adb/service.d/zte-trim-unused.sh`）：
  - 相机、蓝牙、广播/红外、媒体/DRM 等 init 服务
  - 包管理禁用打印/蓝牙 MIDI/铃声选择等无用途包
- **音频服务必须保留**：`audioserver` 和 audio HAL 停掉会导致 `system_server` AudioService 锁阻塞，约 110 秒触发 watchdog 重启 framework/netd，Wi-Fi 热点消失
- NFC 硬件实际存在，未停用
- **旁路 DNS 与默认 dnsmasq 空转修复**：
  - 原厂 netd 启动的 `/system/bin/dnsmasq` 把 stdin 当作控制管道；管道写端关闭后 `select()` 永远返回可读、`read()` 立即得到 EOF，导致忙等空转，实测常驻 **85–90% 单核**（关闭代理也仍存在）
  - `ap-relay-dns.sh` 停止 netd 的 dnsmasq 实例（其父进程为 netd，会留下一个不占 CPU、不监听端口的无害僵尸条目），再用**同一个系统 `/system/bin/dnsmasq` 二进制**启动独立实例，并用后台 keepalive 进程保持 stdin 管道打开，彻底消除 EOF 空转
  - 参数：监听 `${AP_IP}:${DNS_STD_PORT}` / `${LOOPBACK_IP}:${DNS_STD_PORT}`，上游 `${CLIENT_DNS_UPSTREAM}`，`${PORTAL_DOMAIN} -> ${AP_IP}`，同时负责旁路客户端 DNS
  - 实测 dnsmasq CPU 从约 **86% 降至 0.0%**；watchdog 每 10 秒轻量检查自家 dnsmasq 的 pidfile（异常退出会被重新拉起），每 60 秒完整巡检时调用 `ensure` 停掉 netd 重新拉起的默认 dnsmasq
  - 不改系统文件；回退方式：停用 `ap-relay-dns.sh` 与 watchdog 后重启，系统会恢复由 netd 管理 dnsmasq（会重新出现空转）
- **ZTE 性能模式状态修复**（`/data/adb/service.d/zte-perf-sync.sh`）：
  - 原厂 `services.jar` 的 `ZteThermalService` 开机固定从 `mCurrentScene="default"` 起步；开启性能模式并重启后，再在后台关闭性能模式时 `default -> default` 被提前返回跳过，导致 `persist.vendor.thermal.perf` 仍为 `1`、CPU 4–7 保持在线而页面显示已关闭
  - 脚本读取 ZTE 后台数据库 `performance_mode`，开机后校正一次，随后用 `inotifyd` 监听数据库写入事件即时同步 `persist.vendor.thermal.perf`（不轮询；仅修正该持久属性，不修改原厂文件、不触碰 governor/sleep 设置）
  - 实测模拟 `数据库=0、属性=1` 自动恢复 `perf=0`、CPU `online=0-3`；重启后脚本自动运行，R3G 侧无需任何改动
- **未改**：ZTE CPU sleep/performance governor 设置按需求保持原样；无真实电池，`current_now`/电量等虚拟值不可用于功耗监控

## 常用运维命令（设备上 `su -c`）

```sh
D=/data/adb/ap-relay

# 服务状态 / 开关
$D/bin/ap-relay-service.sh status
$D/bin/ap-relay-toggle.sh on | off | toggle
$D/bin/ap-relay-toggle.sh usb-on | usb-off
$D/bin/ap-relay-toggle.sh hotspot-on | hotspot-off

# 控制台 / DNS
$D/bin/ap-relay-web.sh status
$D/bin/ap-relay-dns.sh status

# mihomo 配置预览 / 应用 / 刷新订阅
$D/bin/mihomo-apply.sh --dry-run $D/templates/mihomo.config.yaml $D/ap-relay.conf $D/ap-relay.local.conf
$D/bin/mihomo-apply.sh $D/templates/mihomo.config.yaml $D/ap-relay.conf $D/ap-relay.local.conf
$D/bin/mihomo-ctl.sh reload
$D/bin/mihomo-ctl.sh refresh sub1
$D/bin/mihomo-ctl.sh refresh sub2

# 状态 JSON（Bearer 认证；变量来自设备 ap-relay.conf）
curl -H "Authorization: Bearer $SECRET" "http://${UI_BIND}:${CONTROL_PORT}/cgi-bin/status.json"
```

日志：统一写入 `$D/logs/ap-relay.log`，logfmt 格式 `time="YYYY-MM-DDTHH:MM:SS.nnnnnnnnnZ" level="info|warn|error" msg="[来源] 消息"`（UTC RFC3339Nano）；普通操作记录用 `level="info"`，警告用 `level="warn"`，错误用 `level="error"`；来源包括 `[service]`、`[mihomo]`、`[web]`、`[dns]`、`[fw]`、`[route]`、`[apply]`、`[tun-apply]`。`last_error` 仍是独立状态文件。`ap-relay.log` 由 watchdog 在完整巡检（每 60 秒）及 mihomo 启动前按 `AP_RELAY_LOG_MAX`（默认 10MB，即 10485760 字节）做 copytruncate 轮转，保留 `ap-relay.log.1`。旧版 `service.log`/`mihomo.log`/`web.log`/`apply.log`/`tun-apply.log` 不再写入（历史文件保留）。watchdog 10 秒轻量巡检只做 PID/端口/TUN/关键 NAT/客户端变化等低成本检查，每 60 秒执行完整 `healthy()` 与日志轮转检查；锁目录位于 `/dev/shm/ap-relay/.lockdir` 且只在需要修改状态时获取，避免每 10 秒重复拉起 web/dns 脚本或重写 iptables 规则。

## 仓库目录

```text
zte-f50pro-tproxy/
├── README.md                         # 特性、架构、工作原理
├── USAGE.md                          # 本文档：部署、配置、控制台/API、运维与验证
├── ap-relay-f50pro/                  # 控制面源码、模板、脚本、Web UI（部署源）
│   ├── bin/                          # ap-relay-* / mihomo-* / ap-fw.sh / lib.sh
│   ├── etc/ap-relay.conf.example     # 全局变量占位模板（复制到设备后填写）
│   ├── templates/                    # mihomo.config.yaml、metacubexd.config.js
│   ├── scripts/zte-trim-unused.sh    # 停用无用 Android 服务
│   ├── scripts/zte-perf-sync.sh      # 同步 ZTE 性能模式数据库与 thermal 属性
│   └── www/                          # 页面、assets、cgi-bin/{api,status.json,control}
├── docs/                             # 界面截图
├── root-work/                        # Root 镜像与生成脚本
├── backup/                           # BootROM 备份（敏感，已忽略，禁止分享）
├── logs/                             # 刷机/验证日志（已忽略）
└── zte-f50pro-flash/、zte-f50pro-b28-root/  # 参考仓库（已忽略）
```

控制面更细的脚本/API/字段说明见 `ap-relay-f50pro/README.md`；mihomo 配置变量和管线细节以上游 [fanzu8/ap-relay](https://github.com/fanzu8/ap-relay) 为准。

## 已验证与注意事项

- BootROM 备份恢复演练、Magisk Root、重启自启、watchdog 自愈均验证
- TUN 与 REDIRECT 模式均验证；TUN 名称必须含 `tun`
- USB 旁路 / 热点代理切换已验证；控制台开关 AJAX 生效且持久化
- 控制台页面、API、鉴权 401/302、状态 JSON、状态页曲线/窗口/间隔、采样仅在页面可见时运行均验证
- 服务停用验证 audio 保留；DNS 空转修复后 CPU 0%
- 性能模式状态修复验证：数据库=0/属性=1 自动恢复 `perf=0`、`online=0-3`；重启后 service.d 自动运行
- **禁止提交/分享** `backup/`、`*.local.conf`、`SECRET`、订阅 URL、设备序列号、WAN IP、MAC 地址
- **不要用 Magisk App 卸载/还原**，统一用 BootROM 恢复
- 无真实电池：`current_now`、电量、health、`voltage_now` 等均为虚拟/无意义值；可靠电压为 VBUS 与 VBAT/OCV

## 参考链接

- https://github.com/fanzu8/ap-relay
- https://github.com/MetaCubeX/mihomo
- https://github.com/oyzer0/zte-f50pro-flash
- https://github.com/againrivers/zte-f50pro-b28-root
- https://github.com/TomKing062/spreadtrum_flash
- https://github.com/kanoqwq/UFI-TOOLS
- https://github.com/Tai1win10c/zte-f50pro-macos-toolkit
- https://github.com/Snrat/mu300-linux-next
- https://github.com/fanzu8/chargecap
