# LogOps · D 模块技术方案（M4 交付版）

> 模块负责人：陈函玉（D）
> 分支：`feature/week3-docker`
> 里程碑：M4 —— Compose 编排、非 root 运行、数据持久化、静态看板、HTTP 暴露面收敛、健康检查与日志轮转
> 对齐：《LogOps 模块接口约定》v2.2；公共文件（`README.md`、`.env.example`、`.gitignore`、`docs/interface-contract.md`、组长 `deploy.sh`）不在本分支修改。

---

## 1. 架构总览

单一 Nginx 容器承担三件事：托管静态看板、对外只提供两份统计结果 CSV、输出真实访问日志供后续分析。

```
浏览器 ──HTTP──> Nginx(容器 logops-web)
                     ├── 静态看板 ──> web/（构建时打进镜像）
                     ├── /data/*.csv ─> ./out（只读挂载，C 的分析结果）
                     └── 访问/错误日志 ─> ./data/logs（可写挂载）
```

Week 1 的 Flask 后端已整体下线：看板只需要读 CSV，不需要服务端渲染，单容器省去进程管理与跨容器网络。

**服务与容器命名（全组统一，勿改）**

| 项 | 值 |
| --- | --- |
| Compose 项目名 | `logops` |
| 服务名 | `web` |
| 容器名 | `logops-web` |
| 镜像 | `logops-web:1.27` |
| 基础镜像 | `nginx:1.27-alpine` |
| 重启策略 | `unless-stopped` |

## 2. 分支边界与公共文件

- 只在 `feature/week3-docker` 开发，经 PR 由 A 合入 `main`。
- **不修改**：`.env.example`、`docs/interface-contract.md`、`README.md`、`.gitignore`、组长 `deploy.sh`。
- **不提交**：`.env`、`data/logs/*.log`、本地联调用的 `out/*.csv`、截图。
- C 模块的 `analyze.sh`（日志分析、生成 `report.md`/`summary.csv`）与 `generate_logs.sh`（造模拟日志）归属 `feature/analyze` 分支，D 交付分支不携带。
- 本分支文件清单（相对 `main` 的新增）：

```
.dockerignore
Dockerfile
compose.yml
entrypoint.sh
templates/nginx.conf.tpl
templates/default.conf.tpl
conf/README.md
web/index.html
web/style.css
web/app.js
docs/docker-plan.md
```

## 3. 镜像实现（Dockerfile）

```dockerfile
FROM nginx:1.27-alpine
ENV WEB_INTERNAL_PORT=8080

COPY templates/nginx.conf.tpl   /etc/nginx/templates/nginx.conf.tpl
COPY templates/default.conf.tpl /etc/nginx/templates/default.conf.tpl
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh
COPY web/ /usr/share/nginx/html/

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --retries=3 --start-period=10s \
  CMD wget -q -O /dev/null "http://127.0.0.1:${WEB_INTERNAL_PORT}/health" || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["nginx", "-c", "/tmp/nginx/conf/nginx.conf", "-g", "daemon off;"]
```

| 约束 | 落实方式 |
| --- | --- |
| 固定版本 | 基础镜像 `nginx:1.27-alpine`，不使用 `latest` |
| 构建期不联网 | 无 `apk add`、无 `pip`；模板渲染用镜像自带 busybox `sed` |
| 镜像体积 | 实测 `logops-web:1.27` = **73.7 MB** |
| 运行身份 | 镜像内不建用户、不写 `USER`；身份由 Compose `user:` 运行期注入 |
| 配置写入 | 模板渲染到 `/tmp/nginx/conf/`，不改写 `/etc/nginx`，也不写宿主机只读 `conf/` |
| 健康检查 | `HEALTHCHECK` 内嵌 Dockerfile，脱离 Compose 单独 `docker run` 也有 health 状态 |
| 页面随镜像 | `COPY web/`；`out/` 只作为 `/data` 的 CSV 来源，不作为站点根目录 |

## 4. Compose 编排（compose.yml）

