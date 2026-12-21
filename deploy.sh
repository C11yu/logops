#!/usr/bin/env bash
# LogOps 一键部署：环境检查、服务启动、健康验证和日志分析
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

usage() {
    cat <<'USAGE'
用法: ./deploy.sh [--help]

一键部署流程：
  检查环境 -> 构建镜像 -> 启动 web -> 等待 healthy
  -> 验证 /health -> 分析模拟日志 -> 输出访问地址

选项:
  --help    显示帮助（退出码 0）

退出码:
  0        部署成功
  1        依赖、配置、构建、健康检查或分析失败
  2        参数错误

说明:
  首次运行前请先执行 ./init.sh。
  基础镜像须提前准备到本地；构建时不强制拉取新版本。
  已有健康服务直接复核；部署失败时回滚本次服务变更。
USAGE
}

info() { printf '[INFO] %s\n' "$*"; }
ok()   { printf '[ OK ] %s\n' "$*"; }
err()  { printf '[ERROR] %s\n' "$*" >&2; }
die()  { err "$*"; exit 1; }

# 参数解析
case "$#" in
    0) ;;
    1)
        if [[ "$1" == "--help" ]]; then usage; exit 0; fi
        err "未知参数: $1"; usage >&2; exit 2
        ;;
    *) err "参数数量不正确"; usage >&2; exit 2 ;;
esac

# 仅回滚本次服务变更，保留镜像与宿主机数据
ROLLBACK_MODE="none"       # none | new | was-stopped
REPORT_MARKER=""
on_exit() {
    local rc=$?
    trap - EXIT
    if [[ -n "$REPORT_MARKER" ]]; then
        rm -f -- "$REPORT_MARKER" || err "无法移除临时报告时间标记，请检查 $REPORT_MARKER"
    fi
    if (( rc != 0 )); then
        case "$ROLLBACK_MODE" in
            new)
                err "部署失败，移除本次新建的 web 容器"
                docker compose rm --stop --force web >&2 || err "自动清理失败，请手动检查 docker compose ps -a"
                ;;
            was-stopped)
                err "部署失败，恢复 web 服务的原有停止状态"
                docker compose stop web >&2 || err "恢复停止状态失败，请检查 docker compose ps -a"
                ;;
        esac
    fi
    exit "$rc"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

need() {
    command -v "$1" >/dev/null 2>&1 || die "缺少命令 '$1'，请先安装再部署"
}

info "开始检查运行环境"
for cmd in bash docker awk sed curl sleep; do need "$cmd"; done
docker compose version >/dev/null 2>&1 || die "Docker Compose v2 不可用"
docker info >/dev/null 2>&1 || die "无法连接 Docker daemon，请检查 Docker 服务与用户权限"

for f in Dockerfile compose.yml analyze.sh; do
    [[ -f "$f" ]] || die "缺少必要文件: $f"
done
[[ -f .env ]] || die "缺少 .env：请先执行 ./init.sh"
for dir in conf out data/logs; do
    [[ -d "$dir" ]] || die "缺少目录 '$dir'：请先执行 ./init.sh"
done
[[ -s data/logs/access.log && -r data/logs/access.log ]] ||
    die "模拟日志不存在、为空或不可读：请先执行 ./init.sh"
[[ -w out ]] || die "out/ 不可写，无法生成报告"

