# LogOps Docker 容器化设计方案

| 文档属性 | 内容 |
|---|---|
| 适用项目 | LogOps：基于 Shell 与 Docker 的日志分析服务 |
| 项目仓库 | `C11yu/logops` |

本文档说明 LogOps 的镜像构建、容器编排、运行配置、数据持久化及 Web 服务设计，与 [模块接口规范](interface-contract.md) 共同构成项目技术文档。

## 1. 容器化架构

系统采用宿主机日志处理与容器化 Web 服务相结合的架构。日志生成、统计分析及自动化运维由宿主机 Shell 脚本完成，Nginx 容器负责静态看板托管、统计数据提供及真实访问日志记录。

```mermaid
flowchart LR
    subgraph HOST[Linux 宿主机]
        A[模拟访问日志]
        B[真实访问日志]
        C[Shell / AWK 日志分析]
        D[CSV 统计结果]
        E[Markdown 分析报告]
        F[部署与巡检脚本]

        A --> C
        B --> C
        C --> D
        C --> E
    end

    subgraph DOCKER[Docker 容器]
        G[Nginx]
        H[Web 静态看板]
        G --> H
    end

    D -->|只读挂载| G
    G -->|日志写入| B
    F -->|Compose 与健康检查| G
    I[浏览器] <-->|HTTP| G
```

单 Nginx 容器能够满足静态数据展示需求，减少额外服务依赖及跨容器通信开销。

主要服务配置如下：

| 配置项 | 配置值 |
|---|---|
| 基础镜像 | `nginx:1.27-alpine` |
| 项目镜像 | `logops-web:1.27` |
| Compose 项目 | `logops` |
| 服务名称 | `web` |
| 容器名称 | `logops-web` |
| 重启策略 | `unless-stopped` |
| 运行时区 | `Asia/Shanghai` |

## 2. Docker 镜像构建

### 2.1 多阶段构建

Dockerfile 采用多阶段构建，将构建期资源校验与运行期镜像组织分离。

```mermaid
flowchart LR
    A[nginx:1.27-alpine] --> B[Builder 阶段]
    subgraph BUILD[构建阶段]
        B --> C[复制静态资源与配置模板]
        C --> D[资源完整性及端口占位符检查]
        D --> E[统一文件权限]
    end
    E --> F[Final 阶段]
    A --> F
    subgraph RUN[运行阶段]
        F --> G[复制运行所需文件]
        G --> H[配置入口与健康检查]
        H --> I[logops-web:1.27]
    end
```

| 构建阶段 | 主要职责 |
|---|---|
| Builder | 静态资源、配置模板、入口脚本及端口占位符校验，统一文件权限 |
| Final | 复制运行所需资源，配置启动入口及容器健康检查 |

构建阶段检查 `web/index.html`、`web/style.css`、`web/app.js`、Nginx 配置模板及入口脚本是否存在，并确认站点配置包含有效的端口占位符。

最终镜像通过 `COPY --from=builder` 获取经过校验的运行资源，实现构建与运行职责分离。

### 2.2 镜像资源与权限

| 镜像路径 | 内容 |
|---|---|
| `/usr/share/nginx/html/` | Web 看板静态资源 |
| `/etc/nginx/templates/` | Nginx 配置模板 |
| `/usr/local/bin/entrypoint.sh` | 容器入口脚本 |
| `/tmp/nginx/conf/` | 运行期配置文件 |
| `/tmp/nginx/cache/` | Nginx 临时文件 |

静态资源及配置模板文件权限统一为 `644`，相关目录权限为 `755`，入口脚本权限为 `755`。

通过构建期权限规范，使镜像资源能够在非 root 运行环境下正常读取，降低宿主机文件权限差异对镜像构建和容器启动的影响。

### 2.3 离线构建

项目使用指定版本的 Alpine Nginx 基础镜像，配置渲染及健康检查依赖镜像自带的 `sed` 和 `wget`。

构建过程无额外软件包安装步骤，Web 看板不依赖外部 CDN 或远程 API。基础镜像提前准备后，可支持离线构建与部署。

`.dockerignore` 排除本地环境配置、日志、分析报告、Git 元数据及相关非运行资源，控制构建上下文范围。

## 3. 容器编排与运行配置

### 3.1 Docker Compose 编排

`compose.yml` 统一管理服务构建、运行身份、端口映射、数据挂载和容器日志策略。

