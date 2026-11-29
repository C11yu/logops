# LogOps 模块接口约定（第二周）

> 版本：v2.2（组长统一接口稿）
> 更新日期：2026-11-28
> 维护人：A（组长）
> 状态说明：**[已确定]** 表示组长统一的开发接口；**[待实测确认]** 表示 D 需验证后才可写入公共配置；**[后续实施]** 表示第二、三周按计划开发，尚未通过运行验收。
>
> 本文是四人小组的协作约定。老师原始任务书规定了 M1–M5 功能及 4.4 技术约束，但未规定 CSV 英文字段名、双日志文件名等具体实现；这些细节由小组统一确定。**接口确定不等于功能已验收。**

## 1. 系统架构与 Web 服务 [已确定]

- **容器架构**：仅一个 Nginx Web 容器；不采用 Flask/Python 应用容器或数据库。
- **Compose 文件名**：仓库根目录的 `compose.yml`；**服务名**固定为 `web`。
- **端口**：Nginx 目标内部监听端口 `8080`；宿主机端口由本机 `.env` 中的 `WEB_PORT` 控制，初始建议值为 `8080`。内部端口也应符合老师“端口来自 `.env`”的要求，暂按第 3 节的 `WEB_INTERNAL_PORT` 候选方案验证；**在 D 确认实现前，不将变量视为已上线**。
- **健康接口**：`GET /health`，服务正常时返回 HTTP `200`。健康请求不写入业务访问日志。此接口验证 Nginx 的 HTTP 响应；报表生成、日志权限等另行验收。
- **看板**：使用本地 HTML、CSS、原生 JavaScript 展示分析结果；静态资源不引用在线 CDN 或远程 API。默认读取模拟日志生成的 `summary.csv`，详见第 5 节。
- **服务约束**：只映射一个宿主机 Web 端口，重启策略建议 `unless-stopped`；Compose 的 Docker 日志限制采用 `max-size: 10m` 和 `max-file: 3`。

## 2. 标准目录、日志和报告 [已确定]

所有相对路径均以 `logops/` 仓库根目录为准；脚本从其他工作目录或 cron 调用时也必须正确定位项目根目录。

| 宿主机路径 | 职责 | 创建/使用方 | Git 提交 |
| --- | --- | --- | --- |
| `data/logs/access.log` | 10 万行 Nginx Combined 格式**模拟日志**，用于稳定验收 | C 的 `generate_logs.sh`；B 初始化可调用 | 否 |
| `data/logs/nginx_access.log` | Nginx 产生的**真实访问日志**，追加写入 | D 的 Nginx | 否 |
| `out/report.md` | 模拟日志的默认分析报告 | C 的 `analyze.sh` | 否 |
| `out/summary.csv` | 模拟日志的默认 CSV 统计结果 | C 生成，D 看板读取 | 否 |
| `out/real/report.md` | 真实访问日志的独立分析报告 | C 的 `analyze.sh` | 否 |
| `out/real/summary.csv` | 真实访问日志的独立 CSV 结果，格式与默认结果一致 | C 生成，D 可选择展示 | 否 |
| `conf/` | Nginx 配置及 cron 模板等 | D/B | 是（配置模板） |
| `docs/` | 技术方案、接口与审核记录 | 全组 | 是 |
| `.env.example` | 不含真实密码的环境变量模板 | A 统一维护 | 是 |
| `.env` | 当前电脑的真实环境配置及密码 | B 初始化生成 | **否** |

建议的 **Bind Mount** 方向：

| 宿主机目录 | 容器内目录 | 挂载权限 | 用途 |
| --- | --- | --- | --- |
| `./conf` | `/etc/nginx/conf.d` | 只读 `:ro` | 读取 Nginx 配置；动态模板渲染须避开只读写入冲突 |
| `./data/logs` | `/logs` | 读写 | Nginx 写 `/logs/nginx_access.log` |
| `./out` | `/usr/share/nginx/html/data` | 只读 `:ro` | 看板通过 `/data/summary.csv` 获取模拟统计；必要时可访问 `/data/real/summary.csv` |

