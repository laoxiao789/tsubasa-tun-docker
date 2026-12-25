# tsubasa-tun Docker

为 [AFK-in-RL/tsubasa](https://github.com/AFK-in-RL/tsubasa) 的 **`tsubasa-tun`** 制作的轻量级多架构 Docker 镜像（`linux/amd64`、`linux/arm64`）：

- **上传到 GitHub 即可自动构建**：使用内置 `GITHUB_TOKEN` 推送镜像到 GitHub Container Registry（`ghcr.io`），**无需配置任何 Secret**。
- **自动跟进上游新版本**：每日 UTC 04:00 自动检查 `AFK-in-RL/tsubasa` 最新 Release，有新版本时才重新构建并发布。
- **全量环境变量配置**：覆盖 `tsubasa-tun` v312.25 的全部有效参数（服务端 / 客户端 / 多用户 / 中继链 / Fake-TCP / QUIC 伪装 / 分享链接）。
- **安全与合规**：构建时校验上游 `SHA256SUMS-*`；密钥变量（`TSUBASA_PASSWORD` 等）仅通过环境变量传入进程，不出现在命令行或启动日志；镜像内保留 `LICENSE`、`NOTICE` 和 `THIRD-PARTY-LICENSES.txt`。
- **完整网络依赖**：基于 `alpine:3.25`，内置完整 `iproute2`（支持 `ip -j` 与 `-batch`）、`iptables`、`iptables-legacy` 和 `nftables`。

> [!IMPORTANT]
> **关于速度（streams 模式）**
> 本镜像默认在服务端开启 `TSUBASA_STREAMS=true`（`-streams`）、`TSUBASA_FEC=true`、`TSUBASA_GATEWAY=true`、`TSUBASA_MULTI=true`。
> 在丢包链路上要获得最佳 TCP 速度，客户端请使用 [yamabiko](https://github.com/AFK-in-RL/yamabiko)（配合服务端 `TSUBASA_STREAMS=true`）。
> 如果以 `TSUBASA_MODE=client` 运行 `tsubasa-tun` 客户端，TCP 会按包（packet mode）传输，丢包环境下速度会明显低于 yamabiko。

---

## 一、上传到 GitHub 自动构建镜像

1. 在 GitHub 创建一个新仓库（例如 `tsubasa-tun-docker`）。
2. 将本目录所有文件上传或推送到仓库的 `main` 分支（含隐藏目录 `.github/workflows/docker-build.yml` 和 `.env.example`）。
   - 使用 Git 上传：
     ```bash
     git init -b main
     git add .
     git commit -m "Initial tsubasa-tun Docker setup"
     git remote add origin https://github.com/<你的用户名>/<仓库名>.git
     git push -u origin main
     ```
   - 或者在仓库页面点 **Actions**，推送后会自动触发 `Build and Push tsubasa-tun Docker Image`。
3. 构建完成后，镜像地址为（全小写）：
   ```text
   ghcr.io/<你的用户名>/<仓库名>:latest
   ghcr.io/<你的用户名>/<仓库名>:v312.25
   ghcr.io/<你的用户名>/<仓库名>:312.25
   ```
4. **（可选）公开镜像**：进入 GitHub 仓库右侧 **Packages** → 点击该包 → **Package settings** → **Change visibility** 设为 `Public`，之后服务器无需 `docker login ghcr.io` 即可直接拉取。
5. **手动指定上游版本构建**：在仓库 **Actions** → `Build and Push tsubasa-tun Docker Image` → **Run workflow**，填写 `tsubasa_version`（如 `v312.25` 或 `latest`）。

---

## 二、快速启动（服务端 / 出口节点）

### 方式 A：`docker run`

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
  -e TSUBASA_PASSWORD="请改成超长随机密码" \
  ghcr.io/<你的用户名>/<仓库名>:latest
```

记得在防火墙放行 UDP `15300` 端口（如果设置了端口范围如 `:15300-15307`，放行整段 UDP 端口）。

### 方式 B：`docker-compose.yml`

```bash
cp .env.example .env
# 编辑 .env，修改 TSUBASA_PASSWORD
# 编辑 docker-compose.yml，把 image 改成你的 ghcr.io 镜像地址
docker compose up -d
docker compose logs -f
```

### 打印 yamabiko 导入链接（`tsubasa://`）

只需临时加上 `TSUBASA_LINK`：

```bash
docker run --rm \
  -e TSUBASA_PASSWORD="请改成超长随机密码" \
  -e TSUBASA_LINK="server.example.com" \
  -e TSUBASA_LINK_ONLY=true \
  ghcr.io/<你的用户名>/<仓库名>:latest
```

也可以在启动服务端时设置 `TSUBASA_LINK=server.example.com`（默认 `TSUBASA_PRINT_LINK=true`），容器会在启动日志中打印链接。

> [!WARNING]
> `tsubasa://` 分享链接中包含明文密码/PSK。导入 yamabiko 后，建议取消设置 `TSUBASA_LINK` 并重启容器，避免密码长期留在容器日志中。

---

## 三、常见场景示例

### 1. 多用户（纯环境变量 `TSUBASA_PEERS`）

设置 `TSUBASA_PEERS` 后，可以不设置共享密码 `TSUBASA_PASSWORD`（仅允许列表中的客户端）：

```yaml
services:
  tsubasa-tun:
    image: ghcr.io/<你的用户名>/<仓库名>:latest
    network_mode: host
    cap_add: [NET_ADMIN, NET_RAW]
    devices: ["/dev/net/tun:/dev/net/tun"]
    stop_grace_period: 20s
    environment:
      TSUBASA_MODE: server
      TSUBASA_LISTEN: ":15300-15307"
      TSUBASA_TUN_ADDR: "10.9.0.1/24"
      TSUBASA_GATEWAY: "true"
      TSUBASA_STREAMS: "true"
      TSUBASA_FEC: "true"
      TSUBASA_CONTROL: "127.0.0.1:9301"
      TSUBASA_PEERS: |
        [laptop]
        password = "change-me-laptop-secret"
        ips = ["10.9.0.2"]

        [phone]
        password = "change-me-phone-secret"
        ips = ["10.9.0.3"]
```

如果需要不中断连接热重载用户，请挂载 `./peers.toml:/etc/tsubasa/peers.toml:ro` 并设置 `TSUBASA_PEERS_FILE=/etc/tsubasa/peers.toml`，修改文件后执行：

```bash
docker kill -s HUP tsubasa-tun
# 或配合 TSUBASA_CONTROL=127.0.0.1:9301：
curl -X POST http://127.0.0.1:9301/v1/reload
```

### 2. Fake-TCP / 自动切换 / QUIC 伪装

```env
TSUBASA_PASSWORD=请改成超长随机密码
TSUBASA_LISTEN=:443
TSUBASA_TRANSPORT=auto
# 可选：为非客户端探测流量指定真实回落站点（host:port）
TSUBASA_LOOK_SITE=www.example.com:443
```

> 服务端从 `312.25` 起会自动识别客户端是否启用 `-obfs` 或 `-look quic`，通常无需在服务端设置 `TSUBASA_OBFS` 或 `TSUBASA_LOOK`。注意：`TSUBASA_OBFS=true` 与 `TSUBASA_LOOK` 互斥，不能同时设置。

### 3. 客户端模式（`TSUBASA_MODE=client`）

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
  -e TSUBASA_TUN_ADDR="10.9.0.2/24" \
  -e TSUBASA_ROUTES="0.0.0.0/0" \
  -e TSUBASA_FEC=true \
  -e TSUBASA_OBFS=true \
  -e TSUBASA_PATHS=4 \
  ghcr.io/<你的用户名>/<仓库名>:latest
```

### 4. Bridge 网络模式（不使用 `network_mode: host`）

```bash
docker run -d \
  --name tsubasa-tun \
  --restart unless-stopped \
  --cap-add NET_ADMIN \
  --cap-add NET_RAW \
  --device /dev/net/tun:/dev/net/tun \
  --sysctl net.ipv4.ip_forward=1 \
  -p 15300:15300/udp \
  -e TSUBASA_PASSWORD="请改成超长随机密码" \
  ghcr.io/<你的用户名>/<仓库名>:latest
```

双栈 IPv6 网关请额外加上 `--sysctl net.ipv6.conf.all.forwarding=1`。如使用端口范围（如 `:15300-15307`），推荐直接使用 `--network host`（上游要求内外端口一致）。

### 5. 覆盖启动命令

直接传入参数时会透传给 `tsubasa-tun` 或 shell：

```bash
docker run --rm ghcr.io/<你的用户名>/<仓库名>:latest -version
docker run --rm ghcr.io/<你的用户名>/<仓库名>:latest -h
docker run --rm -it ghcr.io/<你的用户名>/<仓库名>:latest bash
```

---

## 四、环境变量一览

布尔值支持 `true/false`、`1/0`、`yes/no`、`on/off`。

### 通用参数（服务端与客户端均有效）

| 环境变量 | 对应参数 | 镜像默认值 | 说明 |
| --- | --- | --- | --- |
| `TSUBASA_PASSWORD` | 原生环境变量 | — | 共享 PSK 密码（推荐必设；服务端使用 `TSUBASA_PEERS*` 时可省略） |
| `TSUBASA_MODE` | `-mode` | `server` | `server` 或 `client`（使用配置文件时自动从文件读取 `mode`） |
| `TSUBASA_TUN` | `-tun` | 上游 `tsub0` | TUN 网卡名 |
| `TSUBASA_TUN_ADDR` | `-tun-addr` | 服务端 `10.9.0.1/24` / 客户端 `10.9.0.2/24` | CIDR 地址，支持逗号分隔双栈如 `10.9.0.1/24,fd09::1/64` |
| `TSUBASA_TUN_MTU` | `-tun-mtu` | 上游 `1380` | TUN MTU（`-via` 模式下上游自动下调） |
| `TSUBASA_WINDOW` | `-window` | 上游 `auto` | 丢包长度区间 `LO-HI` 或 `auto` / `none` / `0` |
| `TSUBASA_FEC` | `-fec` | `true`（无配置文件时） | 前向纠错，两端需一致 |
| `TSUBASA_FEC_GEN` | `-fec-gen` | 上游 `16` | 每代 FEC 源包数 |
| `TSUBASA_FEC_MIN` | `-fec-min` | 上游 `0` | 最小冗余修复包数 |
| `TSUBASA_FEC_TARGET` | `-fec-target` | 上游 `0.001` | FEC 目标残余丢包率 |
| `TSUBASA_HARQ` | `-harq` | 上游 `true` | 请求额外修复包（需配合 `-fec`） |
| `TSUBASA_CC` | `-cc` | 上游 `false` | 实验性速率控制 |
| `TSUBASA_AUTOTUNE` | `-autotune` | 上游 `0` | 混淆前缀自动优选周期（如 `30m`） |
| `TSUBASA_REPORT` | `-report` | 上游 `0` | 链路评分报告输出周期 |
| `TSUBASA_MTU` | `-mtu` | 上游 `1452` | 最大线缆 UDP 载荷 |
| `TSUBASA_POLICY` | `-policy` | 上游 `auto` | 整形策略：`auto` / `padup` / `split` |
| `TSUBASA_OBFS` | `-obfs` | 不传（服务端自动识别） | 客户端启用 PSK 混淆（与 `TSUBASA_LOOK` 互斥） |
| `TSUBASA_LOOK` | `-look` | 空 | 流量伪装：`quic` 或 `tls`（`tls` 仅限 fake-TCP，与 `TSUBASA_OBFS` 互斥） |
| `TSUBASA_OBFS_PREFIX` | `-obfs-prefix` | 上游 `none` | 出向混淆前缀：`none` / `tls` |
| `TSUBASA_REORDER` | `-reorder` | 上游 `true` | 接收端乱序重排 |
| `TSUBASA_REORDER_HOLD` | `-reorder-hold` | 上游 `0`（默认 `40ms`） | 等待缺失包时长 |
| `TSUBASA_REORDER_DEPTH` | `-reorder-depth` | 上游 `0`（默认 `256`） | 重排队列深度 |
| `TSUBASA_TRANSPORT` | `-transport` | 上游 `udp` | `udp` / `faketcp` / `auto` |
| `TSUBASA_VERBOSE` | `-v` | 上游 `false` | 详细日志 |

### 仅服务端参数（`TSUBASA_MODE=server`）

| 环境变量 | 对应参数 | 镜像默认值 | 说明 |
| --- | --- | --- | --- |
| `TSUBASA_LISTEN` | `-listen` | `:15300` | 监听地址/端口，支持范围如 `:15300-15307`（最多 64 个端口） |
| `TSUBASA_IDLE` | `-idle` | 上游 `2m` | 空闲会话回收时间 |
| `TSUBASA_STREAMS` | `-streams` | `true`（无配置文件时） | **强烈推荐开启**，使 yamabiko TCP 走 streams 模式 |
| `TSUBASA_TAIL_REPAIR` | `-tail-repair` | 上游 `true` | streams 模式尾部主动发修复包 |
| `TSUBASA_MAX_RATE` | `-max-rate` | 不限 | 下行 streams 限速（如 `100M`、`k`/`M`/`G`） |
| `TSUBASA_CONN_WINDOW` | `-conn-window` | 自动 | 单客户端 streams 发送窗口（如 `64M`） |
| `TSUBASA_GATEWAY` | `-gateway` | `true`（无配置文件时） | 启用 IP 转发与 NAT（退出时自动回滚） |
| `TSUBASA_MULTI` | `-multi` | `true`（无配置文件时） | 单 TUN 多客户端复用 |
| `TSUBASA_CLIENT_TO_CLIENT` | `-client-to-client` | 上游 `false` | 允许客户端经服务端互访（隐式开启 `multi`） |
| `TSUBASA_LOOK_SITE` | `-look-site` | 空 | 非客户端探测流量的真实回落站点（`host:port`） |
| `TSUBASA_CONTROL` | `-control` | 空 | 本地控制接口（仅支持 `127.0.0.1:PORT` 或 `unix:PATH`） |
| `TSUBASA_PEERS` | `-peers` | 空 | **纯环境变量**内联 `peers.toml` 内容（写入 `/run/tsubasa/peers.toml`，权限 `0600`） |
| `TSUBASA_PEERS_FILE` | `-peers` | 空 | 挂载的 `peers.toml` 路径（与 `TSUBASA_PEERS` 二选一，支持 `SIGHUP` 热重载） |
| `TSUBASA_CARRY_LISTEN` | `-carry-listen` | 空 | 接收 `tsubasa-middle` 中继链末跳的监听地址 |
| `TSUBASA_CARRY_PASSWORD` | 原生环境变量 | — | 中继链末跳密码（不得与客户端密码相同） |
| `TSUBASA_LINK` | `-link` | 空 | 服务端公网地址（`HOST` 或 `HOST:PORT`），用于生成 yamabiko 链接 |
| `TSUBASA_PRINT_LINK` | 镜像辅助 | 设了 `TSUBASA_LINK` 时默认 `true` | 启动时在日志打印 `tsubasa://` 链接并继续启动服务 |
| `TSUBASA_LINK_ONLY` | 镜像辅助 | `false` | 设为 `true` 时仅打印 `tsubasa://` 链接并退出 |

### 仅客户端参数（`TSUBASA_MODE=client`）

| 环境变量 | 对应参数 | 镜像默认值 | 说明 |
| --- | --- | --- | --- |
| `TSUBASA_SERVER` | `-server` | — | 服务端地址，逗号分隔可做故障转移 |
| `TSUBASA_VIA` | `-via` | — | 经 `tsubasa-middle` 中继链首跳地址（与 `TSUBASA_SERVER` 二选一） |
| `TSUBASA_VIA_PASSWORD` | 原生环境变量 | — | 中继链首跳密码 |
| `TSUBASA_ROUTES` | `-routes` | 空 | 经隧道的 CIDR 路由（如 `0.0.0.0/0` 或 `0.0.0.0/0,::/0`） |
| `TSUBASA_PATHS` | `-paths` | 上游 `1` | 并发路径 socket 数 |
| `TSUBASA_CALIBRATE` | `-calibrate` | 上游 `true` | 自动探测丢包区间与 PMTU |
| `TSUBASA_PMTU` | `-pmtu` | 上游 `true` | 校准阶段探测 PMTU |
| `TSUBASA_KEEPALIVE` | `-keepalive` | 上游 `15s` | 保活间隔 |
| `TSUBASA_HOP` | `-hop` | 自动 | 定期切换会话（如 `15m`，`0` 禁用） |
| `TSUBASA_METRICS` | `-metrics` | 空 | 监控指标 HTTP 地址（如 `127.0.0.1:9300`，含 `/metrics` 与 `/healthz`） |
| `TSUBASA_LOOK_NAME` | `-look-name` | 空 | `-look quic` 使用的 SNI/站点名 |

### 配置文件与容器辅助参数

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `TSUBASA_CONFIG_FILE` | 空 | 挂载的 TOML/INI 配置文件路径（启用后跳过服务端便捷默认值，显式 `TSUBASA_*` 仍可覆盖） |
| `TSUBASA_CONFIG_CONTENT` | 空 | 内联 TOML/INI 配置内容（写入 `/run/tsubasa/config.toml`，权限 `0600`，与 `TSUBASA_CONFIG_FILE` 二选一） |
| `IPTABLES_BACKEND` | `auto` | `auto` / `nft` / `legacy`（若宿主机内核不支持 `iptables-nft`，设为 `legacy`） |
| `TSUBASA_EXTRA_ARGS` | 空 | 透传额外命令行参数（按空白分词，无 `eval`） |
| `GOMEMLIMIT` | 自动 | Go 运行时内存软上限（如 `256MiB`） |
| `TZ` | UTC | 时区（如 `Asia/Shanghai`） |

---

## 五、常见问题

- **`open /dev/net/tun` 报错**：容器未挂载 `/dev/net/tun` 或缺少 `--cap-add NET_ADMIN`；部分 OpenVZ/LXC 容器需在宿主机面板开启 TUN/TAP。
- **`iptables` 报错（nf_tables 不支持）**：设置 `IPTABLES_BACKEND=legacy`。
- **Fake-TCP 报错**：确认启动参数包含 `--cap-add NET_RAW`。
- **端口范围在 bridge 模式下连不上**：请改用 `--network host`。
- **修改 `TSUBASA_PEERS`**：使用 `TSUBASA_PEERS` 内联环境变量时重启容器生效；使用 `TSUBASA_PEERS_FILE` 挂载文件时可执行 `docker kill -s HUP tsubasa-tun` 无损热重载。

---

## 六、许可声明

本仓库的 Dockerfile、启动脚本与 GitHub Actions 工作流仅用于在 GitHub 上构建上游项目的容器镜像。

上游项目 **`tsubasa`** 采用 **[PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0)**（仅限非商业用途）：

> Required Notice: Copyright 2026 AFK-in-RL (https://github.com/AFK-in-RL)

构建出的镜像在 `/usr/share/licenses/tsubasa/` 中完整保留了上游 `LICENSE`、`NOTICE` 及 `THIRD-PARTY-LICENSES.txt`。如有商业用途，请直接联系上游作者获取授权。
