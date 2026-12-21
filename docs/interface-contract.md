# LogOps 模块接口规范

| 文档属性 | 内容 |
|---|---|
| 适用项目 | LogOps：基于 Shell 与 Docker 的日志分析服务 |
| 项目仓库 | `C11yu/logops` |

本文档定义 LogOps 各模块的公共配置、命令接口、数据格式及运行约定，为系统集成、功能维护与后续扩展提供统一依据。

## 1. 系统架构与模块关系

系统采用 Shell 实现环境初始化、日志分析、服务部署及自动化运维，通过 Docker Compose 管理 Nginx 容器，并利用静态 Web 看板展示统计结果。

| 模块 | 功能 | 实现文件 |
|---|---|---|
| M1 | 环境初始化 | `init.sh` |
| M2 | 日志生成与统计分析 | `generate_logs.sh`、`analyze.sh` |
| M3 | Docker 镜像构建 | `Dockerfile`、`entrypoint.sh` |
| M4 | 容器编排与数据展示 | `compose.yml`、`templates/`、`web/` |
| M5 | 一键部署与自动巡检 | `deploy.sh`、`check.sh`、Cron 管理脚本 |
| 扩展功能 | 日志清理与报告归档 | `rotate_biz_logs.sh`、`rotate_reports.sh` |
| 工程自动化 | 快捷操作与部署测试 | `Makefile`、`test_deploy.sh` |

```mermaid
flowchart TD
    A[环境初始化] --> B[公共环境配置]
    A --> C[模拟日志生成]
    B --> D[一键部署]
    D --> E[Docker 镜像与 Compose 编排]
    E --> F[Nginx 服务]
    F --> G[真实访问日志]
    C --> H[日志分析]
    G --> H
    H --> I[CSV 与 Markdown 报告]
    I --> J[Web 看板]
    F --> K[系统巡检]
    K --> L[异常告警]
    M[Cron] --> K
    M --> H
    M --> N[业务日志清理]
    I --> O[报告归档]
```

## 2. 公共配置与文件接口

### 2.1 环境变量

项目使用 `.env.example` 作为公共配置模板，由 `init.sh` 生成本地 `.env`。

| 变量 | 默认值 | 含义 |
|---|---|---|
| `WEB_PORT` | `8080` | 宿主机 Web 访问端口 |
| `WEB_INTERNAL_PORT` | `8080` | 容器内部监听端口 |
| `TOP_N` | `10` | 热门 URL 统计数量 |
| `DISK_THRESHOLD` | `80` | 磁盘使用率告警阈值（%） |
| `MEM_THRESHOLD` | `90` | 内存使用率告警阈值（%） |
| `APP_PASSWORD` | 自动生成 | 应用初始化配置字段 |
| `HOST_UID` | 当前用户 UID | 容器运行用户身份 |
| `HOST_GID` | 当前用户 GID | 容器运行用户组身份 |

端口取值范围为 1–65535，告警阈值取值范围为 1–100，`TOP_N`、`HOST_UID` 和 `HOST_GID` 使用正整数。

`.env` 文件权限为 `600`。重复初始化保留已有合法配置及非空模拟日志，并补充缺失的公共变量。

当前静态 Web 看板不使用 `APP_PASSWORD` 进行 HTTP 身份认证。

### 2.2 公共文件路径

所有项目相对路径均以项目根目录为基准。

| 路径 | 用途 |
|---|---|
| `conf/` | Nginx 外部配置片段 |
| `templates/` | Nginx 配置模板 |
| `data/logs/access.log` | 模拟访问日志 |
| `data/logs/nginx_access.log` | 真实访问日志 |
| `data/logs/error.log` | Nginx 错误日志 |
| `out/summary.csv`、`out/report.md` | 模拟日志分析结果 |
| `out/real/summary.csv`、`out/real/report.md` | 真实日志分析结果 |
| `out/alert.log` | 异常告警记录 |
| `out/cron-*.log` | 定时任务执行记录 |
| `out/rotate-biz-log.log` | 业务日志清理记录 |
| `out/history/` | 历史报告归档 |
| `web/` | Web 看板静态资源 |

模拟日志与真实日志独立存储、独立分析，并采用统一的统计指标与数据格式。

### 2.3 容器挂载

| 宿主机路径 | 容器路径 | 权限 |
|---|---|---|
| `./conf` | `/etc/nginx/conf.d` | 只读 |
| `./out` | `/usr/share/nginx/html/data` | 只读 |
| `./data/logs` | `/logs` | 读写 |

日志及统计报告通过宿主机目录持久化存储，容器重启或重建后仍可访问已有数据。

## 3. 核心模块接口

### 3.1 环境初始化与日志生成

```bash
./init.sh
./generate_logs.sh [--force]
```

`init.sh` 负责依赖检查、目录创建、环境配置初始化及模拟日志准备。