# 按文本解析 .env 配置
declare -A CFG=()
while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^([A-Za-z_][A-Za-z_0-9]*)=(.*)$ ]] || continue
    key="${BASH_REMATCH[1]}"
    val="${BASH_REMATCH[2]}"
    case "$key" in
        WEB_PORT|WEB_INTERNAL_PORT|TOP_N|DISK_THRESHOLD|MEM_THRESHOLD|APP_PASSWORD|HOST_UID|HOST_GID)
            [[ -z "${CFG[$key]+present}" ]] || die ".env 中 $key 被重复定义"
            # 兼容简单的单/双引号包裹形式。
            if (( ${#val} >= 2 )); then
                if [[ "${val:0:1}" == '"' && "${val: -1}" == '"' ]] ||
                   [[ "${val:0:1}" == "'" && "${val: -1}" == "'" ]]; then
                    val="${val:1:${#val}-2}"
                fi
            fi
            CFG[$key]="$val"
            ;;
    esac
done < .env

# 十进制整数及范围校验
is_int_in_range() {
    local v="$1" lo="$2" hi="$3" max_digits="$4"
    [[ "$v" =~ ^[0-9]+$ && ${#v} -le "$max_digits" ]] || return 1
    (( 10#$v >= lo && 10#$v <= hi ))
}

WEB_PORT="${CFG[WEB_PORT]-}"
WEB_INTERNAL_PORT="${CFG[WEB_INTERNAL_PORT]-}"
TOP_N="${CFG[TOP_N]-}"
HOST_UID="${CFG[HOST_UID]-}"
HOST_GID="${CFG[HOST_GID]-}"
DISK_THRESHOLD="${CFG[DISK_THRESHOLD]-}"
MEM_THRESHOLD="${CFG[MEM_THRESHOLD]-}"

is_int_in_range "$WEB_PORT" 1 65535 5 || die ".env 中 WEB_PORT 必须在 1–65535"
is_int_in_range "$WEB_INTERNAL_PORT" 1 65535 5 || die ".env 中 WEB_INTERNAL_PORT 必须在 1–65535"
is_int_in_range "$TOP_N" 1 999999999 9 || die ".env 中 TOP_N 必须为正整数"
is_int_in_range "$DISK_THRESHOLD" 1 100 3 || die "DISK_THRESHOLD 必须在 1–100"
is_int_in_range "$MEM_THRESHOLD" 1 100 3 || die "MEM_THRESHOLD 必须在 1–100"
is_int_in_range "$HOST_UID" 1 2147483647 10 || die "HOST_UID 必须是非 root 用户的有效数字 ID"
is_int_in_range "$HOST_GID" 1 2147483647 10 || die "HOST_GID 必须是有效的非零组 ID"
[[ -n "${CFG[APP_PASSWORD]-}" ]] || die "APP_PASSWORD 缺失或为空，请运行 ./init.sh"
ok "环境变量、目录及日志检查通过"

# 统一 Compose 的项目配置和环境变量
unset COMPOSE_FILE COMPOSE_PROJECT_NAME
export WEB_PORT WEB_INTERNAL_PORT TOP_N DISK_THRESHOLD MEM_THRESHOLD HOST_UID HOST_GID

# Compose 配置校验
docker compose config --quiet || die "compose.yml 配置解析失败"
ok "Compose 配置解析通过"

# 查询现有 web 服务
OLD_ID="$(docker compose ps -a -q web | sed -n '1p')" || die "无法查询 Compose web 服务"
if [[ -n "$OLD_ID" ]]; then
    # 校验容器所属工作目录
    OWNER_DIR="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$OLD_ID")" ||
        die "无法读取已有容器的 Compose 工作目录标签"
    [[ "$OWNER_DIR" == "$ROOT" ]] ||
        die "发现同名 logops 服务属于另一个工作目录: $OWNER_DIR；当前目录: $ROOT。请在对应部署目录操作"
    OLD_STATE="$(docker inspect --format '{{.State.Status}}' "$OLD_ID")" || die "无法读取已有容器状态"
    OLD_HEALTH="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}missing{{end}}' "$OLD_ID")" || die "无法读取已有容器健康状态"
else
    OLD_STATE="absent"
    OLD_HEALTH="absent"
fi

# 校验 Compose 配置摘要（不包含 Web 源码变更）
verify_existing_config() {
    local desired_hash actual_hash
    desired_hash="$(docker compose config --hash web | awk '$1 == "web" {print $2; exit}')" ||
        die "无法计算当前 web 的 Compose 配置摘要"
    actual_hash="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.config-hash"}}' "$OLD_ID")" ||
        die "无法读取现有 web 容器的配置摘要"
    [[ -n "$desired_hash" && -n "$actual_hash" && "$actual_hash" != "<no value>" ]] ||
        die "无法核实 web 配置摘要"
    [[ "$desired_hash" == "$actual_hash" ]] ||
        die "web 的 Compose 配置已变化，请在正式更新时重新部署"
    ok "现有 web 容器与 Compose 配置一致"
}

case "$OLD_STATE" in
    running)
        verify_existing_config
        case "$OLD_HEALTH" in
            healthy) info "现有 web 服务已 healthy，直接复核并更新报告" ;;
            starting) info "现有 web 服务正在启动，等待 healthy" ;;
            *) die "已有 web 正在运行但健康状态为 '$OLD_HEALTH'；请先排查" ;;
        esac
        ;;
    exited|created)
        verify_existing_config
        # 启动原有容器
        ROLLBACK_MODE="was-stopped"
        info "启动已有的停止容器"
        docker compose start web || die "启动原有 web 容器失败"
        ;;
    absent)
        BASE_IMAGE="$(awk 'toupper($1)=="FROM" {print $2; exit}' Dockerfile)"
        [[ -n "$BASE_IMAGE" ]] || die "Dockerfile 中未找到 FROM 基础镜像"
        docker image inspect "$BASE_IMAGE" >/dev/null 2>&1 ||
            die "本地缺少基础镜像 '$BASE_IMAGE'；请提前准备本地镜像（支持 docker load 离线导入）"
        ok "本地基础镜像已准备: $BASE_IMAGE"

        info "构建 web 镜像（不主动拉取新版本）"
        docker compose build --pull=false web || die "镜像构建失败；请检查 Dockerfile、基础镜像与构建输出"
        ROLLBACK_MODE="new"
        info "启动 web 服务"
        docker compose up -d --no-build --pull never web || die "Compose 启动失败"
        ;;
    *) die "web 当前状态 '$OLD_STATE' 不适合自动更新，请先排查" ;;
