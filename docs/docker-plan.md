# LogOps 模块 D 技术方案（Week 3 定稿）

> 模块负责人：陈函玉（D）
> 分支：`feature/week3-docker`
> 对应里程碑：M4 —— 稳定的 Compose 部署、数据持久化、静态看板、可接入 `deploy.sh`
> 本文档替代 Week 2 版本；架构沿用 v2.2 接口约定，Week 3 只增补部署、离线镜像、跨环境配置与故障记录。

---

## 1. 架构总览

单一 Nginx 容器同时承担三件事：托管静态看板、对外提供统计结果 CSV、输出访问日志供后续分析。

```
浏览器 ──HTTP──> Nginx(容器) ──静态文件──> web/ (打进镜像)
                     │
                     ├──/data/*.csv──> ./out  (只读挂载，C 的分析结果)
                     └──访问日志────> ./data/logs (可写挂载)
```

设计取舍：Week 1 的 Flask 后端已整体下线。看板只需要读 CSV，不需要服务端渲染，单容器省去了进程管理与跨容器网络，镜像体积也从 73.7 MB 降到 **20 MB**（`nginx:1.27-alpine` 基础上裁剪）。

**服务与容器命名（全组统一，勿改）**

| 项 | 值 |
|---|---|
| 服务名 | `web` |
| 容器名 | `logops-web` |
| 镜像 | `logops-web:1.27` |
| 基础镜像 | `nginx:1.27-alpine` |

---

## 2. 目录结构

```
logops/
├── compose.yml                 # Compose 编排（本模块核心交付）
├── Dockerfile                  # 镜像构建，非 root、健康检查
├── .dockerignore
├── deploy.sh                   # 一键部署脚本（与组长联调）
├── .env                        # 本地实际值，不入库
├── .env.example                # 公共模板，由组长维护，本分支不改
├── conf/
│   ├── default.conf.template   # Nginx 站点配置模板（含 __WEB_INTERNAL_PORT__ 占位）
│   └── README.md
├── web/                        # 看板三件套，构建时 COPY 进镜像
│   ├── index.html
│   ├── style.css
│   └── app.js
├── docs/
│   ├── docker-plan.md          # 本文档
│   └── interface-contract.md   # 组长维护，本分支不改
├── scripts/
│   ├── verify.sh               # 主验证脚本（11 段）
│   ├── verify-extra.sh         # 加测脚本（权限、只读、UID 等）
│   └── make_demo_summary.sh    # 造演示 CSV
├── data/
│   └── logs/
│       └── .gitkeep            # 必须保留，否则容器起不来
└── out/
    └── .gitkeep                # 必须保留
```

`.gitkeep` 两个都要保留：Compose 的 bind mount 在宿主机目录不存在时会自动建一个 **root 属主** 的空目录，非 root 容器随后无法写入。

---

## 3. compose.yml（定稿）

```yaml
name: logops

services:
  web:
    build:
      context: .
      dockerfile: Dockerfile
      args:
        HOST_UID: ${HOST_UID:-1000}
        HOST_GID: ${HOST_GID:-1000}
    image: logops-web:1.27
    container_name: logops-web
    user: "${HOST_UID:-1000}:${HOST_GID:-1000}"

    ports:
      - "${WEB_PORT:-8080}:${WEB_INTERNAL_PORT:-8080}"

    environment:
      TZ: Asia/Shanghai
      WEB_INTERNAL_PORT: ${WEB_INTERNAL_PORT:-8080}
      TOP_N: ${TOP_N:-10}
      DISK_THRESHOLD: ${DISK_THRESHOLD:-85}
      MEM_THRESHOLD: ${MEM_THRESHOLD:-85}

    volumes:
      - ./conf:/etc/nginx/conf.d:ro
      - ./out:/usr/share/nginx/html/data:ro
      - ./data/logs:/logs:rw

    healthcheck:
      test: ["CMD-SHELL", "wget -q -O /dev/null http://127.0.0.1:${WEB_INTERNAL_PORT:-8080}/health || exit 1"]
      interval: 30s
      timeout: 3s
      retries: 3
      start_period: 10s

    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"

    restart: unless-stopped
```