核心配置如下：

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

    user: "${HOST_UID:-1000}:${HOST_GID:-1000}"

    ports:
      - "${WEB_PORT:-8080}:${WEB_INTERNAL_PORT:-8080}"

    volumes:
      - ./conf:/etc/nginx/conf.d:ro
      - ./out:/usr/share/nginx/html/data:ro
      - ./data/logs:/logs:rw

    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
```

环境变量由项目公共配置统一管理，容器健康检查定义在 Dockerfile 中。

### 3.2 非 root 运行

容器运行身份由 Compose 动态注入：

```yaml
user: "${HOST_UID:-1000}:${HOST_GID:-1000}"
```

`init.sh` 根据宿主机当前用户获取 UID 和 GID，并写入 `.env`。

Nginx 配置将 PID 文件、临时文件及动态配置集中存放在 `/tmp/nginx/`，真实访问日志与错误日志写入宿主机可写挂载目录。

该方案将容器运行身份与镜像构建分离，便于在不同宿主机环境下部署，同时避免以 root 身份运行业务服务。

### 3.3 动态端口配置

宿主机访问端口与容器内部监听端口分别由 `WEB_PORT` 和 `WEB_INTERNAL_PORT` 控制。

```mermaid
flowchart TD
    A[.env] --> B[WEB_PORT]
    A --> C[WEB_INTERNAL_PORT]

    B --> D[宿主机访问端口]
    C --> E[Compose 容器端口映射]
    C --> F[Nginx listen 配置]
    C --> G[Dockerfile HEALTHCHECK]

    E --> H[Nginx 服务]
    F --> H
    G --> H
```

容器启动时，`entrypoint.sh` 使用 `sed` 将配置模板中的端口占位符 `__WEB_INTERNAL_PORT__` 替换为实际端口。

渲染后的配置文件存放在 `/tmp/nginx/conf/`，保持镜像内原始模板及宿主机挂载配置不变。

Nginx 通过以下命令以前台进程方式运行：

```bash
nginx -c /tmp/nginx/conf/nginx.conf -g "daemon off;"
```

默认内部监听端口、Compose 端口映射及容器健康检查使用统一配置来源。

## 4. 数据持久化与日志管理

### 4.1 数据挂载

系统采用 Bind Mount 实现宿主机与容器的数据共享。

| 宿主机路径 | 容器路径 | 权限 | 用途 |
|---|---|---|---|
| `./conf` | `/etc/nginx/conf.d` | `ro` | 外部配置片段 |
| `./out` | `/usr/share/nginx/html/data` | `ro` | 日志统计结果 |
| `./data/logs` | `/logs` | `rw` | 真实访问日志与错误日志 |

配置与统计结果使用只读挂载，日志目录使用读写挂载。

Web 程序代码随镜像发布，业务数据存放在宿主机，实现程序与数据分离。容器停止、重启或重建后，宿主机日志及报告继续保留。

### 4.2 Nginx 日志设计

系统区分模拟访问日志、真实访问日志及错误日志。

| 日志文件 | 生成方式 | 用途 |
|---|---|---|
| `data/logs/access.log` | Shell 日志生成脚本 | 模拟日志分析 |
| `data/logs/nginx_access.log` | Nginx | 真实访问日志分析 |
| `data/logs/error.log` | Nginx | 服务异常记录 |

真实访问日志采用扩展 Combined 格式，在标准访问日志字段基础上增加请求处理时间：

```nginx
log_format main '$remote_addr - $remote_user [$time_local] "$request" '
                '$status $body_bytes_sent "$http_referer" "$http_user_agent" '
                'rt=$request_time';
