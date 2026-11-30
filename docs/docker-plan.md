# LogOps · D 模块技术方案（单 Nginx 容器）

> 分支：`feature/docker-nginx`
> 版本：第二周交付版（对齐《LogOps 模块接口约定》v2.2，2026-11-28）
> 维护：D（陈函玉）
> 状态：镜像、非 root、挂载、端口、健康检查已实测通过；看板已按 `metric,dimension,value` 重写；公共文件（`README.md`、`.env.example`、`.gitignore`、`docs/interface-contract.md`）不在本分支修改。

---

## 1. 本版相对旧版 Flask 方案的修订点

| 项 | 旧版（Flask 双容器） | 本版（单 Nginx） |
| --- | --- | --- |
| 架构 | `web`(Flask) + `db`/其它，2 个容器 | 仅 1 个 `web` 容器，Nginx 静态托管 |
| 依赖 | `pip install`，构建期需联网 | 零下载，只用镜像自带 `sed`/`wget` |
| 运行身份 | 构建期 `ARG UID` + `USER` | 运行期 `user: "${HOST_UID}:${HOST_GID}"` |
| 端口 | 代码里写死 | `WEB_INTERNAL_PORT` 注入模板，监听/映射/健康检查三处同源 |
| 配置写入 | 挂载并覆盖 `conf.d` | `conf/` 只读，配置渲染到 `/tmp` |
| 数据 | 应用直读日志 | 看板只读 `/data/summary.csv`，日志由 Nginx 追加 |
| 页面 | Jinja 模板 | 本地 HTML/CSS/JS，随镜像走，无 CDN |
| CSV | 自定义长表（`path,status_code,count`） | 统一 `metric,dimension,value` |

旧版遗留的 `app.py`、`requirements.txt`、Flask `templates/*.html`、`static/`、`docker-compose.yml`、`conf/app.conf` 全部从分支移除，避免与单容器方案冲突（见第 10 节清理清单）。

## 2. 分支与公共文件边界

- 只在 `feature/docker-nginx` 开发，经 PR 由 A 合入 `main`。
- **不修改**：`README.md`、`.env.example`、`.gitignore`、`docs/interface-contract.md`（A 维护）。
- **不提交**：`.env`、`data/logs/*.log`、`out/*.csv`、`out/*.md`、截图。
- **必须保留**：`data/logs/.gitkeep`、`out/.gitkeep`。
- 本分支只包含：`Dockerfile`、`compose.yml`、`entrypoint.sh`、`templates/*.tpl`、`conf/README.md`、`web/`（看板三件套）、`docs/docker-plan.md`、`scripts/`（验证脚本）。

## 3. 镜像实现

`Dockerfile` 关键点：

```dockerfile
FROM nginx:1.27-alpine
ENV WEB_INTERNAL_PORT=8080
COPY templates/*.tpl /etc/nginx/templates/
COPY entrypoint.sh    /usr/local/bin/entrypoint.sh
COPY web/             /usr/share/nginx/html/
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
| 体积 < 300 MB | 实测 `logops-web:1.27` = **73.7 MB** |
| 声明端口 | `EXPOSE 8080`（文档性，真实监听由变量决定） |
| 健康检查 | `HEALTHCHECK` 内嵌，脱离 Compose 单独 `docker run` 也有 health 状态 |
| 页面随镜像 | `COPY web/`，`out/` 只作为 `/data` 的 CSV 来源，不被当成站点根目录 |

构建与启动：

```bash
docker build -t logops-web:1.27 .
docker compose up -d
```

## 4. 非 root 运行与端口注入

### 4.1 非 root

- 镜像内**不建用户、不写 `USER`**，运行身份完全由 Compose 注入：

```yaml
user: "${HOST_UID}:${HOST_GID}"
```

- 实测：`docker compose exec web id` → `uid=1000 gid=1000 groups=1000`；`docker inspect --format '{{.Config.User}}'` → `1000:1000`。
- 说明：`HOST_UID`/`HOST_GID` **不会**出现在 `docker inspect` 的 `Env` 列表里——它们经 Compose 插值后落到 `Config.User`，这是变量生效的正确形态，验收时应看 `Config.User` 而不是 `Env`。
- 隔离验证：以 UID 2000 起临时容器，容器内建的文件在宿主机属主即为 2000，证明身份确实来自变量而非镜像默认。

### 4.2 端口三处同源

```
.env  WEB_INTERNAL_PORT
  ├─ 模板 templates/default.conf.tpl  →  listen __WEB_INTERNAL_PORT__  （entrypoint 用 sed 渲染）
  ├─ compose.yml ports: "${WEB_PORT}:${WEB_INTERNAL_PORT}"
  └─ Dockerfile HEALTHCHECK 里的 ${WEB_INTERNAL_PORT}（运行期 shell 展开）