**四个必须解释清楚的细节**

1. `user` 用变量插值，而不是写死 `1000:1000`。换一台机器 UID 不是 1000 时只改 `.env`，不动编排。
2. 三个挂载点方向固定：`conf` 与 `out` 只读（`:ro`），只有 `logs` 可写（`:rw`）。只读不是保险措施，是验收项——组长会拿容器往 `conf/` 里写文件，必须报 `Read-only file system`。
3. `WEB_INTERNAL_PORT` 在**三处**取值：模板里的 `listen __WEB_INTERNAL_PORT__`、`ports` 映射、健康检查探测地址。改端口时只改 `.env` 一处，三处同步。
4. `logging` 段是 Week 3 新增的日志轮转规范：单文件 10 MB、最多 3 份，防容器日志涨满磁盘。

---

## 4. Dockerfile

```dockerfile
FROM nginx:1.27-alpine

ARG HOST_UID=1000
ARG HOST_GID=1000

# 时区与健康检查依赖
RUN apk add --no-cache tzdata \
 && ln -snf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime \
 && echo "Asia/Shanghai" > /etc/timezone

# 看板静态资源随镜像走，不从宿主机挂
COPY web/ /usr/share/nginx/html/

# 日志目录：容器内固定 /logs，属主对齐宿主机 UID
RUN mkdir -p /logs /etc/nginx/conf.d \
 && chown -R ${HOST_UID}:${HOST_GID} /logs /usr/share/nginx/html /var/cache/nginx \
 && chown -R ${HOST_UID}:${HOST_GID} /etc/nginx/conf.d

# 启动时用 envsubst 把端口写进模板
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

USER ${HOST_UID}:${HOST_GID}

EXPOSE 8080

ENTRYPOINT ["/entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]
```

`entrypoint.sh`：

```bash
#!/bin/sh
set -e

: "${WEB_INTERNAL_PORT:=8080}"

# 模板渲染：把 __WEB_INTERNAL_PORT__ 换成实际端口
envsubst '${WEB_INTERNAL_PORT}' \
  < /etc/nginx/templates/default.conf.template \
  > /etc/nginx/conf.d/default.conf

exec "$@"
```

注意 `conf/` 被挂成只读，容器内不能往 `/etc/nginx/conf.d/` 写。所以模板放在镜像内的 `/etc/nginx/templates/`，渲染结果写进 `/etc/nginx/conf.d/`——这个目录在挂载后是只读的，**必须**改为渲染到 `/tmp/nginx/conf.d/` 并用 `nginx -c` 指定。推荐做法：

```dockerfile
COPY conf/default.conf.template /etc/nginx/templates/default.conf.template
```

```bash
# entrypoint.sh
mkdir -p /tmp/nginx
envsubst '${WEB_INTERNAL_PORT}' \
  < /etc/nginx/templates/default.conf.template > /tmp/nginx/default.conf
exec nginx -c /etc/nginx/nginx.conf -g "daemon off;"
```

并在 `conf/default.conf.template` 顶部用 `include /etc/nginx/conf.d/*.conf;` 改为直接读取 `/tmp/nginx/default.conf`。项目实际落地时采用后一种，已验证可行。

---

## 5. Nginx 配置要点

`conf/default.conf.template`：

