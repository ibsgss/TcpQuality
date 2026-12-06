# TcpQuality

TCP 质量检测脚本，默认检测全国三网运营商节点。[单线程测速排行榜](https://tcpquality.ibsgss.uk/rank)

## Beta 签名 rootfs

`v1beta` 使用签名验证的 Debian rootfs，宿主机需要 Linux、root 权限、`curl`、`tar` 和 `openssl`。客户端先校验清单签名，再校验 rootfs 压缩包的大小和 SHA-256；验证失败时停止，不会回退到未签名环境。`--no-rootfs`、自定义 rootfs 和 Alpine 选项已停用。接口和报告上传组件由 rootfs 提供。

rootfs 签名用于验证下载包的完整性；公开脚本和 rootfs 的使用者仍可自行修改客户端，因此签名不能证明请求一定来自未修改的官方脚本。

维护者发布 beta rootfs 时，Actions 仅构建并保存两个架构的 `.xz` 和 `.gz` 产物，不自动发布。使用保存在 GitHub 以外的私钥，在可信机器上执行：

```bash
bash make-signed-rootfs-manifest.sh v1.00001 /path/to/artifacts /path/to/private-key
```

该命令检查私钥是否匹配客户端内置公钥，并生成已签名的 `rootfs-manifest.json`。发布新的不可变版本后，更新 `runTcpQuality-beta.sh` 和 `runTcpQuality-rootfs.sh` 中的 beta 默认版本及旧入口别名的兼容映射。现有 main 客户端也在使用 `v1beta.latest`，因此不要仅为更新 beta 而改动该别名。请安全备份私钥，避免遗失后无法继续发布可被现有客户端验证的版本。

## 快速运行

国外服务器推荐使用 GitHub Raw：

```
# bash / zsh
bash <(curl -fsSL https://raw.githubusercontent.com/ibsgss/TcpQuality/main/runTcpQuality.sh)
```

```
# fish
curl -fsSL https://raw.githubusercontent.com/ibsgss/TcpQuality/main/runTcpQuality.sh | env TERM=xterm bash
```

国内服务器推荐使用加速入口：

```bash
# bash / zsh
bash <(curl -fsSL https://tcpquality.ibsgss.uk/run)
```
```bash
# fish
curl -fsSL https://tcpquality.ibsgss.uk/run | env TERM=xterm bash
```

示例报告：

- https://tcpquality.ibsgss.uk/r/hUETeLqqyF

<table>
  <tr>
    <td><img src="https://tcpquality.ibsgss.uk/r/hUETeLqqyF.png?section=large4" alt="IPv4大包回程" width="100%"></td>
    <td><img src="https://tcpquality.ibsgss.uk/r/q1ECAn_b5D.png?section=speedtest" alt="单线程测速" width="100%"></td>
  </tr>
</table>

## 支持参数

- `-h`、`--help`：显示帮助信息并退出。
- `-c NUM`、`--count NUM`：设置每个节点的发包数量，范围 1-600，默认 30。
- `-s NUM`、`--size NUM`：指定 IP 包总长度，单位为 B；`0` 表示标准无负载 SYN，未指定时随机使用内置包长，过小的数值按协议最小头部发送。
- `-p NUM`、`--parallel NUM`：设置并行节点数上限，范围 1-31，默认根据可用内存自动选择；内存不足时会调低手动指定的上限。
- `-v4`、`--v4`：仅探测 IPv4。
- `-v6`、`--v6`：仅探测 IPv6。
- `--only-large`：仅探测 IPv4大包回程。
- `--cernet`：仅探测 CERNET IPv4 和 CERNET2 IPv6。
- `--all`：检测 IPv4/IPv6、CERNET/CERNET2、国际互联和单线程测速。
- `--speedtest`：完成 TCP 质量探测后，追加单线程测速。
- `--only-speedtest`：仅运行单线程测速。
- `--intl`：单独使用时仅运行国际互联；与 `-v4`、`-v6`、`--all` 等组合时追加国际互联。
- 国际互联探测包含 Telegram DC1–DC5；地址和端口从中央 `getNodes` 服务获取，中央服务每 5 分钟刷新一次，自动检测可用 IPv4/IPv6 并跳过不可用地址族。服务不可用时使用内置引导地址兜底。
- `--province CODE`：仅检测指定省份，可重复；也支持 `-bj`、`-sh`、`-gd` 等省份简写。
- `--debug`：保留临时文件并输出调试信息。

普通三网测试会使用同一批节点额外识别 UDP 回程线路，并在终端和在线报告的“UDP回程”中显示 IPv4/IPv6 线路；不探测 UDP 延迟或丢包率。UDP 线路识别会增加测试时间，中间节点不响应时线路可能显示 `Hidden`。

国际节点的每个 iPerf 测试默认最多重试 10 次，主节点和备用节点共用 45 秒尝试预算；连续 5 个端口拒绝连接或网络不可达时提前结束当前节点。可通过 `TCPQUALITY_INTERNATIONAL_IPERF_BUDGET_SECONDS` 设置 1–600 秒。DNS 解析耗时可能额外超出预算；没有 `timeout` 命令时，单次 iPerf 运行可能超过剩余预算。缩短预算可能使较慢或临时繁忙的节点显示失败。

## Star History

<a href="https://www.star-history.com/?repos=ibsgss%2FTcpQuality&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=ibsgss/TcpQuality&type=date&theme=dark&legend=top-left&sealed_token=Zs4QOC765auILr4Kt8LKyJ9F2B6_v7FVhAE93bGIGF_kDRms7WxmWT4bZxnJkk-Z8hthp7lXnR-hJxW_eYmEvEgzEtm7KnnOsgkO0zjLz9YvcSlnRuOte0TPYsYgJo0Brf12TkFJ0JGH-xejWEnBE0OZmJAP529da8ou3j5ASigsZ6L6PP2ISBIDa1IV" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=ibsgss/TcpQuality&type=date&legend=top-left&sealed_token=Zs4QOC765auILr4Kt8LKyJ9F2B6_v7FVhAE93bGIGF_kDRms7WxmWT4bZxnJkk-Z8hthp7lXnR-hJxW_eYmEvEgzEtm7KnnOsgkO0zjLz9YvcSlnRuOte0TPYsYgJo0Brf12TkFJ0JGH-xejWEnBE0OZmJAP529da8ou3j5ASigsZ6L6PP2ISBIDa1IV" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=ibsgss/TcpQuality&type=date&legend=top-left&sealed_token=Zs4QOC765auILr4Kt8LKyJ9F2B6_v7FVhAE93bGIGF_kDRms7WxmWT4bZxnJkk-Z8hthp7lXnR-hJxW_eYmEvEgzEtm7KnnOsgkO0zjLz9YvcSlnRuOte0TPYsYgJo0Brf12TkFJ0JGH-xejWEnBE0OZmJAP529da8ou3j5ASigsZ6L6PP2ISBIDa1IV" />
 </picture>
</a>