**隔离规则**：Nginx 不得改写 `data/logs/access.log`；`generate_logs.sh` 不得改写 `nginx_access.log`。`analyze.sh` 分别通过 `--log` 和 `--out` 选择输入和输出，避免两份报告互相覆盖。容器重建后，宿主机日志和报表不得丢失。

## 3. 环境变量与跨电脑配置 [部分待实测确认]

### 3.1 原有五项变量 [已确定，保持兼容]

目前 `main/.env.example` 含以下字段：

```dotenv
WEB_PORT=8080
TOP_N=10
DISK_THRESHOLD=80
MEM_THRESHOLD=90
APP_PASSWORD=
```

- `WEB_PORT`：宿主机对外 Web 端口；`TOP_N`：分析展示前 N 个 URL；`DISK_THRESHOLD`、`MEM_THRESHOLD`：巡检告警阈值。
- `APP_PASSWORD` 由 B 的 `init.sh` 在本机随机生成。单 Nginx 静态方案如暂不需要密码认证，也应保留现有字段，避免破坏已统一的脚本接口；不可写入镜像、日志或 Git。
- `.env` 重复初始化不得被整体覆盖，密码不能因重复执行而改变。

### 3.2 新增变量候选方案 [待 D 实测确认]

```dotenv
# 以下三项是待验证的候选变量，暂未写入公共 .env.example
HOST_UID=1000
HOST_GID=1000
WEB_INTERNAL_PORT=8080
```

- `HOST_UID`、`HOST_GID`：计划由 B 的 `init.sh` 使用 `id -u`、`id -g` 获取当前宿主机用户身份。表中的 `1000` 仅是格式示例，**不得固定写死为 1000**；实际 UID 必须非零，避免容器以 root 身份运行。
- D 首先验证 Compose `user: "${HOST_UID}:${HOST_GID}"` 能否在选定 Nginx 镜像中工作。单纯数值 UID 正确仍可能导致 `whoami` 无法解析用户名，因此同时验证 `id -u`（非零）与 `whoami`（成功）。
- `WEB_INTERNAL_PORT` 计划由 `.env` 提供，默认 8080；端口映射候选写法为 `"${WEB_PORT}:${WEB_INTERNAL_PORT}"`。**Compose 的 `.env` 插值不会自动修改 Nginx 的 `listen` 指令**。D 需验证变量进入容器、Nginx 配置正确生成、健康检查指向相同端口。
- `conf/` 保持只读挂载；若使用模板渲染，生成文件应写到具备权限的位置。D 应验证非 root 用户对 Nginx PID 文件、临时目录、生成配置、日志目录的权限，不得采用 `chmod 777`。
- **确认顺序**：D 提供可复现的实际测试结果及方案 → A 决定是否采纳上述变量 → A 统一修改公共 `.env.example` 与接口文档 → B 修改 `init.sh` 生成/更新本机 UID/GID（不得覆盖已有密码及用户设置）。

## 4. 模块输入、输出及调用规则 [已确定]

### 4.1 B：`init.sh`

- 无参数：检查 Bash、Docker、Compose v2、awk 等依赖；创建 `data/logs/`、`out/`、`conf/`；缺少 `.env` 时依据 `.env.example` 创建并生成随机密码。
- 为支持老师在新电脑上的演示顺序，在模拟日志不存在或为空时调用 `generate_logs.sh` 生成 10 万行；已有非空样例日志不得覆盖。此联动属于后续集成实现项，需在 B 的 M1 验收后补充测试。
- `--help`：只显示帮助、不初始化，退出码 0；未知参数/缺失必需参数：显示用法并退出 2；缺少依赖：明确报错并非零退出。
- 重复运行保留原有 `.env`，后续若增加 UID/GID 刷新必须只更新对应字段。

### 4.2 C：`generate_logs.sh` 与 `analyze.sh`