```

实测把 `WEB_INTERNAL_PORT` 改成 `18080`：容器内 `listen` 变 18080、`docker port` 显示 `18080/tcp -> 0.0.0.0:18080`、health 仍为 healthy、`/health` 仍 200。

渲染机制：`entrypoint.sh` 把模板渲染到 `/tmp/nginx/conf/`（`/tmp` 为 1777，任意非 root UID 可写），启动参数 `nginx -c /tmp/nginx/conf/nginx.conf`，**全程不写 `/etc/nginx`，也不写宿主机只读的 `conf/`**。

`entrypoint.sh` 做三重校验：端口必须是纯数字、必须在 1–65535、渲染后不得残留 `__WEB_INTERNAL_PORT__`，任一失败直接非零退出。

## 5. 目录与挂载（与接口约定第 2 节一致）

| 宿主机 | 容器内 | 权限 | 用途 |
| --- | --- | --- | --- |
| `./conf` | `/etc/nginx/conf.d` | `ro` | 片段级配置，容器只复制不写入 |
| `./data/logs` | `/logs` | `rw` | Nginx 写 `nginx_access.log`、`error.log` |
| `./out` | `/usr/share/nginx/html/data` | `ro` | 提供 `/data/summary.csv`、`/data/real/summary.csv` |

- 站点根目录 `/usr/share/nginx/html` 由镜像提供（`web/`），**不再把 `out/` 直接挂成站点根**：`out/` 里是 C 生成的产物，属应用数据，不是代码。
- 隔离规则：Nginx 只写 `/logs/nginx_access.log` 与 `/logs/error.log`，不碰 `data/logs/access.log`；`generate_logs.sh` 不碰真实日志。
- `conf/` 只放 `map`/`upstream`/`log_format` 片段，禁止 `server { listen ... }`（否则与渲染出的默认 server 抢端口，报 `duplicate listen`）。详见 `conf/README.md`。

## 6. 日志与静态看板

### 6.1 日志

| 文件 | 写入方 | 说明 |
| --- | --- | --- |
| `data/logs/access.log` | C 的 `generate_logs.sh` | 10 万行模拟日志，Nginx 只读不写 |
| `data/logs/nginx_access.log` | Nginx（`main` 格式，含 `rt=$request_time`） | 真实访问日志，追加写 |
| `data/logs/error.log` | Nginx | `warn` 级别 |

- `/health` 配 `access_log off`，探测不污染业务日志，便于统计真实请求量。
- 容器重建后日志仍在（Bind Mount 到宿主机），`docker compose down`（不带 `-v`）不会丢。

### 6.2 看板

- 三件套 `web/index.html`、`web/style.css`、`web/app.js` 随镜像发布到站点根。
- 页面通过 `fetch('data/summary.csv')` 读取统计结果（容器内即 `/usr/share/nginx/html/data/summary.csv`），`/data/` 配 `Cache-Control: no-store`，刷新即最新。
- 数据源可切换：模拟（`data/summary.csv`）／真实（`data/real/summary.csv`），后者不存在时页面给出明确提示而不是白屏。
- 无任何在线 CDN、外部字体或远程 API；样式与图表（小时柱状）全部本地实现。

## 7. 环境变量

| 变量 | 来源 | 作用 | 状态 |
| --- | --- | --- | --- |
| `WEB_PORT` | `.env` | 宿主机对外端口 | 沿用，已统一 |
| `WEB_INTERNAL_PORT` | `.env` | 容器内 Nginx 监听端口，模板渲染 + 映射 + 健康检查 | 已实测通过，待 A 审核后写入公共模板 |
| `HOST_UID` / `HOST_GID` | `.env`（B 的 `init.sh` 用 `id -u`/`id -g` 生成） | Compose `user:` 插值 | 已实测通过，同上 |
| `TOP_N` | `.env` | 分析展示前 N 个 URL（C 使用，本容器仅透传） | 沿用 |
| `DISK_THRESHOLD` / `MEM_THRESHOLD` | `.env` | 巡检阈值（B 的 `check.sh`） | 沿用 |
| `APP_PASSWORD` | `.env`（B 随机生成） | 保留字段，静态方案暂不使用 | 沿用，不改 |
| `TZ` | `compose.yml` | 固定 `Asia/Shanghai` | 新增 |

要求：`HOST_UID`/`HOST_GID` 不得写死 1000，必须为非零真实 UID；`.env` 不入库。

## 8. 健康检查

- 地址：`http://127.0.0.1:${WEB_INTERNAL_PORT}/health`，返回 `200` + 纯文本 `ok`。
- 参数：`interval: 30s`、`timeout: 3s`、`retries: 3`、`start_period: 10s`。
- 不查磁盘、不查上游、不写访问日志。
- 验证方式：`docker compose ps` 显示 `(healthy)`；`docker inspect --format '{{.State.Health.Status}}' logops-web` 为 `healthy`。

