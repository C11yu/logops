# LogOps 模块接口约定（第三周集成版）

> 版本：v3.0（组长统一接口稿）
> 更新日期：2026-12-07
> 维护人：A（组长）
> 适用仓库：`C11yu/logops`
> 文档性质：四人小组内部实现与联调约定。老师规定 M1–M5 与技术约束；CSV 英文字段、双日志命名和告警路径等由小组统一。**接口已冻结不意味着对应模块已经完成集成验收。**

## 1. 项目架构与阶段状态

- **架构**：单个 Nginx 容器、一个 Compose 服务 `web`，容器名 `logops-web`；不引入 Flask、数据库或 Python 服务。
- **编排文件**：项目根目录 `compose.yml`，静态看板资源存于 `web/`，构建时复制到镜像。
- **HTTP 入口**：宿主机 `WEB_PORT` 映射至容器 `WEB_INTERNAL_PORT`（默认 8080）；`GET /health` 返回 HTTP 200，且不写入业务访问日志。
- **M2、M3**：C 的 `analyze.sh` V1.1（PR #3）和 D 的单 Nginx 镜像（组长审核 PR #4）已合入 `main`，通过第二周相应模块验收。
- **M1**：B 的 `init.sh` 已实现主要功能，第三周由 A 从最新代码选择性集成并复验配置迁移。
- **M4、M5、部署**：Compose 正式联调、B 的 `check.sh` / cron、A 的 `deploy.sh` 第三周完成；未验收前不得写作“已通过”。

## 2. 标准目录与读写责任

所有相对路径均以仓库根目录为基准。脚本需自行定位项目根目录；cron 不依赖调用者当前工作目录。

| 宿主机路径 | 内容 / 责任 | Git 交付 |
| --- | --- | --- |
| `.env.example` | A 维护的公开变量模板 | 是 |
| `.env` | 真实环境配置及随机密码；B 初始化 | 否 |
| `conf/` | Nginx 只读配置模板、可审计的 cron 相关模板 | 是（模板） |
| `data/logs/access.log` | C 的 10 万行 Nginx Combined 模拟日志，由 B 首次初始化调用生成 | 否 |
| `data/logs/nginx_access.log` | D 的真实 Nginx 业务访问日志，持续追加 | 否 |
| `out/report.md`、`out/summary.csv` | C 的模拟日志分析结果 | 否 |
| `out/real/report.md`、`out/real/summary.csv` | C 的真实日志分析结果 | 否 |
| `out/alert.log` | B 的异常告警记录 | 否 |
| `out/cron-analyze.log`、`out/cron-check.log` | B 的 cron 执行记录 | 否 |
| `web/` | D 的静态看板源文件 | 是 |
| `docs/` | 接口、技术方案和验收记录 | 是 |

挂载统一为：`./conf:/etc/nginx/conf.d:ro`、`./out:/usr/share/nginx/html/data:ro`、`./data/logs:/logs:rw`。Nginx 不能修改 `access.log`；模拟日志生成器不能修改 `nginx_access.log`。两个分析输出目录互不覆盖，容器重建不得清理宿主机日志、报表或 `.env`。

**HTTP 文件安全边界**：只允许看板访问所需的 `/data/summary.csv` 和 `/data/real/summary.csv`。禁止通过 HTTP 访问 `out/alert.log`、`out/cron-*.log`、`report.md`、任意 `.env`、脚本、临时文件以及其他非看板内容。D 应采用明确的路径白名单或等效配置并实际验证 HTTP 拒绝访问；仅依赖后缀拦截不足以覆盖所有敏感文件名。

## 3. 公共 `.env.example`：八项变量（冻结）

```dotenv
WEB_PORT=8080
WEB_INTERNAL_PORT=8080
TOP_N=10
DISK_THRESHOLD=80
MEM_THRESHOLD=90
APP_PASSWORD=
HOST_UID=
HOST_GID=
```

| 变量 | 规范 |
| --- | --- |
| `WEB_PORT` | 宿主机端口，十进制整数 1–65535；巡检 HTTP 使用它 |
| `WEB_INTERNAL_PORT` | 容器内监听端口，默认 `8080`；Compose 端口映射、Nginx 监听、容器内部健康检查同源 |
| `TOP_N` | 正整数，默认 `10`；命令行 `--top` 优先于配置 |
| `DISK_THRESHOLD` | 磁盘使用率告警阈值百分比，默认 `80` |
| `MEM_THRESHOLD` | 内存使用率告警阈值百分比，默认 `90` |
| `APP_PASSWORD` | 仅本机 `.env` 中由 B 初始化生成，禁止写入 Git 或日志 |
| `HOST_UID`、`HOST_GID` | 由本机 `id -u`、`id -g` 获取，容器以非 root 用户运行；公共模板留空 |

**初始化与旧配置迁移规则**：

