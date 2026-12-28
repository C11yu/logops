# LogOps

LogOps 用 Bash 和 AWK 分析 Nginx 访问日志，生成 CSV 汇总表和 Markdown 报告。通过 Docker 启动看板后，可以在浏览器中切换模拟数据和真实访问数据。

## 快速开始

请在 Linux 下使用有 Docker 权限的普通用户，并确认 Docker 服务已启动。需要 Git、Bash、AWK、curl、sed、grep、Docker 和 Docker Compose v2。使用定时任务或 Makefile 时，另需 Cron 或 GNU Make。

```bash
git clone https://github.com/C11yu/logops.git
cd logops
./init.sh
```

首次初始化会创建 `.env`，并在模拟日志缺失或为空时生成 10 万条记录。再次运行会保留已有的有效配置和非空日志。

默认使用宿主机的 **8080** 端口。如果端口已被占用，在部署前将 `.env` 中的 `WEB_PORT` 改为其他空闲端口，例如 `18082`。

部署脚本从本地读取基础镜像。已安装 `nginx:1.27-alpine` 时，直接运行 `./deploy.sh`。

```bash
docker pull nginx:1.27-alpine
./deploy.sh
```

部署成功后，打开 [Web 看板](http://localhost:8080/) 查看模拟日志的统计结果。若修改了端口，以脚本输出的地址为准。

```bash
docker compose ps     # 查看容器状态，正常时显示 healthy
./check.sh --verbose  # 查看资源使用率和服务状态
```

部署脚本默认只分析模拟日志。首次打开看板后，Nginx 会记录本次访问。按下一节的第一条命令生成真实日志报告，即可在看板中查看。

## 日志分析

在项目根目录执行以下命令，按需选择数据源。

```bash
# 真实访问日志
./analyze.sh --log data/logs/nginx_access.log --out out/real

# 模拟日志，列出访问量最高的 10 个 URL
./analyze.sh --log data/logs/access.log --top 10 --out out
```

分析完成后，在看板中选择对应的数据源并刷新。刷新只会重新读取统计结果。要纳入新的访问记录，需要再次分析日志，或等待定时任务运行。

| 数据源 | CSV 汇总表 | Markdown 报告 |
| --- | --- | --- |
| 模拟日志 | `out/summary.csv` | `out/report.md` |
| 真实访问日志 | `out/real/summary.csv` | `out/real/report.md` |

脚本读取 Nginx Combined 格式的日志，统计有效请求总数、独立 IP 数、热门 URL、HTTP 状态码分布、5xx 错误和每小时请求量。时间统一换算成北京时间（UTC+8）。需要排查 5xx 错误时，可在 Markdown 报告中查看请求明细。

## 配置

初始化脚本根据 [配置模板](.env.example) 生成 `.env`，文件权限为 `600`。默认配置可直接使用，请勿将 `.env` 提交到仓库。

<details>
<summary>查看环境变量及默认值</summary>

| 变量 | 默认值 | 用途 |
| --- | --- | --- |
| `WEB_PORT` | 8080 | 浏览器访问的宿主机端口 |
| `WEB_INTERNAL_PORT` | 8080 | 容器内 Nginx 监听端口 |
| `TOP_N` | 10 | 热门 URL 的显示数量，可用 `--top` 覆盖 |
| `DISK_THRESHOLD` | 80 | 磁盘使用率告警阈值（%） |
| `MEM_THRESHOLD` | 90 | 内存使用率告警阈值（%） |
| `HOST_UID`、`HOST_GID` | 当前用户和组的 ID | 容器运行身份，两个值均须非零 |
| `APP_PASSWORD` | 初始化时随机生成 | 预留配置项，不用于看板登录 |

</details>

## 巡检与维护

### 手动巡检

```bash
./check.sh            # 常规巡检
./check.sh --verbose  # 同时显示实际值、阈值和判断结果
```

脚本检查磁盘和内存使用率、Web 容器状态以及 [健康接口](http://localhost:8080/health) 的响应。发现异常时，脚本将告警追加到 `out/alert.log`。

| 退出码 | 含义 |
| --- | --- |
| 0 | 巡检正常 |
| 1 | 资源超限或服务异常 |
| 2 | 参数、配置或依赖有误 |

### 定时任务

需要自动巡检和归档时，先确认宿主机的 Cron 服务正在运行，再安装任务。

```bash
./install_cron.sh
crontab -l
```

| 执行时间（宿主机时间） | 任务 | 运行日志 |
| --- | --- | --- |
| 每 5 分钟 | 检查资源和服务状态 | `out/cron-check.log` |
| 每日 00:00 | 分析两种日志，成功后归档报告 | `out/cron-analyze.log` |
| 每日 00:00 | 清理过期业务日志 | `out/cron-rotate-biz.log` |

任务中使用项目的绝对路径。移动目录前先运行 `./uninstall_cron.sh`，再到新目录重新安装。卸载脚本保留当前用户的其他定时任务。

### 日志清理与报告归档

| 对象 | 保留规则 |
| --- | --- |
| Docker 容器日志 | 按大小轮转，每个文件最多 10 MB，最多保留 3 个文件 |
| 业务日志 | 仅清理 `data/logs/` 顶层修改时间不晚于 7 天前零点的 `.log` 文件，跳过 `access.log`、`nginx_access.log` 和 `error.log` |
| 历史报告 | 按日期和批次保存到 `out/history/`，保留当天及此前 6 天的归档 |

手动清理前可以先预览待删除的文件。

```bash
./rotate_biz_logs.sh --dry-run
```

确认列表后，运行 `./rotate_biz_logs.sh` 执行清理。手动归档使用 `./rotate_reports.sh`，两种数据源的 CSV 和 Markdown 文件都要齐全。

### 停止服务

如果已安装定时任务且准备停用项目，先运行 `./uninstall_cron.sh`，避免停服后继续触发告警。

```bash
docker compose down
```

请在原部署目录中执行。容器移除后，日志和报告仍保存在宿主机的 `data/logs/` 和 `out/`。再次启动时运行 `./deploy.sh`。

## Makefile 与部署测试

完成初始化后，也可以使用以下命令。

| 命令 | 用途 |
| --- | --- |
| `make build` | 构建 Web 镜像 |
| `make up` | 执行一键部署 |
| `make check` | 运行常规巡检 |
| `make report` | 更新模拟日志报告 |

以下命令运行 17 项部署模拟测试。

```bash
./test_deploy.sh
```

测试脚本模拟 Docker 命令和 HTTP 响应，检查参数校验、容器复用、构建与启动、失败回滚及报告有效性。实际服务状态可用 `./check.sh --verbose` 核对。

## 模块与文档

| 模块 | 主要文件 | 职责 |
| --- | --- | --- |
| M1 | `init.sh`、`generate_logs.sh` | 初始化配置和模拟日志 |
| M2 | `analyze.sh` | 解析日志、生成报告 |
| M3 | `Dockerfile`、`entrypoint.sh` | 多阶段构建、非 root 运行、容器健康检查 |
| M4 | `compose.yml`、`templates/`、`web/` | 编排服务、挂载目录、托管看板 |
| M5 | `deploy.sh`、`check.sh`、Cron 管理脚本 | 部署、巡检、告警和定时任务 |

[公共接口约定](docs/interface-contract.md) · [Docker 设计方案](docs/docker-plan.md)

## 小组分工

| 姓名 | 学号 | 角色 | 负责模块 |
| --- | --- | --- | --- |
| 彭晨怡 | 202421090441 | 组长 / 项目集成 | M5 一键部署、自动化测试、Makefile、Git 管理、接口协调、整体联调、工程文档编写、课程设计报告撰写与统稿、答辩 PPT 制作及课堂汇报 |
| 张雅妮 | 202421090425 | 环境初始化与系统运维 | M1 环境初始化、M5 自动巡检、异常告警、Cron 管理及业务日志清理 |
| 李雅楠 | 202421090035 | 日志分析与数据处理 | M2 模拟日志生成、日志解析、指标统计、报告生成及报告归档 |
| 陈函玉 | 202421090453 | Docker 与 Web 开发 | M3 镜像构建、M4 Compose 编排、Nginx 配置、健康检查及 Web 看板 |
