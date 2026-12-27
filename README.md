# LogOps：基于 Shell 与 Docker 的日志分析服务

LogOps 是《Unix 与 Linux 系统》课程设计项目，面向 Nginx 访问日志的统计分析、可视化展示及自动化运维场景，实现环境初始化、一键部署、日志分析、系统巡检、异常告警及定时报告归档。

项目采用 Bash、AWK、Docker、Docker Compose、Nginx 及 HTML、CSS、JavaScript 构建，在 Linux 宿主机执行日志处理与自动化运维，通过容器化 Web 服务提供统计结果展示。

## 1. 功能特性

### 1.1 核心功能

| 模块 | 功能 | 实现文件 |
| --- | --- | --- |
| M1 | 环境初始化、配置管理及模拟日志生成 | `init.sh`、`generate_logs.sh` |
| M2 | 日志解析、六类指标统计及报告生成 | `analyze.sh` |
| M3 | Docker 镜像构建、非 root 运行及健康检查 | `Dockerfile`、`entrypoint.sh` |
| M4 | Compose 服务编排、数据持久化及 Web 服务 | `compose.yml`、`templates/` |
| M5 | 一键部署、系统巡检、异常告警及定时任务管理 | `deploy.sh`、`check.sh`、Cron 管理脚本 |

### 1.2 扩展功能

- Docker 多阶段构建与构建期资源校验。
- 容器日志轮转及过期业务日志清理。
- 历史报告归档及七个自然日保留策略。
- Web 可视化看板，支持模拟日志与真实日志切换。
- Makefile 统一操作入口。
- 部署模块自动化测试。

## 2. 环境配置与部署

### 2.1 运行环境

课程参考环境：Ubuntu 22.04、Docker 24、Docker Compose v2。

项目已在 Ubuntu WSL2、Docker 29 系列及不同版本的 Compose 环境中完成集成验证。

主要依赖：

- Bash、AWK、curl、sed、grep 等 Linux 命令行工具。
- Docker、Docker Compose。
- Cron（定时任务管理）。
- GNU Make（可选）。

### 2.2 依赖与镜像准备

确认 Docker 服务已启动，当前用户具有 Docker 操作权限。

```bash
docker --version
docker compose version
docker info
```

准备基础镜像：

```bash
docker pull nginx:1.27-alpine
```

离线环境支持通过 `docker save` 和 `docker load` 完成基础镜像迁移。

### 2.3 环境变量说明

项目通过 `.env` 统一管理运行参数，由初始化脚本根据 `.env.example` 自动生成。

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `WEB_PORT` | 8080 | 宿主机 Web 服务访问端口 |
| `WEB_INTERNAL_PORT` | 8080 | 容器内部监听端口 |
| `TOP_N` | 10 | 热门 URL 统计数量 |
| `DISK_THRESHOLD` | 80 | 磁盘使用率告警阈值（%） |
| `MEM_THRESHOLD` | 90 | 内存使用率告警阈值（%） |
| `APP_PASSWORD` | 自动生成 | 应用初始化配置字段 |
| `HOST_UID` | 自动填充 | 容器运行用户 UID |
| `HOST_GID` | 自动填充 | 容器运行用户 GID |

默认配置可直接用于部署。如需调整端口、统计数量或告警阈值，可在初始化完成后、一键部署前修改 `.env`。

### 2.4 初始化与一键部署

```bash
git clone https://github.com/C11yu/logops.git && cd logops
./init.sh
./deploy.sh
```

初始化脚本完成环境配置及 100,000 条模拟 Nginx 访问日志的生成。

部署脚本执行环境检查、镜像构建、容器启动、健康验证及日志分析，输出服务访问地址与报告路径。

### 2.5 服务访问与停止

| 服务 | 默认访问地址 |
| --- | --- |
| Web 看板 | http://localhost:8080 |
| 健康检查 | http://localhost:8080/health |
| 模拟日志统计数据 | http://localhost:8080/data/summary.csv |
| 真实日志统计数据 | http://localhost:8080/data/real/summary.csv |

真实日志统计数据在完成实际 Nginx 访问日志分析后生成。

查看容器运行状态：

```bash
docker compose ps
```

停止服务：

```bash
docker compose down
```

## 3. 系统架构

系统由宿主机脚本层、数据层及容器化展示层组成。