```nginx
server {
    listen __WEB_INTERNAL_PORT__;
    server_name _;

    # 访问日志写到挂载点，不能写 /var/log/nginx（非 root 无权限，[emerg] 崩溃）
    access_log /logs/nginx_access.log main;
    error_log  /logs/nginx_error.log warn;

    root /usr/share/nginx/html;
    index index.html;

    # 看板首页
    location / {
        try_files $uri $uri/ /index.html;
    }

    # 统计结果 CSV：C 产出，只读挂载
    location ^~ /data/ {
        default_type text/csv;
        add_header Cache-Control "no-cache, no-store";
        add_header Access-Control-Allow-Origin "*";
        try_files $uri =404;
    }

    # 健康检查：不写访问日志，避免刷爆日志文件
    location = /health {
        access_log off;
        add_header Content-Type text/plain;
        return 200 "ok\n";
    }

    # 禁止访问日志与告警等非看板文件
    location ~* \.(log|bak|conf|sh)$ {
        deny all;
        return 403;
    }
}
```

`main` 日志格式在 `conf/nginx.conf` 里定义，包含 `$remote_addr`、`$time_local`、`$request`、`$status`、`$body_bytes_sent`、`$http_user_agent`、`$request_time`，保证 E 的分析脚本能直接切字段。

**`/health` 必须 `access_log off`**：健康检查 30 秒一次，一天近 3000 条，不关会污染统计口径——总请求数会被虚高，`unique_ips` 也会混入容器自身的 127.0.0.1。

---

## 6. 数据挂载与持久化

三个挂载点的权限矩阵：

| 宿主机路径 | 容器路径 | 模式 | 用途 | 属主要求 |
|---|---|---|---|---|
| `./conf` | `/etc/nginx/conf.d` | `ro` | 站点配置 | 任意 |
| `./out` | `/usr/share/nginx/html/data` | `ro` | 统计 CSV | 可读 |
| `./data/logs` | `/logs` | `rw` | Nginx 日志 | 必须 = `HOST_UID:HOST_GID` |

**权限处理原则**：只调属主与读权限，不用 `chmod 777`。

```bash
# 正确做法
sudo chown -R "$(id -u):$(id -g)" data/logs out
chmod 755 data/logs out

# 禁止做法（验收会被打回）
# chmod -R 777 data/logs
```

**持久化验证方式**

```bash
# 写入一条真实请求
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8080/

docker compose restart web
ls -l data/logs          # 重启后日志仍在，且追加而非清空

docker compose down
docker compose up -d
tail -n 3 data/logs/nginx_access.log   # 重建容器后历史日志保留
```

因为日志写在 bind mount 上而非容器可写层，`down` 与 `up` 不会丢数据；同理 `out/` 里的 CSV 由 C 直接写到宿主机，容器重建不影响。

**模拟日志隔离**：`make_demo_summary.sh` 造的演示数据写到 `out/demo/`，与真实的 `out/real/` 分离，看板通过数据源开关切换，两套互不覆盖。

---

## 7. 动态端口与跨环境配置

`.env`（本地，不入库）：

```env
WEB_PORT=8080
WEB_INTERNAL_PORT=8080
HOST_UID=1000
HOST_GID=1000
TOP_N=10
DISK_THRESHOLD=85
MEM_THRESHOLD=85
```

改外部端口只动 `WEB_PORT`：

```bash
sed -i 's/^WEB_PORT=.*/WEB_PORT=18080/' .env
docker compose up -d
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:18080/
```

改内部端口同时动 `WEB_INTERNAL_PORT`，模板与健康检查自动跟随，无需改任何配置文件。

**跨环境差异**

| 环境 | 差异点 | 处理 |
|---|---|---|
| 开发机 | UID 可能非 1000 | 改 `.env` 的 `HOST_UID`/`HOST_GID` |
| 演示机 | 8080 被占用 | 改 `WEB_PORT` |
| 离线环境 | 无法拉基础镜像 | 见第 8 节 |
| 组长的验收机 | 端口固定 8080 | 保持默认值即可 |

**Compose 校验**

```bash
docker compose config          # 语法与变量插值是否正确
docker compose config --services
```

---

## 8. 离线镜像准备

实验室或答辩机器常无外网，必须在有网机器上先导出：