1. `.env` 不存在时，从 `.env.example` 生成并填写随机 `APP_PASSWORD`、本机 UID/GID；首次生成样例日志。模板本身不写入当前用户 UID/GID。
2. `.env` 已存在时不得整体覆盖，不得修改已有合法的 `APP_PASSWORD`、`WEB_PORT`、`TOP_N`、告警阈值及其他用户配置。
3. 旧版 `.env` 缺少 `WEB_INTERNAL_PORT` 时追加 `8080`；已有合法端口保留，非法值报错或按约定修复并明确提示。缺失 UID/GID 时追加本机数值；已有合法值保留。`HOST_UID=0` 不符合非 root 运行要求，应提示并拒绝使用或修复。
4. 初始化脚本不执行全目录 `chown -R`，不使用 `chmod 777`，不得在重复运行中改变已有数据的所有权或内容。权限冲突由 A/D 在独立测试环境中复现并处理。
5. 每次迁移只修改确有必要的键；避免重复键、重复追加，保持脚本幂等。

## 4. 模块命令行与文件接口

### M1 · B：`init.sh`

- `./init.sh`：检查 Bash / Docker / Compose v2 / awk 等依赖；创建 `conf/`、`data/logs/`、`out/`；准备 `.env`；缺少或为空的 `data/logs/access.log` 调用现有 `generate_logs.sh` 生成模拟日志。
- `./init.sh --help`：只显示帮助，退出码 0，不修改文件。
- 非法参数或必需参数缺值：输出用法，退出码 2。运行错误：明确提示，非零退出。
- 已存在且非空的模拟日志不得覆盖；`generate_logs.sh` 失败应立即退出并提示。
- 原有大部分功能已有第二周测试；第三周重点复验迁移后变量与 Compose 的配合。

### M2 · C：`analyze.sh`

- `./analyze.sh [--log PATH] [--top N] [--out DIR] [--help]`；`--out` 表示输出目录。
- 默认分析 `data/logs/access.log` 到 `out/`；真实日志按以下方式独立分析：

```bash
./analyze.sh --log data/logs/nginx_access.log --top 10 --out out/real
```

- 输出分别为相应目录的 `summary.csv` 和 `report.md`；支持标准 Combined 与末尾可选的 `rt=数字` 字段。拒绝无法识别的行并在报告中说明无效记录数，不将其计入六类有效请求指标。
- `--help` 退出 0；非法参数/参数缺值退出 2；输入文件不存在、不可读、处理失败均返回非零并说明原因。
- 必须能在 cron 的精简环境下运行，并且重复分析不造成重复追加或破坏另一组报告。

### M3/M4 · D：Dockerfile、`compose.yml` 与看板

- 服务固定 `web`，容器名 `logops-web`；`/health` HTTP 200；镜像大小小于 300 MB，非 root 启动。
- `docker compose config --quiet`、`docker compose up -d --build`、`docker compose ps` 以及重复启动需通过测试。
- 运行时挂载 `conf/`、`out/` 为只读，`data/logs/` 为读写；Docker 日志轮转 `max-size: 10m`、`max-file: 3`；重启策略 `unless-stopped`。
- 静态看板读取 `/data/summary.csv`（模拟）和 `/data/real/summary.csv`（真实），支持两种数据源切换；网页显示与 C 的 CSV / Markdown 统计一致。CSV 缺失、为空、结构不完整时需明确提示，不可静默把缺失数据伪装为准确数据。
- 不能新增联网安装步骤（如 `apk add`、`pip install`）作为离线构建的必需条件。基础镜像需预先准备；D 已提供 `nginx:1.27-alpine` 离线归档并由 A 成功独立构建。
- D 的第三周分支只提交 M4 和看板相关变更；不得复制替换 A 的 `deploy.sh` 或公共文件，不能重新引入旧 Flask/Python 文件和生成产物。

### M5 · B：`check.sh` 与 cron

- `./check.sh`：使用 `.env` 中的 `DISK_THRESHOLD` / `MEM_THRESHOLD` 检查磁盘与内存；检查 Compose `web` 是否运行；通过 **宿主机 `WEB_PORT`** 请求 `http://127.0.0.1:${WEB_PORT}/health` 并验证 HTTP 200。容器内部健康检查才使用 `WEB_INTERNAL_PORT`。
- 任何关键巡检异常（包括服务停止）退出 1，所有检查正常退出 0；`--help` 退出 0，错误参数退出 2。非交互可运行，不向正常巡检写 `alert.log`。
- `out/alert.log` 每条记录包含完整日期时间、检查项、实际值/状态、阈值或预期、原因；文件不得通过 HTTP 对外提供。
- cron 运行计划：每日一次 `analyze.sh`、每 5 分钟一次 `check.sh`。脚本路径使用绝对路径，stdout/stderr 分别追加 `out/cron-analyze.log` 和 `out/cron-check.log`；保留非 LogOps 原有 crontab 内容。
- cron 安装应幂等、可更新且可安全卸载 **仅由 LogOps 添加** 的条目；支持在测试环境实际触发并留下证据，不静默覆盖整个 crontab。
- B/C/D 通过一次协调的服务停止与恢复测试验证异常告警，不互相重复停容器。