```mermaid
flowchart TD
    INIT[init.sh 环境初始化] --> ENV[.env 环境配置]
    INIT --> SIM[模拟日志 access.log]

    ENV --> DEPLOY[deploy.sh 一键部署]
    DEPLOY --> COMPOSE[Docker Compose]
    COMPOSE --> WEB[Nginx Web 容器]
    WEB --> REAL[真实日志 nginx_access.log]

    DEPLOY --> ANALYZE[analyze.sh 日志分析]
    SIM --> ANALYZE
    REAL --> ANALYZE
    ANALYZE --> REPORT[CSV 与 Markdown 报告]
    REPORT --> WEB

    CRON[Cron 定时任务] --> CHECK[check.sh 系统巡检]
    CRON --> ANALYZE
    CRON --> CLEAN[业务日志清理]
    CRON --> ARCHIVE[历史报告归档]

    REPORT --> ARCHIVE
    CHECK --> ALERT[alert.log 异常告警]
    WEB --> BROWSER[浏览器 Web 看板]
```

宿主机负责日志生成、指标统计、报告输出及自动化运维。Nginx 容器负责静态资源托管、统计数据提供及真实访问日志记录。

系统使用 Docker Bind Mount 实现宿主机与容器的数据共享与持久化。

| 宿主机目录 | 容器目录 | 挂载权限 |
| --- | --- | --- |
| `conf/` | `/etc/nginx/conf.d` | 只读 |
| `out/` | `/usr/share/nginx/html/data` | 只读 |
| `data/logs/` | `/logs` | 读写 |

容器采用宿主机普通用户身份运行，Nginx 监听端口通过环境变量渲染配置。Web 服务使用静态资源托管方式，适用于本地及受控实验环境。

## 4. 项目结构

```text
logops/
├── .env.example
├── .dockerignore
├── .gitignore
├── README.md
├── Dockerfile
├── compose.yml
├── Makefile
├── init.sh                  # 环境初始化
├── generate_logs.sh         # 模拟日志生成
├── analyze.sh               # 日志分析与报告生成
├── deploy.sh                # 一键部署
├── test_deploy.sh           # 部署自动化测试
├── check.sh                 # 系统巡检与异常告警
├── install_cron.sh          # 定时任务安装
├── uninstall_cron.sh        # 定时任务卸载
├── rotate_biz_logs.sh       # 业务日志清理
├── rotate_reports.sh        # 报告归档
├── entrypoint.sh            # 容器启动与配置渲染
├── conf/                    # 外部配置
├── templates/               # Nginx 配置模板
├── web/                     # Web 看板静态资源
│   ├── index.html
│   ├── style.css
│   └── app.js
├── data/
│   └── logs/                # 日志存储
├── out/                     # 分析报告及运行结果
└── docs/                    # 项目设计文档
    ├── interface-contract.md
    └── docker-plan.md
```

`.env`、运行日志及自动生成的报告由本地运行环境管理，不纳入 Git 版本控制。

## 5. 功能与使用说明

### 5.1 环境初始化

```bash
./init.sh
```

初始化脚本完成依赖检查、运行目录创建、环境变量配置、随机密码生成、宿主机 UID/GID 填充及模拟日志生成。

`.env` 文件权限设置为 `600`。重复初始化时保留已有合法配置及非空模拟日志。

### 5.2 日志分析

系统支持 Nginx Combined 格式日志，通过 AWK 完成记录解析、有效性校验、时间转换及指标统计。

| 统计指标 | CSV 标识 |
| --- | --- |
| 有效总请求数 | `total_requests` |
| 独立 IP 数 | `unique_ips` |
| 请求量 Top N URL | `top_url` |
| HTTP 状态码分布 | `status_code` |
| 5xx 服务端错误统计 | `error_5xx` |
| 24 小时访问趋势 | `hourly` |

访问趋势统一按北京时间（UTC+8）汇总。

分析模拟日志：

```bash
./analyze.sh --log data/logs/access.log --top 10 --out out
```

分析结果：

```text
out/summary.csv
out/report.md
```

分析真实日志：

```bash
./analyze.sh --log data/logs/nginx_access.log --out out/real
```

分析结果：

```text
out/real/summary.csv
out/real/report.md
```

CSV 采用统一的 `metric,dimension,value` 格式。Markdown 报告包含统计指标、按日期和小时的访问趋势及 5xx 请求明细。

### 5.3 一键部署

```bash
./deploy.sh
```

部署流程：

```text
环境检查
    ↓
镜像构建
    ↓
容器启动
    ↓
健康状态验证
    ↓
日志分析
    ↓
输出服务与报告地址
```

重复部署时复用配置一致的健康容器并更新分析报告。部署失败时根据本次服务变更情况执行回滚。

### 5.4 Web 看板

Web 看板提供以下功能：

- 模拟日志与真实日志数据源切换。
- 六类核心指标可视化展示。
- 统计数据刷新。
- 统计结果一致性校验。

页面、样式及脚本均随 Docker 镜像分发，无外部 CDN 依赖。