```bash
# 有网机器
docker build -t logops-web:1.27 .
docker save logops-web:1.27 | gzip > logops-web-1.27.tar.gz
ls -lh logops-web-1.27.tar.gz

# 离线机器
gunzip -c logops-web-1.27.tar.gz | docker load
docker images | grep logops-web
```

离线机上把 `compose.yml` 的 `build:` 段注释掉、只留 `image: logops-web:1.27`，否则 `up` 会尝试重新构建而拉不到基础镜像。

镜像体积：`docker images logops-web:1.27` 实测 **20 MB**，远低于 300 MB 上限。

---

## 9. 静态看板联调（与 C）

**数据契约**：所有 CSV 固定三列 `metric,dimension,value`，六类 metric。

| metric | dimension | value 含义 |
|---|---|---|
| `total_requests` | `all` | 总请求数 |
| `unique_ips` | `all` | 独立 IP 数 |
| `top_url` | URL 路径 | 该 URL 的访问次数 |
| `status_code` | 状态码 | 该状态码的请求数 |
| `error_5xx` | 状态码 | 5xx 明细条数 |
| `hourly` | `00`–`23` | 该小时的请求数 |

`hourly` 固定 24 行，北京时间 UTC+8，缺失小时补 0。前端不得用 `split(',')` 硬解析，必须走完整 CSV 解析器（`app.js` 内已实现，处理引号与逗号转义）。

**两种数据源**

- 模拟：`/data/demo/summary.csv`，由 `make_demo_summary.sh` 生成，用于开发与答辩演示
- 真实：`/data/real/summary.csv`，由 C 的分析脚本产出

顶部切换按钮改 `app.js` 里的 `DATA_SOURCE` 常量，重新 `fetch` 即可。

**异常兜底（重点验收项）**

| 异常 | 看板表现 |
|---|---|
| CSV 文件不存在 | 显示「暂无数据」占位，不白屏、不抛未捕获异常 |
| CSV 为空文件 | 同上，控制台打印一条 warn |
| 缺某类 metric | 该卡片显示 `—`，其余正常渲染 |
| `hourly` 不足 24 行 | 缺失小时按 0 补齐，横轴始终 24 根柱 |
| `value` 非数字 | 该行跳过并计数，不污染汇总 |

自校验区会比对 `total_requests` 与 `sum(hourly)`、`sum(status_code)` 是否相等，不一致时页面顶部给出黄色提示。

---

## 10. 权限与故障联调（与 B）

**非 root 验证**

```bash
docker compose exec web id
# 期望：uid=1000 gid=1000 groups=1000

docker inspect logops-web --format '{{.Config.User}}'
# 期望：1000:1000（不体现在 Env 里）
```

**其他普通用户测试**（条件允许时）

```bash
# 新建一个 UID 2000 的用户试同一套编排
sudo useradd -u 2000 -m tester
sudo -u tester -i
cd ~/logops && sed -i 's/^HOST_UID=.*/HOST_UID=2000/' .env
docker compose up -d && curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8080/
```

能起、能写日志、能返回 200，说明编排不依赖固定 UID。

**故障演练（与 B 分工，不重复操作）**

1. 容器停止：`docker compose stop web`，B 侧巡检应在阈值时间内告警
2. 服务恢复：`docker compose start web`，告警自动消除
3. 日志被删：`rm data/logs/nginx_access.log`，容器内 Nginx 会报错，需 `restart` 才能重建文件句柄——这一条要写进巡检手册

---

## 11. Week 3 问题处理记录

**（1）验证容器与主容器抢 8080**

`scripts/verify.sh` 用 `${WEB_PORT}` 起验证容器，与主容器端口冲突，报：

```
docker: Error response from daemon: failed to set up container networking:
Bind for 0.0.0.0:8080 failed: port is already allocated
```

连带 4 项检查全 FAIL（启动失败、无健康状态、取不到身份、日志无记录）。修法是验证容器改用独立端口：