当模拟日志不存在或为空时，自动调用 `generate_logs.sh`，生成 100000 条符合 Nginx Combined 格式的访问日志，覆盖最近七天的模拟请求。

初始化支持幂等执行。日志生成脚本默认保留已有非空日志，通过 `--force` 参数支持重新生成。

### 3.2 日志分析

```bash
./analyze.sh [--log PATH] [--top N] [--out DIR]
```

| 参数 | 含义 | 默认值 |
|---|---|---|
| `--log` | 输入日志路径 | `data/logs/access.log` |
| `--top` | 热门 URL 统计数量 | `TOP_N` |
| `--out` | 报告输出目录 | `out/` |

`TOP_N` 的取值优先级为：

```text
命令行参数 > 系统环境变量 > .env 配置 > 默认值 10
```

分析脚本支持标准 Combined 日志及包含请求处理时间 `rt` 字段的真实访问日志。

通过 AWK 完成单次日志扫描、格式校验、时区转换和指标累计，基于同一份统计结果生成 `summary.csv` 和 `report.md`，实现统计口径统一。

### 3.3 Docker 与 Web 服务

| 配置项 | 规范 |
|---|---|
| 基础镜像 | `nginx:1.27-alpine` |
| 项目镜像 | `logops-web:1.27` |
| 构建方式 | 多阶段构建 |
| Compose 项目 | `logops` |
| 服务名称 | `web` |
| 容器名称 | `logops-web` |
| 运行身份 | `HOST_UID:HOST_GID` |
| 重启策略 | `unless-stopped` |
| 容器时区 | `Asia/Shanghai` |

镜像构建阶段完成静态资源、配置模板及端口占位符校验。运行阶段根据环境变量动态渲染 Nginx 配置，并以非 root 用户启动服务。

HTTP 接口如下。

| 路径 | 返回内容 |
|---|---|
| `/` | Web 数据看板 |
| `/health` | 服务健康状态，正常返回 HTTP 200 |
| `/data/summary.csv` | 模拟日志统计数据 |
| `/data/real/summary.csv` | 真实日志统计数据 |

Web 看板支持两种日志数据源切换。统计数据目录采用路径白名单控制，健康检查请求不计入业务访问日志。

详细容器化设计见 [Docker 容器化设计方案](docker-plan.md)。

### 3.4 系统巡检

```bash
./check.sh
./check.sh --verbose
```

默认模式仅输出异常信息，详细模式展示各巡检项的实际数值、配置阈值及判断结果。

| 巡检项目 | 数据来源 | 异常判定 |
|---|---|---|
| 磁盘使用率 | `df -P /` | 超过磁盘阈值 |
| 内存使用率 | `free -b` | 超过内存阈值 |
| 容器状态 | `docker compose ps` | 服务未处于 `running` 状态或查询失败 |
| HTTP 健康检查 | `curl` | 接口连接失败或返回码不为 200 |

内存使用率按照总内存与可用内存计算。各巡检项的异常信息追加至 `out/alert.log`，正常巡检保留历史告警记录。

### 3.5 一键部署

```bash
./deploy.sh
```

部署流程如下。

```mermaid
flowchart TD
    A[环境与配置校验] --> B[Compose 配置校验]
    B --> C[识别现有服务状态]
    C --> D[镜像构建或服务复用]
    D --> E[等待容器 healthy]
    E --> F[验证宿主机健康接口]
    F --> G[生成模拟日志报告]
    G --> H[报告有效性校验]
    H --> I[输出服务访问地址]
```

部署脚本根据现有容器状态选择执行方式。

| 服务状态 | 处理方式 |
|---|---|
| 不存在 | 构建镜像并创建服务 |
| 已运行且健康 | 复用服务并更新报告 |
| 已停止 | 启动现有容器 |
| 正在启动 | 等待健康检查通过 |
| 配置变化、服务异常或属于其他工作目录 | 终止部署并提示原因 |

通过容器所属工作目录与 Compose 配置摘要实现服务复用校验，通过报告更新时间、CSV 表头及必要统计字段验证分析结果。

部署失败时，根据本次操作移除新建容器或恢复原有停止状态，保留镜像与宿主机持久化数据。

### 3.6 退出码约定

| 脚本 | `0` | `1` | `2` |
|---|---|---|---|
| `init.sh` | 初始化成功 | 运行失败 | 参数错误 |
| `generate_logs.sh` | 生成或正常跳过 | 生成失败 | 参数错误 |
| `analyze.sh` | 分析成功 | 运行失败 | 参数错误 |
| `check.sh` | 巡检正常 | 巡检异常 | 参数、配置或依赖错误 |
| `deploy.sh` | 部署成功 | 部署失败 | 参数错误 |

上述脚本的 `--help` 参数正常执行时返回 `0`。

## 4. 数据契约

### 4.1 日志格式

模拟访问日志采用标准 Nginx Combined 格式：