```yaml
name: logops

services:
  web:
    build:
      context: .
      dockerfile: Dockerfile
    image: logops-web:1.27
    container_name: logops-web
    restart: unless-stopped

    # 非 root：运行期把宿主机身份注入容器，镜像内不写死用户
    user: "${HOST_UID:-1000}:${HOST_GID:-1000}"

    ports:
      - "${WEB_PORT:-8080}:${WEB_INTERNAL_PORT:-8080}"

    environment:
      TZ: Asia/Shanghai
      WEB_INTERNAL_PORT: "${WEB_INTERNAL_PORT:-8080}"
      TOP_N: "${TOP_N:-10}"
      DISK_THRESHOLD: "${DISK_THRESHOLD:-80}"
      MEM_THRESHOLD: "${MEM_THRESHOLD:-90}"

    volumes:
      - ./conf:/etc/nginx/conf.d:ro
      - ./out:/usr/share/nginx/html/data:ro
      - ./data/logs:/logs:rw

    # 健康检查在 Dockerfile 中定义，此处不重复
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
```

要点：

1. **身份兜底**：`HOST_UID`/`HOST_GID` 未传入时回退 `1000:1000`，插值为空不会退回 root。
2. **端口兜底**：`WEB_PORT`、`WEB_INTERNAL_PORT` 未传入时回退 `8080`。
3. **挂载方向固定**：`conf`、`out` 只读（`:ro`），只有 `logs` 可写（`:rw`）。只读是验收项：容器往只读目录写必须报 `Read-only file system`。
4. **日志轮转**：json-file 驱动，单文件 10 MB、最多 3 份，防容器日志涨满磁盘。

## 5. 非 root 运行与端口注入

### 5.1 非 root

- 镜像内不建用户、不写 `USER`，运行身份完全由 Compose 注入：

```yaml
user: "${HOST_UID:-1000}:${HOST_GID:-1000}"
```

- 实测（本机 UID/GID 均 1000）：`Config.User=1000:1000`；容器内 `ps` 显示 nginx 主进程（PID 1）与 worker 全部属主 `1000`，非 root。
- `HOST_UID`/`HOST_GID` 经 Compose 插值后落到 `Config.User`，不会出现在 `Env` 列表里——验收看 `Config.User`，不要看环境变量。
- 隔离原则：`HOST_UID`/`HOST_GID` 不得在编排里写死；换机器只改 `.env`。

### 5.2 端口三处同源

```
.env  WEB_INTERNAL_PORT
  ├─ 模板 templates/default.conf.tpl → listen __WEB_INTERNAL_PORT__（entrypoint 用 sed 渲染）
  ├─ compose.yml ports: "${WEB_PORT:-8080}:${WEB_INTERNAL_PORT:-8080}"
  └─ Dockerfile HEALTHCHECK 里的 ${WEB_INTERNAL_PORT}（运行期 shell 展开）
```

- 宿主机对外端口由 `WEB_PORT` 控制，容器内监听端口由 `WEB_INTERNAL_PORT` 控制。
- M4 实测：`WEB_PORT` 改为 `8081` 重建后，映射变为 `0.0.0.0:8081->8080/tcp`，访问 `/data/real/summary.csv` 返回 200；改回 `8080` 后恢复正常。
- 渲染机制：`entrypoint.sh` 把模板渲染到 `/tmp/nginx/conf/`（`/tmp` 为 1777，任意非 root UID 可建子目录），启动参数 `nginx -c /tmp/nginx/conf/nginx.conf`，全程不写 `/etc/nginx`，也不写宿主机只读 `conf/`。
- 入口脚本校验：端口必须是纯数字、必须在 1–65535、渲染后不得残留 `__WEB_INTERNAL_PORT__`，任一失败非零退出。

## 6. 目录与挂载

| 宿主机 | 容器内 | 权限 | 用途 |
| --- | --- | --- | --- |
| `./conf` | `/etc/nginx/conf.d` | `ro` | 片段级配置，容器只复制不写入 |
| `./out` | `/usr/share/nginx/html/data` | `ro` | 提供 `/data/summary.csv`、`/data/real/summary.csv` |
| `./data/logs` | `/logs` | `rw` | Nginx 写 `nginx_access.log`、`error.log` |