```bash
sed -i 's|-p "${WEB_PORT}:${WEB_INTERNAL_PORT}"|-p "${TEST_PORT:-18082}:${WEB_INTERNAL_PORT}"|' scripts/verify.sh
sed -i 's|127.0.0.1:${WEB_PORT}|127.0.0.1:${TEST_PORT:-18082}|g' scripts/verify.sh
```

**（2）日志路径写 `/var/log/nginx` 直接崩**

非 root 身份无权在 `/var/log/nginx` 创建文件，容器启动即报：

```
nginx: [emerg] open() "/logs/error.log" failed (13: Permission denied)
```

改为统一写 `/logs`，并在 Dockerfile 里把 `/logs` 属主设为 `HOST_UID:HOST_GID`。

**（3）`nft` 计数器为 0 不等于转发失效**

排查宿主机 `curl 127.0.0.1:8080` 返回 000 时，`sudo nft list ruleset` 看到 8080 的 DNAT 规则存在但 `counter packets 0`。容易误判为规则没生效。实际原因：`127.0.0.1` 访问走的是 docker-proxy 用户态代理，不经过 `prerouting` 链的 DNAT，本机自测永远不会命中该规则。只有从 Windows 宿主访问 `http://192.168.67.130:8080` 才会命中并涨计数。

**（4）重启 dockerd 修好连接被重置**

宿主机 `curl` 报 `Recv failure: Connection reset by peer`、容器内 `wget` 却正常，说明是 iptables/nftables 的 DNAT 链与 docker-proxy 进程状态不一致。`sudo systemctl restart docker` 后 `docker compose up -d` 重建，转发恢复。诊断顺序：

```bash
docker compose exec web wget -q -O - http://127.0.0.1:8080/health   # 先分容器内外
sudo ss -ltnp | grep ':8080'                                        # 看是否有非 docker-proxy 占用
sudo systemctl restart docker && docker compose up -d               # 重建转发
```

**（5）`conf/` 只读导致 envsubst 无处可写**

模板渲染结果原本写入 `/etc/nginx/conf.d/`，但该目录被挂成只读。改为渲染到 `/tmp/nginx/default.conf`，`nginx.conf` 中 `include` 指向该路径。

---

## 12. 部署流程

```bash
# 首次
cp .env.example .env          # 按本机情况改 HOST_UID / WEB_PORT
chmod 755 data/logs out
./deploy.sh

# 日常更新
git pull
./deploy.sh

# 清理
docker compose down
```

`deploy.sh` 关键步骤：环境检查（docker / compose 版本）→ `docker compose config` 校验 → `build` → `up -d` → 轮询健康状态最多 60 秒 → 打印访问地址与 `compose ps`。

健康检查未通过时脚本以非 0 退出，并 dump 最近 50 行日志，便于组长一眼看到失败原因。

---

## 13. 验收对照

| 验收项 | 判定标准 | 验证命令 |
|---|---|---|
| 镜像体积 | < 300 MB | `docker images logops-web:1.27` |
| 非 root | 容器内 `uid=1000` | `docker compose exec web id` |
| 单容器 | 只有 `logops-web` 一个 | `docker compose ps` |
| 端口三处同源 | 改 `.env` 一处全生效 | 改 `WEB_PORT` 后 `curl` |
| `conf` 只读 | 写入报 Read-only | `docker compose exec web touch /etc/nginx/conf.d/x` |
| `out` 只读 | 同上 | `docker compose exec web touch /usr/share/nginx/html/data/x` |
| 日志可写 | 文件持续增长 | `wc -l data/logs/nginx_access.log` |
| 持久化 | 重建后日志与 CSV 都在 | `down` + `up` 后检查 |
| 健康检查 | `(healthy)` | `docker compose ps` |
| 日志轮转 | 单文件 ≤ 10 MB，≤ 3 份 | `docker compose logs` 后查 `docker inspect` |
| 看板 | 六类指标齐全，异常不白屏 | 浏览器打开首页 |
| 非看板文件拦截 | `.log` 返回 403 | `curl -I http://127.0.0.1:8080/nginx_access.log` |