- `generate_logs.sh`：默认生成 `data/logs/access.log` 的 100,000 行 Nginx Combined 日志；已有非空文件默认保留。`--force` 仅可重建模拟日志，不能影响真实日志。
- `analyze.sh`：支持 `--log PATH`、`--top N`、`--out DIR`、`--help`。`--out` **表示输出目录**，脚本在该目录生成 `report.md` 和 `summary.csv`；可重复执行，报告可更新但不得修改原始日志。
- 默认 `--log` 为 `data/logs/access.log`；默认 `--out` 为 `out/`；默认 `--top` 采用 `.env` 中的 `TOP_N`（模板值 10）。
- 真实日志使用示例：

```bash
./analyze.sh --log data/logs/nginx_access.log --top 10 --out out/real
```

- 统计六类指标：总请求数、独立 IP、TOP N URL、HTTP 状态码分布、5xx 明细、按小时请求趋势；细化口径见第 5 节。
- `--top` 必须为正整数；参数值缺失、无效参数退出 2；日志不存在、无读取权限或处理失败时明确报错并非零退出；`--help` 退出 0。

### 4.3 D：`Dockerfile` / `compose.yml` / Nginx 静态看板

- 第二周：构建**单 Nginx 非 root 镜像**，体积小于 300 MB；Dockerfile 声明暴露服务端口并包含 `HEALTHCHECK`；测试 HTTP 页面与 `/health` 返回 200。具体端口元数据与模板的实现须兼容第 3 节端口变量要求。
- 第三周：通过 `compose.yml` 实现 `web`、端口映射、挂载、健康检查及日志限制，确保 `docker compose config` 通过、`docker compose ps` 显示 healthy。
- Nginx 向 `/logs/nginx_access.log` 追加写入真实访问日志，并只读加载统计结果；本地前端必须能解析第 5 节格式。
- 不依赖在线 Python/pip、外部 API、CDN；为离线演示准备可导出/导入的镜像及构建前置基础镜像（如果要求离线重新构建）。

### 4.4 A：`deploy.sh`（第二周框架、第三周集成）

执行流程目标：参数解析 → 检查 Bash/Docker/Compose、`.env`、日志及配置 → 本地构建镜像 → 启动 `web` → 限时等待 healthy → 执行 `analyze.sh` 更新默认报告 → 验证结果 → 打印 `http://localhost:${WEB_PORT}`。

- `--help` 退出 0，未知参数退出 2。前置条件或构建、启动、超时、分析任一步失败均明确报错、非零退出。
- 重复执行保持服务与配置稳定；失败回滚只回滚本次创建/改变的资源，**不得删除 `data/logs`、`out`、`.env`，不得随意执行 `docker compose down -v`**。
- 第二周已有框架仅提供参数处理与前置检查，不代表完整部署通过；第三周再完成全部调用链。

### 4.5 B：`check.sh` 与 cron（第三周）

- 读取 `.env` 中的 `DISK_THRESHOLD` 与 `MEM_THRESHOLD`，检查磁盘、内存、`web` 容器运行状态；异常记录告警日志并返回非零状态（老师要求容器停止时 `exit 1`）。
- 采用绝对路径或脚本自主定位项目根目录，确保非交互式 cron 环境可运行；告警文件路径与 cron 调度时间由 B 提案、A 审核后冻结。

## 5. `summary.csv` 数据契约（A 已确定，C/D 按此实现）

老师要求生成 `summary.csv` 并覆盖六类指标，**具体英文字段及小时聚合口径为本小组统一规定**。

### 5.1 文件结构

- 固定 **3 列**，顺序和表头严格为 `metric,dimension,value`。
- 采用 UTF-8 编码；`value` 为非负整数（十进制统计次数，不加千位逗号、单位或百分号）。
- 每行代表一个指标及其维度；字段包含逗号、双引号或换行时按标准 CSV 规则加引号、双引号转义。前端不得简单用 `split(',')` 解析全部 CSV。
- 模拟日志与真实日志的 `summary.csv` 使用**完全一致的字段、命名及统计口径**。