esac

# 等待服务健康状态（120 秒）
info "等待 web 容器进入 healthy（上限 120 秒）"
start=$SECONDS
while :; do
    CID="$(docker compose ps -a -q web | sed -n '1p')" || die "无法查询 web 服务状态"
    [[ -n "$CID" ]] || die "找不到 web 服务容器"
    STATE="$(docker inspect --format '{{.State.Status}}' "$CID")" || die "无法读取容器运行状态"
    HEALTH="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}missing{{end}}' "$CID")" ||
        die "无法读取容器健康状态"
    if [[ "$STATE" == "running" && "$HEALTH" == "healthy" ]]; then break; fi
    if [[ "$STATE" == "exited" || "$STATE" == "dead" ]]; then
        docker compose logs --tail 30 web >&2 || true
        die "web 已退出（状态: $STATE），无法继续部署"
    fi
    if [[ "$HEALTH" == "missing" ]]; then die "web 缺少 HEALTHCHECK，无法验收 healthy"; fi
    if (( SECONDS - start >= 120 )); then
        docker compose logs --tail 30 web >&2 || true
        die "等待 healthy 超时，当前容器状态=$STATE、健康状态=$HEALTH"
    fi
    sleep 3
done
ok "web 容器运行正常，健康状态 healthy"

URL="http://127.0.0.1:${WEB_PORT}"
HTTP_CODE="$(curl --silent --max-time 5 -o /dev/null -w '%{http_code}' "$URL/health")" ||
    die "宿主机无法访问 $URL/health（请核对 WEB_PORT 与端口映射）"
[[ "$HTTP_CODE" == "200" ]] || die "$URL/health 返回 HTTP $HTTP_CODE，预期 200"
ok "宿主机健康接口 HTTP 200"

info "生成模拟日志分析报告"
# 创建报告更新时间标记
REPORT_MARKER="$(mktemp "$ROOT/out/.logops-report-start.XXXXXXXX")" || die "无法创建分析时间标记"
# 避免快速写入造成文件时间戳相同
sleep 1
bash ./analyze.sh --log data/logs/access.log --top "$TOP_N" --out out/ ||
    die "analyze.sh 执行失败，请查看上方错误"
[[ -f out/summary.csv && -s out/summary.csv && -f out/report.md && -s out/report.md ]] ||
    die "分析完成但 CSV 或 Markdown 报告缺失、为空或类型不正确"
[[ out/summary.csv -nt "$REPORT_MARKER" && out/report.md -nt "$REPORT_MARKER" ]] ||
    die "本次分析未更新两份报告"
IFS= read -r CSV_HEADER < out/summary.csv || die "无法读取 summary.csv"
[[ "$CSV_HEADER" == 'metric,dimension,value' ]] || die "summary.csv 表头与公共接口不符"
awk -F, '$1 == "total_requests" && $2 == "all" && $3 ~ /^[0-9]+$/ {found=1} END {exit !found}' out/summary.csv ||
    die "summary.csv 缺少合法的 total_requests 汇总行"
grep -q '^# ' out/report.md || die "report.md 不是有效的 Markdown 报告（缺少标题）"
ok "分析完成：out/summary.csv、out/report.md"

ROLLBACK_MODE="none"
printf '\n[ OK ] LogOps 一键部署成功！\n'
printf '看板地址： http://localhost:%s\n' "$WEB_PORT"
printf '健康检查： %s/health\n' "$URL"
printf '报告路径： %s/out/report.md\n' "$ROOT"
printf 'CSV 路径：  %s/out/summary.csv\n' "$ROOT"