- 站点根目录 `/usr/share/nginx/html` 由镜像提供（`web/`），不把 `out/` 挂成站点根：`out/` 是 C 产出的应用数据，不是代码。
- 隔离规则：Nginx 只写 `/logs/nginx_access.log` 与 `/logs/error.log`，不碰 `data/logs/access.log`（C 的模拟日志）。
- `conf/` 只放 `map`/`upstream`/`log_format` 片段，禁止 `server { listen ... }`（否则与渲染出的默认 server 抢端口，报 `duplicate listen`）。详见 `conf/README.md`。

## 7. Nginx 配置与 HTTP 暴露面

### 7.1 主配置（nginx.conf.tpl）

- `worker_processes auto`；不写 `user` 指令（容器本身以非 root UID 运行，该指令无意义且会触发告警）。
- `error_log /logs/error.log warn`；`pid /tmp/nginx/nginx.pid`。
- `main` 日志格式：`$remote_addr - $remote_user [$time_local] "$request" $status $body_bytes_sent "$http_referer" "$http_user_agent" rt=$request_time`。
- `access_log /logs/nginx_access.log main`；非 root 下 client_body/proxy/fastcgi/uwsgi/scgi 临时目录全部指向 `/tmp/nginx/cache/`。
- include 链路：`/etc/nginx/mime.types` → `/tmp/nginx/conf/default.conf` → `/tmp/nginx/conf/conf.d/*.conf`。

### 7.2 白名单（default.conf.tpl）

对外只暴露两份统计 CSV，其余一律拒绝。nginx 匹配优先级：`=` 精确 > `^~` 前缀 > 正则。

| 规则 | 作用 | 响应 |
| --- | --- | --- |
| `location = /health` | 健康检查探针，`access_log off` 不污染业务日志 | 200 `ok` |
| `location = /data/summary.csv` | 模拟数据，`no-store`，`text/csv` | 文件存在 200，缺失 404 |
| `location = /data/real/summary.csv` | 真实数据，同上 | 文件存在 200，缺失 404 |
| `location ^~ /data/` | `/data/` 下其他文件（`report.md`、日志、其他 CSV）兜底拒绝 | 403 |
| `location /` | 看板静态资源 | `try_files $uri $uri/ =404` |
| `location ~ ^/\.` | 隐藏文件（`.env`、`.git` 等） | 404 |
| `location ~* \.(log\|bak\|sh\|conf\|tpl\|template\|md)$` | 日志、脚本、配置、模板、文档兜底拦截 | 403 |

M4 实测回归（`http://127.0.0.1:8080`）：

| 路径 | 状态码 |
| --- | --- |
| `/data/summary.csv` | 200 |
| `/data/real/summary.csv` | 200 |
| `/data/report.md` | 403 |
| `/data/nginx_access.log` | 403 |
| `/report.md` | 403 |

## 8. 日志

| 文件 | 写入方 | 说明 |
| --- | --- | --- |
| `data/logs/access.log` | C 的模拟日志生成器（C 分支） | 10 万行模拟日志，Nginx 只读不写 |
| `data/logs/nginx_access.log` | Nginx（`main` 格式，含 `rt=$request_time`） | 真实访问日志，追加写 |
| `data/logs/error.log` | Nginx | `warn` 级别 |

- `/health` 配 `access_log off`，30 秒一次的探测不写入业务日志，避免总请求数与 `unique_ips` 被虚高。
- 容器重建后日志仍在（bind mount 到宿主机）；`docker compose down`（不带 `-v`）不丢数据。
- 容器日志轮转：json-file `max-size: 10m`、`max-file: 3`（`docker inspect .HostConfig.LogConfig` 实测一致）。

## 9. 静态看板与 CSV 契约

### 9.1 看板

- 三件套 `web/index.html`、`web/style.css`、`web/app.js` 随镜像发布到站点根；无在线 CDN、外部字体或远程 API，样式与小时柱状图全部本地实现。
- 数据源（`app.js` 内常量）：

| 数据源 | 路径 | 标签 |
| --- | --- | --- |
| 模拟 | `data/summary.csv` | 模拟日志 access.log |
| 真实 | `data/real/summary.csv` | 真实日志 nginx_access.log |