| `metric` | 含义 | `dimension` 规则 | `value` 规则 |
| --- | --- | --- | --- |
| `total_requests` | 总请求数 | 固定 `all` | 日志请求条数 |
| `unique_ips` | 独立 IP 数 | 固定 `all` | 不同源 IP 的数量 |
| `top_url` | TOP N URL | 对应 URL 路径 | 该 URL 请求次数 |
| `status_code` | HTTP 状态码分布 | HTTP 状态码，如 `200` | 对应状态次数 |
| `error_5xx` | 5xx 错误统计 | 5xx 状态码，如 `500` | 对应 5xx 状态次数 |
| `hourly` | 按小时段请求量 | **固定两位 `00`～`23`** | 对应小时段累计次数 |

### 5.2 时区与趋势口径

- **统一以北京时间（UTC+8）作为统计时区**，按日志记录中自带的时区偏移换算，不直接使用执行机器的默认时区。C 已有样例日志带 `+0000`，须转换后再统计小时。
- CSV 的 `hourly` 是**所有日期按一天内的小时段合并汇总**：如 `hourly,09,120` 表示整个输入日志期间，北京时间每天 09:00—09:59 的总请求数。
- **固定输出 24 行**，从 `hourly,00,...` 到 `hourly,23,...`；没有请求的小时段填 `0`，排序按 `00` 至 `23`。
- 为兼顾老师“按小时请求趋势”的要求，`report.md` 除这 24 个时段汇总外，另补充**按日期 + 小时的时间序列明细**（可置于小时趋势章节，不改变 CSV 三列接口）。

### 5.3 `report.md` 及 5xx 规则

- 报告必须包含老师要求的全部六类指标，且 5xx 明细**比 CSV 按状态码统计更详细**，例如列出 5xx 状态码对应的 URL 请求分布。
- `error_5xx` CSV 只按 5xx 状态码聚合，与 `status_code` 中相应 5xx 记录的次数保持一致，不额外增加 `metric` 名称。
- `top_url` 最多输出 `TOP_N` 条，按次数从高到低排序；并列时建议按 URL 字典序排列，确保结果稳定。
- 如输入日志没有 5xx 或没有 URL 记录，对应类别可不输出数据行；`total_requests` 与 `unique_ips` 仍须输出，`hourly` 仍须输出全部 24 行。

### 5.4 CSV 示例（纯格式示意，数值非实测）

```csv
metric,dimension,value
total_requests,all,100000
unique_ips,all,500
top_url,/index.html,30000
top_url,/login,12000
status_code,200,95000
status_code,500,3000
status_code,502,2000
error_5xx,500,3000
error_5xx,502,2000
hourly,00,1000
hourly,01,800
...
hourly,23,900
```

`...` 仅表示示例中省略的行，**实际 CSV 不允许出现这一行**。真实文件必须包含 24 个 `hourly` 时段。

### 5.5 必须通过的自校验

1. `sum(status_code.value) == total_requests.value`。
2. `sum(hourly.value) == total_requests.value`。
3. `sum(error_5xx.value) == sum(status_code.value for 500..599)`。
4. TOP N 的计数不得大于总请求数；`unique_ips` 不得大于总请求数。
5. 如存在损坏或无法识别的日志行，需明确错误处理口径并留测试记录，避免两个总数采用不同分母。

## 6. D 的权限与端口方案：验证后冻结 [待实测确认]

D 本周按下列候选方案测试：

```yaml
services:
  web:
    user: "${HOST_UID}:${HOST_GID}"
    ports:
      - "${WEB_PORT}:${WEB_INTERNAL_PORT}"
```

**本段是测试用配置片段，尚不能直接视为完整可运行的 `compose.yml`。**

D 需提供：镜像版本与体积；`id -u`（非零）及 `whoami`（正常）；Nginx PID 与临时目录权限；模板渲染的可写位置；访问网页与 `/health` 的 HTTP 200；更改端口后监听、映射及健康检查仍一致；`nginx_access.log` 产生并追加请求记录、容器重建后仍在；`out/` 可只读访问；不使用 `chmod 777`。

如果任意 UID/GID 方式无法让 `whoami` 或 Nginx 正常工作，D 提交故障输出和可行替代方案（例如确定的非 root 镜像用户配合受控目录授权），经 A 审核后再决定是否引入 `HOST_UID` / `HOST_GID`。**不得为了满足方案而伪造运行结果。**