```

模拟日志与真实日志使用独立文件存储，统一由 `analyze.sh` 处理。

健康检查接口关闭访问日志记录，避免周期性探测影响业务请求统计。

### 4.3 日志轮转与数据保留

项目针对不同数据对象采用相应的存储管理策略。

| 数据对象 | 管理方式 |
|---|---|
| Docker 容器运行日志 | `json-file` 日志驱动，单文件 `10m`，最多 3 个文件 |
| 过期业务日志 | `rotate_biz_logs.sh` 按自然日及文件修改时间清理 |
| 当前访问日志与错误日志 | 保留供系统运行与统计分析 |
| 历史分析报告 | `rotate_reports.sh` 按自然日归档，保留最近七个自然日 |

Docker 日志轮转由容器运行环境负责，业务日志清理与报告归档由宿主机 Cron 定时任务执行。

## 5. Nginx 服务与 Web 看板

### 5.1 HTTP 接口管理

Nginx 托管 Web 静态资源，并为看板提供两份结构统一的统计 CSV。

| HTTP 路径 | 用途 | 响应规则 |
|---|---|---|
| `/` | Web 看板 | 正常返回 200 |
| `/health` | 健康检查 | 返回 200 及 `ok` |
| `/data/summary.csv` | 模拟日志统计数据 | 文件存在返回 200，缺失返回 404 |
| `/data/real/summary.csv` | 真实日志统计数据 | 文件存在返回 200，缺失返回 404 |
| `/data/` 下其他文件 | 非公开运行数据 | 返回 403 |

统计数据接口采用精确路径匹配，其他 `/data/` 请求统一拒绝。

该设计使 Web 看板能够正常读取分析结果，同时限制通过 HTTP 访问完整 Markdown 报告、告警记录、历史归档及其他运行文件。

### 5.2 双数据源展示

Web 看板采用 HTML、CSS 和 JavaScript 实现，所有静态资源均随镜像发布。

```mermaid
flowchart TD
    A[模拟日志 access.log] --> C[analyze.sh]
    B[真实日志 nginx_access.log] --> C

    C --> D[out/summary.csv]
    C --> E[out/real/summary.csv]

    D --> F[Nginx CSV 接口]
    E --> F

    F --> G[JavaScript CSV 解析]
    G --> H[指标统计模型]
    H --> I[数据可视化]
    H --> J[统计一致性校验]
```

看板支持模拟日志和真实日志两种数据源切换，展示以下统计指标。

| 指标 | 展示方式 |
|---|---|
| `total_requests` | 总请求数 |
| `unique_ips` | 独立 IP 数量 |
| `top_url` | 热门 URL 排名及请求占比 |
| `status_code` | HTTP 状态码分布 |
| `error_5xx` | 5xx 错误统计及明细 |
| `hourly` | 24 小时请求趋势柱状图 |

前端通过独立 CSV 解析逻辑处理引号、字段内逗号及转义字符，并通过 `fetch` 请求最新统计结果。

### 5.3 前端数据一致性校验

在 Shell 分析阶段完成统计一致性检查的基础上，Web 看板进一步验证：

- HTTP 状态码请求次数之和等于总请求数。
- 24 小时请求次数之和等于总请求数。
- 5xx 错误次数与对应状态码统计一致。
- 单个热门 URL 请求次数不超过总请求数。
- 独立 IP 数量不超过总请求数。

页面显示校验结果及对应数值，形成日志分析与前端展示之间的数据一致性验证机制。

## 6. 服务健康管理与自动化集成

### 6.1 容器健康检查

Dockerfile 内置健康检查：

```dockerfile
HEALTHCHECK --interval=30s --timeout=3s --retries=3 --start-period=10s \
  CMD wget -q -O /dev/null "http://127.0.0.1:${WEB_INTERNAL_PORT}/health" || exit 1
```

| 参数 | 配置值 |
|---|---|
| 检查周期 | 30 秒 |
| 单次超时 | 3 秒 |
| 失败重试次数 | 3 次 |
| 启动宽限期 | 10 秒 |
| 检查接口 | `/health` |

容器健康检查使用内部监听端口，宿主机巡检使用映射后的 `WEB_PORT`。

系统结合 Docker 健康状态与宿主机 HTTP 检查，验证容器运行及服务访问状态。

### 6.2 一键部署集成

`deploy.sh` 负责协调镜像构建、容器启动、健康检查及日志分析。

首次部署时，脚本检查本地基础镜像并构建项目镜像，启动 Compose 服务，在健康检查通过后生成模拟日志报告。

对于已存在的服务，根据容器运行状态、所属工作目录及 Compose 配置摘要确定复用或启动方式。

```mermaid
flowchart TD
    A[deploy.sh] --> B[环境与 Compose 配置校验]
    B --> C{现有服务状态}
    C -->|不存在| D[构建镜像并创建容器]
    C -->|配置一致且已停止| E[启动现有容器]
    C -->|配置一致且运行正常| F[复用现有容器]
    D --> G[容器健康验证]
    E --> G
    F --> G
    G --> H[宿主机 HTTP 验证]
    H --> I[日志分析与报告校验]
    I --> J[部署完成]
    C -->|配置变化或状态异常| K[报告错误]
```

部署失败时，按照本次服务状态变更执行对应回滚操作，保留镜像及宿主机持久化数据。

### 6.3 自动巡检集成

`check.sh` 通过 Docker Compose 查询 `web` 服务运行状态，并访问宿主机健康检查接口。

Cron 每五分钟执行一次巡检，异常信息追加至 `out/alert.log`。

系统将容器健康检查、宿主机资源巡检、异常告警及定时任务结合，实现容器化服务的自动化运行管理。