## 9. 看板与 CSV 契约

严格按接口约定第 5 节实现，前端**不使用 `split(',')` 解析整行**，而是完整 CSV 解析器（支持引号、字段内逗号、`""` 转义、CRLF）。

| metric | 前端呈现 |
| --- | --- |
| `total_requests` | KPI「总请求数」，并作为所有占比分母 |
| `unique_ips` | KPI「独立 IP」 |
| `top_url` | 「请求量 TOP N」表（降序，显示占比） |
| `status_code` | 「HTTP 状态码分布」：2xx/3xx/4xx/5xx 分组卡片 + 明细表 |
| `error_5xx` | 「5xx 错误明细」表（按 5xx 状态码，占 5xx 合计比例） |
| `hourly` | 「按小时请求趋势」24 根柱（`00`–`23`，北京时间，缺行补 0） |

页面额外内置**自校验区**（约定 5.5）：

1. `sum(status_code) = total_requests`
2. `sum(hourly) = total_requests`
3. `sum(error_5xx) = 5xx 状态码合计`
4. 附：`TOP N 最大值 ≤ 总请求数`、`unique_ips ≤ 总请求数`

任一不等显示「不一致」并保留左右值，便于与 C 对账；不阻断渲染。

CSV 路径约定：

| 文件 | 生成方 | 页面入口 |
| --- | --- | --- |
| `out/summary.csv` | C `analyze.sh --out out` | 「模拟日志」 |
| `out/real/summary.csv` | C `analyze.sh --log data/logs/nginx_access.log --out out/real` | 「真实日志」 |

## 10. 本分支文件清单与旧文件清理

**新增/保留**

```
Dockerfile                compose.yml               entrypoint.sh
templates/nginx.conf.tpl  templates/default.conf.tpl
conf/README.md
web/index.html            web/style.css             web/app.js
docs/docker-plan.md
scripts/verify.sh         scripts/verify-extra.sh   scripts/make_demo_summary.sh
data/logs/.gitkeep        out/.gitkeep
```

**删除（旧 Flask 双容器遗留）**

```
app.py  wsgi.py  run.py  requirements.txt  Pipfile  Pipfile.lock
templates/*.html（Flask 模板；保留 templates/*.tpl）
static/
docker-compose.yml（旧双容器编排）
conf/app.conf  conf/default.conf.bak
out/index.html  out/style.css  out/app.js  out/summary.csv（看板迁到 web/，产物不入库）
```

注意：`.gitignore` 由 A 维护，不在本分支追加规则；需要本地忽略的文件写进 `.git/info/exclude`（只影响本机，不提交）。

## 11. M3 验证清单