## 7. 老师 4.4 技术约束（全员遵守）

| 教师要求 | 执行规范 | 验收要点 |
| --- | --- | --- |
| ① 只允许 Bash 与 Docker/Compose；不得依赖在线服务 | 核心自动化由 Bash 和本地 Linux 文本工具（如 awk/grep/sed）完成；Web 为 Nginx 本地静态资源；准备离线镜像 | 构建/运行不依赖 pip 在线安装、远程 JS/CDN、在线 API；目标机器断网测试 |
| ② 所有密码、端口来自 `.env` | 宿主机端口 `WEB_PORT`；内部端口的 `.env` 渲染机制由 D 验证；密码仅写本机 `.env` | 不提交 `.env`、真实密码；端口不能只依赖硬编码 |
| ③ 脚本幂等并能由 cron 调用 | 使用项目根目录定位、非交互执行；重复初始化保留环境配置，重复分析安全更新对应报告，重复部署安全 | 从其他目录调用、运行两次、无 TTY 测试 |
| ④ 提供 `--help`；缺参时用法与 exit 2 | `--help` 退出 0；错误参数、带值选项缺值退出 2；不带参数是否有效按各脚本定义 | 核验命令返回码和帮助信息 |
| ⑤ 失败明确报错，禁止静默成功 | 错误输出到标准错误，返回非零；构建/启动/超时/统计失败报告对应阶段 | 保留真实错误信息和修复记录 |

## 8. GitHub 保护规则与分周验收

- B、C、D 在各自 `feature/*` 分支开发；A 的第二周工作分支为 `feature/week2-leader`，所有变更经 PR 审核再合入 `main`。
- 公共文件 `README.md`、`.env.example`、`.gitignore`、`docs/interface-contract.md` 由 A 统一协调；组员不得自行覆盖。保留 `data/logs/.gitkeep`、`out/.gitkeep`。
- `.env`、真实密码、生成日志、生成报告不得入库；截图中的密码必须遮挡。禁止因测试随意清理团队数据目录。
- **第二周**：验收 C 的六类指标、至少 3 项手工核对与 CSV 规范；验收 D 单 Nginx 镜像、体积、非 root、HTTP 和健康接口；B 的 `init.sh` 整改复验。
- **第三周**：Compose、巡检 cron、`deploy.sh` 端到端、日志挂载、离线部署联调。
- D 的旧 Flask 双容器提交包含公共文件改动，不得未经范围审查整体合并；PR 应仅包含本阶段已审核的文件。

## 9. 本周接口状态表

| 接口/事项 | 当前状态 | 负责人/下一动作 |
| --- | --- | --- |
| 单 Nginx、`web`、目标内部端口 8080、`WEB_PORT`、`/health` | **已确定**；内部端口注入机制待 D 实现 | D 提供运行配置及测试 |
| 模拟/真实日志分离；`out/` 与 `out/real/` 分离 | **已确定** | B/C/D 按路径开发 |
| CSV `metric,dimension,value`、六类英文指标名 | **A 已统一确定** | C 实现，D 按格式读取 |
| `hourly` 北京时间（UTC+8），完整 24 个 `00`～`23` 时段 | **A 已统一确定** | C 实现并校验，D 展示 |
| `report.md` 六类指标及更细 5xx 明细 | **已确定** | C 交付样例报告 |
| `HOST_UID`、`HOST_GID`、`WEB_INTERNAL_PORT` 是否写入公共模板 | **待 D 实测确认** | D 反馈 → A 审核 → B 配合 |
| 镜像基础版本、离线镜像移交、动态配置位置 | **待 D 实测确认** | D 提交说明和证据 |
| `check.sh` 告警文件及 cron 调度细节 | **第三周待定** | B 提案，A 审核 |

> **冻结流程**：A 已确定的 CSV 接口现在可供 C、D 开发；D 的权限和内部端口变量必须先通过实际验证，再由 A 修改公共环境变量模板并通知 B。每次接口变更均更新本文档并通过 PR 留痕。
