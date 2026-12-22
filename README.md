# zte-f50pro-tproxy — 非官方 ZTE F50Pro 透明代理（保持原厂系统、无需重启）

> **非官方项目**：本项目与中兴通讯（ZTE）无任何关联，未获官方授权或认可。仅供自有设备、学习研究使用，不提供刷机、解锁、破解或商业服务。使用本项目可能导致保修失效、设备故障或数据丢失，风险自负；请遵守所在地区法律法规及设备使用条款。

本项目是面向 ZTE F50Pro（MU3356 / Android 15）的非官方透明代理项目，在 **保留原厂 Android 系统、原厂后台和原厂网络共享** 的前提下，通过 Magisk Root + `/data/adb/ap-relay/` + 官方 mihomo，提供可持久化、可自愈的透明代理、按客户端旁路、控制台、状态页和只读状态 JSON 接口。


<table>
  <tr>
    <td align="center"><img src="docs/screenshots/control-main.png" alt="控制主页" width="360"></td>
    <td align="center"><img src="docs/screenshots/control-status.png" alt="系统状态" width="360"></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/control-subscribes.png" alt="订阅管理" width="360"></td>
    <td align="center"><img src="docs/screenshots/control-trans.png" alt="转发设置" width="360"></td>
  </tr>
</table>

## 整体架构

```
USB 网络共享 ──┐
              ├─→ LAN 网桥 → 防火墙/策略路由 → 透明代理 → 上行 WAN → 互联网
WiFi 热点 ────┘
                  ├─→ 独立 DNS
                  └─→ 控制/状态页
```


## 特性

- **不是双系统，无需重启**：原厂 Android 继续运行，透明代理在运行层实时接管流量，不切换系统、不重启设备、不修改原厂系统/应用分区、不刷 OpenWrt/第三方固件；保留原厂 OTA/后台和 USB 网络共享能力。
- **客户端零配置透明代理**：客户端连接热点后无需安装软件或修改代理/DNS；支持 TUN（默认）和 REDIRECT 兼容模式。
- **按客户端旁路**：动态识别网桥上的 USB/热点客户端 MAC，支持仅代理热点、仅代理 USB、全部代理或全部直连。
- **低发热、低功耗**：性能优化后设备不发热，平均功率降低到 **1W 以下**。
- **完整独立控制/状态页**：Web 控制台、订阅管理、转发设置、系统状态页和只读状态 JSON 接口。
- 提供 mihomo 原厂 metacubexd。
- **修复原厂问题**：解决原厂 `dnsmasq` CPU 占用、ZTE 性能模式状态异常等原厂问题。
- **低开销自愈与统一日志**：轻量 watchdog 巡检、完整健康检查、logfmt 统一日志与按大小轮转。
- **参考上游共享层**：mihomo 配置管线、能力层与脚本分层参考开源 [`fanzu8/ap-relay`](https://github.com/fanzu8/ap-relay)；`ap-relay-f50pro/` 为 F50Pro/Android 15 平台适配层。


## 工作原理

### 透明代理与流量路径

默认使用 TUN 模式：

- **代理流量**：LAN 网桥 → 策略路由 → mihomo TUN → 上行 WAN。
- **旁路流量**：按 USB 共享 和 WiFi 热点 区分打标确定是否经过代理。
- **DNS**：代理客户端走 fake-ip；旁路客户端走独立 DNS。
- **其他策略**：QUIC 转 TCP、IPv6 隔离、WAN 侧屏蔽服务端口；兼容 `REDIRECT` 模式。

### 客户端开关行为

| 总开关 | USB | 热点 | 行为 |
|---|---|---|---|
| 开 | 0 | 1 | 默认：USB 直连，仅 Wi-Fi 热点走代理 |
| 开 | 1 | 1 | 全部走代理 |
| 开 | 1 | 0 | 仅 USB 走代理，热点直连 |
| 开 | 0 | 0 | 全部直连（规则保留，mihomo 可运行） |
| 关 | - | - | 清空 nat 规则并停止 mihomo，全部直连 |

MetaCubeXD（`http://${UI_BIND}:${UI_PORT}/ui/`）里的 TUN 开关走运行时 `PATCH /configs`，不持久化且会绕过外部策略路由；转发模式统一在控制台的“转发设置”修改。

### 运行与自愈

- **watchdog**：10 秒轻量巡检只做 PID/端口/TUN/关键 NAT/客户端变化检查；每 60 秒完整执行 `healthy()`、web 规则校验、DNS 实例检查和日志轮转。
- **统一日志**：`ap-relay.log` 使用 logfmt 格式（`time` + `level=info|warn|error` + `msg`），按 `AP_RELAY_LOG_MAX` 做 copytruncate 轮转。
- **无后台常驻采样**：状态页只在浏览器页面打开且可见时采样，差分基线放在 `/dev/shm/ap-relay/`，不写 eMMC。
- **音频服务保留**：停用 `audioserver` / audio HAL 会导致 `system_server` 锁阻塞并触发 framework/netd 重启、热点消失，因此只停用无关硬件服务。


> - 部署、配置、控制台/API、运维命令、验证记录、性能修复细节和参考链接见 [`USAGE.md`](USAGE.md)；控制面脚本/API/字段细节见 [`ap-relay-f50pro/README.md`](ap-relay-f50pro/README.md)


## 参考

- [fanzu8/ap-relay](https://github.com/fanzu8/ap-relay)
- [fanzu8/chargecap](https://github.com/fanzu8/chargecap)
- [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo)
- [oyzer0/zte-f50pro-flash](https://github.com/oyzer0/zte-f50pro-flash)
- [againrivers/zte-f50pro-b28-root](https://github.com/againrivers/zte-f50pro-b28-root)
- [TomKing062/spreadtrum_flash](https://github.com/TomKing062/spreadtrum_flash)
- [kanoqwq/UFI-TOOLS](https://github.com/kanoqwq/UFI-TOOLS)
- [Tai1win10c/zte-f50pro-macos-toolkit](https://github.com/Tai1win10c/zte-f50pro-macos-toolkit)
- [Snrat/mu300-linux-next](https://github.com/Snrat/mu300-linux-next)

## License

本项目采用 [General Pleasure League (GPL) 1.0](LICENSE)；第三方项目及各自许可见参考项目。Root/刷机风险声明见 [`USAGE.md`](USAGE.md)。