### 5.5 系统巡检

执行正常巡检：

```bash
./check.sh
```

执行详细巡检：

```bash
./check.sh --verbose
```

| 巡检项目 | 正常条件 |
| --- | --- |
| 磁盘使用率 | 不超过配置阈值，默认 80% |
| 内存使用率 | 不超过配置阈值，默认 90% |
| Web 容器状态 | running |
| 健康接口响应 | HTTP 200 |

异常告警追加写入 `out/alert.log`，详细巡检模式输出各项检查的实际数值、阈值及判断结果。

| 退出码 | 含义 |
| --- | --- |
| 0 | 巡检正常 |
| 1 | 发现异常 |
| 2 | 参数、配置或依赖检查异常 |

### 5.6 Cron 定时任务

安装定时任务：

```bash
./install_cron.sh
```

查看定时任务：

```bash
crontab -l
```

| 执行周期 | 任务内容 | 执行日志 |
| --- | --- | --- |
| 每 5 分钟 | 系统巡检 | `out/cron-check.log` |
| 每日 00:00 | 模拟日志分析、真实日志分析及报告归档 | `out/cron-analyze.log` |
| 每日 00:00 | 过期业务日志清理 | `out/cron-rotate-biz.log` |

任务调度时间以宿主机 Cron 服务为准。

卸载定时任务：

```bash
./uninstall_cron.sh
```

Cron 管理脚本支持重复安装及独立卸载，并保留当前用户其他定时任务。

### 5.7 日志轮转

容器运行日志采用 Docker `json-file` 日志驱动，配置单个日志文件最大为 10 MB，最多保留 3 个文件。

业务日志清理采用七个自然日的截止时间，处理 `data/logs/` 顶层符合条件的历史 `.log` 文件，保留当前模拟日志、Nginx 访问日志及错误日志。

预览待清理日志：

```bash
./rotate_biz_logs.sh --dry-run
```

执行日志清理：

```bash
./rotate_biz_logs.sh
```

### 5.8 报告归档

完成模拟日志及真实日志分析后，执行：

```bash
./rotate_reports.sh
```

归档结构：

```text
out/history/
└── YYYY-MM-DD/
    └── HH-MM-SS.XXXXXX/
        ├── report.md
        ├── summary.csv
        └── real/
            ├── report.md
            └── summary.csv
```

每次归档按照日期及运行批次独立保存两套分析报告，保留最近七个自然日的历史记录。

### 5.9 Makefile

| 命令 | 功能 |
| --- | --- |
| `make build` | 构建 Web 镜像 |
| `make up` | 执行一键部署 |
| `make check` | 执行系统巡检 |
| `make report` | 生成模拟日志分析报告 |

首次使用前需完成环境初始化。

## 6. 功能验收

按照以下流程完成系统验收。

| 步骤 | 验收操作 | 验收内容 |
| --- | --- | --- |
| 1 | 查看 Git 提交记录及项目目录 | 仓库结构与交付文件完整性 |
| 2 | 连续执行两次 `./init.sh` | 环境初始化及幂等性 |
| 3 | 执行 `./analyze.sh` 并核对统计报告 | 日志分析及指标正确性 |
| 4 | 执行 `./deploy.sh` 并访问 Web 看板 | 一键部署与健康检查 |
| 5 | 停止 Web 容器并执行 `./check.sh` | 异常巡检与告警机制 |
| 6 | 查看容器挂载信息并重启容器 | 日志及报告持久化 |

部署模块自动化测试：

```bash
./test_deploy.sh
```

测试采用 Mock 方式覆盖正常部署、重复部署、构建异常、启动异常、故障回滚、配置校验及报告完整性等 17 项场景。

## 7. 技术文档

- [公共接口约定](docs/interface-contract.md)
- [Docker 设计方案](docs/docker-plan.md)

## 8. 小组分工

| 姓名 | 学号 | 角色 | 负责模块 |
| --- | --- | --- | --- |
| 彭晨怡 | 202421090441 | 组长 / 项目集成 | M5 一键部署、自动化测试、Makefile、Git 管理、接口协调、整体联调、工程文档编写、课程设计报告撰写与统稿、答辩 PPT 制作及课堂汇报 |
| 张雅妮 | 202421090425 | 环境初始化与系统运维 | M1 环境初始化、M5 自动巡检、异常告警、Cron 管理及业务日志清理 |
| 李雅楠 | 202421090035 | 日志分析与数据处理 | M2 模拟日志生成、日志解析、指标统计、报告生成及报告归档 |
| 陈函玉 | 202421090453 | Docker 与 Web 开发 | M3 镜像构建、M4 Compose 编排、Nginx 配置、健康检查及 Web 看板 |