### A · 组长：`deploy.sh`

- `./deploy.sh --help` 返回 0；非法参数返回 2；前置环境和运行失败返回非零并明确说明。
- 正式流程：检查 Docker daemon 与 Compose、校验 `.env` 和必要目录 → 校验 Compose 配置 → 使用已准备的本地镜像构建 → 启动 `web` → 有界等待 `healthy` → 运行默认模拟日志分析并确认报告成功 → 输出 `http://localhost:${WEB_PORT}`。
- 未初始化时明确提示先运行 `./init.sh`；不可随意覆盖 `.env`。健康等待须有超时及失败诊断。
- 失败时仅回滚本次新建/改变且允许回滚的资源；不得删除用户数据、现有正常服务或执行 `docker compose down -v`。
- `deploy.sh` 仅由 A 维护和提交，D 的第三周 PR 不得引入同名文件。

## 5. `summary.csv` 数据契约（冻结）

严格使用 UTF-8 三列长表：`metric,dimension,value`。值为非负整数；维度含逗号或双引号时按照 CSV 规则正确引号转义。模拟与真实日志使用完全相同的字段、口径。

| `metric` | `dimension` | `value` |
| --- | --- | --- |
| `total_requests` | `all` | 有效请求总数 |
| `unique_ips` | `all` | 不同源 IP 数量 |
| `top_url` | URL（含原有查询字符串） | URL 请求次数，最多 `TOP_N` 行 |
| `status_code` | HTTP 状态码，如 `200` | 该状态码次数 |
| `error_5xx` | 5xx 状态码，如 `500` | 对应 5xx 次数 |
| `hourly` | `00`–`23`，固定 24 行 | **北京时间 UTC+8** 全部日期按小时段聚合的请求次数 |

报告 `report.md` 除以上汇总外，还应有按 `YYYY-MM-DD HH:00` 分组的时间序列、5xx 详细记录、无效记录口径。C 的 V1.1 已在第二周补齐这些功能。

**统计恒等式**：

1. `sum(status_code.value) == total_requests`。
2. `sum(hourly.value) == total_requests`。
3. `sum(error_5xx.value) == sum(status_code.value for 500–599)`。
4. `unique_ips <= total_requests`；各 `top_url` 次数不大于 `total_requests`。
5. 有效记录与无效记录统计口径明确；模拟与真实两组文件不可相互覆盖。

## 6. 第三周联调及验收责任

| 顺序 | 负责人 | 最小必要证据 |
| --- | --- | --- |
| 1 | A | 公共模板和本文档独立 PR 合并，B 获得冻结的八项变量 |
| 2 | A + B | `init.sh` 干净引入主分支；新旧 `.env` 迁移、模拟日志与已有数据保护 |
| 3 | D | Compose 基于主分支启动 `healthy`；非 root；端口一致；只读挂载与日志持久化 |
| 4 | C + D | 真实日志分析产生 `out/real/`；两种看板数据源与 CSV 一致；告警/报告不能经 HTTP 泄漏 |
| 5 | B + D | 一次服务停机、`check.sh` exit 1、写告警、恢复后 exit 0 |
| 6 | B + C | cron 自动执行分析和巡检，检查运行日志和报告更新 |
| 7 | A | `deploy.sh` 端到端成功、失败回滚及最终演示；按任务书统一总验收 |

第二周已经通过的 C 10 万行手工核验、CSV 特殊字符、日期小时和构造 `rt` 测试，及 D 的原版镜像离线构建、体积、UID1000、首页、健康检查和独立日志写入测试，第三周不要求无意义重复；重点验证模块间实际连接。

## 7. Git 与安全边界

- B、C、D 从最新 `main` 建功能分支，通过 PR 审核；公共 `.env.example`、本接口文档和 `deploy.sh` 由 A 维护。
- B 的旧 `feature/init` 和 D 的旧历史分支存在与 `main` 无关的差异，**禁止未经文件范围核查直接整体合并**；应选择性提取目标文件并确认无冲突。
- 不提交 `.env`、密码、`data/logs/*.log`、`out/*.csv`、`out/*.md`、`out/*.log`、镜像归档或其他运行产物；保留 `data/logs/.gitkeep` 和 `out/.gitkeep`。
- 不借助在线 API/CDN 运行，构建所需基础镜像应离线可用；全部核心自动化使用 Bash 与 Linux 基本命令及 Docker/Compose。
- 禁止用 `chmod 777`、无条件递归 `chown`、无边界删除、覆盖 crontab 等方式掩盖权限或集成问题。

> **维护规则**：A 修改公共接口时记录版本并提前通知 B/C/D；各成员只在职责对应文件内改动。任何“已完成”状态都应由脚本输出、截图或代码审核支撑。
