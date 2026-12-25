# tsubasa-tun-docker

[![Docker Build](https://github.com/laoxiao789/tsubasa-tun-docker/actions/workflows/docker-build.yml/badge.svg)](https://github.com/laoxiao789/tsubasa-tun-docker/actions/workflows/docker-build.yml)
![Platform](https://img.shields.io/badge/platform-linux%2Famd64%20%7C%20linux%2Farm64-blue)
![License](https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-lightgrey)

为 [AFK-in-RL/tsubasa](https://github.com/AFK-in-RL/tsubasa) 的 **`tsubasa-tun`** 打包的 Docker 镜像。支持 GitHub Actions 自动构建、每日跟进上游新版本，并且**所有配置都能通过环境变量完成**。

## 特性

- **开箱即用**：推送到仓库即自动构建多架构镜像（`linux/amd64`、`linux/arm64`）到 GHCR
- **自动更新**：每天定时检查上游新 Release，有新版本时自动打包发布
- **纯环境变量配置**：服务端、客户端、多用户、中继链、Fake-TCP、流量伪装全部支持 ENV
- **轻量完整**：基于 `alpine:3.25`，已内置 `iproute2`、`iptables`、`iptables-legacy` 与 `nftables`
- **安全省心**：构建时校验上游 SHA256，密码只走环境变量，不写入启动命令行或日志

> **镜像地址**
> - 最新版：`ghcr.io/laoxiao789/tsubasa-tun-docker:latest`
> - 指定版本：`ghcr.io/laoxiao789/tsubasa-tun-docker:v312.25`

> 首次构建后，如果拉取提示无权限，请在 GitHub 仓库右侧 **Packages → Package settings → Change visibility** 中将包改为 `Public`。

---

## 快速开始

### Docker Run

```bash
docker run -d \
  --name tsubasa-tun \
  --restart unless-stopped \
  --network host \
  --cap-add NET_ADMIN \
  --cap-add NET_RAW \
  --device /dev/net/tun:/dev/net/tun \
  --stop-timeout 20 \
  --ulimit nofile=1048576:1048576 \
  -e TSUBASA_PASSWORD="改成你的长随机密码" \
  ghcr.io/laoxiao789/tsubasa-tun-docker:latest
```

启动后在防火墙放行 UDP **`15300`** 端口即可。

默认配置已经按上游推荐开启了：

- `TSUBASA_MODE=server`
- `TSUBASA_LISTEN=:15300`
- `TSUBASA_TUN_ADDR=10.9.0.1/24`
- `TSUBASA_GATEWAY=true`（自动转发与 NAT，停止容器时回滚）
- `TSUBASA_STREAMS=true`（配合 [yamabiko](https://github.com/AFK-in-RL/yamabiko) 获得高速 TCP streams 模式）
- `TSUBASA_FEC=true`
- `TSUBASA_MULTI=true`

### Docker Compose

```bash
cp .env.example .env
# 编辑 .env，把 TSUBASA_PASSWORD 改成自己的密码
docker compose up -d
```

查看日志：

```bash
docker compose logs -f
```

### 获取 yamabiko 导入链接

想直接拿到 `tsubasa://` 分享链接，跑一次下面的命令就行：

```bash
docker run --rm \
  -e TSUBASA_PASSWORD="改成你的长随机密码" \
  -e TSUBASA_LINK="你的域名或IP" \
  -e TSUBASA_LINK_ONLY=true \
  ghcr.io/laoxiao789/tsubasa-tun-docker:latest
```

> 如果把 `TSUBASA_LINK` 留在常驻容器里，启动日志会打印带密码的分享链接。导入客户端后记得删掉这个变量。

> **客户端建议**：在丢包线路上跑满速，客户端推荐用 [yamabiko](https://github.com/AFK-in-RL/yamabiko)（服务端默认已开 `TSUBASA_STREAMS=true`）。如果用 `tsubasa-tun` 自己当客户端（`TSUBASA_MODE=client`），TCP 会走 packet mode，丢包时速度会明显慢一些。

---

## 常用配置示例

### 多用户模式

使用 `TSUBASA_PEERS` 可以给每个设备单独密码和内网 IP；此时可以不填 `TSUBASA_PASSWORD`：

```yaml
services:
  tsubasa-tun:
    image: ghcr.io/laoxiao789/tsubasa-tun-docker:latest
    container_name: tsubasa-tun
    restart: unless-stopped
    network_mode: host
    cap_add: [NET_ADMIN, NET_RAW]
    devices: ["/dev/net/tun:/dev/net/tun"]
    stop_grace_period: 20s
    environment:
      TSUBASA_LISTEN: ":15300-15307"
      TSUBASA_CONTROL: "127.0.0.1:9301"
      TSUBASA_PEERS: |
        [laptop]
        password = "laptop-long-secret"
        ips = ["10.9.0.2"]

        [phone]
        password = "phone-long-secret"
        ips = ["10.9.0.3"]
```

如果要**不断线热重载**用户列表，可以把 `peers.toml` 挂载进容器并设置 `TSUBASA_PEERS_FILE=/etc/tsubasa/peers.toml`，修改文件后执行：

```bash
docker kill -s HUP tsubasa-tun
# 或者配合 TSUBASA_CONTROL：
curl -X POST http://127.0.0.1:9301/v1/reload
```

### Fake-TCP / 自动切换 / 伪装

```env
TSUBASA_PASSWORD=改成你的长随机密码
TSUBASA_LISTEN=:443
TSUBASA_TRANSPORT=auto
TSUBASA_LOOK_SITE=www.example.com:443
```

> 服务端从 `312.25` 起会自动识别客户端是否开启了 `-obfs` 或 `-look quic`，一般不需要在服务端手动设置它们。注意 `TSUBASA_OBFS=true` 和 `TSUBASA_LOOK` 不能同时开。

### 客户端模式

```bash
docker run -d \
  --name tsubasa-tun-client \
  --restart unless-stopped \
  --network host \
  --cap-add NET_ADMIN \
  --cap-add NET_RAW \
  --device /dev/net/tun:/dev/net/tun \
  --stop-timeout 20 \
  -e TSUBASA_MODE=client \
  -e TSUBASA_SERVER="server.example.com:15300" \
  -e TSUBASA_PASSWORD="改成你的长随机密码" \
  -e TSUBASA_ROUTES="0.0.0.0/0" \
  -e TSUBASA_OBFS=true \
  -e TSUBASA_PATHS=4 \
  ghcr.io/laoxiao789/tsubasa-tun-docker:latest
```

### Bridge 网络模式

不想用 `--network host` 时，可以这样跑（端口范围模式建议还是用 `host`）：

```bash
docker run -d \
  --name tsubasa-tun \
  --restart unless-stopped \
  --cap-add NET_ADMIN \
  --cap-add NET_RAW \
  --device /dev/net/tun:/dev/net/tun \
  --sysctl net.ipv4.ip_forward=1 \
  -p 15300:15300/udp \
  -e TSUBASA_PASSWORD="改成你的长随机密码" \
  ghcr.io/laoxiao789/tsubasa-tun-docker:latest
```

如需 IPv6 网关转发，额外加上 `--sysctl net.ipv6.conf.all.forwarding=1`。

---

## 环境变量说明

所有布尔值均支持 `true/false`、`1/0`、`yes/no`、`on/off`。完整模板见 [.env.example](.env.example)。

<details>
<summary><b>点击展开完整环境变量表</b></summary>

### 通用参数

| 变量名 | 默认值 | 说明 |
| --- | --- | --- |
| `TSUBASA_PASSWORD` | — | 共享密码（服务端使用 `TSUBASA_PEERS*` 时可省略） |
| `TSUBASA_MODE` | `server` | 运行模式：`server` / `client` |
| `TSUBASA_TUN` | `tsub0` | TUN 网卡名 |
| `TSUBASA_TUN_ADDR` | 服务端 `10.9.0.1/24` / 客户端 `10.9.0.2/24` | CIDR 地址，支持双栈 `10.9.0.1/24,fd09::1/64` |
| `TSUBASA_TUN_MTU` | `1380` | TUN MTU（`-via` 模式下自动下调） |
| `TSUBASA_MTU` | `1452` | 最大线缆 UDP 载荷 |
| `TSUBASA_WINDOW` | `auto` | 丢包长度区间：`LO-HI`、`auto`、`none` 或 `0` |
| `TSUBASA_POLICY` | `auto` | 包大小整形策略：`auto` / `padup` / `split` |
| `TSUBASA_FEC` | `true` | 前向纠错（两端需保持一致） |
| `TSUBASA_FEC_GEN` | `16` | 每代 FEC 源包数 |
| `TSUBASA_FEC_MIN` | `0` | 最小冗余修复包数 |
| `TSUBASA_FEC_TARGET` | `0.001` | FEC 目标残余丢包率 |
| `TSUBASA_HARQ` | `true` | 请求补充修复包（需配合 `TSUBASA_FEC`） |
| `TSUBASA_CC` | `false` | 实验性速率控制 |
| `TSUBASA_TRANSPORT` | `udp` | 传输方式：`udp` / `faketcp` / `auto` |
| `TSUBASA_OBFS` | 不传 | 启用 PSK 混淆（与 `TSUBASA_LOOK` 互斥） |
| `TSUBASA_OBFS_PREFIX` | `none` | 出向混淆前缀：`none` / `tls` |
| `TSUBASA_LOOK` | 空 | 流量伪装：`quic` / `tls`（`tls` 仅限 fake-TCP） |
| `TSUBASA_REORDER` | `true` | 接收端乱序重排 |
| `TSUBASA_REORDER_HOLD` | `40ms` | 等待缺失包时长 |
| `TSUBASA_REORDER_DEPTH` | `256` | 重排队列深度 |
| `TSUBASA_AUTOTUNE` | `0` | 混淆前缀自动优选周期（如 `30m`） |
| `TSUBASA_REPORT` | `0` | 链路评分报告间隔 |
| `TSUBASA_VERBOSE` | `false` | 详细日志 |

### 服务端参数

| 变量名 | 默认值 | 说明 |
| --- | --- | --- |
| `TSUBASA_LISTEN` | `:15300` | 监听地址/端口，支持范围如 `:15300-15307` |
| `TSUBASA_GATEWAY` | `true` | 启用 IP 转发与 NAT（退出自动回滚） |
| `TSUBASA_STREAMS` | `true` | 开启 streams 模式（配合 yamabiko） |
| `TSUBASA_MULTI` | `true` | 单 TUN 多客户端 |
| `TSUBASA_CLIENT_TO_CLIENT` | `false` | 允许客户端互访（隐式开启 `multi`） |
| `TSUBASA_PEERS` | 空 | 内联 `peers.toml` 内容 |
| `TSUBASA_PEERS_FILE` | 空 | 挂载的 `peers.toml` 路径（与 `TSUBASA_PEERS` 二选一） |
| `TSUBASA_CONTROL` | 空 | 本地控制 API（`127.0.0.1:PORT` 或 `unix:PATH`） |
| `TSUBASA_LOOK_SITE` | 空 | 非客户端探测流量的回落站点（`host:port`） |
| `TSUBASA_CARRY_LISTEN` | 空 | 接收 `tsubasa-middle` 中继链末跳的监听地址 |
| `TSUBASA_CARRY_PASSWORD` | — | 中继链末跳密码（勿与客户端密码相同） |
| `TSUBASA_TAIL_REPAIR` | `true` | streams 模式下主动发送尾部修复包 |
| `TSUBASA_MAX_RATE` | 不限 | 下行 streams 限速（如 `100M`） |
| `TSUBASA_CONN_WINDOW` | 自动 | 单客户端 streams 窗口（如 `64M`） |
| `TSUBASA_IDLE` | `2m` | 空闲会话超时 |
| `TSUBASA_LINK` | 空 | 生成分享链接用的公网地址（`HOST` 或 `HOST:PORT`） |
| `TSUBASA_PRINT_LINK` | 设了 `TSUBASA_LINK` 时 `true` | 启动时打印分享链接并继续运行 |
| `TSUBASA_LINK_ONLY` | `false` | 仅打印分享链接后退出 |

### 客户端参数

| 变量名 | 默认值 | 说明 |
| --- | --- | --- |
| `TSUBASA_SERVER` | — | 服务端地址（逗号分隔可做故障转移） |
| `TSUBASA_VIA` | — | 中继链首跳地址（与 `TSUBASA_SERVER` 二选一） |
| `TSUBASA_VIA_PASSWORD` | — | 中继链首跳密码 |
| `TSUBASA_ROUTES` | 空 | 经隧道路由的 CIDR（如 `0.0.0.0/0` 或 `0.0.0.0/0,::/0`） |
| `TSUBASA_PATHS` | `1` | 并发路径 socket 数 |
| `TSUBASA_CALIBRATE` | `true` | 自动探测丢包区间与 PMTU |
| `TSUBASA_PMTU` | `true` | 校准阶段探测 PMTU |
| `TSUBASA_KEEPALIVE` | `15s` | 保活间隔 |
| `TSUBASA_HOP` | 自动 | 定期切换会话（如 `15m`，`0` 禁用） |
| `TSUBASA_METRICS` | 空 | 监控地址（如 `127.0.0.1:9300`） |
| `TSUBASA_LOOK_NAME` | 空 | `-look quic` 使用的 SNI/站点名 |

### 配置文件与容器辅助

| 变量名 | 默认值 | 说明 |
| --- | --- | --- |
| `TSUBASA_CONFIG_FILE` | 空 | 挂载的 TOML/INI 配置文件路径（显式 ENV 仍可覆盖） |
| `TSUBASA_CONFIG_CONTENT` | 空 | 内联 TOML/INI 配置内容（与上面二选一） |
| `IPTABLES_BACKEND` | `auto` | `auto` / `nft` / `legacy` |
| `TSUBASA_EXTRA_ARGS` | 空 | 额外命令行参数（空格分隔） |
| `GOMEMLIMIT` | 自动 | Go 内存软上限（如 `256MiB`） |
| `TZ` | UTC | 容器时区（如 `Asia/Shanghai`） |

</details>

---

## 常见问题

**报错 `open /dev/net/tun`？**  
确认启动参数带了 `--device /dev/net/tun:/dev/net/tun` 和 `--cap-add NET_ADMIN`。部分 LXC/OpenVZ 小鸡需要在商家面板先开启 TUN/TAP。

**宿主机 `iptables` 不支持 `nf_tables`？**  
加一个环境变量 `-e IPTABLES_BACKEND=legacy`。

**启用 `faketcp` 或 `auto` 后报错？**  
确认加上了 `--cap-add NET_RAW`。

**想查看版本或进容器调试？**  
```bash
docker run --rm ghcr.io/laoxiao789/tsubasa-tun-docker:latest -version
docker run --rm -it ghcr.io/laoxiao789/tsubasa-tun-docker:latest bash
```

**怎么手动指定构建某个上游版本？**  
进入仓库 **Actions → Build and Push tsubasa-tun Docker Image → Run workflow**，填入 `tsubasa_version`（如 `v312.25` 或 `latest`）即可。

---

## 上游与许可

核心二进制来自上游项目 [AFK-in-RL/tsubasa](https://github.com/AFK-in-RL/tsubasa)，采用 **[PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0)**（仅限非商业用途）：

> Required Notice: Copyright 2026 AFK-in-RL (https://github.com/AFK-in-RL)

镜像内 `/usr/share/licenses/tsubasa/` 已完整保留上游 `LICENSE`、`NOTICE` 和 `THIRD-PARTY-LICENSES.txt`。商业使用请直接联系上游作者获取授权。