- `fetch` 带 `?t=<时间戳>` + `no-store`，刷新即最新；真实 CSV 缺失时页面给出明确占位提示，不白屏。

### 9.2 CSV 契约

严格按接口约定第 5 节实现，前端**不使用 `split(',')` 解析整行**，走完整 CSV 解析器（支持引号、字段内逗号、`""` 转义、CRLF）。

| metric | 前端呈现 |
| --- | --- |
| `total_requests` | KPI「总请求数」，所有占比分母 |
| `unique_ips` | KPI「独立 IP」 |
| `top_url` | 「请求量 TOP N」表（降序，显示占比） |
| `status_code` | 「HTTP 状态码分布」：2xx/3xx/4xx/5xx 分组卡片 + 明细表 |
| `error_5xx` | 「5xx 错误明细」表（占 5xx 合计比例） |
| `hourly` | 「按小时请求趋势」24 根柱（`00`–`23`，北京时间，缺行补 0） |

页面内置自校验区：`sum(status_code)=total_requests`、`sum(hourly)=total_requests`、`sum(error_5xx)=5xx 状态码合计`，另附 `TOP N 最大值 ≤ 总请求数`、`unique_ips ≤ 总请求数`。任一不等显示「不一致」并保留左右值，不阻断渲染。

CSV 路径与生成方（C 侧产出，D 只负责只读提供）：

| 文件 | 生成方 | 页面入口 |
| --- | --- | --- |
| `out/summary.csv` | C 分析脚本（模拟日志） | 「模拟日志」 |
| `out/real/summary.csv` | C 分析脚本（真实日志） | 「真实日志」 |

## 10. 环境变量

| 变量 | 来源 | 作用 | Compose 兜底 |
| --- | --- | --- | --- |
| `WEB_PORT` | `.env` | 宿主机对外端口 | `:-8080` |
| `WEB_INTERNAL_PORT` | `.env` | 容器内 Nginx 监听端口，模板渲染 + 映射 + 健康检查三处同源 | `:-8080` |
| `HOST_UID` / `HOST_GID` | `.env`（B 的 `init.sh` 用 `id -u`/`id -g` 生成） | Compose `user:` 插值 | `:-1000` |
| `TOP_N` | `.env` | 展示前 N 个 URL（C 使用，本容器仅透传） | `:-10` |
| `DISK_THRESHOLD` / `MEM_THRESHOLD` | `.env` | 巡检阈值（B 的巡检脚本） | `:-80` / `:-90` |
| `TZ` | `compose.yml` | 固定 `Asia/Shanghai` | — |
| `APP_PASSWORD` | `.env`（B 随机生成） | 保留字段，静态方案暂不使用 | — |

说明：`HOST_UID`、`HOST_GID`、`WEB_INTERNAL_PORT` 目前尚未进入 main 分支的 `.env.example`；Compose 内已给兜底默认值，缺变量不会退回 root。待 A 审核后由 A 补入公共模板，B 的 `init.sh` 负责填 UID/GID。`.env` 不入库。

## 11. 健康检查

- 地址：`http://127.0.0.1:${WEB_INTERNAL_PORT}/health`，返回 200 + 纯文本 `ok`。
- 参数：`interval 30s`、`timeout 3s`、`retries 3`、`start_period 10s`。
- 不查磁盘、不查上游、不写访问日志。
- 验证：`docker compose ps` 显示 `(healthy)`；`docker inspect --format '{{.State.Health.Status}}' logops-web` 为 `healthy`。

## 12. M4 验收记录

