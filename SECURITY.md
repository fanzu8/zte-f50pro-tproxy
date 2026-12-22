# Security Policy

## 支持的版本

当前仅维护 `main` 分支的最新提交；历史提交和旧版部署不单独提供安全修复。

## 报告安全问题

- **请不要在公开 issue、PR、讨论区或日志中粘贴** `SECRET`、订阅 URL、`ap-relay.local.conf`、BootROM/分区备份、IMEI/序列号、WAN IP、MAC 地址或完整设备配置。
- 优先使用 GitHub 仓库的 **Security Advisory / 私密漏洞报告** 功能联系维护者。
- 如果无法使用私密报告，请只提供最小复现信息，先不要在公开渠道披露利用细节或真实凭据。
- 报告原厂 ZTE 系统/应用自身的安全问题时，请直接联系设备厂商；本项目只负责 `ap-relay-f50pro/` 控制面、Web UI、API 和配套脚本。

## 部署安全建议

- 为 `SECRET` 设置足够长的随机值，并保持 `ap-relay.local.conf`、`state.conf` 权限为 `600`。
- 不要把控制台端口暴露到公网或 WAN；默认防火墙只允许 LAN/AP 侧访问，请勿在路由器上做端口转发或 DMZ。需要远程访问时使用 VPN/SSH 隧道。
- 不要提交或分享 `backup/`、`verify/`、`logs/`、`vendor/`、`stage/`、`*.local.conf` 或设备真实 `ap-relay.conf`。
- Root/刷机前先完成 BootROM 和关键分区备份；不要使用 Magisk App 的卸载/还原功能，恢复统一走备份链路。
- 及时更新 mihomo 和系统安全补丁；修改脚本后先用 `mihomo-apply.sh --dry-run` 预览并校验。

## 敏感数据扫描

提交前运行：

```sh
sh scripts/check-sensitive.sh
```

脚本会扫描 Git 跟踪及未忽略文件中的敏感路径、私钥、订阅/代理链接、Bearer Token、疑似 SECRET 赋值、MAC 地址和 15 位设备标识；CI 同样执行该检查。若发现泄露，请立即轮换对应凭据并从 Git 历史中清理。