| 编号 | 验证项 | 命令 | 期望 |
| --- | --- | --- | --- |
| A1 | 镜像体积 | `docker images logops-web --format '{{.Size}}'` | < 300 MB（实测 73.7 MB） |
| A2 | 非 root | `docker compose exec web id` | `uid=1000 gid=1000`，UID 非 0 |
| A3 | 变量落点 | `docker inspect logops-web --format '{{.Config.User}}'` | `1000:1000` |
| A4 | 挂载权限 | `docker inspect logops-web --format '{{range .Mounts}}{{.Destination}} RW={{.RW}} {{end}}'` | conf/out 为 `false`，logs 为 `true` |
| A5 | 只读真实生效 | `docker compose exec web touch /etc/nginx/conf.d/x` | `Read-only file system` |
| A6 | 日志可写 | `docker compose exec web sh -c 'echo t >> /logs/test.log'` | 成功，宿主机 `data/logs/test.log` 属主为 1000 |
| A7 | 首页 | `curl -o /dev/null -w '%{http_code}' http://127.0.0.1:${WEB_PORT}/` | `200` |
| A8 | 健康接口 | `curl -o /dev/null -w '%{http_code}' .../health` | `200`，且 `nginx_access.log` 中无 `/health` 记录 |
| A9 | 健康状态 | `docker compose ps` | `(healthy)` |
| A10 | 真实日志追加 | 访问后 `tail -1 data/logs/nginx_access.log` | 有本次请求记录 |
| A11 | 端口变更 | 改 `WEB_INTERNAL_PORT=18080` 重建 | `listen`、`docker port`、health 三处同步 |
| A12 | 看板数据 | `curl .../data/summary.csv` | `200`，首行为 `metric,dimension,value` |
| A13 | 自校验 | 页面「数据自校验」区 | 三项均「通过」 |

> 宿主机 curl 返回 `000` 并提示 `Recv failure`，通常是宿主侧端口转发失效（iptables/nftables 规则被 ufw reload、网卡重租、VMware 挂起恢复等弄丢），不是容器故障：先用 `docker compose exec web wget -q -O - http://127.0.0.1:8080/health` 区分“容器内”与“宿主侧”，确认容器内正常后再 `sudo systemctl restart docker` + `docker compose up -d` 重建转发规则。

## 12. 交付物与进度

| 交付物 | 状态 |
| --- | --- |
| 单 Nginx 镜像（`logops-web:1.27`，73.7 MB） | 已完成 |
| 非 root + 动态 UID/GID | 已完成，实测通过 |
| 端口模板化（`WEB_INTERNAL_PORT`） | 已完成，实测通过 |
| 挂载（conf/out 只读、logs 读写） | 已完成 |
| 健康检查 + `/health` | 已完成 |
| 看板按 `metric,dimension,value` 重写 | 已完成，待 C 产出真实 CSV 后联调 |
| 旧 Flask 文件清理、`.gitkeep` 恢复 | 本次完成 |
| 本机镜像 digest 完整值 | 待补录（`docker inspect --format '{{index .RepoDigests 0}}' nginx:1.27-alpine`） |
| 分支 push / PR | 待完成 |

## 13. 风险与协同

| 风险 | 影响 | 应对 |
| --- | --- | --- |
| `out/` 被写 | 只读挂载，Nginx 写会报 `Read-only file system` | 产物只由 C 在宿主机生成 |
| `HOST_UID`/`GID` 与 `data/logs` 属主不一致 | Nginx 写日志失败、容器启动即 `[emerg]` | B 的 `init.sh` 建目录后 `chown` 到同一身份 |
| C 的 CSV 字段漂移 | 看板白屏或自校验失败 | 页面按契约严格校验表头，失败给出明确提示；偏差由 D 反馈 C |
| UID/GID 变量未写入公共模板 | 新机器上 `user:` 为空 → 启动报错 | 待 A 审核后由 A 改 `.env.example`，B 改 `init.sh` |
| 端口变量未同步 | 映射与 listen 不一致，访问 502/超时 | 三处同源，`verify.sh` 的端口变更段自动核验 |
| 宿主机端口转发失效 | 容器 healthy 但宿主 curl `000` | 见第 11 节备注，重启 Docker 守护进程重建规则 |

**对接 B**：`init.sh` 需读取 `HOST_UID`/`HOST_GID`（`id -u`/`id -g`），创建 `data/logs`、`out` 后 `chown` 到该身份；重复执行只更新这两个字段，不覆盖已有 `APP_PASSWORD`。

**对接 C**：`summary.csv` 按 `metric,dimension,value` 输出到 `out/`；真实日志结果输出到 `out/real/`；`hourly` 固定 24 行、北京时间。