| 编号 | 验证项 | 命令 / 动作 | 实测结果 |
| --- | --- | --- | --- |
| B1 | Compose 配置解析 | `docker compose config -q` | 解析通过，无插值告警 |
| B2 | 非 root 身份 | `docker inspect logops-web --format '{{.Config.User}}'`；`docker exec logops-web ps -o user,pid,comm` | `1000:1000`；主进程与 worker 全部 `1000` |
| B3 | 挂载权限 | `docker inspect ... {{range .Mounts}}` | conf/out 为 `ro`，logs 为 `rw` |
| B4 | 只读真实生效 | 容器内 `touch` 只读目录 | 两处均报 `Read-only file system` |
| B5 | 日志可写 | 容器内写 `/logs/.wtest` | 成功，文件落到宿主机 `data/logs/` |
| B6 | 健康状态 | `docker compose ps` | `Up (healthy)` |
| B7 | HTTP 白名单 | 五条路径 `curl` 状态码 | 两份 CSV 200；`report.md`、访问日志、根级 `report.md` 均 403 |
| B8 | 动态宿主机端口 | `WEB_PORT=8081` 重建 | 映射 `8081->8080`，CSV 200；改回 8080 恢复 |
| B9 | 重启持久性 | `docker compose restart` | healthy、CSV 200；两份 CSV 882/638 字节不变；日志追加增长 |
| B10 | 强制重建持久性 | `docker compose up -d --force-recreate` | 新容器 healthy、CSV 200；CSV 不变，日志 13151 字节保留 |
| B11 | 日志轮转 | `docker inspect .HostConfig.LogConfig` | json-file，`max-size=10m`，`max-file=3` |
| B12 | 离线构建 | Dockerfile 无 `apk add`/`pip` | 仅用镜像自带 `sed`/`wget` |
| B13 | 镜像体积 | `docker images logops-web:1.27` | 73.7 MB |

本机基线（重启/重建前后对照）：`out/summary.csv` 882 字节、`out/real/summary.csv` 638 字节；`nginx_access.log` 12683 → 13034（重启后）→ 13151（重建后）。

**故障排查备忘**：宿主机 `curl 127.0.0.1` 返回 `000` 而容器内 `wget` 正常，是宿主侧 docker-proxy / nftables 转发规则失效，不是容器故障。诊断顺序：`docker compose ps` 看状态 → `docker exec logops-web wget -q -O /dev/null http://127.0.0.1:8080/health` 区分内外 → 容器内正常则 `sudo systemctl restart docker && docker compose up -d` 重建转发规则。注意 `127.0.0.1` 走 docker-proxy 用户态代理，不进 prerouting DNAT，本机自测 nft 计数器不涨；从 Windows 访问 `http://192.168.67.130:8080` 才命中计数。

## 13. 对接 B / C

- **对接 B**：`init.sh` 通过 `id -u`、`id -g` 自动填写 `HOST_UID`/`HOST_GID`，保留已有密码和合法配置，不自动 `chown`。容器停止 / 巡检告警 / 恢复的联调记录由组内统一补录：`docker compose stop web` 后 B 侧应在阈值时间内告警，`docker compose start web` 后告警消除。
- **对接 C**：`summary.csv` 按 `metric,dimension,value` 输出到 `out/`，真实结果输出到 `out/real/`；`hourly` 固定 24 行、北京时间、缺失补 0。C 的 CSV 字段漂移时，看板按契约严格校验表头并给出明确提示，偏差由 D 反馈 C。

## 14. 风险与待办

| 风险 / 待办 | 应对 |
| --- | --- |
| `out/` 被写 | 只读挂载，容器内写报 `Read-only file system`；产物只由 C 在宿主机生成 |
| UID/GID 与日志目录权限不匹配 | Nginx 可能无法写日志；使用当前用户 UID/GID，检查 `data/logs` 写权限 |
| `HOST_UID`/`HOST_GID`/`WEB_INTERNAL_PORT` 未进公共模板 | Compose 已有兜底；待 A 审核后补入 `.env.example`，B 的 `init.sh` 填 UID/GID |
| 端口变量未同步 | 三处同源，改 `.env` 一处；变更后做端口回归 |
| 宿主机端口转发失效 | 见第 12 节排查备忘，重启 dockerd 重建规则 |
| 本地联调 CSV 是否入库 | 待组长拍板；`.gitignore` 由 A 维护，D 不追加规则 |
| 镜像 digest 完整值 | 待补录 `docker inspect --format '{{index .RepoDigests 0}}' nginx:1.27-alpine` |
| 分支 push / PR | 待完成；PR 描述附变更清单、公共文件未覆盖声明、M4 测试记录与白名单回归结果 |

> （注：部分内容由豆包 AI 生成）