```text
IP - user [time] "method URL protocol" status bytes "referer" "user-agent"
```

真实访问日志在此基础上增加请求处理时间字段：

```text
IP - user [time] "method URL protocol" status bytes "referer" "user-agent" rt=0.000
```

日志分析以有效请求记录为统计对象，无效记录单独计数。

### 4.2 CSV 统计接口

`summary.csv` 统一采用 UTF-8 编码和三列长表结构：

```csv
metric,dimension,value
```

| `metric` | `dimension` | `value` |
|---|---|---|
| `total_requests` | `all` | 有效请求总数 |
| `unique_ips` | `all` | 独立来源 IP 数量 |
| `top_url` | 原始请求 URL | 对应 URL 请求次数 |
| `status_code` | HTTP 状态码 | 对应状态码次数 |
| `error_5xx` | 5xx 状态码 | 对应服务器错误次数 |
| `hourly` | `00`–`23` | 对应小时的请求次数 |

统计结果遵循以下规则：

- URL 保留原始查询字符串，按照请求次数降序排列，同频时按照 URL 字符串排序。
- 热门 URL 最多输出 `TOP_N` 条记录。
- 时间统一转换至 UTC+8，小时统计固定输出 24 行。
- 不存在 5xx 错误时，CSV 不生成 `error_5xx` 数据行。
- CSV 特殊字符按照标准格式进行转义。

### 4.3 数据一致性

日志分析过程中执行以下统计一致性校验：

$$
\text{原始日志行数}=\text{有效请求数}+\text{无效记录数}
$$

$$
\sum \text{status\_code.value}=\text{total\_requests}
$$

$$
\sum \text{hourly.value}=\text{total\_requests}
$$

$$
\sum \text{error\_5xx.value}=\sum_{s=500}^{599}N_s
$$

其中，$N_s$ 为对应 HTTP 状态码的请求次数。

独立 IP 数量及热门 URL 请求次数之和均不超过有效请求总数。

Markdown 报告在六类核心指标的基础上提供日期小时趋势、无效记录统计及 5xx 错误明细。

## 5. 自动化运维接口

### 5.1 Cron 定时任务

```bash
./install_cron.sh
./uninstall_cron.sh
```

| Cron 表达式 | 执行内容 | 运行记录 |
|---|---|---|
| `*/5 * * * *` | 系统巡检 | `out/cron-check.log` |
| `0 0 * * *` | 模拟日志分析、真实日志分析及报告归档 | `out/cron-analyze.log` |
| `0 0 * * *` | 业务日志清理 | `out/cron-rotate-biz.log` |

每日分析任务按照模拟日志分析、真实日志分析、报告归档的顺序执行。

Cron 任务使用绝对路径及统一标记块进行管理，支持幂等安装、任务更新和独立卸载，保留当前用户其他定时任务。

### 5.2 业务日志清理与报告归档

| 功能 | 实现文件 | 管理策略 |
|---|---|---|
| 业务日志清理 | `rotate_biz_logs.sh` | 清理七天前自然日零点及以前的过期业务日志 |
| 报告归档 | `rotate_reports.sh` | 保留当天及此前六个自然日的历史报告 |
| 容器日志轮转 | `compose.yml` | `json-file` 驱动，单文件 `10m`，最多 3 个文件 |

业务日志清理限定在 `data/logs/` 顶层普通 `.log` 文件，保护当前模拟访问日志、真实访问日志、错误日志及子目录，并提供 `--dry-run` 预览模式。

报告归档同时保存模拟日志与真实日志的 CSV 和 Markdown 报告，采用独立时间目录支持同一天内多次归档。

```text
out/history/
└── YYYY-MM-DD/
    └── HH-MM-SS.XXXXXX/
        ├── summary.csv
        ├── report.md
        └── real/
            ├── summary.csv
            └── report.md
```

归档采用复制方式，当前统计报告继续提供给 Web 看板使用。

## 6. 工程自动化与维护规范

### 6.1 Makefile

| 命令 | 功能 |
|---|---|
| `make build` | 构建 Web 镜像 |
| `make up` | 执行一键部署 |
| `make check` | 执行系统巡检 |
| `make report` | 生成默认日志报告 |

### 6.2 自动化测试

```bash
./test_deploy.sh
```

部署测试脚本通过模拟外部命令验证部署控制流程，覆盖参数校验、首次部署、重复部署、配置变更、健康检查、报告校验及失败回滚等场景。

自动化测试与实际 Docker 集成测试共同构成部署模块的验证体系。

### 6.3 版本管理

项目以 GitHub `main` 分支作为正式交付基线，各模块通过独立分支及 Pull Request 完成开发、审核与集成。

源代码、公共配置模板及技术文档纳入版本控制。本地环境配置、访问日志、生成报告、运行记录及历史归档由 `.gitignore` 管理。

公共接口变更时，同步更新相关模块实现及技术文档。
