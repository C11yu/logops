# LogOps

LogOps 是《Unix 与 Linux 系统》课程设计项目。它用 Bash 和 AWK 分析 Nginx 访问日志，生成 CSV 汇总表和 Markdown 报告，并通过 Docker 中的 Nginx 提供 Web 看板。

第一次使用时，按第 1 节操作即可打开看板。第 2 节介绍如何从模拟数据切换到真实访问记录。其余章节按需查阅。

[1 快速开始](#1-快速开始) · [2 日志分析](#2-日志分析) · [3 配置管理](#3-配置管理) · [4 系统巡检](#4-系统巡检) · [5 定时任务](#5-定时任务) · [6 日志轮转与报告归档](#6-日志轮转与报告归档) · [7 服务管理](#7-服务管理) · [8 测试与排查](#8-测试与排查) · [9 项目结构与分工](#9-项目结构与分工)

## 1 快速开始

### 1.1 检查运行环境

请在 Linux 的 Bash 终端中使用有 Docker 权限的普通用户。项目使用 Docker Compose v2。Cron 和 GNU Make 仅在使用相应功能时需要。

```bash
id -u
command -v git bash awk sed grep curl docker
docker compose version
docker info --format '{{.ServerVersion}}'
```

用户 ID 应为非零值。第二条命令应列出各工具的路径。最后一条能输出版本号，说明当前用户可以连接 Docker 服务。

### 1.2 获取项目并初始化

```bash
git clone https://github.com/C11yu/logops.git
cd logops
./init.sh
```

后续命令均在项目根目录执行。首次初始化会生成 `.env`，创建运行目录，并在模拟日志缺失或为空时生成 10 万条记录。

```bash
stat -c '%a %n' .env
wc -l data/logs/access.log
```

全新环境下应看到 `600 .env` 和 `100000 data/logs/access.log`。再次初始化会保留已有的有效配置和非空日志。

### 1.3 准备镜像和端口

部署脚本从本地读取 Nginx 基础镜像。先查看本机是否已有该镜像，以及默认端口是否空闲。

```bash
docker images nginx:1.27-alpine
ss -ltn 'sport = :8080'
```

如果镜像列表中没有 `nginx:1.27-alpine`，执行以下命令下载。

```bash
docker pull nginx:1.27-alpine
```

如果端口检查出现 `LISTEN`，请先按 [3.2](#32-修改访问端口) 更换宿主机端口，再继续部署。只有表头时可直接继续。

### 1.4 启动服务

```bash
./deploy.sh
```

首次部署会构建镜像、启动容器并等待健康检查通过。脚本随后从宿主机访问 `/health`，分析模拟日志，最后输出看板地址和报告路径。

### 1.5 打开看板并检查服务

在部署机器的浏览器中打开 [http://localhost:8080/](http://localhost:8080/)。如果修改过端口，请使用部署脚本输出的地址。

```bash
docker compose ps
curl -sS -o /dev/null -w 'HTTP %{http_code}\n' "http://127.0.0.1:$(sed -n 's/^WEB_PORT=//p' .env)/health"
```

正常情况下，`web` 服务显示 `healthy`，健康接口返回 `HTTP 200`。首次部署只生成模拟日志报告，真实数据的生成方法见第 2.2 节。

## 2 日志分析

### 2.1 查看模拟日志报告

部署完成后，可以直接查看汇总表和报告开头。

```bash
head -n 15 out/summary.csv
head -n 20 out/report.md
```

CSV 的表头为 `metric,dimension,value`。报告统计有效请求总数、独立 IP 数、热门 URL、HTTP 状态码分布、5xx 错误和每小时请求量。时间按北京时间（UTC+8）汇总，5xx 请求明细见 Markdown 报告。

要重新统计并列出访问量最高的 10 个 URL，执行以下命令。

```bash
./analyze.sh --log data/logs/access.log --top 10 --out out
```

### 2.2 生成真实访问报告

访问看板首页会产生 Nginx 访问记录。也可以直接在终端请求首页，再分析日志。

```bash
curl -fsS -o /dev/null "http://127.0.0.1:$(sed -n 's/^WEB_PORT=//p' .env)/"
tail -n 3 data/logs/nginx_access.log
./analyze.sh --log data/logs/nginx_access.log --out out/real
head -n 10 out/real/summary.csv
```

在看板的数据源菜单中选择 **真实日志 nginx_access.log**，点击刷新。看板读取上次分析生成的 CSV。后续访问要等下一次手动分析或定时分析后才会计入统计。

| 数据源 | 输入日志 | 汇总表 | 报告 |
| --- | --- | --- | --- |
| 模拟日志 | `data/logs/access.log` | `out/summary.csv` | `out/report.md` |
| 真实日志 | `data/logs/nginx_access.log` | `out/real/summary.csv` | `out/real/report.md` |

### 2.3 调整统计范围

`--log` 指定 Nginx Combined 格式的输入文件，`--top` 指定热门 URL 数量，`--out` 指定输出目录。下面的示例将前 5 个热门 URL 的统计结果单独保存，不覆盖看板数据。

```bash
./analyze.sh --log data/logs/access.log --top 5 --out out/top5
grep '^top_url,' out/top5/summary.csv
```

## 3 配置管理

### 3.1 查看当前配置

`.env` 由 [配置模板](.env.example) 生成。下面的命令只显示端口、统计参数、巡检阈值和运行身份，避免打印密码。

```bash
grep -E '^(WEB_PORT|WEB_INTERNAL_PORT|TOP_N|DISK_THRESHOLD|MEM_THRESHOLD|HOST_UID|HOST_GID)=' .env
```

| 变量 | 默认值 | 用途 |
| --- | --- | --- |
| `WEB_PORT` | 8080 | 浏览器访问的宿主机端口 |
| `WEB_INTERNAL_PORT` | 8080 | Nginx 在容器内监听的端口 |
| `TOP_N` | 10 | 热门 URL 数量，单次分析可用 `--top` 覆盖 |
| `DISK_THRESHOLD` | 80 | 磁盘使用率告警阈值（%） |
| `MEM_THRESHOLD` | 90 | 内存使用率告警阈值（%） |
| `HOST_UID`、`HOST_GID` | 当前用户和组的 ID | 容器运行身份，两个值均须非零 |
| `APP_PASSWORD` | 初始化时随机生成 | 预留字段，当前静态看板不使用该密码登录 |

### 3.2 修改访问端口

仅在需要换端口时执行。以下示例将宿主机端口改为 `18082`，容器内部端口保持不变。先确认新端口没有监听进程。

```bash
ss -ltn 'sport = :18082'
```

如果已经部署过，先确认当前目录属于本次部署，再按第 7.3 节移除原容器。首次部署可以直接修改。

```bash
sed -i 's/^WEB_PORT=.*/WEB_PORT=18082/' .env
grep '^WEB_PORT=' .env
docker compose config --quiet
```

配置检查成功时通常没有输出。回到第 1.4 节部署，随后打开 [http://localhost:18082/](http://localhost:18082/)。

## 4 系统巡检

### 4.1 检查资源和服务状态

```bash
./check.sh --verbose
echo "$?"
```

详细模式显示磁盘和内存使用率、告警阈值、容器状态以及健康接口响应。紧接着执行的 `echo "$?"` 显示巡检退出码。

| 退出码 | 含义 |
| --- | --- |
| 0 | 巡检正常 |
| 1 | 资源超限或服务异常 |
| 2 | 参数、配置或依赖有误 |

### 4.2 查看告警记录

```bash
if [ -f out/alert.log ]; then tail -n 10 out/alert.log; else echo '暂无告警文件'; fi
```

巡检发现异常时，会将告警追加到 `out/alert.log`。服务恢复后，历史告警仍会保留。可再次运行 `./check.sh` 确认当前状态。

## 5 定时任务

### 5.1 安装并核对任务

需要自动巡检和归档时，确认宿主机的 Cron 服务已启动，再执行以下命令。

```bash
./install_cron.sh
crontab -l | sed -n '/# >>> LogOps cron begin/,/# <<< LogOps cron end/p'
```

两个标记之间应有 3 条任务。调度时间以宿主机为准。

| 执行时间 | 任务 | 运行日志 |
| --- | --- | --- |
| 每 5 分钟 | 系统巡检 | `out/cron-check.log` |
| 每日 00:00 | 分析两种日志，成功后归档报告 | `out/cron-analyze.log` |
| 每日 00:00 | 清理过期业务日志 | `out/cron-rotate-biz.log` |

### 5.2 查看执行记录

等任务至少运行一次后，检查对应的日志。刚安装时可能还没有日志文件。

```bash
find out -maxdepth 1 -name 'cron-*.log' -print -exec tail -n 5 {} \;
```

### 5.3 卸载定时任务

任务使用绝对路径。停用项目或移动目录前，先卸载本次安装的 LogOps 任务。

```bash
./uninstall_cron.sh
crontab -l
```

确认 LogOps 标记及其中的任务已移除，其他任务仍然保留。移动项目后，如需继续使用定时任务，请在新目录重新安装。

## 6 日志轮转与报告归档

### 6.1 查看容器日志配置

在 Web 服务运行时查看 Docker 的日志驱动和轮转参数。

```bash
docker inspect -f '{{json .HostConfig.LogConfig}}' "$(docker compose ps -q web)"
```

默认使用 `json-file`，单个文件上限为 `10m`，最多保留 3 个文件。这一限制适用于容器标准输出和标准错误日志。

### 6.2 预览并清理过期业务日志

```bash
./rotate_biz_logs.sh --dry-run
```

脚本只检查 `data/logs/` 顶层的 `.log` 文件，跳过 `access.log`、`nginx_access.log` 和 `error.log`。修改时间不晚于 7 天前零点的其他日志会列入清理范围。

**确认预览列表后**，再执行以下命令删除过期文件。

```bash
./rotate_biz_logs.sh
```

### 6.3 归档两套报告

先完成第 2 节的两种日志分析。归档脚本要求两份 CSV 和两份 Markdown 报告均可读。

```bash
./rotate_reports.sh
find out/history -type f | sort | tail -n 12
```

每次归档都在当天的日期目录下创建独立批次。脚本保留今天和此前 6 天的归档，清理更早的历史批次。

## 7 服务管理

### 7.1 使用 Makefile

安装 GNU Make 并完成初始化后，可按需选择以下命令。已运行 `./deploy.sh` 的用户无需再执行 `make up`。

```bash
make build    # 构建 Web 镜像
make up       # 执行一键部署
make check    # 运行常规巡检
make report   # 更新模拟日志报告
```

### 7.2 暂停和恢复看板

需要临时停服时，先核对容器所属目录。以下两条命令应输出同一路径。如果不一致，请回到创建该容器的项目目录操作。

```bash
pwd -P
docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' logops-web
```

暂停服务会保留容器。若已安装定时巡检，停服期间可能产生告警。

```bash
docker compose stop web
```

需要恢复时，启动原容器。状态从 `starting` 变为 `healthy` 后即可访问看板。

```bash
docker compose start web
docker compose ps
```

### 7.3 停止并移除容器

仅在停用项目或需要重新创建容器时执行。先按第 7.2 节核对目录。若要停用定时任务，按第 5.3 节卸载。

```bash
docker compose down
```

日志和报告留在宿主机的 `data/logs/` 和 `out/` 中。需要重新部署时，运行 `./deploy.sh`。

## 8 测试与排查

### 8.1 运行部署模拟测试

```bash
./test_deploy.sh
```

测试脚本模拟 Docker 命令和 HTTP 响应，覆盖参数校验、首次与重复部署、构建与启动失败、回滚、容器保护及报告有效性等 17 个场景。全部通过时，末行显示 `ALL MOCK TESTS PASSED`。

### 8.2 排查服务启动失败

```bash
docker compose config --quiet
docker compose ps -a
docker compose logs --tail 30 web
```

| 现象 | 处理方法 |
| --- | --- |
| 提示缺少基础镜像 | 按第 1.3 节下载镜像 |
| 端口已被占用 | 按第 3.2 节修改 `WEB_PORT` |
| 已有容器属于其他目录 | 按第 7.2 节核对路径，不要直接删除同名容器 |
| 看板没有真实数据 | 按第 2.2 节产生访问记录并重新分析 |

## 9 项目结构与分工

### 9.1 查看模块和技术文档

```bash
ls -1 *.sh Dockerfile compose.yml Makefile
ls -1 docs/ templates/ web/
```

| 模块 | 主要文件 | 职责 |
| --- | --- | --- |
| M1 | `init.sh`、`generate_logs.sh` | 初始化配置和模拟日志 |
| M2 | `analyze.sh` | 解析日志、生成报告 |
| M3 | `Dockerfile`、`entrypoint.sh` | 多阶段构建、非 root 运行、容器健康检查 |
| M4 | `compose.yml`、`templates/`、`web/` | 编排服务、挂载目录、托管看板 |
| M5 | `deploy.sh`、`check.sh`、Cron 管理脚本 | 部署、巡检、告警和定时任务 |

[公共接口约定](docs/interface-contract.md) · [Docker 设计方案](docs/docker-plan.md)

### 9.2 查看协作记录与小组分工

```bash
git shortlog -sn HEAD
git log --oneline -10
```

以下分工包括代码开发、集成验收和课程材料整理。

| 姓名 | 学号 | 角色 | 负责模块 |
| --- | --- | --- | --- |
| 彭晨怡 | 202421090441 | 组长 / 项目集成 | M5 一键部署、自动化测试、Makefile、Git 管理、接口协调、整体联调、工程文档编写、课程设计报告撰写与统稿、答辩 PPT 制作及课堂汇报 |
| 张雅妮 | 202421090425 | 环境初始化与系统运维 | M1 环境初始化、M5 自动巡检、异常告警、Cron 管理及业务日志清理 |
| 李雅楠 | 202421090035 | 日志分析与数据处理 | M2 模拟日志生成、日志解析、指标统计、报告生成及报告归档 |
| 陈函玉 | 202421090453 | Docker 与 Web 开发 | M3 镜像构建、M4 Compose 编排、Nginx 配置、健康检查及 Web 看板 |
